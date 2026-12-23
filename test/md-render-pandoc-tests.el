;;; md-render-pandoc-tests.el --- Test Pandoc inline parsing -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for Pandoc source positions and source preservation.

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'md-mode)
(require 'subr-x)
(require 'text-property-search)

(defun md-render-pandoc-tests--property-at (text property)
  "Return PROPERTY at the start of TEXT in the current buffer."
  (save-excursion
    (goto-char (point-min))
    (search-forward text)
    (get-text-property (- (point) (length text)) property)))

(ert-deftest md-render-pandoc-test-opt-in ()
  "Use the native renderer by default."
  (with-temp-buffer
    (insert "**example**\n")
    (md-mode)
    (should-not md-mode-pandoc-preview)
    (cl-letf (((symbol-function 'md-render-pandoc-inline)
               (lambda () (ert-fail "Pandoc called before opt-in"))))
      (md-mode-render)
      (should (equal "example\n" (buffer-substring-no-properties (point-min) (point-max)))))))

(ert-deftest md-render-pandoc-test-links-and-emphasis ()
  "Keep bracket intervals literal and use position data for actual links."
  (skip-unless (and (executable-find "pandoc") (libxml-available-p)))
  (let ((source (concat "---\ntitle: Example\n---\n\n# Example\n\n"
                        "café\t[[nested] **marked phrase**](guide.md) and [100, 164).\n"
                        "Compare [96, 160) with [a reference][ref].\n\n"
                        "**a phrase that\ncontinues here** and ***both***.\n\n"
                        "[ref]: notes.md\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (set-buffer-modified-p nil)
      (md-mode-toggle-pandoc-preview)
      (should md-mode-pandoc-preview)
      (should-not (buffer-modified-p))
      (let ((open (md-render-pandoc-tests--property-at "[[nested]" 'display))
            (close (md-render-pandoc-tests--property-at "](guide.md)" 'display))
            (faces (md-render-pandoc-tests--property-at "marked phrase" 'face)))
        (should (equal "" open))
        (should (equal "" close))
        (should (memq 'md-render-bold faces))
        (should (memq 'md-render-link faces)))
      (should (equal "guide.md" (md-render-pandoc-tests--property-at "[nested]" 'md-render-url)))
      (should (equal "notes.md" (md-render-pandoc-tests--property-at "a reference" 'md-render-url)))
      (dolist (interval '("[100, 164)" "[96, 160)"))
        (should-not (md-render-pandoc-tests--property-at interval 'md-render-url))
        (should-not (md-render-pandoc-tests--property-at interval 'display)))
      (should (equal "" (md-render-pandoc-tests--property-at "**a phrase" 'display)))
      (should (memq 'md-render-bold
                    (ensure-list (md-render-pandoc-tests--property-at "continues here" 'face))))
      (let ((faces (md-render-pandoc-tests--property-at "both" 'face)))
        (should (memq 'md-render-bold faces))
        (should (memq 'md-render-italic faces)))
      (md-mode-show-source)
      (should (equal source (buffer-substring-no-properties (point-min) (point-max))))
      (md-mode-render)
      (md-mode-toggle-pandoc-preview)
      (should-not md-mode-pandoc-preview)
      (md-mode-show-source)
      (should (equal source (buffer-substring-no-properties (point-min) (point-max)))))))

(ert-deftest md-render-pandoc-test-inline-math-in-table ()
  "Keep cached inline math images in a table with either parser."
  (skip-unless (and (executable-find "pandoc") (libxml-available-p)))
  (let ((source (concat "| Quantity | Note |\n"
                        "| --- | --- |\n"
                        "| Mix $a_1$ and $b_2$ here | Example |\n"))
        (md-render-cache-directory (make-temp-file "md-table-math-test-" t)))
    (unwind-protect
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                  ((symbol-function 'window-font-width) (lambda (&rest _) 8))
                  ((symbol-function 'md-render--table-char-pixel-width) (lambda (_) 8))
                  ((symbol-function 'md-render--table-measure-string)
                   (lambda (string _) (* 8 (string-width string))))
                  ((symbol-function 'md-render--available-backends)
                   (lambda () '(math)))
                  ((symbol-function 'create-image)
                   (lambda (file &rest _) (list 'image :type 'svg :file file))))
          (with-temp-buffer
            (insert source)
            (md-mode)
            (let ((files (mapcar (lambda (math)
                                   (md-render--media-cache-file 'math math))
                                 '("$a_1$" "$b_2$"))))
              ;; Supply cached previews without invoking a TeX installation.
              (dolist (file files)
                (with-temp-file file (insert "Mock preview.")))
              (dolist (pandoc '(nil t))
                (setq-local md-mode-pandoc-preview pandoc)
                (md-mode-render)
                (dolist (file files)
                  (goto-char (point-min))
                  (let ((match (text-property-search-forward
                                'md-render-media-file file #'equal)))
                    (should match)
                    (let ((position (prop-match-beginning match)))
                      (should (get-text-property position 'md-render-table-source))
                      (should (equal (get-text-property position 'display)
                                     (list 'image :type 'svg :file file))))))
                (md-mode-show-source)
                (should (equal source (buffer-string)))))))
      (delete-directory md-render-cache-directory t))))

(provide 'md-render-pandoc-tests)
;;; md-render-pandoc-tests.el ends here
