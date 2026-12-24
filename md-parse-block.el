;;; md-parse-block.el --- Locate fenced Markdown blocks -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; The first block pass returns fence nodes in source order.  Keep
;; container indentation separate from fence indentation.  Each body
;; line maps back to source even when a quote or list prefix is removed.

;;; Code:

(require 'cl-lib)
(require 'md-parse-inline)
(require 'subr-x)

(defvar-local md-parse-block--cache nil
  "Cached fence nodes for the last character tick and restriction.")

(defun md-parse-block--indent (width)
  "Consume up to WIDTH columns and return the unused part of a split tab."
  (let ((target (+ (current-column) width)))
    (while (and (< (current-column) target) (memq (char-after) '(?\s ?\t)))
      (forward-char))
    (max 0 (- (current-column) target))))

(defun md-parse-block--continue (parents)
  "Consume the matching prefix of PARENTS and return remaining containers.
Each quote needs a marker.  Each item needs its content indentation,
except on blank lines.  Keep the unused columns of a split tab."
  (let ((extra 0) done)
    (while (and parents (not done))
      (let ((start (point)) (base (- (current-column) extra)))
        (skip-chars-forward " \t")
        (cond
         ((eq (car parents) 'quote)
          (if (and (< (- (current-column) base) 4) (eq (char-after) ?>))
              (progn (forward-char)
                     (setq extra (md-parse-block--indent 1)))
            (setq done t)))
         ((or (eolp) (>= (- (current-column) base) (car parents)))
          (goto-char start)
          (setq extra (md-parse-block--indent (- (car parents) extra))))
         (t (setq done t)))
        (if done (goto-char start) (pop parents))))
    (cons parents extra)))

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
                   (`(,rest . ,extra) (md-parse-block--continue parents))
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

(defun md-parse-block--lazy-p ()
  "Check whether unmarked text can continue the current paragraph."
  (save-excursion
    (skip-chars-forward " \t")
    (not (or (eolp) (eq (char-after) ?>)
             (md-parse-inline--interrupts-item-p)))))

(defun md-parse-block--open (base paragraph)
  "Consume new containers relative to BASE, possibly interrupting PARAGRAPH.
Return the new parents and residual indentation at the next token."
  (let (added indent item done)
    (while (not done)
      (skip-chars-forward " \t")
      (setq indent (- (current-column) base))
      (cond
       ((>= indent 4) (setq done t))
       ((eq (char-after) ?>)
        (forward-char)
        (push 'quote added)
        (let ((extra (md-parse-block--indent 1)))
          (setq base (- (current-column) extra))))
       ((and (or (looking-at-p "-$")
                 (not (looking-at-p md-parse-inline--heading-or-break)))
             (setq item (md-parse-inline--item-indent paragraph)))
        ;; An empty marker has one implicit column of padding.
        (when (and (eolp) (memq (char-before) '(?- ?+ ?* ?. ?\))))
          (cl-incf item))
        (push (- item base) added)
        (setq base item))
       (t (setq done t)))
      (setq paragraph nil))
    (cons (nreverse added) indent)))

(defun md-parse-block--scan ()
  "Return fence nodes in the accessible source."
  (goto-char (point-min))
  (let ((tab-width 4) (case-fold-search t) parents paragraph html blocks)
    (while (not (eobp))
      (pcase-let* ((`(,rest . ,extra) (md-parse-block--continue parents))
                   (base (- (current-column) extra))
                   (indent 0))
        (when (and rest (not (and paragraph (md-parse-block--lazy-p))))
          (setq parents (butlast parents (length rest))
                html nil paragraph nil))
        (if html
            (skip-chars-forward " \t")
          (pcase-let ((`(,added . ,offset) (md-parse-block--open base paragraph)))
            (setq indent offset)
            (when added
              (setq parents (append parents added) paragraph nil))))
        (cond
         ((and (not html) (< indent 4)
               (looking-at md-parse-inline--fence-opener))
          (push (md-parse-block--read-fence parents indent) blocks)
          (setq paragraph nil))
         (t
          (when (and (not html) (< indent 4))
            (setq html (md-parse-inline--html-block paragraph)))
          (setq paragraph (and (not html) (not (eolp))
                               (or paragraph (< indent 4))
                               (not (looking-at-p md-parse-inline--heading-or-break))))
          (when (and html (or (and (eolp) (equal html "^[ \t]*$"))
                              (re-search-forward html (pos-eol) t)))
            (setq html nil))
          (forward-line)))))
    (nreverse blocks)))

(defun md-parse-block-fences ()
  "Return read-only fence nodes in the accessible buffer, in source order.
Each node has physical bounds :start and :end (exclusive), delimiter
positions :open and :close (nil for an unclosed block), :language,
:parents and logical :lines.  Parents are quote symbols or list item
widths, outermost first.  Lines are (BEGIN END PADDING) source slices."
  (let ((key (list (buffer-chars-modified-tick) (point-min) (point-max))))
    (unless (equal key (car md-parse-block--cache))
      (setq md-parse-block--cache
            (cons key (save-excursion (save-match-data (md-parse-block--scan))))))
    (cdr md-parse-block--cache)))

(defun md-parse-block-body (node)
  "Return the logical code in NODE without container prefixes."
  (mapconcat (pcase-lambda (`(,begin ,end ,padding))
               (concat (make-string padding ?\s)
                       (buffer-substring-no-properties begin end)))
             (plist-get node :lines) "\n"))

(provide 'md-parse-block)
;;; md-parse-block.el ends here
