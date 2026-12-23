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

(defun md-render-pandoc-tests--table-math-count (file)
  "Count visible math images for FILE in rendered tables."
  (save-excursion
    (goto-char (point-min))
    (cl-loop for match = (text-property-search-forward 'md-render-media-file file #'equal)
             while match
             for position = (prop-match-beginning match)
             for image = (get-text-property position 'display)
             count (and (get-text-property position 'md-render-table-source)
                        (equal image (list 'image :type 'svg :file file))))))

(ert-deftest md-render-pandoc-test-inline-math-in-table ()
  "Show cold-cache math as jobs finish and retain it after table reflow."
  (let ((source (concat "| Quantity | Note |\n"
                        "| --- | --- |\n"
                        "| Mix $a_1$ and $b_2$ here | Example |\n"
                        "| $a_1$ | Repeated |\n\n"
                        "| Another table |\n"
                        "| --- |\n"
                        "| $a_1$ |\n"))
        (parsers (if (and (executable-find "pandoc") (libxml-available-p))
                     '(nil t)
                   '(nil))))
    (dolist (pandoc parsers)
      (ert-info ((if pandoc "Pandoc parser" "Native parser"))
        (let ((md-render-cache-directory (make-temp-file "md-table-math-test-" t))
              (md-render--media-jobs (make-hash-table :test #'equal))
              pending)
          (unwind-protect
              (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                        ((symbol-function 'window-font-width) (lambda (&rest _) 8))
                        ((symbol-function 'md-render--table-char-pixel-width) (lambda (_) 8))
                        ((symbol-function 'md-render--table-measure-string)
                         (lambda (string _) (* 8 (string-width string))))
                        ((symbol-function 'md-render--available-backends)
                         (lambda () '(math)))
                        ((symbol-function 'md-render--start-media-process)
                         (lambda (_backend _source file) (push file pending)))
                        ((symbol-function 'create-image)
                         (lambda (file &rest _) (list 'image :type 'svg :file file))))
                (with-temp-buffer
                  (insert source)
                  (md-mode)
                  (set-buffer-modified-p nil)
                  (setq-local md-mode-pandoc-preview pandoc)
                  (md-mode-render)
                  (let ((first (md-render--media-cache-file 'math "$a_1$"))
                        (second (md-render--media-cache-file 'math "$b_2$")))
                    (should (= 2 (length pending)))
                    (should (zerop (md-render-pandoc-tests--table-math-count first)))
                    (should (zerop (md-render-pandoc-tests--table-math-count second)))
                    (dolist (file (list first second))
                      (with-temp-file file (insert "Mock preview."))
                      (md-render--finish-media-job file nil)
                      (should (= (if (equal file first) 3 1)
                                 (md-render-pandoc-tests--table-math-count file))))
                    ;; A subsequent layout must use the updated table source.
                    (md-mode--refresh-table-widget-layout t (point-min))
                    (should (= 3 (md-render-pandoc-tests--table-math-count first)))
                    (should (= 1 (md-render-pandoc-tests--table-math-count second)))
                    (md-mode-refresh-render)
                    (should (= 2 (length pending)))
                    (should (= 3 (md-render-pandoc-tests--table-math-count first)))
                    (should (= 1 (md-render-pandoc-tests--table-math-count second))))
                  (should-not (buffer-modified-p))
                  (md-mode-show-source)
                  (should (equal source (buffer-string)))))
            (delete-directory md-render-cache-directory t)))))))

(ert-deftest md-render-pandoc-test-display-math-scale-and-spacing ()
  "Scale displayed equations independently and retain source paragraph breaks."
  (dolist (block '("$$\nx\n$$" "```math\nx\n```" "\\[\nx\n\\]"))
    (ert-info (block)
      (with-temp-buffer
        (let ((source (concat "Inline $x$.\n\n" block "\n\nAfter.\n"))
              (md-render-math-scale 1.0)
              (md-render-display-math-scale 1.5)
              previews)
          (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                    ((symbol-function 'md-render--available-backends) (lambda () '(math)))
                    ((symbol-function 'md-render--watch-media)
                     (lambda (_backend _source _file marker _label)
                       (push (cons marker md-render-math-scale) previews))))
            (insert source)
            (md-mode)
            (md-mode-render)
            (setq previews (sort previews (lambda (a b) (< (car a) (car b)))))
            (should (equal (mapcar #'cdr previews) '(1.0 1.5)))
            (goto-char (caar (last previews)))
            (should (equal (buffer-substring-no-properties (line-beginning-position)
                                                           (line-end-position))
                           "  "))
            (should (= 3 (line-number-at-pos)))
            (forward-line 2)
            (should (looking-at-p "After\\."))
            (md-mode-show-source)
            (should (equal source (buffer-string)))))))))

(provide 'md-render-pandoc-tests)
;;; md-render-pandoc-tests.el ends here
