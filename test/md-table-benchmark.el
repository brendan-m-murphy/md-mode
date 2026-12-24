;;; md-table-benchmark.el --- Measure long table operations -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Run in batch Emacs with a compiled checkout on the load path.
;; See table-performance.md for commands and measurement boundaries.

;;; Code:

(require 'cl-lib)
(require 'md-mode)

(defun md-table-benchmark--measure (operation rows)
  "Measure OPERATION on a fresh three-column table with ROWS body lines."
  (with-temp-buffer
    (insert "| Name | Count | Status |\n"
            (if (memq operation '(activate short-lock))
                "|--|--|--|\n"
              "|---|---|---|\n"))
    (dotimes (_ rows)
      (insert "| *apple* | 10 | [available](/stock) |\n"))
    (goto-char (point-min))
    (unless (eq operation 'activate) (md-mode))
    (pcase operation
      ((or 'elisp 'regexp)
       (setq-local md-mode-inline-parser operation
                   md-render-block-parser operation))
      ('mixed (setq-local md-mode-inline-parser 'elisp))
      ('edit
       (goto-char (point-max))
       (forward-line -1)
       (forward-char 3)
       (md-mode--table-bounds)))
    (garbage-collect)
    (let ((start (current-time)))
      (pcase operation
        ('activate (md-mode))
        ((or 'font-lock 'short-lock) (font-lock-ensure))
        ('edit (insert "s") (md-mode--table-bounds))
        ((or 'elisp 'regexp 'mixed) (md-mode-render)))
      (* 1000.0 (float-time (time-since start))))))

(defun md-table-benchmark-run ()
  "Print median times in milliseconds from three trials per operation."
  (let ((gc-cons-threshold (* 96 1024 1024))
        (md-render-render-functions nil)
        (md-mode-auto-align-tables nil)
        (md-mode-clip-wide-tables nil))
    (princ (format "Emacs %s, %s\n" emacs-version (locate-library "md-mode")))
    (dolist (operation '(activate short-lock font-lock edit elisp regexp mixed))
      (md-table-benchmark--measure operation 30)
      (dolist (rows (if (memq operation '(activate short-lock))
                        '(500)
                      '(250 1000 4000)))
        (let ((times (cl-loop repeat 3
                              collect (md-table-benchmark--measure
                                       operation rows))))
          (princ (format "%-10s %5d %9.2f\n" operation rows
                         (cadr (sort times #'<)))))))))

(provide 'md-table-benchmark)
;;; md-table-benchmark.el ends here
