;;; md-parse-block.el --- Locate Markdown paragraphs, tables and fences -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Resolve container prefixes once for inline parsing and block rendering.
;; Record the physical source slices of each logical line so styling never
;; has to consume a list marker or a block quote prefix.

;;; Code:

(require 'cl-lib)
(require 'seq)
(require 'rx)
(require 'md-parse-inline)
(require 'subr-x)

(defvar-local md-parse-block--cache nil
  "Cached document for the last character tick and restriction.")

(defun md-parse-block--indent (width)
  "Consume up to WIDTH columns and return the unused part of a split tab."
  (let ((target (+ (current-column) width)))
    (while (and (< (current-column) target) (memq (char-after) '(?\s ?\t)))
      (forward-char))
    (max 0 (- (current-column) target))))

(defconst md-parse-block--footnote-marker
  (rx "[^" (group (+ (not (any "] \t\r\n")))) "]:" (* (any " \t")))
  "Match a footnote definition and capture its label.")

(defun md-parse-block--continue (parents)
  "Consume the matching prefix of PARENTS.
Return the remaining containers, unused columns and quote positions.
Each quote needs a marker.  Each item needs its content indentation,
except on blank lines.  Footnotes require four columns or a completely
empty physical line.  Keep the unused columns of a split tab."
  (let ((extra 0) markers done)
    (while (and parents (not done))
      (let ((start (point)) (base (- (current-column) extra)))
        (skip-chars-forward " \t")
        (cond
         ((eq (car parents) 'quote)
          (if (and (< (- (current-column) base) 4) (eq (char-after) ?>))
              (progn (push (point) markers)
                     (forward-char)
                     (setq extra (md-parse-block--indent 1)))
            (setq done t)))
         ((consp (car parents))
          ;; A bare quote marker or a few spaces close a footnote even
          ;; though they count as a blank line for a surrounding list.
          (cond
           ((and (bolp) (eolp)))
           ((>= (- (current-column) base) 4)
            (goto-char start)
            (setq extra (md-parse-block--indent (- 4 extra))))
           (t (setq done t))))
         ((or (eolp) (>= (- (current-column) base) (car parents)))
          (goto-char start)
          (setq extra (md-parse-block--indent (- (car parents) extra))))
         (t (setq done t)))
        (if done (goto-char start) (pop parents))))
    (list parents extra (nreverse markers))))

(defun md-parse-block--read-fence (parents indent)
  "Read the fence at point under PARENTS with opening offset INDENT.
Leave point at the first line outside the block."
  (let* ((start (pos-bol)) (open (point))
         (run (or (match-string-no-properties 1) (match-string-no-properties 2)))
         (closer (concat run (substring run -1) "*[ \t]*$"))
         (language (progn
                     (forward-char (length run))
                     (skip-chars-forward " \t")
                     (if (looking-at "[[:alnum:]+#_-]+")
                         (downcase (match-string-no-properties 0)) "")))
         lines close done)
    (forward-line)
    (while (not (or done (eobp)))
      (pcase-let* ((line (point))
                   (`(,rest ,extra ,_) (md-parse-block--continue parents))
                   (base (- (current-column) extra))
                   (body (point)))
        (skip-chars-forward " \t")
        (cond
         (rest (goto-char line) (setq done t))
         ((and (< (- (current-column) base) 4) (looking-at-p closer))
          (setq close (point) done t)
          (forward-line))
         (t
          (goto-char body)
          (let ((padding (md-parse-block--indent (- indent extra))))
            (push (list (point) (pos-eol) padding) lines))
          (forward-line)))))
    (list :type 'fence :start start :open open :close close :end (point)
          :parents parents :language language :lines (nreverse lines))))

(defun md-parse-block--lazy-p (base)
  "Check whether text missing a container prefix can continue at BASE."
  (save-excursion
    (skip-chars-forward " \t")
    (and (not (eolp))
         (or (>= (- (current-column) base) 4)
             ;; An underline missing its container prefix can be lazy
             ;; prose.  A lone dash starts a list, three start a rule.
             (looking-at-p (rx (or (+ "=") "--") (* blank) line-end))
             (not (or (eq (char-after) ?>)
                      (looking-at-p md-parse-block--footnote-marker)
                      (md-parse-inline--html-block nil)
                      (md-parse-inline--interrupts-item-p)))))))

(defun md-parse-block--open (base paragraph)
  "Consume new containers relative to BASE, possibly interrupting PARAGRAPH.
Return the new parents, residual indentation and quote positions."
  (let (added indent item markers done)
    (while (not done)
      (skip-chars-forward " \t")
      (setq indent (- (current-column) base))
      (cond
       ((>= indent 4) (setq done t))
       ((eq (char-after) ?>)
        (push (point) markers)
        (forward-char)
        (push 'quote added)
        (let ((extra (md-parse-block--indent 1)))
          (setq base (- (current-column) extra))))
       ((looking-at md-parse-block--footnote-marker)
        (push (list :label (match-string-no-properties 1)
                    :start (point) :end (1+ (match-end 1))
                    :number nil :uses nil)
              added)
        (goto-char (match-end 0))
        (setq base (current-column)))
       ((and (not (looking-at-p md-parse-inline--atx-or-break))
             (setq item (md-parse-inline--item-indent paragraph t)))
        ;; An empty marker has one implicit column of padding.
        (when (and (eolp) (memq (char-before) '(?- ?+ ?* ?. ?\))))
          (cl-incf (cdr item)))
        (push (- (cdr item) base) added)
        (setq base (car item)))
       (t (setq done t)))
      (setq paragraph nil))
    (list (nreverse added) indent (nreverse markers))))

(defun md-parse-block--definitions (lines references)
  "Read leading definitions from LINES into REFERENCES and return prose."
  (if (not (eq (char-after (caar lines)) ?\[))
      lines
    (let ((text (md-parse-block-body (list :lines lines))))
      (with-temp-buffer
        (insert text)
        (goto-char (point-min))
        (while-let ((end (md-parse-inline--read-definition references nil t)))
          (goto-char end)
          (forward-line))
        (if (eobp) nil (nthcdr (1- (line-number-at-pos)) lines))))))

(defun md-parse-block--leaf (type parents lines)
  "Build a leaf of TYPE under PARENTS, spanning the source of LINES."
  (list :type type :parents parents :lines lines
        :start (caar lines) :end (cadar (last lines))))

(defun md-parse-block--atx (parents)
  "Read an ATX heading under PARENTS with point on the opening hashes."
  (save-excursion
    (let* ((open (point))
           (level (skip-chars-forward "#"))
           (end (pos-eol))
           (start (progn (skip-chars-forward " \t") (point))))
      (goto-char end)
      (skip-chars-backward " \t" start)
      ;; A closing hash run needs a separating space or tab.  Scan once
      ;; from the end so long runs of literal hashes stay linear.
      (let ((right (point)))
        (skip-chars-backward "#" start)
        (if (and (< (point) right) (memq (char-before) '(?\s ?\t)))
            (skip-chars-backward " \t" start)
          (goto-char right)))
      (append (md-parse-block--leaf 'heading parents
                                    (list (list start (point) 0)))
              (list :level level :block-start open :block-end end)))))

(defun md-parse-block--row ()
  "Split the current line at unescaped pipes, retaining empty cells."
  (save-excursion
    (let ((end (pos-eol)) cells)
      (when (eq (char-after) ?|) (forward-char))
      (let ((start (point)))
        (while (re-search-forward (rx (or (seq "\\" nonl) "|")) end t)
          (when (eq (char-after (match-beginning 0)) ?|)
            (push (cons start (match-beginning 0)) cells)
            (setq start (point))))
        (unless (and cells (looking-at-p (rx (* blank) line-end)))
          (push (cons start end) cells)))
      (nreverse cells))))

(defun md-parse-block--table-header (line)
  "Return LINE and the matching delimiter row as two lists of cell ranges."
  (when (and (looking-at-p (rx (any "|:-") (* (any "|: \t-")) line-end))
             ;; Plain hyphens alone form a Setext underline.
             (save-excursion (re-search-forward "[|:]" (pos-eol) t)))
    (let ((columns (md-parse-block--row)))
      (when (cl-every (pcase-lambda (`(,start . ,end))
                        (string-match-p
                         (rx string-start (* blank) (opt ":") (+ "-")
                             (opt ":") (* blank) string-end)
                         (buffer-substring-no-properties start end)))
                      columns)
        (save-excursion
          (goto-char (car line))
          (let ((header (md-parse-block--row)))
            (and (not (looking-at-p (rx "|" (* blank) line-end)))
                 (= (length header) (length columns))
                 (list header columns))))))))

(defun md-parse-block--resolve-notes (notes blocks references)
  "Number NOTES in order of use in BLOCKS after collecting REFERENCES.
NOTES are in closing order, so a nested definition wins over its parent.
Return the active blocks in source order.  Unused and duplicate notes
remain in the source with their original markers."
  (let ((index (make-hash-table :test #'equal))
        (case-fold-search t)
        (number 0))
    (dolist (note notes)
      ;; A previous attempt may have been interrupted during numbering.
      (setf (plist-get note :number) nil (plist-get note :uses) nil)
      (when-let* ((key (md-parse-inline--key (plist-get note :label)))
                  ((not (gethash key index))))
        (puthash key note index)))
    (dolist (node blocks)
      ;; Use the inline scanner to respect escapes, code, and link targets.
      ;; Only scan leaves that can contain a reference.
      (goto-char (plist-get node :start))
      (when (and (not (eq (plist-get node :type) 'fence))
                 (search-forward "[^" (plist-get node :end) t))
        (pcase-dolist (`(,kind ,start ,_ ,_ ,end ,note)
                       (md-parse-inline--node-spans node references index))
          (when (eq kind 'footnote)
            (unless (plist-get note :number)
              (setf (plist-get note :number) (cl-incf number)))
            (push (cons start end) (plist-get note :uses))))))
    (dolist (note notes)
      (setf (plist-get note :uses) (nreverse (plist-get note :uses))))
    (cl-remove-if
     (lambda (node)
       (when-let* ((note (seq-find #'consp (reverse (plist-get node :parents)))))
         (not (plist-get note :number))))
     blocks)))

(defun md-parse-block--task-marker-p ()
  "Check for a checkbox immediately after the line's first list marker.
Like cmark-gfm, leave a checkbox after a quote or second marker literal."
  (and (looking-at-p (rx "[" (any " xX") "]" blank))
       (let ((box (point)))
         (save-excursion
           (beginning-of-line)
           (skip-chars-forward " \t")
           (and (md-parse-inline--item-indent nil t) (= (point) box))))))

(defun md-parse-block--scan ()
  "Collect prose, headings, rules, tables, fences and definitions."
  (goto-char (point-min))
  (let ((tab-width 4) (case-fold-search t)
        (references (make-hash-table :test #'equal))
        parents paragraph html table tables blocks fences notes closed
        empty-item quote-lines)
    (cl-labels
     ((close-notes (containers)
        ;; cmark-gfm registers definitions on exit, innermost first.
        (when notes
          (dolist (parent (reverse containers))
            (when (consp parent) (push parent closed)))))
      (flush (&optional level)
        (when paragraph
          (let* ((raw (nreverse paragraph))
                 (lines (md-parse-block--definitions raw references)))
            (setq paragraph nil)
            (cond
             ((and level lines)
              (push (append (md-parse-block--leaf 'heading parents lines)
                            (list :level level :block-start (caar raw)
                                  :underline (point) :block-end (pos-eol)))
                    blocks))
             (lines
              (push (md-parse-block--leaf 'paragraph parents lines) blocks))
             ;; A paragraph made up of definitions has no title yet.
             ;; Keep its source start and take the underline as text.
             (level
              (setq paragraph (cons (list (point) (pos-eol) 0)
                                    (nreverse raw))))))))
      (cells (row)
        (dolist (range row)
          (push (md-parse-block--leaf
                 'cell parents (list (list (car range) (cdr range) 0)))
                blocks))))
     (while (not (eobp))
       (pcase-let* ((`(,rest ,extra ,markers) (md-parse-block--continue parents))
                    (base (- (current-column) extra))
                    (lazy (and rest paragraph (md-parse-block--lazy-p base)))
                    (indent 0)
                    (header nil))
         (when (and empty-item (not rest) (looking-at-p (rx (* blank) line-end)))
           (setq parents (butlast parents)))
         (setq empty-item nil)
         (when (and rest (not lazy))
           (flush)
           (close-notes rest)
           (setq parents (butlast parents (length rest))
                 html nil table nil))
         ;; Keep the old path until any paragraph under it has closed.
         (if html
             (skip-chars-forward " \t")
           (pcase-let ((`(,added ,offset ,opened)
                        (md-parse-block--open base paragraph)))
             (setq indent offset
                   markers (nconc markers opened))
             (when added
               (flush)
               (dolist (parent added)
                 (when (consp parent) (push parent notes)))
               (setq parents (append parents added)
                     empty-item (and (eolp) (numberp (car (last added))))
                     table nil))))
         (when (and table
                    (or (eolp) (>= indent 4)
                        (looking-at-p (rx "|" (* blank) line-end))
                        (looking-at-p md-parse-inline--atx-or-break)))
           (setq table nil))
         (cond
          ((and (not html) (< indent 4)
                (looking-at md-parse-inline--fence-opener))
           (let ((node (md-parse-block--read-fence parents indent)))
             (flush)
             (setq table nil)
             (push node fences)
             (push node blocks)))
          (t
           ;; Fence panels draw their own prefixes.  Store only lines
           ;; where the renderer can decorate the original source.
           (let ((missing (if lazy (cl-count 'quote rest) 0)))
             (when (or markers (> missing 0))
               (push (list (pos-bol) markers missing) quote-lines)))
           (when (and (not html) (< indent 4))
             (setq html (md-parse-inline--html-block paragraph)))
           (cond
            (html
             (flush)
             (setq table nil)
             (when (or (and (eolp) (equal html "^[ \t]*$"))
                       (re-search-forward html (pos-eol) t))
               (setq html nil)))
            ((or (eolp) (and (not paragraph) (>= indent 4))) (flush))
            ((and paragraph (not lazy) (< indent 4)
                  (setq header (md-parse-block--table-header (car paragraph))))
             ;; Only the immediately preceding line is the table header.
             (let ((start (car (pop paragraph))))
               (flush)
               (setq table (list :type 'table :parents parents
                                 :start start :end (pos-eol)
                                 :width (length (car header))
                                 :rows (reverse header)))
               (push table tables)
               (cells (car header))))
            (table
             (let ((row (seq-take (md-parse-block--row)
                                  (plist-get table :width))))
               (push row (plist-get table :rows))
               (setf (plist-get table :end) (pos-eol))
               (cells row)))
            ((and paragraph (not lazy) (< indent 4)
                  (looking-at-p (rx (or (+ "=") (+ "-")) (* blank) line-end)))
             (flush (if (eq (char-after) ?=) 1 2)))
            ((and (< indent 4) (looking-at-p md-parse-inline--atx-or-break))
             (flush)
             (push (if (eq (char-after) ?#)
                       (md-parse-block--atx parents)
                     (list :type 'thematic-break :parents parents
                           :start (point) :end (pos-eol)))
                   blocks))
            (t
             (when (and (not paragraph) (integerp (car (last parents)))
                        (md-parse-block--task-marker-p))
               (forward-char 3)
               (skip-chars-forward " \t"))
             ;; An empty task cannot accept a lazy paragraph continuation.
             (if (eolp)
                 (setq empty-item t)
               (push (list (point) (pos-eol) 0) paragraph))))
           (forward-line)))))
     (flush)
     (close-notes parents))
    (dolist (node tables)
      (setf (plist-get node :rows) (nreverse (plist-get node :rows))))
    (list :nodes (nreverse blocks) :fences (nreverse fences)
          :quote-lines (nreverse quote-lines)
          :tables (nreverse tables) :references references
          :footnotes (nreverse notes) :pending-notes (nreverse closed))))

(defun md-parse-block--structure ()
  "Cache block structure without resolving footnotes for source editing."
  (let ((key (list (buffer-chars-modified-tick) (point-min) (point-max))))
    (unless (equal key (car md-parse-block--cache))
      (setq md-parse-block--cache
            (cons key (save-excursion (save-match-data (md-parse-block--scan))))))
    (cdr md-parse-block--cache)))

(defun md-parse-block-document ()
  "Return the cached Markdown document for the accessible region.
Treat the result as read-only.  The :nodes list holds active paragraphs,
headings, thematic breaks, cells and fences in source order.
Unused footnote definitions remain in the buffer.  The :fences and
:tables indexes cover the source for editing and layout, including
blocks in unused definitions.
Outside fences, :quote-lines lists (BEGIN MARKERS MISSING) in source
order.  BEGIN starts the line, MARKERS lists its quote positions from
outermost to innermost, and MISSING counts quote levels carried over
by a lazy paragraph continuation without explicit markers.
The :footnotes list records each definition in source order.  Its :start
and :end bound the bracketed label, :number is assigned by first use
or nil, and :uses lists (BEGIN . END) reference ranges in source order.
The :references table contains the first definition of each normalized key.
Each leaf records :type, :start, :end, :parents and logical :lines.
Heading slices cover the title.  The :level is 1 through 6, :block-start
and :block-end bound the original block, and :underline identifies a
Setext marker.  Thematic breaks have no inline content.
Parents are quote symbols, item widths or footnote plists, outermost first.
Each line is a (BEGIN END PADDING) slice with an exclusive end position."
  (let ((doc (md-parse-block--structure)))
    (when-let* ((notes (plist-get doc :pending-notes)))
      (save-excursion
        (save-match-data
          (setf (plist-get doc :nodes)
                (md-parse-block--resolve-notes
                 notes (plist-get doc :nodes) (plist-get doc :references))
                (plist-get doc :pending-notes) nil))))
    doc))

(defun md-parse-block-fences ()
  "Return read-only fence nodes in the accessible buffer, in source order.
In addition to the fields in `md-parse-block-document', each fence has
delimiter positions :open and :close (nil if unclosed) and :language."
  (plist-get (md-parse-block--structure) :fences))

(defun md-parse-block-tables ()
  "Return read-only table nodes in source order for the accessible buffer.
Each table records :parents, :width and :rows from header through delimiter
and body.  Each row holds (BEGIN . END) cell ranges, excluding prefixes and
pipes.  The :start and :end bounds span the original table from the first
header character through the last row, excluding its final newline."
  (plist-get (md-parse-block--structure) :tables))

(defun md-parse-block-body (node)
  "Return the logical text in NODE without container prefixes."
  (mapconcat (pcase-lambda (`(,begin ,end ,padding))
               (concat (make-string padding ?\s)
                       (buffer-substring-no-properties begin end)))
             (plist-get node :lines) "\n"))

(provide 'md-parse-block)
;;; md-parse-block.el ends here
