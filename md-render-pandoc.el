;;; md-render-pandoc.el --- Pandoc inline parsing for Markdown previews -*- lexical-binding: t; -*-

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

;; Use Pandoc's GFM source positions to identify links and emphasis.
;; Keep the source characters and hide delimiters with display properties
;; so the original positions remain available in the rendered buffer.

;;; Code:

(require 'cl-lib)
(require 'dom)
(require 'rx)
(require 'subr-x)

(declare-function md-render--link-map "md-render-inline" (url))

(defun md-render-pandoc-document (source reader)
  "Parse SOURCE with Pandoc READER and return the HTML document tree."
  (unless (libxml-available-p)
    (user-error "Pandoc previews require Emacs with libxml2"))
  (let ((pandoc (or (executable-find "pandoc") (user-error "Pandoc is required"))))
    (with-temp-buffer
      (insert source)
      (let ((coding-system-for-read 'utf-8-unix)
            (coding-system-for-write 'utf-8-unix))
        (unless (eql 0 (call-process-region (point-min) (point-max) pandoc
                                            t '(t nil) nil "--sandbox"
                                            "-f" reader "-t" "html" "--wrap=none"))
          (user-error "Pandoc could not read this %s buffer" reader)))
      (libxml-parse-html-region (point-min) (point-max)))))

(defun md-render-pandoc--line-starts ()
  "Return a vector of buffer positions for the start of each source line."
  (save-excursion
    (goto-char (point-min))
    (let ((starts (list (point))))
      (while (search-forward "\n" nil t)
        (push (point) starts))
      (vconcat (nreverse starts)))))

(defun md-render-pandoc--position (line column starts)
  "Convert one-based LINE and COLUMN to a buffer position using STARTS."
  (when (and (<= 1 line (length starts)) (> column 0))
    (let* ((start (aref starts (1- line)))
           (limit (if (< line (length starts)) (1- (aref starts line)) (point-max)))
           (position (+ start (1- column))))
      (save-excursion
        (goto-char start)
        (if (not (search-forward "\t" (min position limit) t))
            (when (<= position limit) position)
          (goto-char start)
          (let ((offset 1))
            ;; Pandoc's CommonMark reader expands tabs at four-column stops.
            (while (and (< offset column) (< (point) limit))
              (cl-incf offset (if (eq (char-after) ?\t) (- 4 (% (1- offset) 4)) 1))
              (forward-char))
            (when (= offset column) (point))))))))

(defun md-render-pandoc--range (node starts)
  "Return the outer source bounds of NODE using line positions in STARTS."
  (when-let* ((attribute (dom-attr node 'data-pos))
              (pieces (split-string attribute ";" t)))
    (let ((pattern (rx string-start (group (+ digit)) ":" (group (+ digit)) "-"
                       (group (+ digit)) ":" (group (+ digit)) string-end))
          begin end)
      (when (string-match pattern (car pieces))
        (setq begin (md-render-pandoc--position
                     (string-to-number (match-string 1 (car pieces)))
                     (string-to-number (match-string 2 (car pieces))) starts)))
      (let ((last (car (last pieces))))
        (when (string-match pattern last)
          (setq end (md-render-pandoc--position
                     (string-to-number (match-string 3 last))
                     (string-to-number (match-string 4 last)) starts))))
      (when (and begin end (< begin end)) (cons begin end)))))

(defun md-render-pandoc--hide (begin end)
  "Hide markup from BEGIN to END and keep its source positions intact."
  (when (< begin end)
    (put-text-property begin end 'display "")))

(defun md-render-pandoc--emphasis (tag bounds content)
  "Style Pandoc emphasis TAG with BOUNDS and child CONTENT bounds."
  (when (and bounds content)
    (let ((face (alist-get tag '((strong . md-render-bold) (em . md-render-italic)
                                 (del . md-render-strikethrough))))
          (delimiters (alist-get tag '((strong "**" "__") (em "*" "_") (del "~~" "~"))))
          (left (car content))
          (right (cdr content)))
      (catch 'styled
        (dolist (delimiter delimiters)
          (let* ((width (length delimiter))
                 (begin (- left width))
                 (end (+ right width)))
            (when (and (= begin (car bounds)) (<= end (point-max))
                       (equal delimiter (buffer-substring-no-properties begin left))
                       (equal delimiter (buffer-substring-no-properties right end)))
              (md-render-pandoc--hide begin left)
              (md-render-pandoc--hide right end)
              (add-face-text-property left right face 'append)
              (throw 'styled (cons begin end)))))))))

(defun md-render-pandoc--link (bounds content url)
  "Style a Pandoc link at BOUNDS with visible CONTENT and destination URL."
  (when (and bounds url)
    (let* ((begin (car bounds))
           (end (cdr bounds))
           (opening (char-after begin))
           (visible (buffer-substring-no-properties begin end))
           left right)
      (cond
       ((and (eq opening ?\[) content)
        (let ((close (save-excursion
                       (goto-char (cdr content))
                       (skip-chars-forward " \t" end)
                       (point))))
          (when (and (< close end) (eq (char-after close) ?\]))
            (setq left (1+ begin) right close))))
       ((and (eq opening ?<) (eq (char-before end) ?>))
        (setq left (1+ begin) right (1- end)))
       ((member url (list visible (concat "http://" visible) (concat "mailto:" visible)))
        (setq left begin right end)))
      (when (and left right (< left right))
        (md-render-pandoc--hide begin left)
        (md-render-pandoc--hide right end)
        (add-face-text-property left right 'md-render-link 'append)
        (add-text-properties left right
                             (list 'keymap (md-render--link-map url)
                                   'mouse-face 'highlight 'md-render-url url))
        bounds))))

(defun md-render-pandoc--style (node starts)
  "Style inline Markdown identified by Pandoc NODE and return its source bounds.
STARTS is the source line index.  Child bounds allow nested delimiters
to be recovered even when Pandoc's outer end column is approximate."
  (when (consp node)
    (let* ((tag (dom-tag node))
           (children (dom-children node))
           (bounds (md-render-pandoc--range node starts))
           (ranges (delq nil (mapcar (lambda (child) (md-render-pandoc--style child starts))
                                    children)))
           (content (when ranges (cons (caar ranges) (cdr (car (last ranges)))))))
      (or (cond ((eq tag 'a) (md-render-pandoc--link bounds content (dom-attr node 'href)))
                ((and (eq tag 'span) (equal (dom-attr node 'data-wrapper) "1")
                      (consp (car children))
                      (memq (caar children) '(strong em del)))
                 (md-render-pandoc--emphasis (caar children) bounds content)))
          bounds content))))

(defun md-render-pandoc-inline ()
  "Style GFM links and emphasis in the accessible Markdown source."
  (let* ((source (buffer-substring-no-properties (point-min) (point-max)))
         (tree (md-render-pandoc-document source "gfm+sourcepos+tex_math_dollars-raw_html")))
    (with-silent-modifications
      (remove-text-properties (point-min) (point-max)
                              '(face nil font-lock-face nil keymap nil mouse-face nil))
      (md-render-pandoc--style tree (md-render-pandoc--line-starts)))))

(provide 'md-render-pandoc)
;;; md-render-pandoc.el ends here
