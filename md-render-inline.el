;;; md-render-inline.el --- Inline Markdown rendering -*- lexical-binding: t; -*-

;; Copyright (C) 2026 yibie

;; Author: yibie <https://github.com/yibie>
;; URL: https://github.com/yibie/md-mode
;; SPDX-License-Identifier: GPL-3.0-or-later

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Passes that rewrite inline Markdown: emphasis, headings, code spans and
;; links.  Each pass deletes the markup, keeps the inner text with its own
;; properties, adds a face, and records the original Markdown on
;; `md-render-source' so the text can be reconstructed.

;;; Code:

(require 'cl-lib)
(require 'md-render-core)
(require 'rx)

;;;; Replacing markup

(defvar md-render--rewrite-regions nil
  "Allowed rewrite ranges during a table-aware render, or nil for all.
Each cell is separate so a replacement cannot swallow a cell boundary.")

(defun md-render--replace-markup (start end text)
  "Replace START to END with TEXT and return the end of the new text.
Keep any stored source runs touched by the replacement intact."
  ;; A run has just one original, even when another pass rewrites only
  ;; part of it.  Reconstruct and retag the whole span, including the
  ;; untouched ends, so that each original contributes exactly once.
  (let* ((left (if (get-text-property start 'md-render-source)
                   (previous-single-property-change
                    (1+ start) 'md-render-source nil (point-min))
                 start))
         (right (if (get-text-property (1- end) 'md-render-source)
                    (next-single-property-change
                     (1- end) 'md-render-source nil (point-max))
                  end))
         (source (md-render-reconstruct left right)))
    (goto-char start)
    (delete-region start end)
    (insert text)
    (put-text-property left (+ (point) (- right end)) 'md-render-source source)
    (point)))

(defun md-render--rewrite-matches (regexp group avoid-ranges function)
  "Rewrite every unprotected match of REGEXP in the buffer.
GROUP is the regexp group that spans the markup.  Matches wholly inside
AVOID-RANGES are skipped.  FUNCTION is called with point after the match
and the match data set; it rewrites the markup and returns the position
to continue from, or nil to continue after the markup.  Return non-nil
when FUNCTION rewrote anything."
  (let ((case-fold-search nil)
        (changed nil))
    (goto-char (point-min))
    (while (re-search-forward regexp nil t)
      (let* ((start (match-beginning group))
             (end (match-end group))
             (range (md-render-in-avoid-range-p start end avoid-ranges)))
        (cond
         (range (goto-char (max end (cdr range))))
         ((and md-render--rewrite-regions
               (not (md-render-in-avoid-range-p
                     start end md-render--rewrite-regions)))
          (goto-char end))
         (t
          (let ((next (funcall function)))
            (when next
              (setq changed t))
            (goto-char (or next end)))))))
    changed))

;;;; Emphasis

(defconst md-render--emphasis-rules
  '((italic
     ("\\(?:^\\|[\n \t]\\)\\(\\*\\([^\n*]+\\)\\*\\)" . md-render-italic)
     ("\\(?:^\\|[\n \t]\\)\\(_\\([^\n_]+\\)_\\)\\(?:\\s.\\|\\s-\\|$\\)"
      . md-render-italic))
    (bold
     ("\\(?:^\\|\\s-\\)\\(\\*\\*\\([^\n*]+\\)\\*\\*\\)\\(?:\\s.\\|\\s-\\|$\\)"
      . md-render-bold)
     ("\\(?:^\\|\\s-\\)\\(__\\([^\n_]+\\)__\\)\\(?:\\s.\\|\\s-\\|$\\)"
      . md-render-bold))
    (strike
     ("\\(~~\\([^\n~]+\\)~~\\)" . md-render-strikethrough)))
  "Emphasis passes in the order one round runs them.
Each pass lists (REGEXP . FACE) rules.  Group 1 spans the markup and
group 2 the emphasized text.")

(defun md-render--emphasize (regexp face avoid-ranges)
  "Replace each REGEXP match with its inner text in FACE.
Matches inside AVOID-RANGES are skipped.  Return non-nil on change."
  (md-render--rewrite-matches
   regexp 1 avoid-ranges
   (lambda ()
     (let ((start (match-beginning 1))
           (end (match-end 1)))
       ;; A list bullet must not pair with a star inside inline code.
       (unless (or (md-render-in-avoid-range-p start (1+ start) avoid-ranges)
                   (md-render-in-avoid-range-p (1- end) end avoid-ranges))
         (let ((new-end (md-render--replace-markup start end (match-string 2))))
           (add-face-text-property start new-end face)
           new-end))))))

(defun md-render--style-emphasis (avoid-ranges)
  "Repeat emphasis rendering until the buffer is stable.
Matches inside AVOID-RANGES are skipped.  Each round runs the italic,
bold and strikethrough passes in turn, so nested delimiters peel off
one layer per round."
  (let ((changed t))
    (while changed
      (setq changed nil)
      (pcase-dolist (`(,_pass . ,rules) md-render--emphasis-rules)
        (pcase-dolist (`(,regexp . ,face) rules)
          (when (md-render--emphasize regexp face avoid-ranges)
            (setq changed t)))))))

;;;; Headings

(defun md-render--header-face (level)
  "Return the heading face for LEVEL."
  (intern (format "md-render-header-%d" level)))

(defun md-render--mark-heading (start end level)
  "Give the heading title from START to END its LEVEL face and context."
  (let ((face (md-render--header-face level)))
    ;; Parsed headings are styled after inline code and links.  Keep
    ;; their foreground colours ahead of the heading face.
    (add-face-text-property start end face (eq md-render-block-parser 'elisp))
    (put-text-property start end 'md-render-line-context
                       (list :kind 'heading :level level :face face))))

(defun md-render--track-heading (node)
  "Track the title slices and markup bounds of heading NODE through edits."
  (let ((start (cond
                ((plist-get node :underline) (plist-get node :start))
                ((plist-get node :parents) (plist-get node :block-start))
                (t (save-excursion
                     (goto-char (plist-get node :block-start))
                     (pos-bol))))))
    (list :start (copy-marker start)
          :end (copy-marker (plist-get node :block-end) t)
          :level (plist-get node :level)
          :title (string-trim (replace-regexp-in-string
                               "\n" " " (md-parse-block-body node)))
          :lines (cl-loop for (left right) in (plist-get node :lines)
                          collect (cons (copy-marker left)
                                        (copy-marker right t))))))

(defun md-render--style-parsed-headings (headings)
  "Style tracked HEADINGS after inline rewrites, preserving parent prefixes."
  (dolist (heading headings)
    (let* ((start (marker-position (plist-get heading :start)))
           (end (marker-position (plist-get heading :end)))
           (lines (plist-get heading :lines))
           (first (caar lines))
           (last (cdr (car (last lines))))
           (level (plist-get heading :level)))
      (when (and (< start end) (<= start first last end))
        (let ((source (md-render-reconstruct start end)))
          ;; Leave the final newline in place so the next block keeps
          ;; its markers.  A Setext underline includes its own prefixes.
          (delete-region last end)
          (delete-region start first)
          (when (= first last)
            ;; Keep an anchor for an empty ATX heading and its source.
            (goto-char start)
            (insert " "))
          (put-text-property start last 'md-render-source source)
          (put-text-property start (1+ start) 'md-render-heading
                             (list :level level
                                   :title (plist-get heading :title)))
          (dolist (line lines)
            (md-render--mark-heading (car line) (cdr line) level)))))))

(defun md-render--style-setext-headings (avoid-ranges)
  "Render underlined headings outside AVOID-RANGES."
  (md-render--rewrite-matches
   "^\\([ \t]*[^ \t\n][^\n]*\\)\n[ \t]*\\(=+\\|-+\\)[ \t]*\\(\n\\)" 0
   avoid-ranges
   (lambda ()
     (let* ((start (match-beginning 0))
            (title-end (match-end 1))
            (newline (match-beginning 3))
            (level (if (eq (char-after (match-beginning 2)) ?=) 1 2)))
       (unless (save-excursion
                 (goto-char start)
                 (looking-at-p "[ \t]*#+\\(?:[ \t]\\|$\\)"))
         (let ((source (md-render-reconstruct start newline)))
           ;; Retain the final newline and markers on the following line.
           (delete-region title-end newline)
           (md-render--mark-heading start title-end level)
           (put-text-property start title-end 'md-render-source source)
           (1+ title-end)))))))

(defun md-render--style-atx-headings (avoid-ranges)
  "Render `#' headings outside AVOID-RANGES."
  (md-render--rewrite-matches
   "^[ \t]*\\(#+\\)[ \t]+\\([^\n]+\\)\n" 0 avoid-ranges
   (lambda ()
     (let* ((line-start (match-beginning 0))
            (hashes (match-beginning 1))
            (title-start (match-beginning 2))
            (title-end (match-end 2))
            (level (min 6 (- (match-end 1) hashes)))
            (source (unless (get-text-property hashes 'md-render-source)
                      (md-render-reconstruct line-start title-end)))
            (end (- title-end (- title-start line-start))))
       (delete-region line-start title-start)
       (md-render--mark-heading line-start end level)
       (when source
         (put-text-property line-start end 'md-render-source source))
       (1+ end)))))

(defun md-render--style-headings (avoid-ranges)
  "Render Setext and then ATX headings outside AVOID-RANGES."
  (md-render--style-setext-headings avoid-ranges)
  (md-render--style-atx-headings avoid-ranges))

;;;; Inline code

(defun md-render--style-inline-code (spans avoid-ranges)
  "Render the complete code SPANS that lie outside AVOID-RANGES."
  (dolist (span (reverse spans))
    (let* ((markup (alist-get :markup span))
           (body (alist-get :body span))
           (start (marker-position (alist-get :start markup)))
           (end (marker-position (alist-get :end markup)))
           (body-start (alist-get :start body))
           (body-end (alist-get :end body)))
      (when (and (alist-get :complete span)
                 (< body-start body-end)
                 (or (not md-render--rewrite-regions)
                     (md-render-in-avoid-range-p
                      start end md-render--rewrite-regions))
                 (not (md-render-in-avoid-range-p start end avoid-ranges)))
        (let ((new-end (md-render--replace-markup
                        start end (buffer-substring body-start body-end))))
          (add-face-text-property start new-end 'md-render-inline-code)
          (add-text-properties start new-end
                               '(md-render-frozen
                                 t rear-nonsticky (md-render-frozen))))))))

;;;; Links

(cl-defun md-render--link-markup-regexp (&key as-image?)
  "Return the regexp for Markdown link markup.
Group 1 is the label.  The destination is either an angle-bracketed
path in group 2, which may contain spaces and parentheses, or a bare
destination in group 3.  When AS-IMAGE? is non-nil, match image markup
with a leading `!', whose label may be empty."
  ;; Allow a nested pair (e.g. a linked badge).  An unmatched opening
  ;; bracket must not swallow the next link and any intervening blocks.
  (rx-let ((label-char (or (seq "\\" nonl) (not (any "[]\\"))))
           (item (or label-char (seq "[" (* label-char) "]"))))
    (concat (if as-image? "!\\[" "\\[")
            (if as-image? (rx (group (* item))) (rx (group (+ item))))
            "\\](\\(?:<\\([^<>\n]*\\)>\\|\\([^)]+\\)\\))")))

(defun md-render--link-markup-url ()
  "Return the destination of the last link markup match."
  (substring-no-properties (or (match-string 2) (match-string 3))))

(defun md-render--style-links (avoid-ranges)
  "Render links outside AVOID-RANGES."
  (md-render--rewrite-matches
   (md-render--link-markup-regexp) 0 avoid-ranges
   (lambda ()
     (let ((start (match-beginning 0)))
       (unless (eq (char-before start) ?!)
         (let* ((url (md-render--link-markup-url))
                (end (md-render--replace-markup
                      start (match-end 0) (match-string 1))))
           (add-face-text-property start end 'md-render-link)
           (add-text-properties
            start end
            `(keymap ,(md-render--link-map url)
                     mouse-face highlight
                     md-render-url ,url))
           end))))))

(defun md-render--link-map (url)
  "Return a keymap that opens URL."
  (md-render--action-map
   (lambda ()
     (interactive)
     (md-render--open-link url))))

(defun md-render-link-url-at-point (&optional pos)
  "Return the URL of the rendered link at POS, or at point."
  (get-text-property (or pos (point)) 'md-render-url))

;;;; Source-preserving preview

(defun md-render--style-span (span)
  "Apply the faces, hidden markup and link properties for SPAN."
  (pcase-let ((`(,kind ,begin ,left ,right ,end . ,extra) span))
    ;; A continuation may contain only the hidden destination.  Leave
    ;; an ordinary empty link label visible, as in the original parser.
    (when (or (< left right) (= left begin) (= right end))
      (when (< begin left)
        (put-text-property begin left 'display ""))
      (when (< right end)
        (put-text-property right end 'display "")))
    (when (< left right)
      (add-face-text-property
       left right (pcase kind
                    ('link 'md-render-link)
                    ('strong 'md-render-bold)
                    ('em 'md-render-italic)
                    ('strike 'md-render-strikethrough))
       'append)
      (when (eq kind 'link)
        (let ((url (car extra)))
          (add-text-properties left right
                               (list 'keymap (md-render--link-map url)
                                     'mouse-face 'highlight 'md-render-url url)))))))

(autoload 'md-parse-inline "md-parse-inline")
(autoload 'md-parse-block-document "md-parse-block")

(defun md-render--footnote-marker (note start end definition)
  "Display NOTE at START through END and link it to its counterpart.
With DEFINITION, return to the first reference when activated."
  (let* ((number (plist-get note :number))
         (target (if definition 'md-render-note-reference
                   'md-render-note-definition))
         (keymap (md-render--action-map
                  (lambda ()
                    (interactive)
                    ;; Panels and grids can move either marker after styling.
                    (when-let* ((pos (text-property-any
                                      (point-min) (point-max) target number)))
                      (push-mark)
                      (goto-char pos))))))
    (add-text-properties
     start end
     (list (if definition 'md-render-note-definition 'md-render-note-reference)
           number 'display (format "[%d]" number)
           'help-echo (concat "Footnote " (plist-get note :label))
           'keymap keymap 'mouse-face 'highlight))
    (add-face-text-property start end 'md-render-link)))

(defun md-render--style-footnotes ()
  "Number referenced footnotes in place without moving their source."
  (dolist (note (plist-get (md-parse-block-document) :footnotes))
    (when (plist-get note :number)
      (md-render--footnote-marker
       note (plist-get note :start) (plist-get note :end) t)
      (pcase-dolist (`(,start . ,end) (plist-get note :uses))
        (md-render--footnote-marker note start end nil)))))

(defun md-render-elisp-inline ()
  "Style links and emphasis in the accessible source using Elisp."
  (let ((spans (md-parse-inline md-render-block-parser)))
    (with-silent-modifications
      (remove-text-properties (point-min) (point-max)
                              '(face nil font-lock-face nil keymap nil mouse-face nil))
      (mapc #'md-render--style-span spans)
      (when (eq md-render-block-parser 'elisp)
        (md-render--style-footnotes)))))

;;;; Opening links

(defun md-render--parse-local-link (url)
  "Return (FILE . LINE) when URL names an existing local file, else nil.
LINE is nil when URL carries no line suffix."
  (let* ((line-suffix "\\(?:#L\\([0-9]+\\)\\|:\\([0-9]+\\)\\)?\\'")
         (parsed
          (save-match-data
            (cond
             ((string-match (concat "\\`file://\\(.+?\\)" line-suffix) url)
              (list (match-string 1 url) (match-string 2 url)
                    (match-string 3 url)))
             ((string-match (concat "\\`file:\\([^/].*?\\)" line-suffix) url)
              (list (match-string 1 url) (match-string 2 url)
                    (match-string 3 url)))
             ((string-match
               "\\`\\(\\(?:/?[A-Za-z]:/\\)?[^:#]+\\)#L\\([0-9]+\\)\\'" url)
              (list (match-string 1 url) (match-string 2 url) nil))
             ((string-match
               "\\`\\(\\(?:/?[A-Za-z]:/\\)?[^:#]+\\):\\([0-9]+\\)\\'" url)
              (list (match-string 1 url) nil (match-string 2 url)))
             ((not (string-empty-p url))
              (list url nil nil))))))
    (pcase parsed
      (`(,path ,hash-line ,colon-line)
       (let ((file (expand-file-name path))
             (line (or hash-line colon-line)))
         (when (file-exists-p file)
           (cons file (and line (string-to-number line)))))))))

(defun md-render--binary-file-p (file)
  "Look for a NUL byte near the beginning of FILE and return non-nil if found."
  (and (file-readable-p file)
       (with-temp-buffer
         (set-buffer-multibyte nil)
         (insert-file-contents-literally file nil 0 4096)
         (goto-char (point-min))
         (search-forward "\0" nil t))))

(defun md-render--open-externally (file)
  "Offer to open FILE with the system's default application."
  (when (y-or-n-p (format "Open %s externally? "
                          (file-name-nondirectory file)))
    (if (fboundp 'shell-command-do-open)
        (shell-command-do-open (list file))
      (browse-url-of-file file))))

(defun md-render--open-local-link (url)
  "Visit URL when it names a local file and return non-nil.
Binary files are offered to an external application; text files are
visited, at the linked line when URL names one."
  (pcase (md-render--parse-local-link url)
    (`(,file . ,line)
     (if (md-render--binary-file-p file)
         (md-render--open-externally file)
       (find-file file)
       (when line
         (goto-char (point-min))
         (forward-line (1- line))))
     t)))

(defun md-render--open-link (url)
  "Open URL inside Emacs when it is local, else with `browse-url'."
  (unless (md-render--open-local-link url)
    (browse-url url)))

(provide 'md-render-inline)
;;; md-render-inline.el ends here
