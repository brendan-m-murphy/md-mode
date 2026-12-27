;;; md-render-block.el --- Block-level Markdown rendering -*- lexical-binding: t; -*-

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

;; Passes for Markdown blocks that keep their line structure: thematic
;; breaks, GitHub callouts, block quotes and fenced source panels.  Also
;; the continuation layout that indents wrapped list items and headings.

;;; Code:

(require 'cl-lib)
(require 'color)
(require 'md-render-core)

;;;; Dividers

(defun md-render--draw-divider (start end &optional quoted)
  "Display the thematic break from START to END as a rule.
When QUOTED, use the source newline alone to keep the quote bar continuous."
  (let ((rule (concat (propertize (make-string 12 ?\s) 'face '(:underline t))
                      (unless quoted "\n"))))
    (add-text-properties
     start end
     `(display ,rule md-render-frozen t
               rear-nonsticky (display md-render-frozen)))))

(defun md-render--style-dividers (avoid-ranges)
  "Draw thematic breaks outside AVOID-RANGES as a rule."
  (let ((case-fold-search nil))
    (goto-char (point-min))
    (while (re-search-forward
            "^[ \t]*\\(?:\\*\\{3,\\}\\|-\\{3,\\}\\|_\\{3,\\}\\)[ \t]*$" nil t)
      (let ((start (match-beginning 0))
            (end (match-end 0)))
        (unless (or (= start end)
                    (md-render-in-avoid-range-p start end avoid-ranges))
          (md-render--draw-divider start end))
        (unless (eobp)
          (forward-char 1))))))

;;;; Callouts

(defconst md-render--callout-kinds
  '((NOTE "Note" font-lock-constant-face)
    (TIP "Tip" success)
    (IMPORTANT "Important" font-lock-keyword-face)
    (WARNING "Warning" warning)
    (CAUTION "Caution" error))
  "GitHub callout kinds with their titles and accent faces.")

(defun md-render--panel-prefix (face)
  "Return the line prefix of a tinted panel drawn in FACE.
Two plain columns of margin precede two columns of panel background,
so every panel's left edge lines up."
  (concat "  " (propertize "  " 'face face)))

(defun md-render--callout-face (accent)
  "Return the panel face of a callout whose kind is drawn in ACCENT.
The panel background is ACCENT's color faded into the default
background by `md-render-callout-tint'.  When either color is unknown,
as on some terminals, fall back to `md-render-callout'."
  (let ((foreground (face-foreground accent nil t))
        (background (face-background 'default nil t)))
    (if (and (stringp foreground) (color-defined-p foreground)
             (stringp background) (color-defined-p background))
        `((:background
           ,(apply #'color-rgb-to-hex
                   (append (cl-mapcar (lambda (tint base)
                                        (+ (* md-render-callout-tint tint)
                                           (* (- 1 md-render-callout-tint)
                                              base)))
                                      (color-name-to-rgb foreground)
                                      (color-name-to-rgb background))
                           '(2)))
           :extend t)
          md-render-callout)
      'md-render-callout)))

(defun md-render--callout-line (quoted)
  "Read a callout line at point, using QUOTED when parsing blocks.
Return line and marker bounds, or nil at the end of the callout."
  (let ((start (point)))
    (cond
     ((not (eq md-render-block-parser 'elisp))
      (when (looking-at "[ \t]*\\(>[ \t]?\\)[^\n]*\n")
        (list start (goto-char (match-end 0)) (match-beginning 1) (match-end 1))))
     (quoted
      (let ((first (car (cadr quoted))))
        ;; A list introducing a new quote ends the callout.
        (when (or (null first)
                  (and (looking-at "[ \t]*\\(>[ \t]?\\)")
                       (= first (match-beginning 1))))
          (let ((limit (and first (match-end 1))))
            (forward-line)
            (list start (point) first limit))))))))

(defun md-render--style-callouts (avoid-ranges quotes blocks)
  "Render GitHub callouts outside AVOID-RANGES.
Follow tracked QUOTES across lazy lines and quoted code BLOCKS.
Leave the fences to the code panel renderer."
  (let ((case-fold-search nil)
        (parsed (eq md-render-block-parser 'elisp))
        (fences (cl-loop for block in blocks
                         for node = (alist-get :fence block)
                         when (eq (car (plist-get node :parents)) 'quote)
                         collect (alist-get :block block))))
    (cl-flet ((quote-at (start)
                (while (and quotes (< (caar quotes) start))
                  (pop quotes))
                (when (and quotes (= (caar quotes) start))
                  (car quotes)))
              (fence-end ()
                (while (and fences (< (alist-get :start (car fences)) (point)))
                  (pop fences))
                (when (and fences (= (alist-get :start (car fences)) (point)))
                  (alist-get :end (pop fences)))))
      (goto-char (point-min))
      (while (re-search-forward
              (concat "^[ \t]*\\(>[ \t]+\\)\\(\\[!"
                      "\\(NOTE\\|TIP\\|IMPORTANT\\|WARNING\\|CAUTION\\)"
                      "\\]\\)[ \t]*\n")
              nil t)
        (let* ((start (match-beginning 0))
               (marker (match-beginning 1))
               (title-start (match-beginning 2))
               (title-end (match-end 2))
               (kind (intern (match-string-no-properties 3)))
               (lines (list (list start (point) marker (match-end 1)))))
          (when (and (or (not parsed)
                         (when-let* ((first (car (cadr (quote-at start)))))
                           (= first marker)))
                     (not (md-render-in-avoid-range-p
                           start (point) avoid-ranges)))
            (while-let ((line (progn
                                (while-let ((end (fence-end)))
                                  (goto-char end))
                                (unless (eobp)
                                  (md-render--callout-line (quote-at (point)))))))
              (push line lines))
            (goto-char (md-render--decorate-callout
                        lines kind title-start title-end))))))))

(defun md-render--decorate-callout (lines kind title-start title-end)
  "Draw LINES as a KIND panel and return its end.
LINES holds (BEGIN END MARKER MARKER-END) in reverse source order.
A lazy line has no marker and gets its padding from the line prefix.
TITLE-START and TITLE-END bound the `[!KIND]' marker."
  (pcase-let* ((`(,title ,accent) (alist-get kind md-render--callout-kinds))
               (face (md-render--callout-face accent))
               (padding (propertize "  " 'face face))
               (prefix (concat "  " padding))
               (start (caar (last lines)))
               (end (cadar lines))
               (carried (md-render--carry-properties start)))
    (pcase-dolist (`(,beg ,limit ,marker ,marker-end) lines)
      (add-face-text-property beg limit face t)
      (add-text-properties
       beg limit
       `(md-render-callout ,kind
                           md-render-frozen t
                           line-prefix ,(if marker "  " prefix)
                           wrap-prefix ,prefix
                           rear-nonsticky (md-render-callout md-render-frozen)))
      (when marker
        (put-text-property marker marker-end 'display padding)))
    (put-text-property
     title-start title-end 'display
     (propertize title 'face `(md-render-callout-title ,accent ,@(ensure-list
                                                                  face))))
    (let ((pad (lambda (&optional before-markers)
                 (let ((from (point)))
                   (funcall (if before-markers #'insert-before-markers #'insert)
                            (propertize "\n"
                                        'face face
                                        'line-prefix prefix
                                        'wrap-prefix prefix
                                        'md-render-callout kind
                                        'md-render-source ""
                                        'md-render-non-trimmable t
                                        'rear-nonsticky
                                        '(md-render-non-trimmable)))
                   (when carried
                     (add-text-properties from (point) carried))))))
      (goto-char end)
      ;; Keep tracked markers for the next block on its first character.
      (funcall pad (eq md-render-block-parser 'elisp))
      (let ((after (point)))
        (goto-char start)
        (funcall pad)
        (+ after 1)))))

;;;; Block quotes

(defun md-render--style-blockquotes (avoid-ranges)
  "Render block quote lines outside AVOID-RANGES.
Each `>' shows as a bar, and the line is indented like a source panel
so quotes and panels share one left edge."
  (let ((case-fold-search nil)
        (bar (propertize "┃" 'face 'md-render-blockquote-bar)))
    (goto-char (point-min))
    (while (re-search-forward "^\\([ \t]*>[ \t>]*\\)[^\n]*\n" nil t)
      (let* ((start (match-beginning 0))
             (prefix-end (match-end 1))
             (end (match-end 0))
             (markers (mapconcat (lambda (char)
                                   (if (eq char ?>) bar (string char)))
                                 (match-string-no-properties 1) "")))
        (unless (or (md-render-in-avoid-range-p start end avoid-ranges)
                    (get-text-property start 'md-render-callout))
          (save-excursion
            (goto-char start)
            (while (search-forward ">" prefix-end t)
              (put-text-property (1- (point)) (point) 'display bar)))
          (add-face-text-property start (1- end) 'md-render-blockquote)
          (add-text-properties
           start end
           `(md-render-frozen t
                              line-prefix "  "
                              wrap-prefix ,(concat "  " markers)
                              rear-nonsticky (md-render-frozen))))))))

(defun md-render--quote-prefix (start markers missing previous)
  "Draw MARKERS on the line at START and build its wrap prefix.
For MISSING levels reuse the spaces and bars of the PREVIOUS line.
Return the prefix and its per-level parts, outermost first."
  (let ((pos start) parts
        (bar (propertize "┃" 'face 'md-render-blockquote-bar)))
    (dolist (marker markers)
      (let ((gap (replace-regexp-in-string
                  "[^ \t]" " " (buffer-substring-no-properties pos marker))))
        ;; Each adjacent marker needs a distinct display object.
        (put-text-property marker (1+ marker) 'display (copy-sequence bar))
        (push (concat gap bar) parts)
        (pop previous)
        (setq pos (1+ marker))))
    (when (> missing 0)
      (let (omitted)
        (dotimes (_ missing)
          (push (or (pop previous) (concat " " bar)) parts)
          (push (car parts) omitted))
        (put-text-property (1- pos) pos 'display
                           (apply #'concat bar (nreverse omitted)))))
    (goto-char pos)
    (skip-chars-forward " \t")
    (setq parts (nreverse parts))
    (cons (concat "  " (apply #'concat parts)
                  (buffer-substring-no-properties pos (point)))
          parts)))

(defun md-render--style-parsed-quotes (quotes)
  "Decorate tracked QUOTES after inline replacements and callout layout."
  (let ((bar (propertize "┃" 'face 'md-render-blockquote-bar))
        wrap previous)
    (pcase-dolist (`(,start ,markers ,missing) quotes)
      (goto-char start)
      (let ((end (pos-eol)))
        ;; A media replacement can consume an entire line or its markers.
        (if (or (not (bolp)) (eobp)
                (get-text-property start 'md-render-callout)
                (cl-some (lambda (pos)
                           (or (>= pos end) (not (eq (char-after pos) ?>))))
                         markers))
            (setq wrap nil previous nil)
          ;; Wholly lazy lines inherit indentation when the preceding
          ;; line had bars.  A callout panel has padding instead.
          (cond
           (markers
            (pcase-let ((`(,prefix . ,parts)
                         (md-render--quote-prefix start markers missing previous)))
              (setq wrap prefix previous parts)))
           ((not wrap)
            (setq wrap (concat "  " (mapconcat #'identity
                                               (make-list missing bar) " ")
                               " "))))
          (add-face-text-property (or (car markers) start) end
                                  'md-render-blockquote t)
          (add-text-properties
           start (min (point-max) (1+ end))
           `(md-render-frozen t
                              line-prefix ,(if markers "  " wrap)
                              wrap-prefix ,wrap
                              rear-nonsticky (md-render-frozen))))))))

;;;; Fenced source blocks

(defun md-render--language-mode (language)
  "Return the major mode for fence LANGUAGE, or nil when there is none."
  (let ((name (downcase (string-trim (or language "")))))
    (unless (string-empty-p name)
      (let ((mode (intern (concat (or (cdr (assoc name
                                                  md-render-language-mapping))
                                      name)
                                  "-mode"))))
        (and (fboundp mode) mode)))))

(defun md-render--highlight-code (code language)
  "Return CODE fontified by the major mode of LANGUAGE.
CODE is returned unchanged when LANGUAGE has no major mode."
  (if-let* ((mode (md-render--language-mode language)))
      (with-temp-buffer
        (insert code)
        (let ((inhibit-message t))
          (delay-mode-hooks (funcall mode)))
        (font-lock-ensure)
        (buffer-string))
    code))

(defun md-render--layer-faces (text offset)
  "Prepend the faces of TEXT onto the buffer starting at OFFSET."
  (let ((pos 0))
    (while (< pos (length text))
      (let ((face (get-text-property pos 'face text))
            (next (next-single-property-change pos 'face text (length text))))
        (when face
          (let ((start (+ offset pos))
                (end (+ offset next)))
            (if (and (consp face) (not (keywordp (car face))))
                (dolist (layer (reverse face))
                  (add-face-text-property start end layer))
              (add-face-text-property start end face))))
        (setq pos next)))))

(defun md-render--copy-source-block ()
  "Copy the body of the source block after point to the kill ring."
  (interactive)
  (let* ((start (next-single-property-change
                 (point) 'md-render-source-block-body))
         (end (and start
                   (get-text-property start 'md-render-source-block-body)
                   (next-single-property-change
                    start 'md-render-source-block-body nil (point-max)))))
    (when end
      (kill-new (buffer-substring-no-properties start end))
      (message "Copied"))))

(defun md-render--announce-copy (_window _old-position direction)
  "Explain how to copy a source block when DIRECTION is `entered'."
  (when (eq direction 'entered)
    (message "Press RET to copy")))

(defconst md-render--source-block-prefix
  (md-render--panel-prefix 'md-render-source-block)
  "Line prefix that indents the panel of a fenced source block.")

(defun md-render--source-block-vpad ()
  "Return a newline that pads a source block panel."
  (propertize "\n"
              'face 'md-render-source-block
              'line-prefix md-render--source-block-prefix
              'wrap-prefix md-render--source-block-prefix
              'md-render-non-trimmable t
              'rear-nonsticky '(md-render-non-trimmable)))

(defun md-render--source-block-label (language &optional prefix)
  "Return a copy label for LANGUAGE including an optional container PREFIX."
  (propertize (concat prefix (if (string-empty-p language) "snippet" language)
                      " " md-render-source-block-copy-symbol)
              'face 'md-render-source-block-language
              'mouse-face 'highlight
              'pointer 'hand
              'keymap (md-render--action-map #'md-render--copy-source-block)
              'cursor-sensor-functions (list #'md-render--announce-copy)
              'md-render-frozen t
              'rear-nonsticky '(md-render-frozen)
              'line-prefix md-render--source-block-prefix
              'wrap-prefix md-render--source-block-prefix))

(defun md-render--find-closing-fence (ticks body-start)
  "Return the match of the fence closing TICKS after BODY-START, or nil.
The match data then covers the closing line."
  (let ((closer (concat "^[ \t]*" (regexp-quote ticks)
                        "[ \t]*\\(?:\n\\|\\'\\)"))
        (found nil))
    (while (and (not found) (re-search-forward closer nil t))
      (when (> (match-beginning 0) body-start)
        (setq found t)))
    found))

(defun md-render--style-source-blocks (highlight)
  "Render complete fenced blocks as panels, fontified when HIGHLIGHT."
  (let ((case-fold-search nil))
    (goto-char (point-min))
    (while (re-search-forward
            "^[ \t]*\\(`\\{3,\\}\\)[ \t]*\\([[:alnum:]+#-]*\\)[ \t]*\n" nil t)
      (let ((open-start (match-beginning 0))
            (body-start (match-end 0))
            (ticks (match-string-no-properties 1))
            (language (match-string-no-properties 2)))
        (if (and (not (get-text-property body-start 'md-render-frozen))
                 (md-render--find-closing-fence ticks body-start))
            (goto-char
             (md-render--render-source-block
              :open-start open-start :body-start body-start
              :close-start (match-beginning 0) :close-end (match-end 0)
              :language language :highlight highlight))
          (goto-char body-start))))))

(defun md-render--style-parsed-blocks (blocks highlight)
  "Draw complete BLOCKS with optional syntax HIGHLIGHT using tracked bounds."
  (dolist (block (reverse blocks))
    (let* ((range (alist-get :block block))
           (start (marker-position (alist-get :start range)))
           (end (marker-position (alist-get :end range))))
      ;; A media backend may already have replaced the fenced source.
      (when (and (alist-get :complete block) (< start end)
                 (not (get-text-property start 'md-render-frozen)))
        (let* ((node (alist-get :fence block))
               (width (- (plist-get node :open) (plist-get node :start)))
               (open (+ start width))
               ;; Keep a definition's jump target outside the copy button.
               (note (text-property-not-all
                      start open 'md-render-note-definition nil)))
          (md-render--render-source-block
           :open-start (if note open start) :close-end end
           :logical-body (alist-get :body block)
           :label-prefix (unless note
                           (replace-regexp-in-string
                            ">" "┃" (buffer-substring-no-properties start open)))
           :language (alist-get :language block) :highlight highlight))))))

(cl-defun md-render--render-source-block
    (&key open-start body-start close-start close-end language highlight
          logical-body label-prefix)
  "Turn one fenced block into a panel and return the end of its body.
OPEN-START and BODY-START bound the opening fence line; CLOSE-START and
CLOSE-END bound the closing one.  LANGUAGE labels the panel, and the
body is fontified in its mode when HIGHLIGHT is non-nil.  A parsed
LOGICAL-BODY replaces the slice between BODY-START and CLOSE-START.
Keep the container markers in LABEL-PREFIX outside the copyable body."
  (let* ((source (md-render-reconstruct open-start close-end))
         (body (or logical-body
                   (buffer-substring-no-properties body-start (1- close-start))))
         (styled (if highlight (md-render--highlight-code body language) body))
         (carried (md-render--carry-properties (or body-start open-start)))
         (prefix md-render--source-block-prefix))
    (if logical-body
        (progn
          (delete-region open-start close-end)
          (goto-char open-start)
          (insert body "\n"))
      (delete-region close-start close-end)
      (delete-region open-start body-start))
    (let* ((start open-start)
           (content-end (+ start (length body)))
           (panel-end (1+ content-end)))
      (put-text-property start panel-end 'face 'md-render-source-block)
      (md-render--layer-faces styled start)
      (add-text-properties
       start panel-end
       `(md-render-frozen t
                          md-render-non-trimmable t
                          rear-nonsticky (md-render-frozen
                                          md-render-non-trimmable)
                          line-prefix ,prefix
                          wrap-prefix ,prefix))
      (goto-char start)
      (insert (md-render--source-block-vpad)
              (md-render--source-block-label language label-prefix)
              (md-render--source-block-vpad)
              (md-render--source-block-vpad))
      (let* ((header-end (point))
             (content-end (+ header-end (length body)))
             (panel-end (1+ content-end)))
        (when carried
          (add-text-properties start header-end carried))
        (put-text-property header-end content-end
                           'md-render-source-block-body t)
        (goto-char panel-end)
        (insert (md-render--source-block-vpad))
        (when carried
          (add-text-properties panel-end (point) carried))
        (put-text-property start (point) 'md-render-source "")
        ;; Even an empty panel needs a character carrying its original source.
        (put-text-property header-end (max (1+ header-end) content-end)
                           'md-render-source source)
        content-end))))

(defun md-render-source-block-at-point (&optional pos)
  "Return the body of the source block at POS, or at point, or nil."
  (let ((pos (or pos (point))))
    (when (get-text-property pos 'md-render-source-block-body)
      (buffer-substring-no-properties
       (or (previous-single-property-change
            (1+ pos) 'md-render-source-block-body)
           (point-min))
       (next-single-property-change
        pos 'md-render-source-block-body nil (point-max))))))

;;;; Continuation layout

(defconst md-render--list-marker-regexp
  "[ \t]*\\(?:[-+*]\\|[0-9]+[.)]\\)[ \t]+"
  "Regexp for the marker that opens a list item line.")

(defun md-render--remove-owned-wrap-prefixes ()
  "Remove the wrap prefixes the continuation layout added."
  (dolist (run (md-render--property-runs 'md-render-wrap-prefix))
    (remove-text-properties (car run) (cdr run)
                            '(wrap-prefix nil md-render-wrap-prefix nil))))

(defun md-render--clear-layout-state ()
  "Remove owned continuation prefixes and line contexts from the buffer."
  (with-silent-modifications
    (md-render--remove-owned-wrap-prefixes)
    (remove-text-properties (point-min) (point-max)
                            '(md-render-line-context nil))))

(defun md-render--laid-out-line-p (pos)
  "Return non-nil when the line starting at POS already has a layout."
  (or (get-text-property pos 'md-render-frozen)
      (get-text-property pos 'line-prefix)
      (get-text-property pos 'wrap-prefix)))

(defun md-render--annotate-list-lines (avoid-ranges)
  "Record the marker width of list lines outside AVOID-RANGES."
  (goto-char (point-min))
  (while (< (point) (point-max))
    (let ((start (point)))
      (unless (or (= start (pos-eol))
                  (md-render--laid-out-line-p start)
                  (get-text-property start 'md-render-line-context)
                  (md-render-in-avoid-range-p start (1+ start) avoid-ranges)
                  (not (looking-at md-render--list-marker-regexp)))
        (put-text-property
         start (1+ start) 'md-render-line-context
         (list :kind 'list :width (string-width (match-string 0)))))
      (forward-line 1))))

(defun md-render--continuation-prefix (context)
  "Return the wrap prefix for a line with CONTEXT, or nil."
  (pcase (plist-get context :kind)
    ('list (make-string (plist-get context :width) ?\s))
    ('heading (propertize (make-string (plist-get context :level) ?\s)
                          'face (plist-get context :face)))))

(cl-defun md-render-apply-continuation-layout (&key enabled)
  "Indent wrapped continuation lines of list items and headings.
Remove the prefixes this function added before; when ENABLED is
non-nil, add fresh ones.  Only text properties change."
  (save-excursion
    (with-silent-modifications
      (md-render--remove-owned-wrap-prefixes)
      (when enabled
        (goto-char (point-min))
        (while (< (point) (point-max))
          (let ((start (point))
                (end (pos-eol)))
            (when-let* (((< start end))
                        ((not (md-render--laid-out-line-p start)))
                        (prefix (md-render--continuation-prefix
                                 (get-text-property
                                  start 'md-render-line-context))))
              (add-text-properties start end
                                   `(wrap-prefix ,prefix
                                                 md-render-wrap-prefix t))))
          (forward-line 1))))))

(provide 'md-render-block)
;;; md-render-block.el ends here
