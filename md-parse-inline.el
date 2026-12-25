;;; md-parse-inline.el --- Parse Markdown inline source ranges -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; A subset of CommonMark with GFM strikethrough and autolinks.
;; See https://spec.commonmark.org/0.31.2/#phase-2-inline-structure.
;; Collect definitions before scanning paragraphs.  Resolve delimiters in
;; successful link labels separately so emphasis cannot cross their edges.
;; All positions refer to the original buffer, even across soft breaks.

;;; Code:

(require 'cl-lib)
(require 'rx)
(require 'subr-x)

;;;; Links

(defconst md-parse-inline--label
  (rx "[" (group (** 0 999 (or (seq "\\" anything) (not (any "[]\\"))))) "]")
  "Match a reference label and capture its contents.")

(defun md-parse-inline--key (label)
  "Return a whitespace-normalized, caseless key for a valid LABEL."
  (when (and (<= (length label) 999)
             (not (string-match-p "\n[ \t]*\n" label)))
    (let ((key (string-trim (replace-regexp-in-string "[ \t\n\r]+" " " label))))
      ;; Lowercase first so both forms of sharp S expand to SS.
      (unless (string-empty-p key)
        (upcase (downcase key))))))

(defvar md-parse-entities-table)

(defconst md-parse-inline--destination-escape
  (rx (or (seq "\\" (any "!-/" ":-@" "[-`" "{-~"))
          (seq "&" (or (seq "#" (** 1 7 (any "0-9")))
                       (seq "#" (any "xX") (** 1 6 (any "0-9A-Fa-f")))
                       (seq (any "A-Za-z") (** 0 30 (any "A-Za-z0-9"))))
               ";")))
  "Match one escaped ASCII punctuation character or HTML reference.")

(defun md-parse-inline--decode-escape (token)
  "Decode one destination TOKEN, preserving unknown named references."
  (cond
   ((eq (aref token 0) ?\\) (substring token 1))
   ((eq (aref token 1) ?#)
    (let* ((hex (memq (aref token 2) '(?x ?X)))
           (code (string-to-number (substring token (if hex 3 2) -1)
                                   (if hex 16 10))))
      (if (or (zerop code) (> code #x10ffff) (<= #xd800 code #xdfff))
          "\uFFFD"
        (string code))))
   (t
    (require 'md-parse-entities)
    (gethash token md-parse-entities-table token))))

(defun md-parse-inline--destination ()
  "Read a link destination at point and advance over it on success."
  (let ((start (point)))
    (cond
     ((looking-at (rx "<" (group (* (or (seq "\\" nonl)
                                        (not (any "<>\n\\"))))) ">"))
      (goto-char (match-end 0))
      (match-string-no-properties 1))
     ((not (eq (char-after) ?<))
      (let ((depth 0))
        (catch 'end
          (while (not (eobp))
            ;; A backslash must stop the scan before any escaped paren.
            (skip-chars-forward "^ \t\n\r()\\\\")
            (pcase (char-after)
              (?\\ (forward-char)
                   (when (memq (char-after) '(?\\ ?\( ?\))) (forward-char)))
              (?\( ;; Limit rescanning on repeated unclosed link targets.
               (when (= depth 32) (throw 'end nil))
               (cl-incf depth)
               (forward-char))
              (?\) (if (zerop depth) (throw 'end nil)
                     (cl-decf depth) (forward-char)))
              (_ (throw 'end nil)))))
        (when (zerop depth)
          (buffer-substring-no-properties start (point))))))))

(defconst md-parse-inline--title
  (rx-let ((escaped (seq "\\" anything)))
    (rx (or (seq "\"" (* (or escaped (not (any "\"\\")))) "\"")
            (seq "'" (* (or escaped (not (any "'\\")))) "'")
            (seq "(" (* (or escaped (not (any "()\\")))) ")"))))
  "Match a quoted or parenthesized link title, including escaped punctuation.")

(defun md-parse-inline--continue (quoted)
  "Advance past one line break and indentation, if present.
Allow a block quote prefix on a continuation of a QUOTED definition."
  (when (eq (char-after) ?\n)
    (forward-char)
    (when (and quoted (looking-at (rx (** 0 3 " ") ">")))
      (goto-char (match-end 0)))
    (skip-chars-forward " \t")
    t))

(defun md-parse-inline--title-end (definition)
  "Return the position after a valid title and its trailing space.
For a DEFINITION require the title to end the line."
  (save-excursion
    (when (looking-at md-parse-inline--title)
      (let ((end (match-end 0)))
        (unless (re-search-forward "\n[ \t]*\n" end t)
          (goto-char end)
          (skip-chars-forward (if definition " \t" " \t\n"))
          (when (if definition (eolp) (eq (char-after) ?\)))
            (point)))))))

(defun md-parse-inline--target (definition &optional quoted)
  "Read a destination and optional title for a DEFINITION or inline link.
When QUOTED, accept the block quote marker on continuation lines."
  (skip-chars-forward " \t")
  (md-parse-inline--continue quoted)
  (when-let* ((start (point))
              (url (md-parse-inline--destination))
              ;; An explicit <> consumes input even though its URL is empty.
              ((or (not definition) (> (point) start))))
    (let* ((space (skip-chars-forward " \t"))
           (fallback (and definition (eolp) (point)))
           (newline (md-parse-inline--continue quoted))
           (end (or (and (not definition) (eq (char-after) ?\)) (point))
                    (and (or newline (> space 0))
                         (md-parse-inline--title-end definition))
                    fallback)))
      ;; An invalid title on its own line belongs to the next paragraph.
      (when end
        (goto-char end)
        ;; Decode after balancing delimiters.  A single pass keeps escaped
        ;; ampersands literal and never rescans the result of an entity.
        (let ((case-fold-search nil))
          (replace-regexp-in-string md-parse-inline--destination-escape
                                    #'md-parse-inline--decode-escape url t t))))))

(defun md-parse-inline--link (start references)
  "Return (URL . END) for a label at START using REFERENCES.
Point follows the closing bracket."
  (save-excursion
    (or (when (eq (char-after) ?\()
          (save-excursion
            (forward-char)
            (when-let* ((url (md-parse-inline--target nil)))
              (cons url (1+ (point))))))
        (unless (zerop (hash-table-count references))
          (let ((close (1- (point))) label)
            (when (looking-at md-parse-inline--label)
              (setq label (match-string-no-properties 1))
              (goto-char (match-end 0)))
            (when (and (or (null label) (string-empty-p label))
                       (<= (- close start) 1000))
              (setq label (buffer-substring-no-properties (1+ start) close)))
            (when-let* ((key (and label (md-parse-inline--key label)))
                        (url (gethash key references)))
              (cons url (point))))))))

;;;; Emphasis

(cl-defstruct md-parse-inline--run
  char start end length open close)

(defun md-parse-inline--class (char)
  "Classify CHAR at a delimiter boundary, treating missing text as space."
  (cond
   ((memq char '(nil ?\s ?\t ?\n ?\r ?\f)) 'space)
   ((< char 128)
    (unless (or (<= ?a char ?z) (<= ?A char ?Z) (<= ?0 char ?9)) 'punct))
   (t (pcase (get-char-code-property char 'general-category)
        ('Zs 'space)
        ((or 'Pc 'Pd 'Pe 'Pf 'Pi 'Po 'Ps 'Sc 'Sk 'Sm 'So) 'punct)))))

(defun md-parse-inline--delimiter (start)
  "Read the run beginning at START and compute its flanking rules."
  (let ((char (char-after start)))
    (skip-chars-forward (char-to-string char))
    (let* ((before (md-parse-inline--class (char-before start)))
           (after (md-parse-inline--class (char-after)))
           (left (and (not (eq after 'space)) (or (null after) before)))
           (right (and (not (eq before 'space)) (or (null before) after)))
           (size (- (point) start)))
      (unless (and (eq char ?~) (> size 2))
        (make-md-parse-inline--run
         :char char :start start :end (point) :length size
         :open (and left (or (not (eq char ?_)) (not right) (eq before 'punct)))
         :close (and right (or (not (eq char ?_)) (not left) (eq after 'punct))))))))

(defun md-parse-inline--match-p (open close)
  "Check whether OPEN and CLOSE can pair, including the rule of three."
  (let ((a (md-parse-inline--run-length open))
        (b (md-parse-inline--run-length close)))
    (and (eq (md-parse-inline--run-char open) (md-parse-inline--run-char close))
         (not (and (or (md-parse-inline--run-close open)
                       (md-parse-inline--run-open close))
                   (zerop (% (+ a b) 3))
                   (not (zerop (% a 3))))))))

(defun md-parse-inline--emphasis (delimiters)
  "Return spans in reverse completion order from DELIMITERS."
  (when delimiters
    (let ((floors (make-hash-table :test #'equal))
          stack spans)
      (dolist (run delimiters)
        (let ((left (md-parse-inline--run-start run))
              (end (md-parse-inline--run-end run))
              (char (md-parse-inline--run-char run)))
          (when (md-parse-inline--run-close run)
            ;; A failed search rules out older openers for all later closers
            ;; with the same flanking and length-modulo-three constraints.
            (let* ((key (list char (and (md-parse-inline--run-open run) t)
                              (% (md-parse-inline--run-length run) 3)))
                   (floor (gethash key floors (point-min)))
                   (candidates stack))
              (while (and candidates (< left end)
                          (>= (md-parse-inline--run-start (car candidates)) floor))
                (let ((open (car candidates)))
                  (cond
                   ((not (md-parse-inline--match-p open run))
                    (pop candidates))
                   ;; GFM pairs whole tilde runs.  Mismatched widths
                   ;; consume the delimiters but leave their text literal.
                   ((and (eq char ?~)
                         (/= (md-parse-inline--run-length open)
                             (md-parse-inline--run-length run)))
                    (setq stack (cdr candidates) left end))
                   (t
                    (let* ((begin (md-parse-inline--run-start open))
                           (inner (md-parse-inline--run-end open))
                           (width (min 2 (- inner begin) (- end left)))
                           (kind (cond ((eq char ?~) 'strike)
                                       ((= width 2) 'strong)
                                       (t 'em))))
                      (push (list kind (- inner width) inner left (+ left width))
                            spans)
                      (cl-incf left width)
                      (cl-decf (md-parse-inline--run-end open) width)
                      ;; Discard intervening openers to prevent crossing spans.
                      (when (= (- inner width) begin) (pop candidates))
                      (setq stack candidates))))))
              (when (< left end) (puthash key left floors))))
          (when (and (< left end) (md-parse-inline--run-open run))
            (setf (md-parse-inline--run-start run) left)
            (push run stack))))
      spans)))

;;;; Raw HTML

;; CommonMark sections 4.6 and 6.6.  Tags in prose protect just the tag,
;; including any quoted '>' characters.  A block protects whole lines.
(defconst md-parse-inline--html-tag
  (rx-let ((name (seq (any "a-zA-Z") (* (any "a-zA-Z0-9-"))))
           (ws (any " \t\n\r"))
           (attribute (seq (any "a-zA-Z_:") (* (any "a-zA-Z0-9_.:-"))))
           (value (or (seq "\"" (* (not (any "\""))) "\"")
                      (seq "'" (* (not (any "'"))) "'")
                      (+ (not (any " \t\n\r\"'=<>`"))))))
    (rx "<" (or (seq "/" name (* ws))
                (seq name
                     (* (+ ws) attribute (opt (* ws) "=" (* ws) value))
                     (* ws) (opt "/")))
        ">"))
  "Match a complete HTML opening or closing tag.")

(defconst md-parse-inline--html-block-tag
  (rx "<" (opt "/")
      (or "address" "article" "aside" "base" "basefont" "blockquote" "body"
          "caption" "center" "col" "colgroup" "dd" "details" "dialog" "dir"
          "div" "dl" "dt" "fieldset" "figcaption" "figure" "footer" "form"
          "frame" "frameset" "h1" "h2" "h3" "h4" "h5" "h6" "head" "header"
          "hr" "html" "iframe" "legend" "li" "link" "main" "menu" "menuitem"
          "nav" "noframes" "ol" "optgroup" "option" "p" "param" "search"
          "section" "summary" "table" "tbody" "td" "tfoot" "th" "thead"
          "title" "tr" "track" "ul")
      (or blank ">" "/>" line-end))
  "Match the start of a type 6 block, even if its tag is incomplete.")

(defun md-parse-inline--html-terminator ()
  "Return the closing regexp for special HTML markup at point."
  (let ((case-fold-search nil))
    (cond
     ((looking-at-p "<!--") "-->")
     ((looking-at-p (rx "<?")) (rx "?>"))
     ((looking-at-p "<![a-zA-Z]") ">")
     ((looking-at-p (rx "<![CDATA[")) (rx "]]>")))))

(defun md-parse-inline--html-block (paragraph)
  "Return the end regexp for an HTML block starting on this line.
A standalone tag outside the block tag list cannot interrupt PARAGRAPH."
  (save-excursion
    (when (looking-at (rx (** 0 3 " ") "<"))
      (goto-char (1- (match-end 0)))
      (cond
       ((looking-at-p (rx "<" (or "pre" "script" "style" "textarea")
                          (or blank ">" line-end)))
        (rx "</" (or "pre" "script" "style" "textarea") ">"))
       ((md-parse-inline--html-terminator))
       ((or (looking-at-p md-parse-inline--html-block-tag)
            (and (null paragraph)
                 (save-restriction
                   (narrow-to-region (point) (pos-eol))
                   (and (looking-at md-parse-inline--html-tag)
                        (goto-char (match-end 0))
                        (looking-at-p "[ \t]*$")))))
        "^[ \t]*$")))))

(defun md-parse-inline--html-end (start)
  "Return the end of a complete inline HTML construct at START."
  (save-excursion
    (goto-char start)
    (cond
     ((looking-at md-parse-inline--html-tag) (match-end 0))
     (t (when-let* ((end (md-parse-inline--html-terminator)))
          (re-search-forward end nil t))))))

;;;; Inline scanning

(defconst md-parse-inline--token
  (rx (or (any "\\*_~[]$@<`") "![" "http://" "https://" "ftp://" "www."))
  "Match the start of a possible inline construct.")

(defun md-parse-inline--autolink-text (start end cell)
  "Read an autolink from START to END, decoding escaped pipes in a CELL.
Keep offsets in the original source.  Explicit link destinations have
their own escape handling."
  (let ((text (buffer-substring-no-properties start end)))
    (if cell (string-replace "\\|" "|" text) text)))

(defun md-parse-inline--angle-autolink (start cell)
  "Return an angle autolink at START, accounting for table escapes in CELL."
  (when (looking-at
         (rx-let ((label (seq (any "a-zA-Z0-9")
                              (* (seq (* "-") (any "a-zA-Z0-9"))))))
           (rx (group
                (or (seq (any "a-zA-Z") (** 1 31 (any "a-zA-Z0-9+.-")) ":"
                         (* (not (any "<>" "\0-\s"))))
                    (seq (+ (any "a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-")) "@"
                         label (* (seq "." label)) (* "-")))) ">")))
    (let ((url (md-parse-inline--autolink-text
                (match-beginning 1) (match-end 1) cell)))
      (goto-char (match-end 0))
      (list 'link start (1+ start) (1- (point)) (point)
            (if (string-search ":" url) url (concat "mailto:" url))))))

(defun md-parse-inline--url-host-p (www)
  "Check the host after a scheme or WWW prefix without consuming it.
Schemes allow single-label hosts.  Exclude underscores in the final
two labels, ignoring terminal punctuation and the rest of the URL."
  (save-excursion
    (let ((start (point)))
      (when (and (or www (not (md-parse-inline--class (char-after))))
                 (> (skip-chars-forward "[:alnum:]._-") 0))
        ;; At the end of the line a final period or underscore
        ;; belongs to the surrounding markup.
        (when (and (eolp) (memq (char-before) '(?. ?_)))
          (backward-char))
        (let ((end (point)))
          (skip-chars-backward "[:alnum:]_-" start)
          (when (> (point) start)
            (backward-char)
            (skip-chars-backward "[:alnum:]_-" start))
          (and (> end start) (not (search-forward "_" end t))))))))

(defun md-parse-inline--url-path ()
  "Advance past a bare URL path, excluding surrounding punctuation."
  (let ((start (point)) (depth 0))
    (catch 'end
      (while t
        (skip-chars-forward "^ \t\n\r<()&")
        (pcase (char-after)
          (?\( (cl-incf depth))
          (?\) (cl-decf depth))
          (?& ;; A terminal entity-like suffix need not be a known HTML name.
           (when (looking-at-p (rx "&" (+ alnum) ";" (* (any "!\"')*,.:;?_~"))
                                   (or (any " \t\n\r") buffer-end)))
             (throw 'end nil)))
          (_ (throw 'end nil)))
        (forward-char)))
    ;; Only unmatched closing parentheses at the end are punctuation.
    (while (progn
             (skip-chars-backward ".,:;!?*_~\"'" start)
             (and (< depth 0) (eq (char-before) ?\))))
      (backward-char)
      (cl-incf depth))))

(defun md-parse-inline--bare-url (start cell)
  "Read a URL at START, accounting for table escapes in CELL.
Point follows the scheme or the WWW prefix."
  (let ((www (memq (char-after start) '(?w ?W)))
        (before (char-before start)))
    (when (and (if www
                   (and (equal (buffer-substring-no-properties start (point))
                               "www.")
                        (memq before '(nil ?\s ?\t ?\n ?\r ?\f ?\( ?* ?_ ?~)))
                 (not (and before (or (<= ?a before ?z) (<= ?A before ?Z)))))
               (md-parse-inline--url-host-p www))
      (md-parse-inline--url-path)
      (list 'link start start (point) (point)
            (concat (when www "http://")
                    (md-parse-inline--autolink-text start (point) cell))))))

(defun md-parse-inline--email-end (at xmpp)
  "Return the end of an ASCII address from point with an @ at AT.
For XMPP addresses also accept a resource after a slash."
  ;; With successive @ signs GitHub counts the dot in the previous
  ;; domain too, so x@b.org@x links b.org@x.
  (let ((dotted (and (looking-back (rx (any "a-zA-Z0-9._+-") "@")
                                   (max (point-min) (- (point) 2)))
                     (search-forward "." at t))))
    (goto-char (1+ at))
    (skip-chars-forward "a-zA-Z0-9_-")
    (while (looking-at-p (rx "." (any "a-zA-Z0-9")))
      (setq dotted t)
      (forward-char)
      (skip-chars-forward "a-zA-Z0-9_-"))
    (when (and xmpp (eq (char-after) ?/))
      (skip-chars-forward "a-zA-Z0-9/._-"))
    (and dotted (not (eq (char-after) ?@))
         (or (<= ?a (char-before) ?z) (<= ?A (char-before) ?Z))
         (point))))

(defun md-parse-inline--email (at)
  "Return the bare email link around AT in the narrowed text, if any."
  (goto-char at)
  (when (eq (char-before) ?\\) (backward-char))
  (let ((case-fold-search nil) (local-end (point)) prefix)
    ;; Markdown escapes contribute punctuation to the local part.
    (skip-chars-backward "a-zA-Z0-9._+-")
    (while (and (eq (char-before) ?\\) (memq (char-after) '(?. ?_ ?+ ?-)))
      (backward-char)
      (skip-chars-backward "a-zA-Z0-9._+-"))
    (when (< (point) local-end)
      (when (looking-back (rx (or buffer-start (not (any "a-zA-Z0-9")))
                              (group (or "mailto:" "xmpp:")))
                          (max (point-min) (- (point) 8)))
        (setq prefix (match-string-no-properties 1))
        (goto-char (match-beginning 1)))
      ;; GitHub leaves apparent compound schemes like a-mailto: plain.
      (when-let* (((not (and prefix (memq (char-before) '(?. ?_ ?+ ?-)))))
                  (begin (point))
                  (end (md-parse-inline--email-end at (equal prefix "xmpp:")))
                  (address (buffer-substring-no-properties begin end)))
        (list 'link begin begin end end
              (concat (unless prefix "mailto:")
                      (string-replace "\\" "" address)))))))

(defun md-parse-inline--emails (addresses spans)
  "Resolve ADDRESSES after emphasis so delimiter underscores stay outside.
ADDRESSES contains @ positions in reverse order.  Use SPANS to bound
each search to the surrounding text and preserve nested span order."
  (let ((edges (sort (cl-loop for (_ _ left right) in spans
                              append (list left right)) #'<))
        (left (point-min)))
    (dolist (at (nreverse addresses))
      (while (and edges (<= (car edges) at)) (setq left (pop edges)))
      (save-restriction
        (narrow-to-region left (or (car edges) (point-max)))
        (when-let* ((link (md-parse-inline--email at)))
          (push link spans))))
    (sort spans (lambda (a b) (< (nth 4 a) (nth 4 b))))))

(defun md-parse-inline--skip-math (start)
  "Skip a dollar math span at START, leaving prices in prose."
  (when (eq (char-after) ?$) (forward-char))
  (let ((marker (buffer-substring-no-properties start (point))))
    (unless (looking-at-p "[ \t\n]")
      (when-let* ((end (save-excursion
                         (when (search-forward marker nil t)
                           (let ((close (- (point) (length marker))))
                             (and (> close (+ start (length marker)))
                                  (not (memq (char-before close)
                                             '(?\\ ?\s ?\t ?\n)))
                                  (not (looking-at-p "[0-9]"))
                                  (point)))))))
        (goto-char end)))))

(defun md-parse-inline--footnote (start end notes)
  "Look up a bracketed footnote from START to END in NOTES.
Only a text label can match.  A code span or HTML element breaks it."
  (when (and (eq (char-after (1+ start)) ?^)
             (<= 4 (- end start) 1002))
    (let ((label (buffer-substring-no-properties (+ start 2) (1- end))))
      (unless (string-match-p (rx (any "[]\n")) label)
        (let ((case-fold-search nil))
          (gethash (md-parse-inline--key
                    (replace-regexp-in-string md-parse-inline--destination-escape
                                              #'md-parse-inline--decode-escape
                                              label t t))
                   notes))))))

(defun md-parse-inline--paragraph (references &optional cell notes)
  "Parse one narrowed paragraph with REFERENCES and return inline spans.
When CELL is non-nil, apply table escaping to autolink targets.
With NOTES, also emit footnote references for the block resolver."
  (goto-char (point-min))
  (let (addresses brackets runs spans last-link (last-nontext 0))
    (while (re-search-forward md-parse-inline--token nil t)
      (let ((start (match-beginning 0)))
        (pcase (char-after start)
          (?\\ (when (looking-at-p (rx (any "!-/" ":-@" "[-`" "{-~")))
                 (when (eq (char-after) ?@) (push (point) addresses))
                 (forward-char)))
          (?@ (push start addresses))
          (?`
           (skip-chars-forward "`")
           (let ((width (- (point) start)) (resume (point)))
             (if (cl-loop while (re-search-forward "`+" nil t)
                          thereis (= width (- (point) (match-beginning 0))))
                 (setq last-nontext start)
               (goto-char resume))))
          (?$ (md-parse-inline--skip-math start))
          ((or ?* ?_ ?~)
           (when-let* ((run (md-parse-inline--delimiter start)))
             (push run runs)))
          ((or ?\[ ?!)
           (push (list (1- (point)) runs (eq (char-after start) ?!)) brackets))
          (?\]
           (when brackets
             (pcase-let ((`(,open ,bottom ,image) (pop brackets)))
               (let* ((target (and (or image (null last-link) (> open last-link))
                                   (md-parse-inline--link open references)))
                      (note (and notes (not target) (> open last-nontext)
                                 (md-parse-inline--footnote open (point) notes))))
                 (when (or target note)
                   ;; Explicit labels take precedence over bare email.
                   (while (and addresses (> (car addresses) open))
                     (pop addresses))
                   (let (label)
                     (while (not (eq runs bottom)) (push (pop runs) label))
                     (cond
                      (note
                       (push (list 'footnote open open (point) (point) note)
                             spans))
                      ((not image)
                       (setq spans (nconc (md-parse-inline--emphasis label) spans)
                             last-link open)
                       (push (list 'link open (1+ open) start (cdr target)
                                   (car target)) spans))))
                   (when target (goto-char (cdr target))))))))
          (?< (if-let* ((end (md-parse-inline--html-end start)))
                  (progn (setq last-nontext start) (goto-char end))
                (when-let* ((link (md-parse-inline--angle-autolink start cell)))
                  (setq last-link start last-nontext start)
                  (push link spans))))
          (_
           (unless brackets
             (when-let* ((link (md-parse-inline--bare-url start cell)))
               (push link spans)))))))
    (setq spans (nreverse (nconc (md-parse-inline--emphasis (nreverse runs))
                                 spans)))
    (if addresses (md-parse-inline--emails addresses spans) spans)))

;;;; Paragraph boundaries and reference definitions

(defconst md-parse-inline--definition
  (concat md-parse-inline--label ":")
  "Match a reference definition label after any container prefixes.")

(defun md-parse-inline--definition-block-p (start end quoted)
  "Return non-nil if START to END stays in one paragraph.
Allow continuation markers in a QUOTED definition."
  (save-excursion
    (goto-char start)
    (cl-loop while (search-forward "\n" end t)
             do (when (and quoted (looking-at (rx (** 0 3 " ") ">" (opt blank))))
                  (goto-char (match-end 0)))
             never
             (or (looking-at-p "[ \t]*$")
                 (md-parse-inline--html-block t)
                 (looking-at-p
                  (rx (** 0 3 " ")
                      (or ">" (>= 3 "`") (>= 3 "~")
                          (seq (or (** 1 6 "#") (any "*+-") "1." "1)") blank)
                          (seq (or (+ "=") (+ "-") (>= 3 "*") (>= 3 "_"))
                               (* blank) line-end))))))))

(defun md-parse-inline--read-definition (references quoted &optional bounded)
  "Record a definition in REFERENCES and return its final line end.
Allow quote prefixes on continuation lines when QUOTED.
With BOUNDED input the block parser has already delimited the paragraph."
  (save-excursion
    (when (looking-at md-parse-inline--definition)
      (let ((start (point))
            (label (match-string-no-properties 1)))
        (goto-char (match-end 0))
        (when quoted
          (setq label (replace-regexp-in-string
                       (rx "\n" (** 0 3 " ") ">") "\n" label)))
        ;; The block pass has already consumed footnote markers.  Other
        ;; caret labels (for example one containing a space) can be links.
        (when-let* (((or bounded
                         (not (string-match-p
                               (rx string-start "^" (+ nonl) string-end)
                               label))))
                    (key (md-parse-inline--key label))
                    (url (md-parse-inline--target t quoted))
                    ((or bounded
                         (md-parse-inline--definition-block-p start (point) quoted))))
          (unless (gethash key references)
            (puthash key url references))
          (point))))))

(defun md-parse-inline--item-indent (paragraph &optional lists-only)
  "Advance past an item marker and return (FIRST . CONTINUATION) columns.
Footnote text starts after the label and padding, but later lines
need four columns from the marker.  List items use the same column
on every line.  Only a number equal to one can interrupt PARAGRAPH.
Five or more spaces after a list marker mean one space of padding
followed by code.  With LISTS-ONLY, leave footnotes to the block parser."
  (cond
   ((and (not lists-only)
         (looking-at (rx "[^" (+ (not (any "]\n"))) "]:" (or blank line-end))))
    (let ((continuation (+ (current-column) 4)))
      (goto-char (match-end 0))
      (skip-chars-forward " \t")
      (cons (current-column) continuation)))
   ((and (looking-at (rx (or (any "*+-") (seq (group (** 1 9 digit)) (any ".)")))
                         (or blank line-end)))
         (or (not paragraph)
             (and (not (save-excursion
                         (goto-char (match-end 0))
                         (looking-at-p (rx (* blank) line-end))))
                  (or (not (match-beginning 1))
                      (= (string-to-number (match-string 1)) 1)))))
    (goto-char (match-end 0))
    (let ((column (current-column)))
      (skip-chars-forward " \t")
      (unless (or (eolp) (> (- (current-column) column) 3))
        (setq column (current-column)))
      (cons column column)))))

(defun md-parse-inline--quote-depth (&optional limit)
  "Skip up to LIMIT quote prefixes and return the number skipped.
Inside code and raw HTML, only consume the existing container prefix."
  (let ((depth 0))
    (while (and (or (not limit) (< depth limit))
                (looking-at (rx (** 0 3 " ") ">" (opt blank))))
      (goto-char (match-end 0))
      (cl-incf depth))
    depth))

(defun md-parse-inline--table-header-p (quotes)
  "Check for a pipe table delimiter after this row at depth QUOTES."
  (save-excursion
    (forward-line)
    (and (= (md-parse-inline--quote-depth) quotes)
         (rx-let ((cell (seq (* blank) (opt ":") (+ "-") (opt ":") (* blank))))
           (looking-at-p (rx (* blank) (opt "|") cell
                             (or "|" (seq (+ (seq "|" cell)) (opt "|")))
                             (* blank) line-end))))))

(defun md-parse-inline--cells ()
  "Collect cell ranges in reverse order, ignoring escaped separators."
  (let ((start (point)) (end (pos-eol)) cells)
    (while (re-search-forward (rx (or (seq "\\" nonl) "|")) end t)
      (when (eq (char-after (match-beginning 0)) ?|)
        (when (< start (match-beginning 0))
          (push (list start (match-beginning 0) 'cell) cells))
        (setq start (point))))
    (when (< start end) (push (list start end 'cell) cells))
    cells))

(defconst md-parse-inline--fence-opener
  (rx (or (seq (group (>= 3 "`")) (* (not (any "`\n"))))
          (seq (group (>= 3 "~")) (* nonl)))
      line-end)
  "Match a fence opener and capture its backticks or tildes.")

(defconst md-parse-inline--atx-or-break
  (rx (or (seq (** 1 6 "#") (or blank line-end))
          (seq (or (>= 3 (seq "-" (* blank)))
                   (>= 3 (seq "*" (* blank)))
                   (>= 3 (seq "_" (* blank))))
               line-end)))
  "Match an ATX heading or thematic break without a preceding paragraph.")

(defconst md-parse-inline--heading-or-break
  (rx (or (regexp md-parse-inline--atx-or-break)
          (seq (or (+ "=") (+ "-")) (* blank) line-end)))
  "Match a heading, heading underline or thematic break.")

(defun md-parse-inline--interrupts-item-p ()
  "Detect a block opener on an outdented line after a list item."
  (or (looking-at-p md-parse-inline--fence-opener)
      (looking-at-p md-parse-inline--heading-or-break)
      (md-parse-inline--html-block t)
      (save-excursion (md-parse-inline--item-indent nil))))

(defun md-parse-inline--blocks (references)
  "Collect REFERENCES and return prose ranges, excluding code and HTML.
Ranges are (BEGIN END) for prose or (BEGIN END cell) for table cells.
Item columns are relative to the quote prefix.  Keep them across blank
lines so indentation is measured from the enclosing item."
  (goto-char (point-min))
  (let ((tab-width 4) (quotes 0) (line (point))
        start blocks items fence html table)
    (cl-labels
        ((flush ()
           (when start
             (push (list start line) blocks)
             (setq start nil)))
         (leave-container ()
           (flush)
           (setq fence nil html nil table nil)))
      (while (not (eobp))
        (setq line (point))
        (let ((depth (md-parse-inline--quote-depth (and (or fence html) quotes))))
          (unless (= depth quotes)
            (leave-container)
            (setq quotes depth items nil)))
        (let ((base (current-column)) indent item definition-end)
          (skip-chars-forward " \t")
          (setq indent (- (current-column) base))
          (unless (eolp)
            ;; Close outdented containers before opening a fence or HTML
            ;; block.  Otherwise the next line can clear the new block.
            (when (and items (< indent (car items))
                       (or (not start) (md-parse-inline--interrupts-item-p)))
              (while (and items (< indent (car items)))
                (leave-container)
                (pop items)))
            (when (and (not fence) (not html)
                       (< (- indent (or (car items) 0)) 4)
                       ;; A spaced thematic break can resemble a list.
                       (not (looking-at-p md-parse-inline--heading-or-break))
                       (setq item (md-parse-inline--item-indent start)))
              (flush)
              (push (- (cdr item) base) items)))
          (setq indent (if item
                           (- (current-column) (car item))
                         (- indent (or (car items) 0))))
          (when (and table (not (save-excursion (search-forward "|" (pos-eol) t))))
            (setq table nil))
          (cond
           (fence
            (when (and (< indent 4) (looking-at-p fence))
              (setq fence nil)))
           (html
            (when (or (and (eolp) (equal html "^[ \t]*$"))
                      (re-search-forward html (pos-eol) t))
              (setq html nil)))
           ((or (eolp) (and (not start) (>= indent 4))) (flush))
           ((and (< indent 4) (looking-at md-parse-inline--fence-opener))
            (flush)
            (let ((run (or (match-string 1) (match-string 2))))
              (setq fence (concat run (substring run -1) "*[ \t]*$"))))
           ((setq html (md-parse-inline--html-block start))
            (flush)
            (when (re-search-forward html (pos-eol) t) (setq html nil)))
           ((and (not start)
                 (setq definition-end
                       (md-parse-inline--read-definition references (> quotes 0))))
            (goto-char definition-end))
           ((or table (and (save-excursion (search-forward "|" (pos-eol) t))
                           (md-parse-inline--table-header-p quotes)))
            (flush)
            (setq table t blocks (nconc (md-parse-inline--cells) blocks)))
           ((looking-at-p md-parse-inline--heading-or-break)
            (flush)
            (push (list (point) (pos-eol)) blocks))
           ((not start) (setq start (point)))))
        (forward-line))
      (setq line (point))
      (flush))
    (nreverse blocks)))

;;;; Logical paragraphs

(defun md-parse-inline--project (span)
  "Split logical SPAN into source slices using each line's offset."
  (pcase-let ((`(,kind ,begin ,left ,right ,end . ,extra) span)
              (parts nil))
    (while (< begin end)
      (let ((offset (get-text-property begin 'md-parse-offset))
            (next (next-single-property-change begin 'md-parse-offset nil end)))
        (when offset
          (push (cl-list* kind (+ offset begin)
                          (+ offset (min next (max begin left)))
                          (+ offset (min next (max begin right)))
                          (+ offset next) extra)
                parts))
        (setq begin next)))
    (nreverse parts)))

(defun md-parse-inline--node-spans (node references &optional notes)
  "Parse NODE with REFERENCES and optional NOTES, returning source spans."
  (let ((lines (plist-get node :lines)))
    ;; Most paragraphs are a single contiguous slice.  Only construct
    ;; logical text when a continuation actually skips a source prefix.
    (if (cl-loop for (line next) on lines
                 always (and (zerop (nth 2 line))
                             (or (null next) (= (1+ (cadr line)) (car next)))))
        (save-restriction
          (narrow-to-region (plist-get node :start) (plist-get node :end))
          (md-parse-inline--paragraph
           references (eq (plist-get node :type) 'cell) notes))
      (let ((source (current-buffer)))
        (with-temp-buffer
          (pcase-dolist (`(,begin ,end ,padding) lines)
            (unless (bobp) (insert "\n"))
            (insert (make-string padding ?\s))
            (let ((start (point)))
              (insert (with-current-buffer source
                        (buffer-substring-no-properties begin end)))
              (put-text-property start (point) 'md-parse-offset (- begin start))))
          (cl-mapcan #'md-parse-inline--project
                     (md-parse-inline--paragraph references nil notes)))))))

(autoload 'md-parse-block-document "md-parse-block")

(defun md-parse-inline (&optional block-parser)
  "Parse inline Markdown in the accessible buffer without changing it.
Use the shared document when BLOCK-PARSER is `elisp'.  The former
`md-parse-block-fences' argument remains an alias for `elisp'.
With nil or `regexp', use the default scanner.
Return spans (KIND BEGIN LEFT RIGHT END [URL]).  BEGIN and END bound
the markup, LEFT and RIGHT bound the content.  All ranges use exclusive
end positions.  KIND is one of em, strong, strike or link.  Nested
spans precede their parents.  Only links include a URL.  A span crossing
a container prefix yields separate source slices.  A slice containing
only delimiters has equal LEFT and RIGHT."
  (save-excursion
    (save-match-data
      (let ((case-fold-search t))
        (if (memq block-parser '(elisp md-parse-block-fences))
            (let* ((document (md-parse-block-document))
                   (references (plist-get document :references)))
              (cl-loop for node in (plist-get document :nodes)
                       unless (memq (plist-get node :type)
                                    '(fence thematic-break))
                       append (md-parse-inline--node-spans node references)))
          (unless (memq block-parser '(nil regexp))
            (error "Unknown block parser: %S" block-parser))
          (let ((references (make-hash-table :test #'equal)))
            (cl-loop for (start end cell)
                     in (md-parse-inline--blocks references)
                     append (save-restriction
                              (narrow-to-region start end)
                              (md-parse-inline--paragraph references cell)))))))))

(provide 'md-parse-inline)
;;; md-parse-inline.el ends here
