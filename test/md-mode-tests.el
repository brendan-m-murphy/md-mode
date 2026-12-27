;;; md-mode-tests.el --- Test Markdown mode -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Tests for source-preserving render and edit transitions.

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'md-parse-block)

(load-file (expand-file-name "../md-mode.el"
                             (file-name-directory
                              (or load-file-name buffer-file-name))))

(defconst md-mode-tests--source
  "# Title\n\nHello **world**, *italic*, and `code`.\n"
  "Markdown used by mode transition tests.")

(defun md-mode-tests--face-at (text)
  "Return the face at the start of TEXT in the current buffer."
  (goto-char (point-min))
  (search-forward text)
  (get-text-property (- (point) (length text)) 'face))

(defun md-mode-tests--has-face-p (text face)
  "Return non-nil when TEXT has FACE in the current buffer."
  (goto-char (point-min))
  (search-forward text)
  (let ((position (- (point) (length text))))
    (cl-some
     (lambda (value)
       (or (eq value face)
           (and (listp value) (memq face value))))
     (list (get-text-property position 'face)
           (get-text-property position 'font-lock-face)))))

(defun md-mode-tests--table-test-char-pixels (char)
  "Return deterministic test pixel width for CHAR."
  (cond
   ((eq char ?│) 5)
   ((memq char '(?┌ ?┐ ?└ ?┘)) 7)
   ((memq char '(?┬ ?├ ?┼ ?┤ ?┴)) 9)
   ((eq char ?─) 6)
   ((> char 127) 17)
   (t 10)))

(defun md-mode-tests--table-test-string-pixels (string)
  "Return deterministic rendered pixel width of STRING."
  (let ((pixels 0))
    (dotimes (index (length string))
      (let ((display (get-text-property index 'display string)))
        (setq pixels
              (+ pixels
                 (if (and (listp display)
                          (eq (car display) 'space)
                          (eq (cadr display) :width))
                     (let ((width (caddr display)))
                       (if (listp width) (car width) width))
                   (md-mode-tests--table-test-char-pixels
                    (aref string index)))))))
    pixels))

(defun md-mode-tests--table-test-border-offsets (line)
  "Return pixel offsets of borders and junctions in LINE."
  (let ((pixels 0)
        offsets)
    (dotimes (index (length line))
      (let ((char (aref line index)))
        (when (memq char '(?┌ ?┬ ?┐ ?├ ?┼ ?┤ ?└ ?┴ ?┘ ?│))
          (push pixels offsets))
        (setq pixels
              (+ pixels
                 (md-mode-tests--table-test-string-pixels
                  (substring line index (1+ index)))))))
    (nreverse offsets)))

(defun md-mode-tests--imenu-shape (index)
  "Return INDEX titles and hierarchy without target markers."
  (mapcar
   (lambda (entry)
     (pcase-let ((`(,title . ,target) entry))
       (if (markerp target)
           title
         (pcase-let ((`(,_self . ,children) target))
           (cons title
                 (md-mode-tests--imenu-shape children))))))
   index))

(ert-deftest md-mode-opens-in-editable-styled-source ()
  (with-temp-buffer
    (insert md-mode-tests--source)
    (md-mode)
    (font-lock-ensure)
    (should-not md-mode--rendered-p)
    (should-not buffer-read-only)
    (should (equal (buffer-string) md-mode-tests--source))
    (should (eq (md-mode-tests--face-at "Title") 'md-render-header-1))
    (should (eq (md-mode-tests--face-at "world") 'md-render-bold))
    (should (eq (md-mode-tests--face-at "italic") 'md-render-italic))
    (should (eq (md-mode-tests--face-at "code") 'md-render-inline-code))
    (goto-char (point-max))
    (insert "\n## Added while editing\n")
    (font-lock-ensure)
    (should (eq (md-mode-tests--face-at "Added while editing")
                'md-render-header-2))))

(ert-deftest md-mode-heading-faces-match-markdown-mode-scale ()
  (should
   (equal
    (mapcar
     (lambda (face)
       (face-attribute face :height nil nil))
     md-mode--heading-faces)
    '(2.0 1.7 1.4 1.1 1.0 1.0))))

(ert-deftest md-mode-heading-scale-is-customizable ()
  (let ((original-values
         (default-value 'md-mode-heading-scaling-values))
        (original-heights
         (mapcar
          (lambda (face)
            (face-attribute face :height nil nil))
          md-mode--heading-faces))
        (values '(1.8 1.6 1.4 1.2 1.0 0.9)))
    (unwind-protect
        (progn
          (customize-set-variable
           'md-mode-heading-scaling-values values)
          (should
           (equal
            (default-value 'md-mode-heading-scaling-values)
            values))
          (should
           (equal
            (mapcar
             (lambda (face)
               (face-attribute face :height nil nil))
             md-mode--heading-faces)
            values)))
      (set-default
       'md-mode-heading-scaling-values original-values)
      (cl-mapc
       (lambda (face height)
         (set-face-attribute face nil :height height))
       md-mode--heading-faces original-heights))))

(ert-deftest md-mode-custom-heading-face-wins-over-scaling-values ()
  (let ((original-values
         (default-value 'md-mode-heading-scaling-values))
        (saved-face
         (get 'md-render-header-1 'saved-face))
        updated-faces)
    (unwind-protect
        (progn
          (put 'md-render-header-1 'saved-face t)
          (cl-letf (((symbol-function 'set-face-attribute)
                     (lambda (face &rest _)
                       (push face updated-faces))))
            (md-mode--set-heading-scaling-values
             'md-mode-heading-scaling-values
             '(1.8 1.6 1.4 1.2 1.0 1.0))))
      (set-default
       'md-mode-heading-scaling-values original-values)
      (put 'md-render-header-1 'saved-face saved-face))
    (should-not (memq 'md-render-header-1 updated-faces))
    (should (= (length updated-faces) 5))))

(ert-deftest md-mode-render-scales-heading-fallback-fonts ()
  (with-temp-buffer
    (insert "## 中文 heading\n")
    (let (cache fontset-fonts redrawn-frame)
      (cl-letf (((symbol-function 'get-buffer-window)
                 (lambda (&rest _) 'window))
                ((symbol-function 'window-frame)
                 (lambda (_window) 'frame))
                ((symbol-function 'display-graphic-p)
                 (lambda (&rest _) t))
                ((symbol-function 'face-attribute)
                 (lambda (_face attribute _frame inherit)
                   (when (and (eq attribute :fontset)
                              (eq inherit 'default))
                     "heading-fontset")))
                ((symbol-function 'font-at)
                 (lambda (&rest _)
                   (font-spec :family "Fallback CJK" :size 16)))
                ((symbol-function 'frame-parameter)
                 (lambda (_frame parameter)
                   (and (eq parameter
                            'md-mode--heading-fonts-cache)
                        cache)))
                ((symbol-function 'set-frame-parameter)
                 (lambda (_frame _parameter value)
                   (setq cache value)))
                ((symbol-function 'set-fontset-font)
                 (lambda (&rest setting)
                   (push setting fontset-fonts)))
                ((symbol-function 'redraw-frame)
                 (lambda (frame)
                   (setq redrawn-frame frame))))
        (md-mode)
        (md-mode-render))
      (should (= (length fontset-fonts) 1))
      (should (eq redrawn-frame 'frame))
      (should
       (equal (car (car fontset-fonts))
              "heading-fontset"))
      (should (eq (cadr (car fontset-fonts)) 'han))
      (should
       (equal
        (symbol-name (font-get (nth 2 (car fontset-fonts)) :family))
        "Fallback CJK"))
      (should-not (font-get (nth 2 (car fontset-fonts)) :size))
      (setq fontset-fonts nil
            redrawn-frame nil)
      (md-mode-render)
      (should-not fontset-fonts)
      (should-not redrawn-frame))))

(ert-deftest md-mode-reuses-available-markdown-mode-faces ()
  (let ((md-mode-use-markdown-mode-faces t)
        remappings)
    (cl-letf (((symbol-function 'facep)
               (lambda (face &optional _frame)
                 (memq face
                       '(markdown-bold-face
                         markdown-header-face-1))))
              ((symbol-function 'face-remap-add-relative)
               (lambda (&rest remapping)
                 (push remapping remappings))))
      (with-temp-buffer
        (md-mode--remap-markdown-mode-faces)))
    (should
     (equal remappings
            '((md-render-bold markdown-bold-face))))))

(ert-deftest md-mode-heading-navigation-skips-fenced-code ()
  (with-temp-buffer
    (insert "# One\ntext\n```markdown\n# Not a heading\n```\n## Two\n### Three\n")
    (md-mode)
    (goto-char (point-min))
    (md-mode-next-heading)
    (should (looking-at "## Two"))
    (md-mode-next-heading)
    (should (looking-at "### Three"))
    (md-mode-previous-heading)
    (should (looking-at "## Two"))))

(ert-deftest md-mode-builds-nested-imenu ()
  (with-temp-buffer
    (insert (concat "# Root\n"
                    "## Child\n"
                    "#### Deep\n"
                    "## Child\n"
                    "# Next\n"
                    "```text\n# Hidden\n```\n"))
    (md-mode)
    (should (eq imenu-create-index-function #'md-mode--imenu-index))
    (pcase-let* ((`(,root ,next)
                   (funcall imenu-create-index-function))
                  (`(,root-label ,root-target
                     ,first-child ,second-child)
                   root)
                  (`(,next-label . ,_) next)
                  (`(,first-label ,_first-target . ,deep-children)
                   first-child)
                  (`(,second-label . ,_) second-child)
                  (`(,_ . ,root-marker) root-target))
      (should (equal (list root-label next-label) '("Root" "Next")))
      (should (string-prefix-p "Child" first-label))
      (should (string-prefix-p "Child" second-label))
      (should-not (equal first-label second-label))
      (should (equal (mapcar #'car deep-children)
                     '("Deep")))
      (should (marker-position root-marker))
      (should (eq (marker-buffer root-marker) (current-buffer))))))

(ert-deftest md-mode-imenu-matches-rendered-view ()
  (with-temp-buffer
    (insert (concat "# Root\n"
                    "## Child\n"
                    "#### Deep\n"
                    "# Next\n"
                    "```text\n# Hidden\n```\n"))
    (md-mode)
    (let ((shape (md-mode-tests--imenu-shape
                  (funcall imenu-create-index-function))))
      (should (equal shape '(("Root" ("Child" "Deep")) "Next")))
      (md-mode-render)
      (let ((index (funcall imenu-create-index-function)))
        (should (equal (md-mode-tests--imenu-shape index) shape))
        (pcase-let* ((`(,root . ,_) index)
                     (`(,_ ,target . ,_) root)
                     (`(,_ . ,marker) target))
          (should (eq (marker-buffer marker) (current-buffer))))))))

(ert-deftest md-mode-goto-heading-keeps-duplicate-titles ()
  (with-temp-buffer
    (insert "# Same\nBody\n## Same\n")
    (md-mode)
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt collection &rest _)
                 (pcase-let ((`((,choice . ,_)) (last collection)))
                   choice))))
      (call-interactively #'md-mode-goto-heading))
    (should (looking-at "## Same"))))

(ert-deftest md-mode-imenu-handles-empty-and-stale-input ()
  (with-temp-buffer
    (md-mode)
    (should-not (funcall imenu-create-index-function)))
  (with-temp-buffer
    (insert "Bad\nGood\n")
    (md-mode)
    (put-text-property 1 4 'md-render-source 42)
    (put-text-property 5 9 'md-render-source "# Good")
    (md-mode--set-rendered-p t)
    (should (equal (mapcar #'car (funcall imenu-create-index-function))
                   '("Good"))))
  (let ((buffer (generate-new-buffer " *md-mode-imenu-marker*"))
        marker)
    (with-current-buffer buffer
      (insert "# Heading\n")
      (md-mode)
      (pcase-let* ((`(,entry) (funcall imenu-create-index-function))
                   (`(,_ . ,entry-marker) entry))
        (setq marker entry-marker)))
    (kill-buffer buffer)
    (should-not (marker-buffer marker))))

(ert-deftest md-mode-toggles-one-toc-per-source-buffer ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *md-mode-toc-source*"))
          toc)
      (unwind-protect
          (progn
            (set-window-buffer (selected-window) source)
            (with-current-buffer source
              (insert "# Root\n## Child\n")
              (md-mode)
              (should (eq (key-binding (kbd "C-c C-t"))
                          #'md-mode-toggle-toc))
              (let ((md-mode-toc-side 'right)
                    (md-mode-toc-width 24))
                (md-mode-toggle-toc)
                (setq toc md-mode--toc-buffer)
                (let ((window (get-buffer-window toc)))
                  (should (buffer-live-p toc))
                  (should (eq (buffer-local-value
                               'md-mode--toc-source-buffer toc)
                              source))
                  (should (eq (window-parameter window 'window-side)
                              'right))
                  (should (= (window-total-width window) 24)))
                (md-mode-toggle-toc)
                (should-not (get-buffer-window toc))
                (md-mode-toggle-toc)
                (should (eq md-mode--toc-buffer toc)))))
        (when (buffer-live-p toc)
          (kill-buffer toc))
        (kill-buffer source)))))

(ert-deftest md-mode-toc-renders-hierarchy-and-visits-headings ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *md-mode-toc-visit*"))
          toc)
      (unwind-protect
          (progn
            (set-window-buffer (selected-window) source)
            (with-current-buffer source
              (insert "# Root\nBody\n### Deep\n## Child\n")
              (md-mode)
              (md-mode-toggle-toc)
              (setq toc md-mode--toc-buffer)
              (goto-char (point-min))
              (outline-hide-subtree))
            (with-current-buffer toc
              (should (equal (buffer-string)
                             "Root\n    Deep\n  Child\n"))
              (goto-char (point-min))
              (should (equal (get-text-property (point) 'face)
                             '((:height 1.0)
                               md-render-header-1 outline-1)))
              (forward-line 1)
              (should (equal (get-text-property (point) 'face)
                             '((:height 1.0)
                               md-render-header-3 outline-3)))
              (forward-line 1)
              (should (equal (get-text-property (point) 'face)
                             '((:height 1.0)
                               md-render-header-2 outline-2)))
              (goto-char (point-min))
              (search-forward "Deep")
              (beginning-of-line)
              (let ((target (get-text-property
                             (point) 'md-mode-toc-target)))
                (should (markerp target))
                (should (eq (marker-buffer target) source))))
            (select-window (get-buffer-window toc))
            (with-current-buffer toc
              (goto-char (point-min))
              (search-forward "Deep")
              (md-mode--toc-visit))
            (should (eq (window-buffer (selected-window)) source))
            (with-current-buffer source
              (should (looking-at "### Deep"))
              (should-not (outline-invisible-p (point)))))
        (when (buffer-live-p toc)
          (kill-buffer toc))
        (kill-buffer source)))))

(ert-deftest md-mode-toc-refreshes-and-closes-its-window ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *md-mode-toc-refresh*"))
          toc)
      (unwind-protect
          (progn
            (set-window-buffer (selected-window) source)
            (with-current-buffer source
              (insert "# One\n")
              (md-mode)
              (md-mode-toggle-toc)
              (setq toc md-mode--toc-buffer)
              (goto-char (point-max))
              (insert "## Two\n"))
            (with-current-buffer toc
              (should (eq (key-binding (kbd "g"))
                          #'md-mode--toc-refresh))
              (should (eq (key-binding (kbd "q"))
                          #'md-mode--toc-quit))
              (should (eq (key-binding (kbd "<mouse-1>"))
                          #'md-mode--toc-mouse-visit))
              (md-mode--toc-refresh)
              (should (equal (buffer-string) "One\n  Two\n")))
            (select-window (get-buffer-window toc))
            (with-current-buffer toc
              (md-mode--toc-quit))
            (should-not (get-buffer-window toc))
            (should (get-buffer-window source)))
        (when (buffer-live-p toc)
          (kill-buffer toc))
        (kill-buffer source)))))

(ert-deftest md-mode-toc-refreshes-once-after-source-edits ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *md-mode-toc-live*"))
          toc marker)
      (unwind-protect
          (progn
            (set-window-buffer (selected-window) source)
            (with-current-buffer source
              (insert "# One\n")
              (md-mode)
              (md-mode-toggle-toc)
              (setq toc md-mode--toc-buffer)
              (goto-char (point-max))
              (insert "## Two\n")
              (should md-mode--toc-dirty-p)
              (with-current-buffer toc
                (should (equal (buffer-string) "One\n")))
              (md-mode--toc-refresh-if-dirty)
              (should-not md-mode--toc-dirty-p))
            (with-current-buffer toc
              (should (equal (buffer-string) "One\n  Two\n"))
              (setq marker (car md-mode--toc-markers)))
            (with-current-buffer source
              (md-mode--toc-refresh-if-dirty))
            (with-current-buffer toc
              (should (eq (car md-mode--toc-markers) marker))
              (let ((md-mode--toc-refreshing-p t))
                (md-mode--toc-refresh))
              (should (eq (car md-mode--toc-markers) marker))))
        (when (buffer-live-p toc)
          (kill-buffer toc))
        (kill-buffer source)))))

(ert-deftest md-mode-toc-refreshes-across-rendered-view ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *md-mode-toc-view*"))
          toc source-marker view-marker)
      (unwind-protect
          (progn
            (set-window-buffer (selected-window) source)
            (with-current-buffer source
              (insert "# Root\n## Child\n")
              (md-mode)
              (md-mode-toggle-toc)
              (setq toc md-mode--toc-buffer))
            (with-current-buffer toc
              (setq source-marker (car md-mode--toc-markers)))
            (with-current-buffer source
              (md-mode-render))
            (should-not (marker-buffer source-marker))
            (with-current-buffer toc
              (should (equal (buffer-string) "Root\n  Child\n"))
              (setq view-marker (car md-mode--toc-markers))
              (should (marker-position view-marker)))
            (with-current-buffer source
              (md-mode-show-source))
            (should-not (marker-buffer view-marker))
            (with-current-buffer toc
              (should (equal (buffer-string) "Root\n  Child\n"))))
        (when (buffer-live-p toc)
          (kill-buffer toc))
        (kill-buffer source)))))

(ert-deftest md-mode-source-kill-cleans-up-toc ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *md-mode-toc-kill-source*"))
          toc marker)
      (set-window-buffer (selected-window) source)
      (with-current-buffer source
        (insert "# Heading\n")
        (md-mode)
        (md-mode-toggle-toc)
        (setq toc md-mode--toc-buffer))
      (with-current-buffer toc
        (setq marker (car md-mode--toc-markers)))
      (kill-buffer source)
      (should-not (buffer-live-p toc))
      (should-not (marker-buffer marker))
      (should-not (get-buffer-window toc)))))

(ert-deftest md-mode-toc-detaches-on-direct-kill-and-mode-change ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *md-mode-toc-detach*"))
          toc toc-window replacement)
      (unwind-protect
          (progn
            (set-window-buffer (selected-window) source)
            (with-current-buffer source
              (insert "# Heading\n")
              (md-mode)
              (md-mode-toggle-toc)
              (setq toc md-mode--toc-buffer
                    toc-window (get-buffer-window toc)))
            (kill-buffer toc)
            (should-not (window-live-p toc-window))
            (with-current-buffer source
              (should-not md-mode--toc-buffer)
              (should-not md-mode--toc-dirty-p)
              (md-mode-toggle-toc)
              (setq replacement md-mode--toc-buffer)
              (md-mode-render)
              (fundamental-mode)
              (should (equal (buffer-string) "# Heading\n")))
            (should-not (buffer-live-p replacement)))
        (when (buffer-live-p replacement)
          (kill-buffer replacement))
        (kill-buffer source)))))

(ert-deftest md-mode-inserts-list-items ()
  (with-temp-buffer
    (insert "7. ordered")
    (md-mode)
    (goto-char (point-max))
    (md-mode-insert-list-item)
    (should (equal (buffer-string) "7. ordered\n8. ")))
  (with-temp-buffer
    (insert "  - nested")
    (md-mode)
    (goto-char (point-max))
    (md-mode-insert-list-item)
    (should (equal (buffer-string) "  - nested\n  - "))))

(ert-deftest md-mode-edits-and-moves-list-structure ()
  (with-temp-buffer
    (insert "- One\n  - Child\n- Two\n")
    (md-mode)
    (goto-char (point-min))
    (md-mode-move-down)
    (should (equal (buffer-string)
                   "- Two\n- One\n  - Child\n"))
    (md-mode-tab)
    (should (looking-at "  - One"))
    (md-mode-backtab)
    (should (looking-at "- One"))
    (md-mode-cycle-list-marker)
    (beginning-of-line)
    (should (looking-at "\\* One"))
    (md-mode-cycle-list-marker)
    (beginning-of-line)
    (should (looking-at "1\\. One"))
    (md-mode-cycle-list-marker)
    (beginning-of-line)
    (should (looking-at "- One"))))

(ert-deftest md-mode-inserts-todo-items ()
  (with-temp-buffer
    (insert "  * [ ] First")
    (md-mode)
    (goto-char (point-max))
    (md-mode-insert-todo-item)
    (should (equal (buffer-string) "  * [ ] First\n  * [ ] ")))
  (with-temp-buffer
    (insert "Text")
    (md-mode)
    (goto-char (point-max))
    (md-mode-insert-todo-item)
    (should (equal (buffer-string) "Text\n- [ ] "))))

(ert-deftest md-mode-toggles-todo-items ()
  (with-temp-buffer
    (insert "- [ ] Open\n1. [x] Done")
    (md-mode)
    (goto-char (point-min))
    (md-mode-toggle-todo)
    (forward-line 1)
    (md-mode-toggle-todo)
    (should (equal (buffer-string) "- [x] Open\n1. [ ] Done")))
  (with-temp-buffer
    (insert "Prose [ ]")
    (md-mode)
    (should-error (md-mode-toggle-todo) :type 'user-error)))

(ert-deftest md-mode-inserts-and-adjusts-headings ()
  (with-temp-buffer
    (insert "## Section\nBody")
    (md-mode)
    (goto-char (point-max))
    (md-mode-insert-heading)
    (should (equal (buffer-string) "## Section\nBody\n## "))
    (insert "Sibling")
    (md-mode-promote-heading)
    (beginning-of-line)
    (should (looking-at "# Sibling"))
    (md-mode-demote-heading)
    (should (looking-at "## Sibling"))))

(ert-deftest md-mode-adjusts-and-moves-heading-subtrees ()
  (with-temp-buffer
    (insert (concat "# Parent\nBody\n## Child\nChild body\n"
                    "```markdown\n## Literal\n```\n# Next\n"))
    (md-mode)
    (goto-char (point-min))
    (md-mode-demote-heading)
    (should
     (equal (buffer-string)
            (concat "## Parent\nBody\n### Child\nChild body\n"
                    "```markdown\n## Literal\n```\n# Next\n")))
    (md-mode-promote-heading)
    (md-mode-move-down)
    (should
     (equal (buffer-string)
            (concat "# Next\n# Parent\nBody\n## Child\nChild body\n"
                    "```markdown\n## Literal\n```\n")))))

(ert-deftest md-mode-folds-and-navigates-heading-tree ()
  (with-temp-buffer
    (insert "# Root\nBody\n## One\nText\n## Two\nText\n# Next\n")
    (md-mode)
    (goto-char (point-min))
    (md-mode-tab)
    (should (outline-invisible-p (line-end-position)))
    (md-mode-tab)
    (md-mode-tab)
    (should-not (outline-invisible-p (line-end-position)))
    (search-forward "## One")
    (beginning-of-line)
    (md-mode-forward-same-level)
    (should (looking-at "## Two"))
    (md-mode-up-heading)
    (should (looking-at "# Root"))
    (md-mode-forward-same-level)
    (should (looking-at "# Next"))
    (md-mode-backward-same-level)
    (should (looking-at "# Root"))))

(ert-deftest md-mode-folds-front-matter-and-fenced-code ()
  (with-temp-buffer
    (insert (concat "---\ntitle: Example\ntags: [one, two]\n---\n"
                    "# Heading\n```elisp\n(message \"hello\")\n```\n"))
    (md-mode)
    (set-buffer-modified-p nil)
    (goto-char (point-min))
    (md-mode-tab)
    (should (outline-invisible-p (line-beginning-position 2)))
    (should-not (buffer-modified-p))
    (md-mode-tab)
    (should-not (outline-invisible-p (line-beginning-position 2)))
    (search-forward "```elisp")
    (beginning-of-line)
    (md-mode-tab)
    (should (outline-invisible-p (line-beginning-position 2)))
    (md-mode-tab)
    (should-not (outline-invisible-p (line-beginning-position 2)))))

(ert-deftest md-mode-optionally-folds-front-matter-on-open ()
  (with-temp-buffer
    (let ((md-mode-fold-front-matter-on-open t))
      (insert "---\ntitle: Example\n---\n# Heading\n")
      (md-mode)
      (goto-char (point-min))
      (should (outline-invisible-p (line-beginning-position 2))))))

(ert-deftest md-mode-org-style-key-bindings ()
  (with-temp-buffer
    (md-mode)
    (should (eq (key-binding (kbd "C-n")) #'next-line))
    (should (eq (key-binding (kbd "C-p")) #'previous-line))
    (should (eq (key-binding (kbd "M-RET")) #'md-mode-insert-list-item))
    (should (eq (key-binding (kbd "M-S-RET"))
                #'md-mode-insert-todo-item))
    (should (eq (key-binding (kbd "M-S-<return>"))
                #'md-mode-insert-todo-item))
    (should (eq (key-binding (kbd "C-c C-c"))
                #'md-mode-context-action))
    (should (eq (key-binding (kbd "S-TAB")) #'md-mode-backtab))
    (should (eq (key-binding (kbd "<backtab>")) #'md-mode-backtab))
    (should (eq (key-binding (kbd "M-<up>")) #'md-mode-move-up))
    (should (eq (key-binding (kbd "M-<down>")) #'md-mode-move-down))
    (should (eq (key-binding (kbd "M-S-<left>"))
                #'md-mode-delete-table-column))
    (should (eq (key-binding (kbd "M-S-<right>"))
                #'md-mode-insert-table-column))
    (should (eq (key-binding (kbd "M-S-<up>"))
                #'md-mode-delete-table-row))
    (should (eq (key-binding (kbd "M-S-<down>"))
                #'md-mode-insert-table-row))
    (should (eq (key-binding (kbd "C-c C-u")) #'md-mode-up-heading))
    (should (eq (key-binding (kbd "C-c C-n")) #'md-mode-next-heading))
    (should (eq (key-binding (kbd "C-c C-p"))
                #'md-mode-previous-heading))
    (should (eq (key-binding (kbd "C-c C-f"))
                #'md-mode-forward-same-level))
    (should (eq (key-binding (kbd "C-c C-b"))
                #'md-mode-backward-same-level))
    (should (eq (key-binding (kbd "C-c C-j")) #'md-mode-goto-heading))
    (should (eq (key-binding (kbd "C-c C-o")) #'md-mode-open-at-point))
    (should (eq (key-binding (kbd "C-c -"))
                #'md-mode-cycle-list-marker))
    (should (eq (key-binding (kbd "M-h")) #'md-mode-mark-element))
    (should (eq (key-binding (kbd "C-c @")) #'md-mode-mark-subtree))
    (should (eq (key-binding (kbd "C-RET")) #'md-mode-insert-heading))
    (should (eq (key-binding (kbd "M-<left>")) #'md-mode-promote-heading))
    (should (eq (key-binding (kbd "M-<right>")) #'md-mode-demote-heading))))

(ert-deftest md-mode-render-view-key-bindings-are-scoped ()
  (with-temp-buffer
    (insert "# First\n## Second\n")
    (md-mode)
    (should-not md-render-view-mode)
    (should (eq (key-binding (kbd "TAB")) #'md-mode-tab))
    (md-mode-render)
    (should md-render-view-mode)
    (should (eq (key-binding (kbd "SPC")) #'scroll-up-command))
    (should (eq (key-binding (kbd "DEL")) #'scroll-down-command))
    (should (eq (key-binding (kbd "S-SPC")) #'scroll-down-command))
    (should (eq (key-binding (kbd "n")) #'md-mode-next-heading))
    (should (eq (key-binding (kbd "p")) #'md-mode-previous-heading))
    (should (eq (key-binding (kbd "TAB"))
                #'md-render-view-next-heading))
    (should (eq (key-binding (kbd "g")) #'md-mode-refresh-render))
    ;; The toggle remains available through the major-mode map.
    (should (eq (key-binding (kbd "C-c C-v"))
                #'md-mode-toggle-markup))
    (md-mode-show-source)
    (should-not md-render-view-mode)
    (should (eq (key-binding (kbd "TAB")) #'md-mode-tab))
    (should (eq (key-binding (kbd "n")) #'self-insert-command))
    (should (eq (key-binding (kbd "g")) #'self-insert-command))))

(ert-deftest md-mode-render-view-navigation-moves-and-cycles-headings ()
  (with-temp-buffer
    (insert "# First\nBody\n## Second\nBody\n### Third\n")
    (md-mode)
    (md-mode-render)
    (goto-char (point-min))
    (funcall (key-binding (kbd "n")))
    (should (looking-at-p "Second"))
    (funcall (key-binding (kbd "p")))
    (should (looking-at-p "First"))
    (goto-char (point-max))
    (funcall (key-binding (kbd "TAB")))
    (should (looking-at-p "First"))))

(ert-deftest md-mode-render-view-refresh-key-rebuilds-view ()
  (with-temp-buffer
    (insert "# First\n")
    (md-mode)
    (md-mode-render)
    (funcall (key-binding (kbd "g")))
    (should md-mode--rendered-p)
    (should md-render-view-mode)
    (should buffer-read-only)
    (should (equal (buffer-string) "First\n"))))

(ert-deftest md-mode-inserts-links-and-images ()
  (with-temp-buffer
    (md-mode)
    (md-mode-insert-link 'web "https://example.com" "Example")
    (insert "\n")
    (md-mode-insert-link 'file "docs/guide.md" "Guide")
    (insert "\n")
    (md-mode-insert-link 'email "me@example.com" "Mail")
    (insert "\n")
    (md-mode-insert-image "images/chart.png" "Chart")
    (insert "\n")
    (md-mode-insert-link 'file "docs/user guide.md" "User guide")
    (should
     (equal (buffer-string)
            (concat "[Example](https://example.com)\n"
                    "[Guide](docs/guide.md)\n"
                    "[Mail](mailto:me@example.com)\n"
                    "![Chart](images/chart.png)\n"
                    "[User guide](<docs/user guide.md>)")))))

(ert-deftest md-mode-edit-links-are-clickable ()
  (with-temp-buffer
    (insert "[web](https://example.com) [file](<docs/user guide.md>)")
    (md-mode)
    (font-lock-ensure)
    (dolist (label '("web" "file"))
      (goto-char (point-min))
      (search-forward label)
      (let ((map (get-text-property (1- (point)) 'keymap)))
        (should (keymapp map))
        (should (eq (lookup-key map [mouse-1])
                    #'md-mode--mouse-open-at-point))
        (should (eq (lookup-key map (kbd "RET"))
                    #'md-mode-open-at-point))
        (should (eq (get-text-property (1- (point)) 'mouse-face)
                    'highlight))))
    (let (opened)
      (cl-letf (((symbol-function 'mouse-set-point) (lambda (_event) nil))
                ((symbol-function 'find-file)
                 (lambda (file) (setq opened file))))
        (goto-char (point-min))
        (search-forward "file")
        (md-mode--mouse-open-at-point nil))
      (should (equal opened
                     (expand-file-name "docs/user guide.md"
                                       default-directory))))))

(ert-deftest md-mode-edits-and-opens-links-at-point ()
  (with-temp-buffer
    (insert "[Docs](guide.md)")
    (md-mode)
    (goto-char 3)
    (md-mode-insert-link 'file "new guide.md" "Guide")
    (should (equal (buffer-string) "[Guide](<new guide.md>)"))
    (let (opened)
      (cl-letf (((symbol-function 'find-file)
                 (lambda (file) (setq opened file))))
        (md-mode-open-at-point))
      (should (equal opened
                     (expand-file-name "new guide.md"
                                       default-directory))))))

(ert-deftest md-mode-inserts-quote-code-and-callout ()
  (with-temp-buffer
    (insert "quoted")
    (md-mode)
    (set-mark (point-min))
    (activate-mark)
    (md-mode-insert-blockquote)
    (should (equal (buffer-string) "> quoted")))
  (with-temp-buffer
    (insert "code")
    (md-mode)
    (set-mark (point-min))
    (activate-mark)
    (md-mode-insert-code)
    (should (equal (buffer-string) "`code`")))
  (with-temp-buffer
    (insert "line 1\nline 2")
    (md-mode)
    (set-mark (point-min))
    (activate-mark)
    (md-mode-insert-code nil "text")
    (should
     (equal (buffer-string)
            "```text\nline 1\nline 2\n```")))
  (with-temp-buffer
    (insert "first\nsecond")
    (md-mode)
    (set-mark (point-min))
    (activate-mark)
    (md-mode-insert-callout "TIP")
    (should
     (equal (buffer-string)
            "> [!TIP]\n> first\n> second"))))

(ert-deftest md-mode-styles-callouts-and-binds-insertion-commands ()
  (with-temp-buffer
    (insert "> [!WARNING]\n> Careful\n")
    (md-mode)
    (font-lock-ensure)
    (should (md-mode-tests--has-face-p "[!WARNING]" 'md-mode-callout))
    (should (eq (key-binding (kbd "C-c C-l")) #'md-mode-insert-link))
    (should (eq (key-binding (kbd "C-c C-i")) #'md-mode-insert-image))
    (should (eq (key-binding (kbd "C-c C-s l")) #'md-mode-insert-link))
    (should (eq (key-binding (kbd "C-c C-s q"))
                #'md-mode-insert-blockquote))
    (should (eq (key-binding (kbd "C-c C-s c")) #'md-mode-insert-code))
    (should (eq (key-binding (kbd "C-c C-s a"))
                #'md-mode-insert-callout))))

(ert-deftest md-mode-context-action-and-element-selection ()
  (with-temp-buffer
    (let ((md-mode-auto-align-tables nil))
      (insert "| A | B |\n|---|---|\n| longer | x |\n")
      (md-mode))
    (goto-char (point-min))
    (md-mode-context-action)
    (should (equal (buffer-string)
                   "| A      | B |\n|--------|---|\n| longer | x |\n"))
    (md-mode-mark-element)
    (should (equal (buffer-substring-no-properties
                    (region-beginning) (region-end))
                   (buffer-string))))
  (with-temp-buffer
    (insert "> One\n> Two\n\nParagraph\n")
    (md-mode)
    (goto-char (point-min))
    (md-mode-mark-element)
    (should (equal (buffer-substring-no-properties
                    (region-beginning) (region-end))
                   "> One\n> Two\n"))))

(ert-deftest md-mode-one-line-triple-backticks ()
  "Keep inline backtick runs from swallowing the rest of a document."
  (dolist (parser '(regexp elisp))
    (let ((source "```code``` then *visible*\n\n# Next\n\n[after](url)\n"))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (setq-local md-mode-inline-parser parser)
        (goto-char (point-max))
        (should-not (md-mode--inside-fenced-block-p))
        (md-mode-render)
        (should (md-mode-tests--has-face-p "visible" 'md-render-italic))
        (should (md-mode-tests--has-face-p "after" 'md-render-link))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-paragraph-container-order ()
  "Keep lazy continuations and alternating item and quote parents."
  (pcase-dolist (`(,source ,parents ,body ,first ,second)
                 '(("- > *a\n  > b*\n" (2 quote) "*a\nb*" "a" "b")
                   ("> a *b\nc* d\n" (quote) "a *b\nc* d" "b" "c")
                   ("1. > - *a\n   >   b*\n" (3 quote 2) "*a\nb*" "a" "b")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
      (pcase-let ((`(,node) (plist-get (md-parse-block-document) :nodes)))
        (should (eq (plist-get node :type) 'paragraph))
        (should (equal (plist-get node :parents) parents))
        (should (equal (md-parse-block-body node) body)))
      (md-mode-render)
      (should (md-mode-tests--has-face-p first 'md-render-italic))
      (should (md-mode-tests--has-face-p second 'md-render-italic))
      (goto-char (point-min))
      (while (search-forward ">" nil t)
        (let ((marker (1- (point))))
          (should-not (memq 'md-render-italic
                            (ensure-list (get-text-property marker 'face))))
          (should-not (equal "" (get-text-property marker 'display)))))
      (should (equal source (md-render-reconstruct (point-min) (point-max))))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-mode-parsed-quote-prefixes ()
  "Keep list indentation and draw missing bars without editing the source."
  (dolist (parser '(regexp elisp))
    (with-temp-buffer
      (let ((source "- > first\nlazy\n\n> > deep\n> partial\nlast\n\n>>final"))
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp md-mode-inline-parser parser)
        (should (equal (plist-get (md-parse-block-document) :quote-lines)
                       '((1 (3) 0) (11 nil 1) (17 (17 19) 0)
                         (26 (26) 1) (36 nil 2) (42 (42 43) 0))))
        (md-mode-render)
        (goto-char (point-min))
        (should (equal (get-text-property 3 'display) "┃"))
        (should (equal (get-text-property 1 'wrap-prefix) "    ┃ "))
        (forward-line)
        (should (equal (get-text-property (point) 'line-prefix) "    ┃ "))
        (should (md-mode-tests--has-face-p "lazy" 'md-render-blockquote))
        (search-forward "partial")
        (should (equal (get-text-property (pos-bol) 'display) "┃ ┃"))
        (forward-line)
        (should (equal (get-text-property (point) 'line-prefix) "  ┃ ┃ "))
        (forward-line 2)
        (let ((outer (get-text-property (point) 'display))
              (inner (get-text-property (1+ (point)) 'display)))
          (should (equal outer "┃"))
          (should (equal inner "┃"))
          (should-not (eq outer inner)))
        (should (equal source (md-render-reconstruct (point-min) (point-max))))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-parsed-quote-literals ()
  "Leave quote and callout lookalikes alone in code and raw HTML."
  (let ((source (concat "    > [!NOTE]\n    > code\n\n<pre>\n> html\n</pre>\n\n"
                        ">     > literal\n>\n> [!TIP]\n> real\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
      (md-mode-render)
      (goto-char (point-min))
      (dotimes (_ 3)
        (re-search-forward "^[ \t]*>")
        (should-not (get-text-property (1- (point)) 'display))
        (should-not (get-text-property (1- (point)) 'md-render-callout)))
      (search-forward "</pre>")
      (search-forward ">")
      (should (equal (get-text-property (1- (point)) 'display) "┃"))
      (search-forward ">")
      (should-not (get-text-property (1- (point)) 'display))
      (search-forward ">")
      (should (equal (get-text-property (1- (point)) 'display) "┃"))
      (search-forward "real")
      (should (eq (get-text-property (1- (point)) 'md-render-callout) 'TIP))
      (should (equal source (md-render-reconstruct (point-min) (point-max)))))))

(ert-deftest md-mode-parsed-quote-wrap-spacing ()
  "Preserve indentation and reuse the spacing of omitted quote markers."
  (dolist (parser '(regexp elisp))
    (with-temp-buffer
      (insert ">   - nested\n> \ttext\n\n>> adjacent\n> partial\nlazy\n\n"
              "> >  > spaced\n> shortened\n")
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser parser)
      (md-mode-render)
      (goto-char (point-min))
      (pcase-dolist (`(,text ,prefix)
                     '(("nested" "  ┃   ") ("text" "  ┃ \t")
                       ("adjacent" "  ┃┃ ") ("partial" "  ┃┃ ")
                       ("lazy" "  ┃┃ ") ("shortened" "  ┃ ┃  ┃ ")))
        (search-forward text)
        (should (equal (get-text-property (pos-bol) 'wrap-prefix) prefix)))
      (goto-char (point-min))
      (search-forward "partial")
      (should (equal (get-text-property (pos-bol) 'display) "┃┃")))))

(ert-deftest md-mode-parsed-quote-callout-boundary ()
  "Keep callouts across code and lazy text but stop at a new container."
  (dolist (parser '(regexp elisp))
    (with-temp-buffer
      (let ((source (concat "> [!NOTE]\n>\n    > literal\n\n"
                            "> [!TIP]\n> run\n> ~~~\n> code\n> ~~~\n"
                            "> after\nlazy\n- > separate\n\n"
                            "> [!NOTE]\n> body\n~~~\ntext\n~~~\n> ordinary\n")))
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp md-mode-inline-parser parser)
        (md-mode-render)
        (goto-char (point-min))
        (search-forward "literal")
        (should-not (get-text-property (pos-bol) 'md-render-callout))
        (search-forward "┃ snippet")
        (should-not (get-text-property (pos-bol) 'md-render-callout))
        (search-forward "code")
        (should (equal (md-render-source-block-at-point (1- (point))) "code"))
        (search-forward "after")
        (should (eq (get-text-property (pos-bol) 'md-render-callout) 'TIP))
        (search-forward "lazy")
        (should (eq (get-text-property (pos-bol) 'md-render-callout) 'TIP))
        (should (equal (get-text-property (pos-bol) 'line-prefix) "    "))
        (search-forward "separate")
        (should-not (get-text-property (pos-bol) 'md-render-callout))
        (search-forward "ordinary")
        (should (equal (get-text-property (pos-bol) 'display) "┃"))
        (should (equal source (md-render-reconstruct (point-min) (point-max))))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-paragraph-link-slices ()
  "Keep quote markers visible and unlinked inside labels and destinations."
  (with-temp-buffer
    (let ((source "> [α\n> β](\n> /guide)\n"))
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
      (md-mode-render)
      (goto-char (point-min))
      (while (search-forward ">" nil t)
        (let ((marker (1- (point))))
          (should (equal "┃" (get-text-property marker 'display)))
          (should-not (md-render-link-url-at-point marker))
          (should-not (get-text-property marker 'keymap))))
      (dolist (text '("α" "β"))
        (goto-char (point-min))
        (search-forward text)
        (should (equal (md-render-link-url-at-point (1- (point))) "/guide")))
      (search-forward "/guide")
      (should (equal "" (get-text-property (1- (point)) 'display)))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-mode-paragraph-reference-definitions ()
  "Resolve a forward reference after removing all nested prefixes."
  (with-temp-buffer
    (insert "- > [go][a b]\n\n- > [A\n  > B]:\n  > <guide?a&amp;b>\n"
            "  > \"*title*\"\n  > *after*\n\n[a b]: /later\n")
    (let ((spans (md-parse-inline 'elisp)))
      (should (equal (mapcar #'car spans) '(link em)))
      (should (equal (nth 5 (car spans)) "guide?a&b"))
      (pcase-let ((`(,_ ,_ ,left ,right . ,_) (cadr spans)))
        (should (equal (buffer-substring left right) "after"))))))

(ert-deftest md-mode-paragraph-boundaries ()
  "Keep formatting and reference definitions inside one paragraph."
  (dolist (source '("> *a\n>\n> b*\n" "- *a\n- b*\n" "> *a\n# b*\n"
                    "> *a\n> ~~~\n> b*\n> ~~~\n"
                    "> [x][r]\n\n> [r]:\n> ~~~\n> /hidden\n> ~~~\n"
                    "> *a | b*\n> --- | ---\n> *c | d*\n"))
    (with-temp-buffer
      (insert source)
      (should-not (md-parse-inline 'elisp))))
  (with-temp-buffer
    (insert "intro *a\nb* | c\n|---|\n")
    (should (equal (mapcar #'car (md-parse-inline 'elisp)) '(em)))))

(ert-deftest md-mode-paragraph-lazy-table-delimiter ()
  "Require the delimiter row to continue every container of its header."
  (pcase-dolist (`(,header ,missing ,complete)
                 '(("> " "" "> ") ("- " "" "  ") ("- > " "  " "  > ")))
    (with-temp-buffer
      (let ((source (concat header "*a | b*\n" missing "---|---\n")))
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
        (should (equal (mapcar #'car (md-parse-inline 'elisp)) '(em)))
        (md-mode-render)
        (should (md-mode-tests--has-face-p "a | b" 'md-render-italic))
        (should (equal source (md-render-reconstruct (point-min) (point-max))))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))
    (with-temp-buffer
      (insert header "*a | b*\n" complete "---|---\n")
      (should-not (md-parse-inline 'elisp)))))

(ert-deftest md-mode-paragraph-footnote-indentation ()
  "Measure the first line from the text and continuations from the marker."
  (dolist (parser '(regexp elisp))
    (dolist (marker '("[^10]: " "[^100]: " "[^note]: " "[^n]:    " "[^n]:\t"))
      (with-temp-buffer
        (insert "See " (substring marker 0 (string-search ":" marker)) ".\n\n"
                marker "see *this* and [that](/u)\n\n    *continued*\n\n"
                "        *code*\n\n-     *also code*\n")
        (let ((spans (seq-sort-by #'cadr #'< (md-parse-inline parser))))
          (should (equal (mapcar #'car spans) '(em link em)))
          (should (equal (nth 5 (cadr spans)) "/u"))
          (should (equal (mapcar (lambda (span)
                                   (buffer-substring (nth 2 span) (nth 3 span)))
                                 spans)
                         '("this" "that" "continued"))))
        (let ((source (buffer-string)))
          (md-mode)
          (setq-local md-render-block-parser parser md-mode-inline-parser 'elisp)
          (md-mode-render)
          (should (md-mode-tests--has-face-p "this" 'md-render-italic))
          (goto-char (point-min))
          (search-forward "that")
          (should (equal "/u" (md-render-link-url-at-point (1- (point)))))
          (should (equal source (md-render-reconstruct (point-min) (point-max))))
          (md-mode-show-source)
          (should (equal source (buffer-string))))))))

(ert-deftest md-mode-footnote-continuation ()
  "Distinguish empty lines, container padding and lazily wrapped text."
  (dolist (prefix '("> " "  " ""))
    (with-temp-buffer
      (insert (pcase prefix ("> " "> ") ("  " "- ") (_ ""))
              "see[^n]\n" prefix "[^n]:*first\n" prefix "next*\n"
              prefix "\n" prefix "    **second**\n")
      (let ((spans (md-parse-inline 'elisp)))
        (should (assq 'em spans))
        (should (eq (not (assq 'strong spans)) (not (string-empty-p prefix)))))))
  (with-temp-buffer
    (insert "See[^n]\n\n  [^n]:\n\n    *visible*\n\n        *code*\n")
    (pcase-let ((`((em ,_ ,left ,right ,_)) (md-parse-inline 'elisp)))
      (should (equal "visible" (buffer-substring left right))))))

(ert-deftest md-mode-footnote-reference-contexts ()
  "Recognize real references and ignore protected text or regular links."
  (with-temp-buffer
    (insert "`[^code]` \\[^escaped] [^link](/url) [^ref][r] [^missing]\n"
            "![^b] and [^A], again[^B].\n\n"
            "~~~\n[^fenced]\n~~~\n\n"
            "[r]: /other\n\n[^a]: *first*\n[^B]:second\n[^b]: duplicate\n"
            "[^code]: code\n[^escaped]: escaped\n[^link]: link\n"
            "[^ref]: ref\n[^fenced]: fenced\n[^unused]: *draft*\n")
    (let* ((document (md-parse-block-document))
           (notes (plist-get document :footnotes))
           (spans (md-parse-inline 'elisp)))
      (should (equal (mapcar (lambda (note) (plist-get note :number)) notes)
                     '(2 1 nil nil nil nil nil nil nil)))
      (should (= 2 (length (plist-get (cadr notes) :uses))))
      (should (equal (mapcar #'car spans) '(link link em)))
      (should (equal (mapcar (lambda (span) (nth 5 span)) spans)
                     '("/url" "/other" nil)))
      (should (equal (buffer-substring (nth 2 (car (last spans)))
                                       (nth 3 (car (last spans))))
                     "first"))))
  (with-temp-buffer
    (insert "[^two words]\n\n[^two words]: /url\n")
    (should (equal (nth 5 (car (md-parse-inline 'elisp))) "/url"))))

(ert-deftest md-mode-footnote-preview-navigation ()
  "Follow numbered references across a rewritten grid and restore source."
  (let ((source (concat "> Read\n> this[^long] then[^a], again[^long].\n\n"
                        "A|B\n-|-\ncell[^long]|value\n\n"
                        "[^a]: second\n[^long]: **first**\n[^unused]: draft\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
      (md-mode-render)
      (let ((ref (text-property-any (point-min) (point-max)
                                    'md-render-note-reference 1))
            (def (text-property-any (point-min) (point-max)
                                    'md-render-note-definition 1)))
        (should (equal "[1]" (get-text-property ref 'display)))
        (should (equal "[1]" (get-text-property def 'display)))
        (should (md-mode-tests--has-face-p "first" 'md-render-bold))
        (goto-char ref)
        (call-interactively (key-binding (kbd "RET")))
        (should (= (point) def))
        (call-interactively (key-binding (kbd "RET")))
        (should (= (point) ref))
        (search-forward "cell")
        (should (looking-at-p (rx "[1]")))
        (should (equal 1 (get-text-property (point) 'md-render-note-reference)))
        (call-interactively (key-binding (kbd "RET")))
        (should (= (point) def))
        (search-forward "[^unused]")
        (should-not (get-text-property (1- (point)) 'display)))
      (should (equal source (md-render-reconstruct (point-min) (point-max))))
      (md-mode-show-source)
      (should (equal source (buffer-string)))
      (should-not (text-property-any (point-min) (point-max)
                                     'md-render-note-reference 1)))))

(ert-deftest md-mode-footnote-fence-navigation ()
  "Keep a marker on the opening fence separate from the copy button."
  (let ((source "Use[^n].

[^n]: ~~~
    hello
    ~~~
"))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
      (md-mode-render)
      (goto-char (text-property-any (point-min) (point-max)
                                    'md-render-note-reference 1))
      (call-interactively (key-binding (kbd "RET")))
      (should (equal 1 (get-text-property (point) 'md-render-note-definition)))
      (call-interactively (key-binding (kbd "RET")))
      (should (equal 1 (get-text-property (point) 'md-render-note-reference)))
      (search-forward "hello")
      (should (equal "hello" (md-render-source-block-at-point (1- (point)))))
      (should (equal source (md-render-reconstruct (point-min) (point-max))))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-mode-footnote-nested-duplicate ()
  "Use the first definition to close, keeping markers in source order."
  (with-temp-buffer
    (insert "[^m]:[^M]:*inside*[^m]\n\n[^m]: *later*\n")
    (let* ((doc (md-parse-block-document))
           (notes (plist-get doc :footnotes)))
      (should (equal (mapcar (lambda (note) (plist-get note :number)) notes)
                     '(nil 1 nil)))
      (should (= 6 (plist-get (cadr notes) :start)))
      (pcase-let ((`((em ,_ ,left ,right ,_)) (md-parse-inline 'elisp)))
        (should (equal "inside" (buffer-substring left right)))))))

(ert-deftest md-mode-footnote-deferred-resolution ()
  "Share the block scan and resolve notes once, only on demand."
  (with-temp-buffer
    (insert "See[^n].\n\n[^n]: *body*\n\n~~~\ncode\n~~~\n")
    (md-mode)
    (setq-local md-render-block-parser 'elisp)
    (let ((resolve (symbol-function 'md-parse-block--resolve-notes))
          (calls 0))
      (cl-letf (((symbol-function 'md-parse-block--resolve-notes)
                 (lambda (&rest args)
                   (cl-incf calls)
                   (apply resolve args))))
        (dotimes (i 2)
          (goto-char (point-min))
          (insert "x")
          (font-lock-ensure)
          (let ((fence (car (md-parse-block-fences))))
            (should (equal "code" (md-parse-block-body fence)))
            (should-not (md-parse-block-tables))
            (should (= i calls))
            (should (md-parse-inline 'elisp))
            (should (eq fence (car (plist-get (md-parse-block-document)
                                              :fences))))
            (should (= (1+ i) calls))))))))

(ert-deftest md-mode-footnote-cache-ignores-search-settings ()
  "Keep references inside autolinks inactive regardless of the first caller."
  (with-temp-buffer
    (insert "HTTPS://example.org/x[^n]z\n\n[^n]: *note*\n")
    (let ((case-fold-search nil))
      (md-parse-block-document))
    (should (equal '(link) (mapcar #'car (md-parse-inline 'elisp))))))

(ert-deftest md-mode-footnote-cache ()
  "Resolve notes again when a reference changes or becomes inaccessible."
  (with-temp-buffer
    (insert "x[^n]\n\n[^n]: *body*\n")
    (should (md-parse-inline 'elisp))
    (save-restriction
      (narrow-to-region 8 (point-max))
      (should-not (md-parse-inline 'elisp)))
    (should (md-parse-inline 'elisp))
    (goto-char 4)
    (delete-char 1)
    (insert "x")
    (should-not (md-parse-inline 'elisp))))

(ert-deftest md-mode-paragraph-cache-and-restriction ()
  "Invalidate logical text on source edits and restriction changes."
  (with-temp-buffer
    (insert "> [x](\n> u)\n")
    (goto-char 2)
    (let ((doc (md-parse-block-document)))
      (should (equal (md-parse-inline #'md-parse-block-fences)
                     '((link 3 4 5 7 "u") (link 10 10 10 12 "u"))))
      (should (= (point) 2))
      (should (eq doc (md-parse-block-document)))
      (save-restriction
        (narrow-to-region 1 7)
        (should-not (md-parse-inline 'elisp)))
      (should (equal "u" (nth 5 (car (md-parse-inline 'elisp)))))
      (goto-char 10)
      (insert "v")
      (should (equal "vu" (nth 5 (car (md-parse-inline 'elisp))))))))

(ert-deftest md-mode-empty-item-before-fence ()
  "Close an empty list item on a blank line before a fence."
  (with-temp-buffer
    (insert "-\n\n  ```\n  x\n  ```\n")
    (let ((node (car (md-parse-block-fences))))
      (should node)
      (should-not (plist-get node :parents))
      (should (equal (md-parse-block-body node) "x")))))

(ert-deftest md-mode-parsed-fence-preview ()
  "Protect code in containers and resume both previews after each panel."
  (let ((source (concat "- ```sh\n  ls\n  ````\n\n## Next\n\nThen [read](u).\n\n"
                        "~~~sh\n# literal\n~~~\n\n> ```\n> *raw*\n> ```\n\n"
                        "| a | b |\n|---|---|\n| c | d |\n")))
    (dolist (parser '(regexp elisp))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp
                    md-mode-inline-parser parser)
        (let ((md-render-render-functions nil)) (md-mode-render))
        (dolist (body '("ls" "# literal" "*raw*"))
          (goto-char (point-min))
          (search-forward body)
          (should (equal body (md-render-source-block-at-point (1- (point))))))
        (should (md-mode-tests--has-face-p "Next" 'md-render-header-2))
        (should (md-mode-tests--has-face-p "read" 'md-render-link))
        (should (text-property-not-all 1 (point-max) 'md-render-table-source nil))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-parsed-fence-editing ()
  "Use the same node for highlighting, navigation, selection and folding."
  (with-temp-buffer
    (insert "# First\n\n- > ~~~~sh\n  > # code\n  > ~~~\n  > ~~~~~\n\n# Next\n")
    (md-mode)
    (setq-local md-render-block-parser 'elisp)
    (font-lock-ensure)
    (should (md-mode-tests--has-face-p "~~~~sh" 'md-render-source-block-language))
    (should (md-mode-tests--has-face-p "# code" 'md-render-source-block))
    (should (md-mode--inside-fenced-block-p))
    (pcase-let ((`(,begin . ,end) (md-mode--fenced-block-bounds)))
      (goto-char begin)
      (should (equal (md-mode--fenced-block-fold-bounds)
                     (cons (pos-bol 2) end))))
    (goto-char (point-min))
    (md-mode-next-heading)
    (should (looking-at-p "# Next"))
    (should-not (md-mode--inside-fenced-block-p))))

(ert-deftest md-mode-parsed-fence-end-of-buffer ()
  "Guard the insertion point at the end of an unfinished fence."
  (dolist (source '("```sh" "~~~\nbody" "- ```\n  body\n" "> ~~~\n> code\n"))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp)
      (goto-char (point-max))
      (should (md-mode--inside-fenced-block-p))
      (should (equal (md-mode--fenced-block-bounds)
                     (cons (point-min) (point-max))))
      (should-error (md-mode-insert-heading) :type 'user-error)
      (should (equal (buffer-string) source))))
  (dolist (source '("~~~\nbody\n~~~" "```\ncode\n```\n" "> ~~~\n> code\noutside"))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp)
      (goto-char (point-max))
      (should-not (md-mode--inside-fenced-block-p))
      (should-not (md-mode--fenced-block-bounds)))))

(ert-deftest md-mode-parsed-fence-structural-edits ()
  "Refresh the implicit closer when a line joins or leaves a container."
  (dolist (prefix '("> " "  "))
    (with-temp-buffer
      (insert (if (equal prefix "> ") "> ~~~\n" "- ~~~\n")
              prefix "one\ntwo\n" prefix "~~~\n# after\n")
      (md-mode)
      (setq-local md-render-block-parser 'elisp)
      (font-lock-ensure)
      (goto-char (point-min))
      (forward-line 2)
      (let ((start (point)))
        (dolist (inside '(t nil t))
          (goto-char start)
          (if inside (insert prefix) (delete-char (length prefix)))
          (font-lock-ensure)
          (should (eq inside (md-mode--inside-fenced-block-p start)))
          (should (eq inside (and (nth 4 (syntax-ppss (+ start 2))) t)))
          (should (eq inside (and (md-mode-tests--has-face-p
                                   "two" 'md-render-source-block) t))))))))

(ert-deftest md-mode-parsed-fence-source-map ()
  "Strip container offsets and invalidate cached nodes after editing."
  (with-temp-buffer
    (insert "> 1.   ```sh extra\n>        x\n>      ```\n")
    (let* ((node (car (md-parse-block-fences)))
           (line (car (plist-get node :lines))))
      (should (equal '(quote 5) (plist-get node :parents)))
      (should (equal "sh" (plist-get node :language)))
      (should (equal "  x" (md-parse-block-body node)))
      (should (equal "  x" (buffer-substring (car line) (cadr line))))
      (goto-char (plist-get node :close))
      (delete-char 1)
      (should-not (plist-get (car (md-parse-block-fences)) :close)))))

(ert-deftest md-mode-parsed-heading-preview ()
  "Keep inline styles and navigate once per logical heading after rewrites."
  (let ((source (concat "# First ###\n\n- ## [Second](url) ##\n\n"
                        "> Third *part*\n> and `code`\n> ===\n\n"
                        "A|B\n-|-\nx|y\n\n### Last#")))
    (dolist (parser '(regexp elisp))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp md-mode-inline-parser parser)
        (md-mode-render)
        (should (equal (mapcar (lambda (entry)
                                 (list (plist-get entry :level)
                                       (plist-get entry :title)))
                               (md-mode--heading-entries))
                       '((1 "First") (2 "[Second](url)")
                         (1 "Third *part* and `code`") (3 "Last#"))))
        (should (md-mode-tests--has-face-p "Second" 'md-render-header-2))
        (should (eq 'md-render-link (car (md-mode-tests--face-at "Second"))))
        (should (equal "url" (md-render-link-url-at-point (1- (point)))))
        (should (md-mode-tests--has-face-p "part" 'md-render-italic))
        (should (eq 'md-render-inline-code
                    (car (md-mode-tests--face-at "code"))))
        (should (md-mode-tests--has-face-p "code" 'md-render-header-1))
        (should-not (md-mode-tests--has-face-p ">" 'md-render-header-1))
        (should-not (string-search "##" (buffer-string)))
        (should-not (string-search "===" (buffer-string)))
        (goto-char (point-min))
        (md-mode-next-heading 2)
        (should (looking-at-p "Third"))
        (md-mode-next-heading)
        (should (looking-at-p "Last#"))
        (md-mode-previous-heading)
        (should (looking-at-p "Third"))
        (should (equal source (md-render-reconstruct (point-min) (point-max))))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-parsed-heading-boundaries ()
  "Separate headings from literal hashes, protected blocks and rules."
  (let ((source (concat "    # indented\n\n<div>\n# html\n---\n</div>\n\n"
                        "####### seven\n\n#no-space\n\n# hash \\###\n"
                        "## ###\n\n> - - -\n\n* * *\n\n    ___\n\n"
                        "Title\n---\n\n---")))
    (dolist (parser '(regexp elisp))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp md-mode-inline-parser parser)
        (md-mode-render)
        (should (equal (mapcar (lambda (entry) (plist-get entry :title))
                               (md-mode--heading-entries))
                       '("hash \\###" "" "Title")))
        (should (string-prefix-p "    # indented\n\n<div>\n# html\n---\n</div>"
                                 (buffer-string)))
        (should (string-search "####### seven" (buffer-string)))
        (goto-char (point-min))
        (search-forward "---")
        (should-not (get-text-property (1- (point)) 'display))
        (dolist (marker '("- - -" "* * *" "___" "---"))
          (search-forward marker)
          (let ((display (get-text-property (1- (point)) 'display)))
            (pcase marker
              ("___" (should-not display))
              ("- - -" (should (equal display "            ")))
              (_ (should (equal display "            \n"))))))
        (should (equal source (md-render-reconstruct (point-min) (point-max))))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-parsed-heading-after-empty-task ()
  "End an empty task before an unindented Setext heading."
  (let ((source "- [ ] \nTitle\n---\n"))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp)
      (md-mode-render)
      (should (md-mode-tests--has-face-p "Title" 'md-render-header-2))
      (should (equal (buffer-string) "- [ ] \nTitle\n"))
      (should (equal source (md-render-reconstruct (point-min) (point-max)))))))

(ert-deftest md-mode-parsed-heading-after-definitions ()
  "Leave definitions outside the title and preserve indented heading source."
  (let ((source "  ## First\n\n[r]: /url\nTitle [link][r]\n--\n"))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
      (md-mode-render)
      (should (string-prefix-p "First\n\n[r]: /url\nTitle" (buffer-string)))
      (should-not (md-mode-tests--has-face-p "/url" 'md-render-header-2))
      (should (md-mode-tests--has-face-p "link" 'md-render-header-2))
      (should (equal "/url" (md-render-link-url-at-point (1- (point)))))
      (should (equal source (md-render-reconstruct (point-min) (point-max))))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-mode-restore-indented-heading ()
  "Retain leading spaces when restoring heading markup."
  (let ((source "  ## Title\n\n    # example\n"))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (md-mode-render)
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-mode-parsed-fence-boundaries ()
  "Preserve empty, adjacent, unclosed and false fences on a round trip."
  (dolist (source '("~~~\n~~~\n```\n```" "```\n\n```\n"
                    "~~~\n```\n# raw\n~~~\n" "> ~~~\n> *code*\n# After\n"
                    "    ```\n    raw\n    ```\n" "```code``` then *em*\n"
                    "<pre>\n~~~\n</pre>\n\n# After\n"))
    (with-temp-buffer
      (insert source)
      (setq-local md-render-block-parser 'elisp)
      (md-render-replace-markup :render-images nil :highlight-blocks nil)
      (should (equal source (md-render-reconstruct (point-min) (point-max)))))))

(ert-deftest md-mode-styles-fenced-code-blocks ()
  (with-temp-buffer
    (insert "```elisp\n(message \"**not bold**\")\n| A | B |\n|---|---|\n```\n")
    (md-mode)
    (font-lock-ensure)
    (should (md-mode-tests--has-face-p "```elisp"
                                      'md-render-source-block-language))
    (should (md-mode-tests--has-face-p "(message" 'md-render-source-block))
    (should-not (md-mode-tests--has-face-p "not bold" 'md-render-bold))
    (md-mode-tests--face-at "| A")
    (should-not (get-text-property (- (point) 3) 'display))))

(ert-deftest md-mode-syntax-propertize-respects-start ()
  (with-temp-buffer
    (insert "```text\nfirst\n```\n\n```text\nsecond\n```\n")
    (md-mode)
    (goto-char (point-min))
    (search-forward "```text")
    (let ((first-fence (match-beginning 0)))
      (search-forward "```text")
      (let ((start (match-beginning 0)))
        (remove-text-properties
         (point-min) start '(syntax-table nil syntax-multiline nil))
        (md-mode--syntax-propertize start (point-max))
        (should-not (get-text-property first-fence 'syntax-table))
        (should (get-text-property start 'syntax-table))))))

(ert-deftest md-mode-styles-tables-without-replacing-source-display ()
  (with-temp-buffer
    (let ((md-mode-auto-align-tables nil)
          (source
           "| Name | Description |\n|---|---|\n| A | Longer |\n\nprose | text\n"))
      (insert source)
      (md-mode)
      (font-lock-ensure)
      (should (equal (buffer-string) source)))
    (should (md-mode-tests--has-face-p "Name" 'md-render-table-header))
    (search-backward "Name")
    (should (eq (car (get-text-property (point) 'face)) 'fixed-pitch))
    (goto-char (point-min))
    (should-not (text-property-not-all
                 (point-min) (point-max) 'display nil))
    (search-forward "prose |")
    (should-not (get-text-property (1- (point)) 'display))
    (md-mode-tests--face-at "Name")
    (call-interactively (key-binding (kbd "TAB")))
    (should (looking-at "Description"))
    (should-not (string-match-p "+" (buffer-string)))
    (should (string-match-p "| A +| Longer +|" (buffer-string)))
    (font-lock-ensure)
    (should-not (text-property-not-all
                 (point-min) (point-max) 'display nil))))

(ert-deftest md-mode-clip-wide-tables-option ()
  ;; Wide rows are scrollable by default in both views: `truncate-lines'
  ;; on, no overflow overlays.  Enabling the clip restores the
  ;; fringe-dot truncation.
  (let ((md-mode-clip-wide-tables nil))
    (with-temp-buffer
      (insert "| A | B |\n|---|---|\n| x | y |\n")
      (md-mode)
      (should truncate-lines)
      (should-not (overlays-in (point-min) (point-max)))
      (md-mode-toggle-markup)
      (should truncate-lines)))
  (let ((md-mode-clip-wide-tables t))
    (with-temp-buffer
      (insert "| A | B |\n|---|---|\n| x | y |\n")
      (md-mode)
      (should-not truncate-lines))))

(ert-deftest md-mode-render-wrap-lines-defaults-to-horizontal-scroll ()
  (with-temp-buffer
    (insert "A long paragraph that remains a single rendered line.\n")
    (md-mode)
    (md-mode-render)
    (should-not md-render-wrap-lines)
    (should truncate-lines)))

(ert-deftest md-mode-visual-line-mode-wraps-edit-view ()
  (let ((md-mode-clip-wide-tables nil))
    (with-temp-buffer
      (insert (concat "A long source paragraph that should wrap in edit view.\n"
                      "| A | B |\n"
                      "|---|---|\n"
                      "| x | y |\n"))
      (md-mode)
      (visual-line-mode 1)
      (should visual-line-mode)
      (should-not truncate-lines)
      ;; The real jit-lock/table refresh must not undo Visual Line mode.
      (md-mode--truncate-tables-in-region (point-min) (point-max))
      (should-not truncate-lines)
      (md-mode--truncate-tables-in-buffer)
      (should-not truncate-lines)
      (visual-line-mode -1)
      (should-not visual-line-mode)
      (should truncate-lines))))

(ert-deftest md-mode-visual-line-mode-wraps-edit-screen-lines ()
  (let ((md-mode-clip-wide-tables nil))
    (save-window-excursion
      (with-temp-buffer
        (let ((window (selected-window)))
          (set-window-buffer window (current-buffer))
          (insert (concat "A source paragraph "
                          (mapconcat #'identity (make-list 200 "word") " ")
                          "\n"))
          (md-mode)
          (visual-line-mode 1)
          (set-window-start window (point-min))
          (should (> (count-screen-lines (point-min) (point-max)
                                         nil window)
                     1)))))))

(ert-deftest md-mode-rendered-visual-line-toggle-restores-current-source-policy ()
  (let ((md-render-wrap-lines nil)
        (md-mode-clip-wide-tables nil)
        (word-wrap nil)
        (truncate-partial-width-windows t))
    (with-temp-buffer
      (insert "A source paragraph whose view policy changes.\n")
      (md-mode)
      (visual-line-mode 1)
      (should visual-line-mode)
      (should word-wrap)
      (md-mode-render)
      (visual-line-mode -1)
      (should-not visual-line-mode)
      (md-mode-show-source)
      (should-not visual-line-mode)
      (should-not word-wrap)
      (should truncate-partial-width-windows))))

(ert-deftest md-mode-render-wrap-lines-wraps-rendered-buffer ()
  (let ((md-render-wrap-lines t)
        (md-mode-clip-wide-tables nil))
    (with-temp-buffer
      (let ((partial-width truncate-partial-width-windows))
        (insert "A long paragraph that should wrap in the rendered view.\n")
        (md-mode)
        (md-mode-render)
        (should md-mode--rendered-p)
        (should-not truncate-lines)
        (should word-wrap)
        (should-not truncate-partial-width-windows)
        ;; The jit-lock refresh must not undo the rendered-view setting.
        (md-mode--truncate-tables-in-region (point-min) (point-max))
        (should-not truncate-lines)
        (md-mode-show-source)
        (should-not md-mode--rendered-p)
        (should-not word-wrap)
        (should (equal truncate-partial-width-windows partial-width))
        (should (equal (buffer-string)
                       "A long paragraph that should wrap in the rendered view.\n"))))))

(ert-deftest md-mode-render-wrap-lines-wraps-screen-lines ()
  (let ((md-render-wrap-lines t))
    (save-window-excursion
      (with-temp-buffer
        (let ((window (selected-window)))
          (set-window-buffer window (current-buffer))
          (insert (concat "A rendered paragraph "
                          (mapconcat #'identity (make-list 200 "word") " ")
                          "\n"))
          (md-mode)
          (md-mode-render)
          (set-window-start window (point-min))
          (should (> (count-screen-lines (point-min) (point-max)
                                         nil window)
                     1)))))))

(ert-deftest md-mode-render-visual-line-mode-survives-table-refresh ()
  (let ((md-render-wrap-lines nil)
        (md-mode-clip-wide-tables nil))
    (with-temp-buffer
      (insert "- A long list item that should wrap with Visual Line mode.\n")
      (md-mode)
      (md-mode-render)
      (visual-line-mode 1)
      (md-mode--truncate-tables-in-region (point-min) (point-max))
      (should-not truncate-lines)
      (should word-wrap)
      (should (equal (get-text-property (point-min) 'wrap-prefix) "  "))
      (visual-line-mode -1)
      (should truncate-lines)
      (should-not (get-text-property (point-min) 'wrap-prefix)))))

(ert-deftest md-mode-render-wrap-lines-indents-list-and-heading-continuations ()
  (let ((md-render-wrap-lines t))
    (with-temp-buffer
      (insert (concat "# A heading whose continuation keeps heading context.\n"
                      "## A level two heading keeps its own context too.\n"
                      "- A bullet whose continuation aligns with its text.\n"
                      "12. An ordered item whose continuation aligns too.\n"))
      (md-mode)
      (md-mode-render)
      (goto-char (point-min))
      (let ((prefix (get-text-property (point) 'wrap-prefix)))
        (should (equal (substring-no-properties prefix) " "))
        (should (eq (get-text-property 0 'face prefix)
                    'md-render-header-1)))
      (forward-line 1)
      (let ((prefix (get-text-property (point) 'wrap-prefix)))
        (should (equal (substring-no-properties prefix) "  "))
        (should (eq (get-text-property 0 'face prefix)
                    'md-render-header-2)))
      (forward-line 1)
      (should (equal (get-text-property (point) 'wrap-prefix) "  "))
      (forward-line 1)
      (should (equal (get-text-property (point) 'wrap-prefix) "    ")))))

(ert-deftest md-mode-creates-standard-table ()
  (with-temp-buffer
    (md-mode)
    (md-mode-insert-table 3 2)
    (should
     (equal (buffer-string)
            (concat "|   |   |   |\n"
                    "|---|---|---|\n"
                    "|   |   |   |\n"
                    "|   |   |   |")))
    (should (= (line-number-at-pos) 1))
    (should (= (current-column) 2))))

(ert-deftest md-mode-rejects-invalid-table-creation ()
  (with-temp-buffer
    (md-mode)
    (should-error (md-mode-insert-table 0 2) :type 'user-error)
    (should-error (md-mode-insert-table 2 0) :type 'user-error)
    (should-error (md-mode-insert-table "2" 2) :type 'user-error)
    (insert "# Rendered\n")
    (md-mode-render)
    (should-error (md-mode-insert-table 2 2) :type 'user-error))
  (with-temp-buffer
    (insert "```text\ninside\n```\n")
    (md-mode)
    (goto-char (point-min))
    (forward-line 1)
    (should-error (md-mode-insert-table 2 2) :type 'user-error)))

(ert-deftest md-mode-prompts-for-table-size-once ()
  (with-temp-buffer
    (md-mode)
    (cl-letf (((symbol-function 'read-string)
               (lambda (&rest _) "2 x 1")))
      (call-interactively #'md-mode-insert-table))
    (should
     (equal (buffer-string)
            (concat "|   |   |\n"
                    "|---|---|\n"
                    "|   |   |")))))

(ert-deftest md-mode-deletes-whole-table-only ()
  (with-temp-buffer
    (insert (concat "Before\n\n"
                    "| A | B |\n"
                    "|---|---|\n"
                    "| 1 | 2 |\n"
                    "\nAfter\n"))
    (md-mode)
    (goto-char (point-min))
    (search-forward "A")
    (md-mode-delete-table)
    (should (equal (buffer-string) "Before\n\n\nAfter\n"))))

(ert-deftest md-mode-rejects-invalid-table-deletion ()
  (with-temp-buffer
    (insert "| A | B |\n| 1 | 2 |\n")
    (md-mode)
    (should-error (md-mode-delete-table) :type 'user-error))
  (with-temp-buffer
    (insert "| A | B |\n|---|---|\n")
    (md-mode)
    (md-mode-render)
    (should-error (md-mode-delete-table) :type 'user-error)))

(ert-deftest md-mode-table-command-creates-or-aligns ()
  (with-temp-buffer
    (md-mode)
    (should (eq (key-binding (kbd "C-c |")) #'md-mode-table))
    (cl-letf (((symbol-function 'read-string)
               (lambda (&rest _) "2 x 1")))
      (md-mode-table))
    (should (equal (buffer-string)
                   "|   |   |\n|---|---|\n|   |   |")))
  (with-temp-buffer
    (let ((md-mode-auto-align-tables nil))
      (insert "| Name | Use |\n|---|---|\n| A | Longer text |\n")
      (md-mode))
    (goto-char (point-min))
    (md-mode-table)
    (should
     (equal (buffer-string)
            (concat "| Name | Use         |\n"
                    "|------|-------------|\n"
                    "| A    | Longer text |\n")))))

(ert-deftest md-mode-table-lifecycle-preserves-context ()
  (with-temp-buffer
    (insert "Before\n  \nAfter\n")
    (md-mode)
    (goto-char (point-min))
    (forward-line 1)
    (md-mode-insert-table 2 1)
    (should
     (equal (buffer-string)
            (concat "Before\n"
                    "  |   |   |\n"
                    "  |---|---|\n"
                    "  |   |   |\n"
                    "After\n"))))
  (with-temp-buffer
    (insert "Before")
    (md-mode)
    (goto-char (point-max))
    (md-mode-insert-table 1 1)
    (should
     (equal (buffer-string)
            "Before\n|   |\n|---|\n|   |"))))

(ert-deftest md-mode-table-deletion-is-undoable ()
  (with-temp-buffer
    (insert "| A |\n|---|\n| 1 |\n")
    (md-mode)
    (buffer-enable-undo)
    (goto-char (point-min))
    (setq buffer-undo-list nil)
    (md-mode-delete-table)
    (undo-boundary)
    (undo)
    (should (equal (buffer-string) "| A |\n|---|\n| 1 |\n"))))

(ert-deftest md-mode-moves-table-rows-and-columns ()
  (with-temp-buffer
    (let ((md-mode-auto-align-tables nil))
      (insert (concat "| A | B | C |\n"
                      "|---|---|---|\n"
                      "| 1 | 2 | 3 |\n"
                      "| 4 | 5 | 6 |\n"))
      (md-mode))
    (goto-char (point-min))
    (search-forward "B")
    (md-mode-demote-heading)
    (should
     (equal (buffer-string)
            (concat "| A | C | B |\n"
                    "|---|---|---|\n"
                    "| 1 | 3 | 2 |\n"
                    "| 4 | 6 | 5 |\n"))))
  (with-temp-buffer
    (let ((md-mode-auto-align-tables nil))
      (insert (concat "| A | B |\n|---|---|\n"
                      "| 1 | 2 |\n| 3 | 4 |\n"))
      (md-mode))
    (goto-char (point-min))
    (forward-line 2)
    (md-mode-move-down)
    (should
     (equal (buffer-string)
            (concat "| A | B |\n|---|---|\n"
                    "| 3 | 4 |\n| 1 | 2 |\n")))))

(ert-deftest md-mode-inserts-and-deletes-table-rows-and-columns ()
  (with-temp-buffer
    (let ((md-mode-auto-align-tables nil))
      (insert "| A | B |\n|---|---|\n| 1 | 2 |\n")
      (md-mode))
    (goto-char (point-min))
    (search-forward "A")
    (md-mode-insert-table-column)
    (should (= (length (md-mode--table-row-cells)) 3))
    (md-mode-delete-table-column)
    (should (equal (buffer-string)
                   "| A | B |\n|---|---|\n| 1 | 2 |\n"))
    (forward-line 2)
    (md-mode-insert-table-row)
    (should (= (length (md-mode--table-rows
                        (nth 0 (md-mode--table-bounds))
                        (nth 1 (md-mode--table-bounds))))
               4))
    (md-mode-delete-table-row)
    (should (equal (buffer-string)
                   "| A | B |\n|---|---|\n| 1 | 2 |\n"))))

(ert-deftest md-mode-tables-do-not-load-org-table ()
  (should-not (featurep 'org-table)))

(ert-deftest md-mode-aligns-markdown-table-syntax ()
  (with-temp-buffer
    (let ((md-mode-auto-align-tables nil))
      (insert (concat "| Key | Alignment | Value |\n"
                      "| :--- | :---: | ---: |\n"
                      "| 0 | x \\| y | 12 |\n"))
      (md-mode))
    (md-mode-align-tables)
    (should
     (equal (buffer-string)
            (concat "| Key | Alignment | Value |\n"
                    "|:----|:---------:|------:|\n"
                    "| 0   |  x \\| y   |    12 |\n")))
    (font-lock-ensure)
    (goto-char (point-min))
    (search-forward "\\|")
    (should-not (get-text-property (1- (point)) 'display))))

(ert-deftest md-mode-table-separator-remains-raw-markdown ()
  (with-temp-buffer
    (insert "| Name | Width | Key Changes |\n|---|---|---|\n| Max | 1584px | Carbon max grid |\n")
    (md-mode)
    (font-lock-ensure)
    (goto-char (point-min))
    (forward-line 1)
    (re-search-forward "-+")
    (should (equal (match-string-no-properties 0) "---"))
    (should-not (get-text-property (match-beginning 0) 'display))))

(ert-deftest md-mode-truncates-wide-table-without-changing-source ()
  ;; With `md-mode-clip-wide-tables' enabled, wide rows get a
  ;; fringe-dots overflow overlay while the source stays untouched.
  (save-window-excursion
    (let ((buffer (generate-new-buffer " *md-mode-wide-table*"))
          (md-mode-clip-wide-tables t))
      (unwind-protect
          (progn
            (set-window-buffer (selected-window) buffer)
            (with-current-buffer buffer
              (let* ((md-mode-auto-align-tables nil)
                     (width (md-render--window-columns (selected-window)))
                     (source
                      (concat "| Name | Description |\n"
                              "|---|---|\n"
                              "| A | "
                              (make-string (+ width 20) ?x)
                              " |\n")))
                (insert source)
                (setq-local truncate-lines nil)
                (md-mode)
                (font-lock-ensure)
                (let (overflow)
                  (dolist (overlay (overlays-in (point-min) (point-max)))
                    (when (eq (overlay-get overlay 'category)
                              'md-mode-table-overflow)
                      (setq overflow overlay)))
                  (should overflow)
                  (should (eq (overlay-get overflow 'window)
                              (selected-window)))
                  (should (overlay-get overflow 'invisible))
                  (should (equal (buffer-string) source))))))
        (kill-buffer buffer)))))

(ert-deftest md-mode-preserves-unaligned-tables-on-open-by-default ()
  (with-temp-buffer
    (let ((source
           "| Level | Treatment | Use |\n|---|---|---|\n| 0 | No shadow | Default |\n"))
      (insert source)
      (set-buffer-modified-p nil)
      (md-mode)
      (font-lock-ensure)
      (should-not (buffer-modified-p))
      (should (equal (buffer-string) source))
      (should-not (text-property-not-all
                   (point-min) (point-max) 'display nil)))))

(ert-deftest md-mode-auto-aligns-tables-on-open-when-enabled ()
  (with-temp-buffer
    (insert "| Level | Treatment | Use |\n|---|---|---|\n| 0 | No shadow | Default |\n")
    (set-buffer-modified-p nil)
    (let ((md-mode-auto-align-tables t))
      (md-mode))
    (should-not (buffer-modified-p))
    (should
     (equal (buffer-string)
            (concat "| Level | Treatment | Use     |\n"
                    "|-------|-----------|---------|\n"
                    "| 0     | No shadow | Default |\n")))))

(ert-deftest md-mode-aligning-does-not-leak-syntax-markers ()
  (with-temp-buffer
    (let ((md-mode-auto-align-tables nil))
      (insert "| A | B |\n|---|---|\n| x | y |\n")
      (md-mode))
    (md-mode-align-tables)
    (internal--syntax-propertize (point-max))
    (let ((position (and syntax-ppss-wide (caar syntax-ppss-wide))))
      (should-not (and (markerp position)
                       (null (marker-buffer position)))))))

(ert-deftest md-mode-render-round-trips-source ()
  (with-temp-buffer
    (insert md-mode-tests--source)
    (md-mode)
    (set-buffer-modified-p nil)
    (md-mode-render)
    (should md-mode--rendered-p)
    (should buffer-read-only)
    (should-not (equal (buffer-string) md-mode-tests--source))
    (md-mode-show-source)
    (should-not md-mode--rendered-p)
    (should-not buffer-read-only)
    (should-not (buffer-modified-p))
    (should (equal (buffer-string) md-mode-tests--source))))

(ert-deftest md-mode-render-round-trips-overlapping-markup ()
  "Reconstruct source before the snapshot can mask a renderer failure."
  (dolist (parser '(regexp elisp))
    (dolist (source '("[![Build](https://x.io/b.svg)](https://x.io/ci)\n"
                      "* Use `*.sln` files\n"
                      "    # Not a heading\n"
                      "```\n\n```\n"
                      "<kbd>[</kbd>\n\n```elisp\nx\n```\n\n[ref](dest)\n"
                      "```text {linenos}\nx\n```\n\n## Title\n\n```text\ny\n```\n"))
      (ert-info ((format "Parser %s, input %S" parser source))
        (with-temp-buffer
          (insert source)
          (md-mode)
          (setq-local md-mode-inline-parser parser)
          (set-buffer-modified-p nil)
          (md-mode-render)
          (when (string-prefix-p "[![Build]" source)
            ;; Image rendering must run to reproduce the original loss.
            (should-not (string-search "![Build]" (buffer-string))))
          (should (equal source (md-render-reconstruct (point-min) (point-max))))
          (md-mode-show-source)
          (should (equal source (buffer-string)))
          (should-not (buffer-modified-p)))))))

(ert-deftest md-mode-render-respects-code-and-link-boundaries ()
  "Keep literal punctuation separate from later links and emphasis."
  (with-temp-buffer
    (insert "* Use `*.sln` files\n\n<kbd>[</kbd>\n\n[read\nmore](dest)\n")
    (md-mode)
    (setq-local md-mode-inline-parser 'regexp)
    (md-mode-render)
    (should (equal (buffer-string)
                   "* Use *.sln files\n\n<kbd>[</kbd>\n\nread\nmore\n"))
    (goto-char (point-min))
    (search-forward "read")
    (should (equal (md-render-link-url-at-point) "dest"))))

(ert-deftest md-mode-render-replacement-spans-partial-source-runs ()
  "Store both touched runs just once across a second replacement."
  (with-temp-buffer
    (insert (propertize "abc" 'md-render-source "*abc*") " and "
            (propertize "def" 'md-render-source "**def**"))
    (md-render--replace-markup 2 11 "X")
    (should (equal (buffer-string) "aXf"))
    (should (equal (md-render-reconstruct (point-min) (point-max))
                   "*abc* and **def**"))))

(ert-deftest md-mode-render-restores-snapshot-after-bad-reconstruction ()
  "Warn and recover exact text even when source mapping fails."
  (dolist (bad-source '("" "duplicate duplicate" 42))
    (with-temp-buffer
      (let ((source "# Title\n\nHello λ") warned)
        (insert source)
        (md-mode)
        (set-buffer-modified-p nil)
        (md-mode-render)
        (goto-char (point-min))
        (with-silent-modifications
          (put-text-property (point-min) (point-max)
                             'md-render-source bad-source))
        (cl-letf (((symbol-function 'display-warning)
                   (lambda (type &rest _) (setq warned type))))
          (md-mode-show-source))
        (should (eq warned 'md-mode))
        (should (equal (buffer-string) source))
        (should-not md-mode--source-snapshot)
        (should-not (buffer-modified-p))))))

(ert-deftest md-mode-render-rolls-back-on-error ()
  "Keep unsaved edits and point when a renderer fails midway."
  (with-temp-buffer
    (insert md-mode-tests--source)
    (md-mode)
    (goto-char 5)
    (cl-letf (((symbol-function 'md-render-replace-markup)
               (lambda (&rest _) (erase-buffer) (error "Render failed"))))
      (should-error (md-mode-render)))
    (should (equal (buffer-string) md-mode-tests--source))
    (should (buffer-modified-p))
    (should (= (point) 5))
    (should-not buffer-read-only)
    (should-not md-mode--source-snapshot)
    (should-not md-mode--rendered-p)))

(ert-deftest md-mode-save-recovers-unsaved-source-from-preview ()
  "Write the latest edits even if the preview loses source properties."
  (let ((file (make-temp-file "md-mode-snapshot-" nil ".md"))
        (source "# Unsaved edits\n"))
    (unwind-protect
        (with-temp-buffer
          (set-visited-file-name file)
          (md-mode)
          (insert source)
          (md-mode-render)
          (with-silent-modifications
            (remove-text-properties (point-min) (point-max)
                                    '(md-render-source nil)))
          (cl-letf (((symbol-function 'display-warning) #'ignore))
            (basic-save-buffer))
          (should md-mode--rendered-p)
          (should-not (buffer-modified-p))
          (should (equal source (with-temp-buffer
                                  (insert-file-contents file)
                                  (buffer-string))))
          (md-mode-show-source)
          (should (equal source (buffer-string))))
      (delete-file file))))

(ert-deftest md-mode-render-embeds-table-as-one-widget-with-body-text ()
  (with-temp-buffer
    (let ((source (concat "Before.\n\n"
                          "| Name | Value |\n"
                          "| --- | --- |\n"
                          "| A | B |\n\n"
                          "After.\n")))
      (insert source)
      (md-mode)
      (md-mode-render)
      (should (string-match-p "Before\\." (buffer-string)))
      (should (string-match-p "After\\." (buffer-string)))
      (should (string-match-p (rx line-start "┌") (buffer-string)))
      (should (string-match-p (rx "┘" line-end) (buffer-string)))
      (should (= (length md-mode--table-widgets) 1))
      (let* ((widget (car md-mode--table-widgets))
             (from (widget-get widget :from))
             (to (widget-get widget :to)))
        (should (eq (widget-type widget) 'md-render-table-widget))
        (should (eq (widget-get widget :keymap) widget-keymap))
        (should (markerp from))
        (should (markerp to))
        (should (< from to))
        (should (equal (get-text-property from 'md-render-source)
                       (widget-get widget :value))))
      (md-mode-show-source)
      (should-not md-mode--table-widgets)
      (should (equal (buffer-string) source)))))

(ert-deftest md-mode-table-measurement-excludes-window-decoration ()
  (with-temp-buffer
    (insert "Existing text\n")
    (let ((original (buffer-string))
          (position (point)))
      (cl-letf (((symbol-function 'window-buffer)
                 (lambda (_) (current-buffer)))
                ((symbol-function 'window-text-pixel-size)
                 (lambda (_window from to &rest _args)
                   (cons (+ (if display-line-numbers 28 0)
                            (* 7 (- to from)))
                         14))))
        (dolist (numbers '(nil t relative visual))
          (setq-local display-line-numbers numbers)
          (should (= (md-render--table-measure-string
                      " " (selected-window)) 7))
          (should (= (md-render--table-measure-string
                      "MMMM" (selected-window)) 28))
          (should (eq display-line-numbers numbers))))
      (should (equal (buffer-string) original))
      (should (= (point) position)))))

(ert-deftest md-mode-table-measurement-preserves-tab-stops ()
  (with-temp-buffer
    (let ((tab-width 8))
      (cl-letf (((symbol-function 'window-buffer)
                 (lambda (_) (current-buffer)))
                ((symbol-function 'window-text-pixel-size)
                 (lambda (_window from to &rest _args)
                   (cl-loop with columns = 0
                            for char across
                            (buffer-substring-no-properties from to)
                            do (setq columns
                                     (+ columns
                                        (if (eq char ?\t)
                                            (- tab-width (% columns tab-width))
                                          1)))
                            finally return
                            (cons (+ (if display-line-numbers 28 0)
                                     (* 7 columns))
                                  14)))))
        (dolist (numbers '(nil t relative visual))
          (setq-local display-line-numbers numbers)
          (should (= (md-render--table-measure-string
                      "a\tb" (selected-window)) 63))
          (should (= (md-render--table-measure-string
                      "\t" (selected-window)) 56))
          (should (eq display-line-numbers numbers)))))))

(ert-deftest md-mode-table-measurement-restores-state-on-error ()
  (with-temp-buffer
    (insert "Existing text\n")
    (setq-local display-line-numbers 'relative)
    (set-buffer-modified-p nil)
    (let ((original (buffer-string))
          (position (point))
          (undo buffer-undo-list))
      (cl-letf (((symbol-function 'window-buffer)
                 (lambda (_) (current-buffer)))
                ((symbol-function 'window-text-pixel-size)
                 (lambda (&rest _) (error "Measurement failed"))))
        (should-error (md-render--table-measure-string
                       "a\tb" (selected-window))))
      (should (eq display-line-numbers 'relative))
      (should (equal (buffer-string) original))
      (should (= (point) position))
      (should-not (buffer-modified-p))
      (should (eq buffer-undo-list undo)))))

(defmacro md-mode-tests--with-table-pixel-mocks (&rest body)
  "Run BODY with deterministic table pixel measurement.
Mock font width as well as GUI detection so batch tests need no real fonts.
The mocked window fits more characters than these tests lay out, so the
pixel clamp, which is tested separately, stays out of their way."
  `(cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
             ((symbol-function 'window-font-width) (lambda (&rest _) 10))
             ((symbol-function 'md-render--window-columns)
              (lambda (&rest _) 1000))
             ((symbol-function 'md-render--table-char-pixel-width)
              (lambda (_) 10))
             ((symbol-function 'md-render--table-measure-string)
              (lambda (string _)
                (md-mode-tests--table-test-string-pixels string))))
     ,@body))

(ert-deftest md-mode-parsed-table-preview ()
  "Keep bare headers, alignment, cell styling and source across layout."
  (let ((source (concat "Title\n=====\n[first](/u) | second\n:---:|---:\n"
                        "`x\\|y` | *two* | ignored\nshort\n---\n")))
    (dolist (parser '(regexp elisp))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp md-mode-inline-parser parser)
        (md-mode-render)
        (should (md-mode-tests--has-face-p "Title" 'md-render-header-1))
        (should (md-mode-tests--has-face-p "first" 'md-render-table-header))
        (should (equal (md-render-link-url-at-point (1- (point))) "/u"))
        (should (md-mode-tests--has-face-p "second" 'md-render-table-header))
        (should-not (md-render-link-url-at-point (1- (point))))
        (should (md-mode-tests--has-face-p "two" 'md-render-italic))
        (should (md-mode-tests--has-face-p "x|y" 'md-render-inline-code))
        (should-not (string-search "ignored" (buffer-string)))
        (should (string-search "short" (buffer-string)))
        (pcase-let* ((`(,widget) md-mode--table-widgets)
                     (value (widget-get widget :value))
                     (table (md-render--parse-table value (selected-window))))
          (should (equal (alist-get :alignments table) '(center right)))
          (should (equal (cdr (car (last (alist-get :processed-rows table))))
                         '("short" "")))
          (md-mode-tests--with-table-pixel-mocks
           (dolist (width '(70 42))
             (let ((grid (md-render--table-widget-layout widget width)))
               (should (string-search "x|y" grid))
               (should-not (string-search "/u" grid))))))
        (md-mode--refresh-table-widget-layout t)
        (should (equal source (md-render-reconstruct (point-min) (point-max))))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-parsed-table-containers ()
  "Keep a nested table aligned after a panel without losing its prefixes."
  (let ((source "~~~\na|b\n-|-\n~~~\n- > a|b\n  > -|-\n  > c|d\n\nAfter"))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
      (pcase-let ((`(,table) (md-parse-block-tables)))
        (should (equal (plist-get table :parents) '(2 quote)))
        (should (= (length (plist-get table :rows)) 3)))
      (md-mode-render)
      (should (= (length md-mode--table-widgets) 1))
      (should (string-search "- > ┌" (buffer-string)))
      (should (string-search "\n  ┃ │ c │ d │" (buffer-string)))
      (should (equal source (md-render-reconstruct (point-min) (point-max))))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-mode-parsed-table-quote-faces ()
  "Keep styled bars on every line of a quoted grid and after resizing."
  (let ((source "> > a|b\n> > -|-\n> > x|y\n"))
    (dolist (widget '(nil t))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
        (if widget
            (progn (md-mode-render) (md-mode--refresh-table-widget-layout t))
          (md-render-replace-markup))
        (goto-char (point-min))
        (forward-line)
        (while (not (eobp))
          (should (looking-at-p "┃ ┃ "))
          (dolist (pos (list (point) (+ 2 (point))))
            (should (memq 'md-render-blockquote-bar
                          (ensure-list (get-text-property pos 'face)))))
          (forward-line))
        (should (equal source (md-render-reconstruct (point-min) (point-max))))))))

(ert-deftest md-mode-parsed-table-callout-faces ()
  "Reuse callout padding and extend the panel face across the whole grid."
  (let ((source "> [!NOTE]\n> | a | b |\n> |--|--|\n> | 1 | 2 |\n"))
    (dolist (parser '(regexp elisp))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser 'elisp md-mode-inline-parser parser)
        (cl-letf (((symbol-function 'md-render--callout-face)
                   (lambda (_) '((:background "#defdef" :extend t)
                                 md-render-callout))))
          (md-mode-render))
        (md-mode--refresh-table-widget-layout t)
        (goto-char (point-min))
        (search-forward "┌")
        (let ((padding (get-text-property (pos-bol) 'display)))
          (should (equal padding "  "))
          (forward-line)
          (dotimes (_ 4)
            (should (looking-at-p padding))
            (dolist (pos (list (point) (+ 2 (point)) (pos-eol)))
              (let ((faces (ensure-list (get-text-property pos 'face))))
                (should (memq 'md-render-callout faces))
                (should (member '(:background "#defdef" :extend t) faces))))
            (forward-line)))
        (should (equal source (md-render-reconstruct (point-min) (point-max))))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-parsed-table-autolink-pipes ()
  "Unescape pipes in cell autolinks only and preserve source positions."
  (let ((source (concat "www.x.com\\|\n\nA|B\n-|-\nwww.x.com\\| | *after*\n"
                        "https://x.io/a\\|b | <https://x.io/c\\|d>\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'elisp md-mode-inline-parser 'elisp)
      (dolist (parser '(elisp regexp))
        (let ((spans (md-parse-inline parser)))
          (should (equal (cl-loop for (kind _ _ _ _ url) in spans
                                  when (eq kind 'link) collect url)
                         '("http://www.x.com\\|" "http://www.x.com|"
                           "https://x.io/a|b" "https://x.io/c|d")))))
      (md-mode-render)
      (goto-char (point-min))
      (search-forward "www.x.com|")
      (should (equal "http://www.x.com|"
                     (md-render-link-url-at-point (1- (point)))))
      (should (md-mode-tests--has-face-p "after" 'md-render-italic))
      (should (equal source (md-render-reconstruct (point-min) (point-max))))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-mode-parsed-table-opt-in ()
  "Respect both the block parser choice and the table display option."
  (dolist (options '((regexp t) (elisp nil)))
    (with-temp-buffer
      (insert "a|b\n-|-\nc|d\n")
      (setq-local md-render-block-parser (car options)
                  md-render-prettify-tables (cadr options))
      (md-render-replace-markup)
      (should (equal (buffer-string) "a|b\n-|-\nc|d\n"))
      (should-not (text-property-not-all
                   (point-min) (point-max) 'md-render-table-source nil)))))

(ert-deftest md-mode-parsed-table-text-grid ()
  "Keep inline rewrites within cells, even when text looks like markup."
  (dolist (renderer '(nil md-render-elisp-inline))
    (with-temp-buffer
      (let ((source "a|b\n-|-\n*foo | bar*\n`x|y`\n-|-\n\nnext"))
        (insert source)
        (setq-local md-render-block-parser 'elisp)
        (md-render-replace-markup :inline-renderer renderer)
        (should (string-search "*foo" (buffer-string)))
        (should (string-search "bar*" (buffer-string)))
        (should (string-search "`x " (buffer-string)))
        (should (string-search " y` " (buffer-string)))
        (should (string-search "│ - " (buffer-string)))
        (should (equal source (md-render-reconstruct (point-min) (point-max))))))))

(ert-deftest md-mode-parsed-table-boundaries ()
  "Reject false tables and stop the table at an indented code block."
  (dolist (source '("|\n-|\n" "a|b\n|---|\n" "| a |\n| b |\n"
                    "> a|b\n-|-\n" "~~~\na|b\n-|-\n~~~\n"
                    "<div>\na|b\n-|-\n</div>\n"))
    (with-temp-buffer
      (insert source)
      (setq-local md-render-block-parser 'elisp)
      (should-not (md-render-tables-present-p))))
  (with-temp-buffer
    (insert "only\n:--:\nvalue\n    code\nmore\n")
    (setq-local md-render-block-parser 'elisp)
    (should (md-render-tables-present-p))
    (md-render-replace-markup)
    (should (string-suffix-p "\n    code\nmore\n" (buffer-string)))))

(ert-deftest md-mode-table-widget-aligns-mixed-font-borders-in-pixels ()
  (with-temp-buffer
    (let* ((source (concat "| Module | Target | State |\n"
                           "| --- | --- | --- |\n"
                           "| ASCII | mixed 中文 | ready |\n"
                           "| 中文 | plain text | 完成 |\n"))
           (widget (widget-convert 'md-render-table-widget :value source))
           (md-render-table-wrap-columns t))
      (md-mode-tests--with-table-pixel-mocks
       (let ((wide (md-render--table-widget-layout widget 72))
             (narrow (md-render--table-widget-layout widget 20)))
         (should-not (equal wide narrow))
         (dolist (rendered (list wide narrow))
           (let* ((lines (split-string rendered "\n"))
                  (expected (md-mode-tests--table-test-border-offsets
                             (car lines))))
             (should (eq (aref (car lines) 0) ?┌))
             (should (eq (aref (car (last lines)) 0) ?└))
             (should (= (length expected) 4))
             (dolist (line lines)
               (should (equal
                        (md-mode-tests--table-test-border-offsets line)
                        expected))))))))))

(ert-deftest md-mode-table-widget-preserves-gfm-alignment-in-pixels ()
  (with-temp-buffer
    (let* ((source (concat "| LeftWide | RightWide | CenterWide |\n"
                           "| :--- | ---: | :---: |\n"
                           "| x | y | 中 |\n"))
           (widget (widget-convert 'md-render-table-widget :value source)))
      (md-mode-tests--with-table-pixel-mocks
       (let* ((rendered (md-render--table-widget-layout widget 72))
              (line (seq-find (lambda (candidate)
                                (string-match-p (rx "x") candidate))
                              (split-string rendered "\n")))
              (borders (md-mode-tests--table-test-border-offsets line))
              (x-index (string-match (rx "x") line))
              (y-index (string-match (rx "y") line))
              (cjk-index (string-match (rx "中") line))
              (x-start (md-mode-tests--table-test-string-pixels
                        (substring line 0 x-index)))
              (y-start (md-mode-tests--table-test-string-pixels
                        (substring line 0 y-index)))
              (cjk-start (md-mode-tests--table-test-string-pixels
                          (substring line 0 cjk-index)))
              (boundary-width
               (apply #'max
                      (mapcar #'md-mode-tests--table-test-char-pixels
                              '(?│ ?┌ ?┬ ?┐ ?├ ?┼ ?┤ ?└ ?┴ ?┘)))))
         (should (= (- x-start (nth 0 borders) boundary-width) 10))
         (should (= (- (nth 2 borders) y-start 10) 10))
         (should (<= (abs (- (- cjk-start (nth 2 borders) boundary-width)
                             (- (nth 3 borders) cjk-start 17)))
                     10)))))))

(ert-deftest md-mode-table-widget-navigation-survives-framing ()
  (with-temp-buffer
    (insert "| Name | Value |\n| --- | --- |\n| A | B |\n")
    (md-mode)
    (md-mode-render)
    (goto-char (point-min))
    (search-forward "Name")
    (backward-char)
    (md-render-table-next-cell)
    (should (looking-at-p "Value"))
    (md-render-table-next-cell)
    (should (looking-at-p "A"))))

(ert-deftest md-mode-table-widget-narrow-rows-fit-rules-in-pixels ()
  (with-temp-buffer
    (let* ((source (concat "| 名称 | 状态 |\n| --- | --- |\n"
                           "| 超长中文内容😀😀 | ready |\n"))
           (widget (widget-convert 'md-render-table-widget :value source)))
      (md-mode-tests--with-table-pixel-mocks
       (let* ((lines (split-string
                      (md-render--table-widget-layout widget 12) "\n"))
              (rule-width (md-mode-tests--table-test-string-pixels
                           (car lines))))
         (dolist (line lines)
           (should (<= (md-mode-tests--table-test-string-pixels line)
                       rule-width))))))))

(ert-deftest md-mode-table-widget-budget-never-exceeds-window-pixels ()
  "A `fixed-pitch' wider than the frame font must not widen the table.
Only 100 characters fit here (as `md-render--window-columns' says)
even though `window-body-width' reports 106; the mocked
`fixed-pitch' space measures 10px, so the budget must clamp to the
window's 700 real pixels instead of 1000."
  (with-temp-buffer
    (let* ((source (concat "| 模块 | 目标 | 要做 |\n| --- | --- | --- |\n"
                           "| A | short | 用户面只留 sync-status "
                           "force-resync-current-file full-rescan |\n"))
           (widget (widget-convert 'md-render-table-widget :value source)))
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                ((symbol-function 'window-font-width) (lambda (&rest _) 10))
                ((symbol-function 'md-render--table-char-pixel-width)
                 (lambda (_) 10))
                ((symbol-function 'md-render--table-measure-string)
                 (lambda (string _)
                   (md-mode-tests--table-test-string-pixels string)))
                ((symbol-function 'window-body-width)
                 (lambda (&optional _window pixelwise)
                   (if pixelwise 700 106)))
                ((symbol-function 'md-render--window-columns)
                 (lambda (&rest _) 100)))
        (should (= (md-render--table-widget-pixel-budget 100 (selected-window))
                   700))
        ;; A narrower request keeps the measured unit.
        (should (= (md-render--table-widget-pixel-budget 50 (selected-window))
                   500))
        (dolist (line (split-string
                       (md-render--table-widget-layout widget 100) "\n"))
          (should (<= (md-mode-tests--table-test-string-pixels line) 700)))))))

(ert-deftest md-mode-table-widget-longest-token-pixels ()
  (md-mode-tests--with-table-pixel-mocks
   (should (= (md-render--table-widget-longest-token-pixels
               "reindex 删节点走 supertag-node-delete 级联删" nil)
              200))
   ;; CJK characters break after each other; a run of them never
   ;; forms one token.
   (should (= (md-render--table-widget-longest-token-pixels
               "用户面只留" nil)
              17))
   (should (= (md-render--table-widget-longest-token-pixels "" nil) 0))))

(ert-deftest md-mode-table-widget-short-columns-keep-natural-width ()
  "One giant cell must not starve the short columns.
Column 1 and 2 need 74px and 135px; the third column's 4000px cell
used to take 96% of the flexible space and squeeze them to a
character per line."
  (with-temp-buffer
    (let* ((paragraph (mapconcat (lambda (_) "xxxxxxxxx")
                                 (number-sequence 1 40) " "))
           (source (concat "| 模块 | 目标 | 要做 |\n| --- | --- | --- |\n"
                           "| A 存储 | DB 是文本投影 | " paragraph " |\n"))
           (widget (widget-convert 'md-render-table-widget :value source)))
      (md-mode-tests--with-table-pixel-mocks
       (let* ((lines (split-string
                      (md-render--table-widget-layout widget 100) "\n"))
              (first-data (nth 3 lines))
              (offsets (md-mode-tests--table-test-border-offsets first-data)))
         (should (string-match-p "A 存储" first-data))
         (should (string-match-p "DB 是文本投影" first-data))
         ;; The paragraph column is still the widest one.
         (should (> (- (nth 3 offsets) (nth 2 offsets))
                    (- (nth 2 offsets) (nth 1 offsets)))))))))

(ert-deftest md-mode-table-widget-minimum-keeps-unbreakable-token ()
  "A column is never narrower than its longest word when that fits."
  (with-temp-buffer
    (let* ((source (concat "| 名称 | 说明 |\n| --- | --- |\n"
                           "| supertag-node-delete | "
                           "这是一段很长的中文说明文字用来占满剩余的宽度并且需要换行才能显示完整 |\n"))
           (widget (widget-convert 'md-render-table-widget :value source)))
      (md-mode-tests--with-table-pixel-mocks
       (let* ((lines (split-string
                      (md-render--table-widget-layout widget 60) "\n"))
              (first-data (nth 3 lines)))
         (should (string-match-p "supertag-node-delete" first-data)))))))

(ert-deftest md-mode-table-widget-many-long-columns-fit-pixel-budget ()
  "Break long tokens when their combined preferred widths cannot fit."
  (with-temp-buffer
    (let* ((cells '("1" "superchat-work-tool" "superchat-command-handlers"
                    "workspace-record-update" "模型调用次数"
                    "request-validation" "用户已经作出的决定" "acceptance-test"))
           (source (concat "| # | 建议 | 现状 | 改进 | 差别 | 风险 | 决定 | 验证 |\n"
                           "| --- | --- | --- | --- | --- | --- | --- | --- |\n"
                           "| " (string-join cells " | ") " |\n"))
           (widget (widget-convert 'md-render-table-widget :value source))
           (md-render-table-wrap-columns t))
      (md-mode-tests--with-table-pixel-mocks
       (dolist (width '(100 70 50))
         (let* ((lines (split-string
                        (md-render--table-widget-layout widget width) "\n"))
                (borders (md-mode-tests--table-test-border-offsets
                          (car lines))))
           (should (= (length borders) 9))
           ;; The one-character index column needs no extra wrapping.
           (should (= (- (nth 1 borders) (car borders)) 39))
           (dolist (line lines)
             (should (<= (md-mode-tests--table-test-string-pixels line)
                         (* 10 width)))
             (should (equal (md-mode-tests--table-test-border-offsets line)
                            borders)))
           ;; Wrapping must preserve every cell's content, not truncate it.
           (dotimes (column (length cells))
             (should
              (equal (mapconcat
                      (lambda (line)
                        (replace-regexp-in-string
                         "[ ​]" ""
                         (nth (1+ column) (split-string line "│"))))
                      (cl-remove-if-not
                       (lambda (line) (string-prefix-p "│" line))
                       (nthcdr 3 lines)) "")
                     (nth column cells))))))))))

(ert-deftest md-mode-table-widget-hard-minimum-preserves-graphemes ()
  "Keep complete graphemes when even the hard minimum cannot fit."
  (with-temp-buffer
    (let* ((grapheme "👨‍👩‍👧‍👦")
           (source (concat "| A | B |\n| --- | --- |\n| "
                           grapheme " | long-unbreakable-token |\n"))
           (widget (widget-convert 'md-render-table-widget :value source))
           (md-render-table-wrap-columns t))
      (md-mode-tests--with-table-pixel-mocks
       (let* ((lines (split-string
                      (md-render--table-widget-layout widget 8) "\n"))
              (borders (md-mode-tests--table-test-border-offsets (car lines))))
         (should (cl-some (lambda (line) (string-search grapheme line)) lines))
         ;; In this physically impossible width, overflow is preferable to
         ;; splitting the family emoji or dropping content.
         (should (> (md-mode-tests--table-test-string-pixels (car lines)) 80))
         (dolist (line lines)
           (should (equal (md-mode-tests--table-test-border-offsets line)
                          borders))))))))

(ert-deftest md-mode-table-widget-no-wrap-keeps-natural-pixel-width ()
  (with-temp-buffer
    (let* ((source (concat "| Name | Description |\n| --- | --- |\n"
                           "| A | 中文 and a long natural-width value |\n"))
           (widget (widget-convert 'md-render-table-widget :value source))
           (md-render-table-wrap-columns nil))
      (md-mode-tests--with-table-pixel-mocks
       (should (equal (md-render--table-widget-layout widget 12)
                      (md-render--table-widget-layout widget 80)))))))

(ert-deftest md-mode-table-widget-wrap-keeps-graphemes-intact ()
  (with-temp-buffer
    (cl-letf (((symbol-function 'md-render--table-measure-string)
               (lambda (string _)
                 (* 10 (length string)))))
      (dolist (grapheme '("👨‍👩‍👧‍👦" "🇨🇳" "👍🏽" "1️⃣"))
        (should (equal (md-render--table-widget-wrap-pixels
                        grapheme 10 (selected-window))
                       (list grapheme)))))))

(ert-deftest md-mode-table-widget-navigation-skips-synthetic-padding ()
  (with-temp-buffer
    (insert "| Right | Center |\n| ---: | :---: |\n| r | c |\n")
    (md-mode)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
              ((symbol-function 'window-font-width) (lambda (&rest _) 10))
              ((symbol-function 'md-render--table-char-pixel-width)
               (lambda (_) 10))
              ((symbol-function 'md-render--table-measure-string)
               (lambda (string _)
                 (md-mode-tests--table-test-string-pixels string))))
      (md-mode-render))
    (goto-char (point-min))
    (search-forward "Right")
    (backward-char)
    (md-render-table-next-cell)
    (should (looking-at-p "Center"))
    (md-render-table-next-cell)
    (should (looking-at-p "r"))
    (should-not (get-text-property (point)
                                   'md-render-table-synthetic-spacing))
    (md-render-table-next-cell)
    (should (looking-at-p "c"))
    (should-not (get-text-property (point)
                                   'md-render-table-synthetic-spacing))))

(ert-deftest md-mode-table-widget-navigation-visits-empty-cells ()
  (with-temp-buffer
    (insert "| A | B | C |\n| --- | --- | --- |\n| | middle | |\n")
    (md-mode)
    (md-mode-render)
    (goto-char (point-min))
    (search-forward "A")
    (backward-char)
    (let ((positions (list (point))))
      (dotimes (_ 5)
        (md-render-table-next-cell)
        (push (point) positions)
        (should (get-text-property (point) 'md-render-table-cell-start)))
      (setq positions (nreverse positions))
      (should (= (length positions) 6))
      (should (= (length (delete-dups (copy-sequence positions))) 6))
      (should (looking-at-p (rx (or space "│"))))
      (dotimes (index 5)
        (md-render-table-previous-cell)
        (should (= (point) (nth (- 4 index) positions))))
      (should (looking-at-p "A")))))

(ert-deftest md-mode-table-widget-large-table-measurement-is-bounded ()
  (with-temp-buffer
    (let* ((header "| A | B | C | D | E |\n| --- | --- | --- | --- | --- |\n")
           (rows (mapconcat
                  (lambda (row)
                    (format "| row-%d-a | row-%d-b | 中文%d | value | done |"
                            row row row))
                  (number-sequence 1 100) "\n"))
           (widget (widget-convert
                    'md-render-table-widget :value (concat header rows "\n")))
           (measurements 0))
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                ((symbol-function 'window-font-width) (lambda (&rest _) 10))
                ((symbol-function 'md-render--table-char-pixel-width)
                 (lambda (_) 10))
                ((symbol-function 'md-render--table-measure-string)
                 (lambda (string _)
                   (setq measurements (1+ measurements))
                   (md-mode-tests--table-test-string-pixels string))))
        (md-render--table-widget-layout widget 100)
        ;; Keep the coarse bound linear in the 500-cell input.  It allows
        ;; grapheme and wrapping probes, but catches accidental full-table
        ;; remeasurement inside the per-cell loop.
        (should (< measurements 2500))))))

(ert-deftest md-mode-render-preserves-reading-position ()
  (dolist (command '(md-mode-render md-mode-toggle-markup))
    (dolist (target '("Top" "Current" "Last"))
      (with-temp-buffer
        (insert "# Top\n\nCurrent paragraph with **bold**.\n\n"
                "| a |\n|---|\n| b |\n\nLast paragraph.\n")
        (md-mode)
        (goto-char (point-min))
        (search-forward target)
        (backward-char (length target))
        (funcall command)
        (should md-mode--rendered-p)
        (should (looking-at-p target))))))

(ert-deftest md-mode-render-preserves-start-of-buffer ()
  (with-temp-buffer
    (insert "# Top\n\n| a |\n|---|\n| b |\n")
    (md-mode)
    (goto-char (point-min))
    (md-mode-toggle-markup)
    (should (= (point) (point-min)))))

(ert-deftest md-mode-render-keeps-point-near-replaced-table ()
  (with-temp-buffer
    (insert "# Top\n\n| a |\n|---|\n| b |\n\nLast paragraph.\n")
    (md-mode)
    (goto-char (point-min))
    (search-forward "| b")
    (md-mode-render)
    (should (get-text-property (point) 'md-render-table-source))))

(ert-deftest md-mode-table-inline-markup-roundtrip ()
  (dolist (modified '(nil t))
    (with-temp-buffer
      (let ((source (concat "| a | b |\n|---|---|\n"
                            "| `code` | **bold** |\n"
                            "| *it* | [link](http://x) |\n")))
        (insert source)
        (md-mode)
        (set-buffer-modified-p modified)
        (dotimes (_ 2)
          (md-mode-toggle-markup)
          (should md-mode--rendered-p)
          (should md-mode--table-widgets)
          (should (md-mode-tests--has-face-p "code" 'md-render-inline-code))
          (should (md-mode-tests--has-face-p "bold" 'md-render-bold))
          (should (md-mode-tests--has-face-p "link" 'md-render-link))
          (should (eq (buffer-modified-p) modified))
          (md-mode-toggle-markup)
          (should-not md-mode--rendered-p)
          (should-not buffer-read-only)
          (should (eq (buffer-modified-p) modified))
          (should (equal (buffer-string) source)))))))

(ert-deftest md-mode-table-inline-markup-survives-relayout-and-refresh ()
  (with-temp-buffer
    (let ((source "| **a** |\n|---|\n| [**link**](http://x) and `code` |\n"))
      (insert source)
      (md-mode)
      (set-buffer-modified-p nil)
      (md-mode-render)
      (save-window-excursion
        (switch-to-buffer (current-buffer))
        (md-mode--refresh-table-widget-layout t))
      (md-mode-refresh-render)
      (md-mode-show-source)
      (should (equal (buffer-string) source))
      (should-not (buffer-modified-p)))))

(ert-deftest md-mode-render-rebuilds-table-widget ()
  (with-temp-buffer
    (insert "| A | B |\n| --- | --- |\n| C | D |\n")
    (md-mode)
    (md-mode-render)
    (let ((first (car md-mode--table-widgets)))
      (md-mode-refresh-render)
      (should (= (length md-mode--table-widgets) 1))
      (should-not (eq first (car md-mode--table-widgets))))))

(ert-deftest md-mode-resizes-table-widget-with-visible-window ()
  (with-temp-buffer
    (insert "| Heading | Detail |\n| --- | --- |\n"
            "| A | A sufficiently long value to wrap at narrow widths |\n\n"
            "After table.\n")
    (md-mode)
    (cl-letf (((symbol-function 'md-mode--render-width) (lambda () 60)))
      (md-mode-render))
    (let ((wide (buffer-string))
          (widget (car md-mode--table-widgets)))
      (goto-char (point-min))
      (search-forward "After table.")
      (goto-char (match-beginning 0))
      (let ((point-text (thing-at-point 'line t)))
        (cl-letf (((symbol-function 'get-buffer-window-list)
                   (lambda (&rest _) (list (selected-window))))
                  ((symbol-function 'md-render--window-columns)
                   (lambda (&rest _) 30)))
          (md-mode--refresh-table-widget-layout))
        (should (equal (thing-at-point 'line t) point-text)))
      (should (= md-mode--table-widget-width 30))
      (should (eq widget (car md-mode--table-widgets)))
      (should-not (equal wide (buffer-string)))
      (md-mode-show-source)
      (should (equal (buffer-string)
                     (concat "| Heading | Detail |\n| --- | --- |\n"
                             "| A | A sufficiently long value to wrap at narrow widths |\n\n"
                             "After table.\n"))))))

(ert-deftest md-mode-table-width-follows-window-columns-not-body-width ()
  "Table width must be the characters that fit, not `window-body-width'.
`fringe-mode' 0 reserves the last body column for the continuation
glyph and `text-scale-mode' enlarges every glyph, so the body width
always overstates the usable width."
  (save-window-excursion
    (let ((buffer (generate-new-buffer " *md-mode-columns*"))
          widths)
      (unwind-protect
          (progn
            (set-window-buffer (selected-window) buffer)
            (with-current-buffer buffer
              (insert "| Name | Description |\n| --- | --- |\n| A | value |\n")
              (put-text-property (point-min) (point-max)
                                 'md-render-table-source (buffer-string))
              (let* ((body-width (window-body-width (selected-window)))
                     ;; N columns reported, N-1 characters that fit.
                     (columns (1- body-width)))
                (should (>= columns 1))
                (cl-letf (((symbol-function 'md-render--window-columns)
                           (lambda (&rest _) columns))
                          ((symbol-function 'textui-layout-widget)
                           (lambda (_widget width)
                             (push width widths)
                             "| rendered |\n"))
                          ((symbol-function 'textui-attach-widget)
                           (lambda (&rest _) nil)))
                  (should (= (md-mode--render-width) columns))
                  (md-mode--attach-table-widgets))
                (should (equal widths (list columns)))
                (should (= md-mode--table-widget-width columns))
                (should (< columns body-width))))
        (kill-buffer buffer))))))

(ert-deftest md-mode-text-scale-forces-table-widget-relayout ()
  (with-temp-buffer
    (insert "| A | B |\n| --- | --- |\n| C | D |\n")
    (md-mode)
    (cl-letf (((symbol-function 'md-mode--render-width) (lambda () 40)))
      (md-mode-render))
    (let ((calls 0))
      (cl-letf (((symbol-function 'get-buffer-window-list)
                 (lambda (&rest _) (list (selected-window))))
                ((symbol-function 'md-render--window-columns)
                 (lambda (&rest _) 40))
                ((symbol-function 'textui-layout-widget)
                 (lambda (widget width)
                   (setq calls (1+ calls))
                   (md-render--table-widget-layout widget width))))
        (md-mode--refresh-table-widget-layout-after-scale))
      (should (= calls 1)))))

(ert-deftest md-mode-window-resize-debounces-table-widget-relayout ()
  "A resize schedules one idle relayout instead of relaying out inline."
  (with-temp-buffer
    (insert "| A | B |\n| --- | --- |\n| C | D |\n")
    (md-mode)
    (cl-letf (((symbol-function 'md-mode--render-width) (lambda () 40)))
      (md-mode-render))
    (let ((calls 0)
          (md-mode-table-relayout-delay 0.15))
      (cl-letf (((symbol-function 'get-buffer-window-list)
                 (lambda (&rest _) (list (selected-window))))
                ((symbol-function 'md-render--window-columns)
                 (lambda (&rest _) 30))
                ((symbol-function 'md-mode--refresh-table-widget-layout)
                 (lambda (&optional _) (setq calls (1+ calls)))))
        (md-mode--schedule-table-widget-relayout)
        (md-mode--schedule-table-widget-relayout)
        (should (= calls 0))
        (should (timerp md-mode--table-relayout-timer))
        (md-mode--run-table-relayout (current-buffer))
        (should (= calls 1))
        (should-not md-mode--table-relayout-timer)
        ;; A zero delay relays out inline.
        (let ((md-mode-table-relayout-delay 0))
          (md-mode--schedule-table-widget-relayout)
          (should (= calls 2))
          (should-not md-mode--table-relayout-timer))))))

(ert-deftest md-mode-table-widget-reuses-measurements-across-layouts ()
  "A second layout in the same buffer measures nothing new."
  (with-temp-buffer
    (let* ((source (concat "| 模块 | 说明 |\n| --- | --- |\n"
                           "| Parser | 支持 GFM 表格，长行按窗口宽度自动换行。 |\n"))
           (widget (widget-convert 'md-render-table-widget :value source))
           (calls 0))
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                ((symbol-function 'window-font-width) (lambda (&rest _) 10))
                ((symbol-function 'md-render--window-columns)
                 (lambda (&rest _) 1000))
                ((symbol-function 'md-render--table-char-pixel-width)
                 (lambda (_) 10))
                ((symbol-function 'md-render--table-measure-string)
                 (lambda (string _)
                   (setq calls (1+ calls))
                   (md-mode-tests--table-test-string-pixels string))))
        (let ((first (md-render--table-widget-layout widget 40)))
          (should (> calls 0))
          (setq calls 0)
          (should (equal (md-render--table-widget-layout widget 40) first))
          (should (= calls 0)))))))

(ert-deftest md-mode-show-source-keeps-current-rendered-position ()
  (with-temp-buffer
    (insert "# First\n\n## Edit here.\n")
    (md-mode)
    (goto-char (point-min))
    (md-mode-render)
    (goto-char (point-min))
    (search-forward "Edit here.")
    (goto-char (match-beginning 0))
    (md-mode-show-source)
    (should (looking-at-p "Edit here."))))

(ert-deftest md-mode-toggle-markup-keeps-current-screen-row ()
  (save-window-excursion
    (with-temp-buffer
      (let ((window (selected-window)))
        (set-window-buffer window (current-buffer))
        (insert "# First\n\nBefore\n\n"
                "```text\none\ntwo\n```\n\n"
                "## Point B\nAfter\n")
        (md-mode)
        (goto-char (point-min))
        (search-forward "Point B")
        (goto-char (match-beginning 0))
        (set-window-start window (point-min))
        (let (recenter-rows)
          (cl-letf (((symbol-function 'window-line-height)
                     (lambda (&rest _) '(1 7 7 0)))
                    ((symbol-function 'recenter)
                     (lambda (row)
                       (push row recenter-rows))))
            (md-mode-toggle-markup)
            (should (looking-at-p "Point B"))
            (md-mode-toggle-markup)
            (should (looking-at-p "Point B")))
          (should (equal (nreverse recenter-rows) '(7 7))))))))

(ert-deftest md-mode-first-render-survives-initial-fontification ()
  (with-temp-buffer
    (insert "# Title\n\nBody\n")
    (md-mode)
    (md-mode-render)
    (font-lock-ensure)
    ;; With Font Lock disabled, only `face' affects the display.
    (should (eq (md-mode-tests--face-at "Title") 'md-render-header-1))
    (md-mode-show-source)
    (font-lock-ensure)
    (should (md-mode-tests--has-face-p "Title"
                                      'md-render-header-1))))

(ert-deftest md-mode-rendered-properties-survive-font-lock-refresh ()
  (dolist (fontify-first '(nil t))
    (with-temp-buffer
      ;; Font Lock does not activate in buffers whose names start with a space.
      (rename-buffer (generate-new-buffer-name "md-mode-font-lock-test"))
      (let ((noninteractive nil)
            (source (concat "# Title\n\n**bold** and [link](https://example.com).\n\n"
                            "> [!TIP]\n> Body\n\n"
                            "| A | B |\n| --- | --- |\n| **cell** | value |\n")))
        (insert source)
        (md-mode)
        (when fontify-first
          (font-lock-mode 1)
          (font-lock-ensure))
        (set-buffer-modified-p nil)
        (md-mode-render)
        (let ((rendered (buffer-string)))
          (dolist (refresh (list #'font-lock-ensure
                                (lambda () (font-lock-mode 1))
                                #'font-lock-flush
                                #'font-lock-refresh-defaults
                                (lambda () (font-lock-mode -1))))
            (funcall refresh)
            (font-lock-ensure)
            (should md-mode--rendered-p)
            (should buffer-read-only)
            (should-not (buffer-modified-p))
            (should (equal (buffer-substring-no-properties
                            (point-min) (point-max))
                           (substring-no-properties rendered)))
            (dotimes (index (length rendered))
              (dolist (property '(face font-lock-face display keymap mouse-face))
                (should (equal (get-text-property (1+ index) property)
                               (get-text-property index property rendered)))))))
        (md-mode-show-source)
        (font-lock-mode 1)
        (font-lock-ensure)
        (should (equal (buffer-string) source))
        (should (eq (md-mode-tests--face-at "Title") 'md-render-header-1))))))

(ert-deftest md-mode-render-transitions-do-not-run-edit-hooks ()
  (with-temp-buffer
    (insert "# Title\n")
    (md-mode)
    (let ((changes 0))
      (add-hook 'after-change-functions
                (lambda (&rest _)
                  (setq changes (1+ changes)))
                nil t)
      (md-mode-render)
      (should (= changes 0))
      (md-mode-show-source)
      (should (= changes 0)))))

(ert-deftest md-mode-tail-tables-survive-contextual-fontification ()
  (with-temp-buffer
    (rename-buffer (generate-new-buffer-name "md-mode-tail-tables-test"))
    (dotimes (index 8)
      (insert (format "# Section %d\n\n" index)
              "| Name | Value |\n| --- | --- |\n| **bold** | `code` |\n\n"))
    (let ((noninteractive nil))
      (md-mode)
      (font-lock-mode 1))
    (font-lock-ensure)
    (set-buffer-modified-p nil)
    (let ((source (buffer-string))
          (source-end (point-max)))
      (should (= jit-lock-context-unfontify-pos source-end))
      (dotimes (pass 2)
        (md-mode-render)
        (should (= (length md-mode--table-widgets) 8))
        (when (zerop pass)
          ;; Rendering expands the tables beyond the old source boundary.
          ;; The pending idle pass then invalidates only the document tail.
          (should (< source-end (point-max)))
          (should (= jit-lock-context-unfontify-pos source-end)))
        (let ((rendered (buffer-string)))
          (jit-lock-context-fontify)
          (jit-lock-fontify-now (point-min) (point-max))
          (should (equal-including-properties (buffer-string) rendered)))
        (should md-mode--rendered-p)
        (should buffer-read-only)
        (should-not (buffer-modified-p))
        (md-mode-show-source)
        (should (equal (buffer-string) source))))))

(ert-deftest md-mode-linked-badges-follow-outer-link ()
  "Follow the enclosing link on both a displayed badge and its fallback."
  (dolist (parser '(regexp elisp))
    (dolist (alt '("Build" ""))
      (dolist (displayed '(nil t))
        (ert-info ((format "%s, alt %S, displayed %S" parser alt displayed))
          (with-temp-buffer
            (let* ((url "https://x.io/b.svg")
                   (target "https://x.io/ci")
                   (source (format "[![%s](%s)](%s)\n" alt url target))
                   (image '(image :type svg :fake t))
                   opened)
              (insert source)
              (md-mode)
              (setq-local md-mode-inline-parser parser)
              (cl-letf (((symbol-function 'md-render--resolve-image-url)
                         (lambda (&rest _) (and displayed "badge.svg")))
                        ((symbol-function 'md-render--displayable-image-p)
                         #'identity)
                        ((symbol-function 'md-render--file-image)
                         (lambda (_file) image))
                        ((symbol-function 'browse-url)
                         (lambda (dest &rest _) (setq opened dest)))
                        ((symbol-function 'find-file)
                         (lambda (file &rest _) (setq opened file))))
                (md-mode-render)
                (goto-char (point-min))
                (search-forward (cond ((not (string-empty-p alt)) alt)
                                      (displayed " ")
                                      (t url)))
                (goto-char (match-beginning 0))
                (should (equal (get-text-property (point) 'display)
                               (and displayed image)))
                (should (equal (md-render-link-url-at-point) target))
                (call-interactively (key-binding (kbd "RET")))
                (should (equal opened target))
                (md-mode-show-source)
                (should (equal (buffer-string) source))))))))))

(ert-deftest md-mode-renders-relative-image-and-restores-source ()
  (let* ((directory (make-temp-file "md-mode-image-" t))
         (default-directory (file-name-as-directory directory))
         (path "2026-09-29_NATO1969软件工程技术_assets/fig_p064.png")
         (file (expand-file-name path))
         (source (format "![图 2. 安装步骤](%s)\n" path))
         (image '(image :type png :fake t)))
    (unwind-protect
        (progn
          (make-directory (file-name-directory file) t)
          (write-region "fixture" nil file nil 'silent)
          (with-temp-buffer
            (insert source)
            (md-mode)
            (cl-letf (((symbol-function 'display-graphic-p)
                       (lambda (&rest _) t))
                      ((symbol-function 'image-supported-file-p)
                       (lambda (candidate) (equal candidate file)))
                      ((symbol-function 'create-image)
                       (lambda (candidate &rest _)
                         (should (equal candidate file))
                         image))
                      ((symbol-function 'image-flush) #'ignore))
              (md-mode-render)
              (should (equal (get-text-property (point-min) 'display)
                             image))
              (md-mode-show-source)
              (should (equal (buffer-string) source)))))
      (delete-directory directory t))))

(ert-deftest md-mode-mermaid-renders-image-and-restores-code ()
  (with-temp-buffer
    (let ((source "```mermaid\ngraph TD\n  A --> B\n```\n")
          (md-render-math-enabled nil)
          (md-render-mermaid-enabled t))
      (cl-letf (((symbol-function 'display-graphic-p)
                 (lambda (&rest _) t))
                ((symbol-function 'executable-find)
                 (lambda (command)
                   (and (equal command "mmdc") "/fake/mmdc")))
                ((symbol-function 'file-exists-p)
                 (lambda (_file) t))
                ((symbol-function 'create-image)
                 (lambda (&rest _) '(image :type png :fake t))))
        (insert source)
        (md-mode)
        (should (equal (buffer-string) source))
        (md-mode-render)
        (should (equal (get-text-property 2 'display)
                       '(image :type png :fake t)))
        (md-mode-show-source)
        (should (equal (buffer-string) source))))))

(ert-deftest md-mode-diagram-respects-image-max-width ()
  "Diagram previews are limited by `md-render-image-max-width'."
  (save-window-excursion
    (with-temp-buffer
      (set-window-buffer (selected-window) (current-buffer))
      (insert (propertize "x" 'md-render-media-file "/fake/graph.svg"))
      (let ((md-render-image-max-width 0.4)
            (marker (copy-marker (point-min)))
            max-width)
        (cl-letf (((symbol-function 'window-body-width)
                   (lambda (&rest _) 1000))
                  ((symbol-function 'create-image)
                   (lambda (_file _type _data &rest properties)
                     (setq max-width (plist-get properties :max-width))
                     '(image :type svg :fake t))))
          (md-render--media-apply
           (list (current-buffer) marker "Graphviz" 'graphviz)
           "/fake/graph.svg" nil)
          (should (equal max-width 400)))))))

(ert-deftest md-mode-first-render-applies-async-media-callback ()
  (let ((cache-directory (make-temp-file "md-mode-media-" t))
        sentinel)
    (unwind-protect
        (with-temp-buffer
          (let ((source "```mermaid\ngraph TD\n  A --> B\n```\n")
                (md-render-cache-directory cache-directory)
                (md-render-math-enabled nil)
                (md-render-mermaid-enabled t))
            (cl-letf (((symbol-function 'display-graphic-p)
                       (lambda (&rest _) t))
                      ((symbol-function 'executable-find)
                       (lambda (command)
                         (and (equal command "mmdc") "/fake/mmdc")))
                      ((symbol-function 'make-process)
                       (lambda (&rest arguments)
                         (setq sentinel (plist-get arguments :sentinel))
                         'fake-process))
                      ((symbol-function 'process-status)
                       (lambda (_process) 'exit))
                      ((symbol-function 'process-exit-status)
                       (lambda (_process) 0))
                      ((symbol-function 'create-image)
                       (lambda (&rest _) '(image :type png :fake t))))
              (insert source)
              (md-mode)
              (md-mode-render)
              (should sentinel)
              (let* ((position
                      (text-property-not-all
                       (point-min) (point-max)
                       'md-render-media-file nil))
                     (file
                      (and position
                           (get-text-property
                            position 'md-render-media-file))))
                (should position)
                (should-not (get-text-property position 'display))
                (write-region "" nil file nil 'silent)
                (funcall sentinel 'fake-process "finished\n")
                ;; Late fontification must not disturb an image delivered
                ;; after the initial rendering pass.
                (font-lock-ensure)
                (font-lock-fontify-region (point-min) (point-max))
                (font-lock-unfontify-region (point-min) (point-max))
                (should (equal (get-text-property position 'display)
                               '(image :type png :fake t))))
              (md-mode-show-source)
              (should (equal (buffer-string) source)))))
      (clrhash md-render--media-jobs)
      (delete-directory cache-directory t))))

(ert-deftest md-mode-render-preserves-callout-display-properties ()
  (with-temp-buffer
    (insert "> [!TIP]\n> Useful body\n")
    (md-mode)
    (font-lock-ensure)
    (md-mode-render)
    (font-lock-fontify-region (point-min) (point-max))
    (goto-char (point-min))
    (search-forward "> [!TIP]")
    (should (get-text-property (match-beginning 0) 'display))
    (should (eq (get-text-property (match-beginning 0) 'md-render-callout)
                'TIP))
    (md-mode-show-source)
    (should (memq 'display font-lock-extra-managed-props))))

(ert-deftest md-mode-save-writes-source ()
  (let ((file (make-temp-file "md-mode-test-" nil ".md")))
    (unwind-protect
        (with-temp-buffer
          (insert md-mode-tests--source)
          (set-visited-file-name file)
          (md-mode)
          (set-buffer-modified-p t)
          (md-mode-render)
          (save-buffer)
          (should md-mode--rendered-p)
          (should buffer-read-only)
          (should-not (buffer-modified-p))
          (should
           (equal (with-temp-buffer
                    (insert-file-contents file)
                    (buffer-string))
                  md-mode-tests--source)))
      (delete-file file))))

(ert-deftest md-mode-table-inline-markup-save-writes-source ()
  (dolist (rendered '(nil t))
    (let ((file (make-temp-file "md-mode-table-test-" nil ".md"))
          (source (concat "| a | b |\n|---|---|\n"
                          "| `code` | **bold** |\n"
                          "| *it* | [link](http://x) |\n")))
      (unwind-protect
          (with-temp-buffer
            (insert source)
            (set-visited-file-name file)
            (md-mode)
            (save-buffer)
            (md-mode-toggle-markup)
            (md-mode-toggle-markup)
            (goto-char (point-max))
            (insert "x\n")
            (when rendered
              (md-mode-render))
            (let ((make-backup-files nil))
              (save-buffer))
            (should (eq md-mode--rendered-p rendered))
            (should-not (buffer-modified-p))
            (should (equal (with-temp-buffer
                             (insert-file-contents file)
                             (buffer-string))
                           (concat source "x\n"))))
        (delete-file file)))))

(ert-deftest md-mode-auto-save-preserves-source-and-preview ()
  "Write unsaved Markdown to the recovery file without leaving preview."
  (let ((file (make-temp-file "md-mode-auto-save-"))
        (source "# Title\n\n*em* and **bold** λ\n"))
    (unwind-protect
        (dolist (formats '(t nil (plain)))
          (with-temp-buffer
            (md-mode)
            (setq-local buffer-auto-save-file-name file
                        buffer-auto-save-file-format formats
                        buffer-file-format '(md-test)
                        format-alist
                        (cons `(md-test nil nil nil
                                        ,(lambda (beg _end _buffer)
                                           (goto-char beg)
                                           (insert "encoded ")
                                           (point-max))
                                        t)
                              format-alist))
            (insert source)
            (md-mode-render)
            (let ((preview (buffer-string))
                  (position (point)))
              (should-not (equal preview source))
              (do-auto-save t t)
              (should (equal (if (eq formats t) (concat "encoded " source) source)
                             (with-temp-buffer
                               (insert-file-contents file)
                               (buffer-string))))
              (should md-mode--rendered-p)
              (should (buffer-modified-p))
              (should buffer-read-only)
              (should (= (point) position))
              (should (equal-including-properties (buffer-string) preview)))
            (md-mode-show-source)
            (should (equal buffer-auto-save-file-format formats))
            (should (equal (buffer-string) source))))
      (delete-file file))))

(ert-deftest md-mode-background-save-preserves-rendered-view ()
  (let ((file (make-temp-file "md-mode-background-save-" nil ".md"))
        (source (concat "# Heading\n\nCurrent paragraph.\n\n"
                        "| a |\n|---|\n| [link](http://x) |\n")))
    (unwind-protect
        (with-temp-buffer
          (insert source)
          (set-visited-file-name file)
          (md-mode)
          (goto-char (point-min))
          (search-forward "Current")
          (backward-char 7)
          (md-mode-render)
          ;; Focus-loss savers such as super-save use basic-save-buffer.
          (basic-save-buffer)
          (should md-mode--rendered-p)
          (should buffer-read-only)
          (should md-mode--table-widgets)
          (should (looking-at-p "Current"))
          (should-not (buffer-modified-p))
          (should (equal (with-temp-buffer
                           (insert-file-contents file)
                           (buffer-string))
                         source))
          (md-mode-show-source)
          (should (equal (buffer-string) source)))
      (delete-file file))))

(ert-deftest md-mode-failed-save-keeps-source-and-retry-respects-view ()
  (let ((file (make-temp-file "md-mode-failed-save-" nil ".md")))
    (unwind-protect
        (with-temp-buffer
          (insert md-mode-tests--source)
          (set-visited-file-name file)
          (md-mode)
          (md-mode-render)
          (cl-letf (((symbol-function 'write-region)
                     (lambda (&rest _)
                       (signal 'file-error '("Simulated save failure")))))
            (should-error (basic-save-buffer) :type 'file-error))
          (should-not md-mode--rendered-p)
          (should-not buffer-read-only)
          (should (buffer-modified-p))
          (should (equal (buffer-string) md-mode-tests--source))
          ;; A retry in editable source must not revive stale view state.
          (basic-save-buffer)
          (should-not md-mode--rendered-p)
          (should-not md-mode--render-after-save-p)
          (should-not (buffer-modified-p)))
      (delete-file file))))

(ert-deftest md-mode-render-ignores-stale-visited-file ()
  "Toggling views must not trip the supersession check.
When an external tool rewrites the visited file (docs regenerated
while previewing), the buffer is stale; rendering and the
`before-revert-hook' source restore are view changes, not edits, so
they must not raise the \"changed on disk; really edit the
buffer?\" conflict (a hard error in batch)."
  (let ((file (make-temp-file "md-mode-test-" nil ".md")))
    (unwind-protect
        (with-current-buffer (find-file-noselect file)
          (insert md-mode-tests--source)
          (save-buffer)
          (md-mode)
          ;; Rewrite the file behind the buffer's back.
          (write-region "# Regenerated\n\nNew **body**.\n" nil file)
          ;; First render on a stale buffer must succeed.
          (md-mode-render)
          (should md-mode--rendered-p)
          ;; Auto-revert path: show-source runs from `before-revert-hook'
          ;; on the stale buffer, then the revert loads the new content.
          (revert-buffer :ignore-auto :noconfirm :preserve-modes)
          (should-not md-mode--rendered-p)
          (should (equal (buffer-string) "# Regenerated\n\nNew **body**.\n"))
          ;; And the next render picks up the reverted content.
          (md-mode-render)
          (should md-mode--rendered-p)
          (goto-char (point-min))
          (should-not (search-forward "**" nil t))
          (set-buffer-modified-p nil)
          (kill-buffer))
      (delete-file file))))

(ert-deftest md-mode-change-major-mode-restores-source ()
  (with-temp-buffer
    (insert md-mode-tests--source)
    (md-mode)
    (md-mode-render)
    (fundamental-mode)
    (should (equal (buffer-string) md-mode-tests--source))
    (should-not buffer-read-only)))

(ert-deftest md-mode-render-lays-out-each-table-once ()
  (with-temp-buffer
    (let ((source (concat "| A | B |\n| --- | --- |\n| one | two |\n\n"
                          "| C | D |\n| --- | --- |\n| three | four |\n"))
          (render (symbol-function 'md-render--render-table-source))
          (layouts 0))
      (insert source)
      (md-mode)
      ;; In a terminal, both the standalone renderer and the widget use
      ;; this layout function.  Count real layouts, preserving their output.
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) nil))
                ((symbol-function 'md-render--render-table-source)
                 (lambda (&rest args)
                   (setq layouts (1+ layouts))
                   (apply render args))))
        (md-mode-render))
      (should (= (length md-mode--table-widgets) 2))
      (should (= layouts 2))
      (md-mode-show-source)
      (should (equal (buffer-string) source)))))

(ert-deftest md-mode-render-keeps-inline-table-styles ()
  (with-temp-buffer
    (insert "| A | B |\n| --- | --- |\n"
            "| **one** | [two](https://example.com) |\n")
    (md-mode)
    (md-mode-render)
    (should (md-mode-tests--has-face-p "one" 'md-render-bold))
    (goto-char (point-min))
    (search-forward "two")
    (should (equal (get-text-property (1- (point)) 'md-render-url)
                   "https://example.com"))))

(ert-deftest md-mode-long-table-tab-preserves-dashes ()
  "Keep dash cells as data when entering the table on any body row."
  (dolist (dash '("| -    | -    |" "| ---  | ---  |" "| :--: | --:  |"))
    (let ((source (concat "| Name | Note |\n|------|------|\n"
                          "| a    | b    |\n" dash "\n| c    | d    |\n")))
      (dolist (row '(2 3 4))
        (with-temp-buffer
          (insert source)
          (md-mode)
          (goto-char (point-min))
          (forward-line row)
          (forward-char 2)
          (setq md-mode--table-bounds-cache nil)
          (set-buffer-modified-p nil)
          (md-mode-tab)
          (should (equal (buffer-string) source))
          (should-not (buffer-modified-p))
          (should (= (line-number-at-pos) (1+ row)))
          (should (= (md-mode--table-cell-index) 1)))))))

(ert-deftest md-mode-long-table-first-valid-delimiter ()
  "Skip mismatched delimiters and keep the true header after an edit."
  (with-temp-buffer
    (insert "a|b|c\n-|- \nName|Note\n-|-\nupper|row\n-|-\nlast|row")
    (md-mode)
    (goto-char (point-min))
    (should-not (md-mode--table-bounds))
    (forward-line 2)
    (let ((header (point)))
      (forward-line 2)
      (insert "x")
      (should (equal (md-mode--table-bounds) (list header (point-max) 2)))
      (font-lock-ensure (pos-bol) (pos-eol))
      (should-not (md-mode-tests--has-face-p "upper" 'md-render-table-header))
      (font-lock-ensure)
      (should (md-mode-tests--has-face-p "Name" 'md-render-table-header)))))

(ert-deftest md-mode-long-table-list-boundary ()
  "Keep a list item starting with a pipe out of table commands."
  (dolist (source '("a | b\n- | -\n" "a | b\n  -\t| -\n"))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (goto-char (point-min))
      (should-not (md-mode--table-bounds))
      (forward-line)
      (should-not (md-mode--table-bounds))
      (md-mode-align-tables)
      (should (equal source (buffer-string)))))
  (with-temp-buffer
    (insert "a|b\n-|-\nc|d\n- | -\n")
    (goto-char (point-min))
    (should (= (cadr (md-mode--table-bounds)) (pos-bol 4)))))

(ert-deftest md-mode-long-table-quote-boundary ()
  "Keep block quotes out of both the header and body during alignment."
  (dolist (quote '("> x | y" "  >x | y" ">> x | y"))
    (let ((source (concat "| a | b |\n|---|---|\n| 1 | 2 |\n" quote "\n")))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (goto-char (point-min))
        (forward-line 2)
        (md-mode-tab)
        (should (equal (buffer-string) source))
        (forward-line)
        (should-not (md-mode--table-bounds)))
      (with-temp-buffer
        (insert quote "\n|---|---|\n| a | b |\n")
        (md-mode)
        (goto-char (point-min))
        (should-not (md-mode--table-bounds))
        (forward-line)
        (should-not (md-mode--table-bounds))))))

(ert-deftest md-mode-long-table-reject-malformed-preview ()
  "Leave rows without a matching header and delimiter as plain text."
  (dolist (source '("| a | b |\n|---|\n| x | y |\n"
                    "|---|---|\n| x | y |\n"
                    "| a | b |\n| x | y |\n"
                    "| a | b |\n|---| : |\n"))
    (dolist (parser '(regexp elisp))
      (with-temp-buffer
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser parser)
        (should-not (md-render-tables-present-p))
        (md-mode-render)
        (should-not md-mode--table-widgets)
        (should (equal source (buffer-string)))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-long-table-preview-after-pipe-prose ()
  "Check only the adjacent header and delimiter, respecting escaped pipes."
  (with-temp-buffer
    (let ((source "| prose |\n| a\\|b | c |\n|:-|-:|"))
      (insert source)
      (md-mode)
      (setq-local md-render-block-parser 'regexp)
      (md-mode-render)
      (should (string-prefix-p "| prose |\n" (buffer-string)))
      (should (= 1 (length md-mode--table-widgets)))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-mode-long-table-plain-header ()
  "Keep the text of a one-column header without an outer pipe."
  (dolist (row '(0 1 2))
    (with-temp-buffer
      (insert "text\n| - |\n| a |\n")
      (md-mode)
      (goto-char (point-min))
      (forward-line row)
      (should (equal (md-mode--table-bounds) (list 1 (point-max) 1)))
      (md-mode-tab)
      (should (equal (buffer-string) "| text |\n|------|\n| a    |\n"))
      (should (looking-at-p (if (= row 2) "text" "a")))))
  (with-temp-buffer
    (insert "text\n| - |\n")
    (md-mode)
    (font-lock-ensure)
    (should (md-mode-tests--has-face-p "text" 'md-render-table-header)))
  (dolist (line '("" " " "|" "# heading" "    code" "- list" "> quote"
                  "---" "* * *" "~~~" "```"))
    (with-temp-buffer
      (insert line "\n| - |\n")
      (goto-char (point-min))
      (should-not (md-mode--table-bounds)))))

(ert-deftest md-mode-long-table-preview-dashes ()
  "Show dash cells outside the delimiter in both table previews."
  (dolist (parser '(regexp elisp))
    (with-temp-buffer
      (let ((source "| - | - |\n|---|---|\n| - | - |\n| --- | --- |\n"))
        (insert source)
        (md-mode)
        (setq-local md-render-block-parser parser)
        (md-mode-render)
        (should (= (how-many "│ +- +│" (point-min) (point-max)) 2))
        (should (string-search "│ --- " (buffer-string)))
        (md-mode-show-source)
        (should (equal source (buffer-string)))))))

(ert-deftest md-mode-long-table-short-delimiters ()
  "Recognize short aligned separators in commands and Font Lock."
  (dolist (separator '("|-|-|" "|--|--|" "|:-:|--:|"))
    (with-temp-buffer
      (insert "| Name | Count |\n" separator "\n| apple | 10 |\n")
      (md-mode)
      (font-lock-ensure)
      (should (md-mode-tests--has-face-p "Name" 'md-render-table-header))
      (forward-line 2)
      (should (equal (md-mode--table-bounds) (list 1 (point-max) 2)))
      (md-mode-align-tables)
      (goto-char (point-min))
      (should (md-mode--table-bounds))))
  (dolist (parser '(regexp elisp))
    (with-temp-buffer
      (insert "```\n| Name | Count |\n|-|-|\n| apple | 10 |\n```\n")
      (md-mode)
      (setq-local md-render-block-parser parser)
      (goto-char (point-min))
      (forward-line)
      (should-not (md-mode--table-bounds))
      (should-not (md-mode--match-table-header (point-max))))))

(ert-deftest md-mode-long-table-row-boundaries ()
  "Keep escaped pipes and empty lines consistent with cell splitting."
  (dolist (line '("" " | " "||" "plain" "a|" "|b" "a | b" "a\\|b"
                  "a\\\\|b" "a\\\\\\|b" "a\\|b | c" "\t|\t"
                  " |\r" "\u00a0|\u00a0"))
    (with-temp-buffer
      (insert "A|B\n---|---\n" line "\nafter\n")
      (goto-char (point-min))
      (let ((end (cadr (md-mode--table-bounds))))
        (forward-line 2)
        (should (= end (if (md-mode--table-row-cells)
                           (pos-bol 2)
                         (point))))))))

(ert-deftest md-mode-long-table-work-per-scan ()
  "Split only the header and delimiter and check fences once per table."
  (with-temp-buffer
    (insert "| A | B |\n|---|---|\n")
    (dotimes (_ 150) (insert "| a | b |\n"))
    (md-mode)
    (let ((split (symbol-function 'md-mode--table-row-cells))
          (inside (symbol-function 'md-mode--inside-fenced-block-p))
          (splits 0) (checks 0))
      (cl-letf (((symbol-function 'md-mode--table-row-cells)
                 (lambda () (cl-incf splits) (funcall split)))
                ((symbol-function 'md-mode--inside-fenced-block-p)
                 (lambda (pos) (cl-incf checks) (funcall inside pos))))
        (forward-line -1)
        (insert "x")
        (should (md-mode--table-bounds))
        (goto-char (point-min))
        (should (md-mode--match-table-header (point-max)))
        (should-not (md-mode--match-table-header (point-max)))
        (should (<= splits 4))
        (should (= checks 1))))))

(ert-deftest md-mode-long-table-misses ()
  "Stop repeated backward scans and invalidate misses on edits and widening."
  (with-temp-buffer
    (insert "A|B\nabc|def\n")
    (dotimes (_ 100) (insert "a|b\n"))
    (let ((probe (symbol-function 'md-mode--table-delimiter-width))
          (calls 0))
      (cl-letf (((symbol-function 'md-mode--table-delimiter-width)
                 (lambda () (cl-incf calls) (funcall probe))))
        (goto-char (point-min))
        (while (not (eobp))
          (should-not (md-mode--table-bounds))
          (forward-line))
        (should (< calls 500))))
    (goto-char (point-min))
    (forward-line)
    (delete-region (point) (pos-eol))
    (insert "---|---")
    (goto-char (point-max))
    (forward-line -1)
    (should (md-mode--table-bounds))
    (save-restriction
      (narrow-to-region (point) (point-max))
      (should-not (md-mode--table-bounds)))
    (should (md-mode--table-bounds))))

(ert-deftest md-mode-long-table-parser-change ()
  "Recheck fenced tables after changing the block parser."
  (with-temp-buffer
    (insert "~~~\nA|B\n---|---\na|b\n~~~\n")
    (goto-char (point-min))
    (forward-line)
    (let* ((md-render-block-parser 'regexp)
           (original (md-mode--table-bounds)))
      (let ((md-render-block-parser 'elisp))
        (should-not (md-mode--table-bounds)))
      (should (equal original (md-mode--table-bounds))))))

(ert-deftest md-mode-long-table-partial-redraw ()
  "Refresh only the affected lines and clear obsolete overflow overlays."
  (save-window-excursion
    (with-temp-buffer
      (set-window-buffer (selected-window) (current-buffer))
      (insert "A|B\n---|---\n")
      (dotimes (_ 20) (insert "one|two\n"))
      (let ((md-mode-clip-wide-tables t) (calls 0))
        (cl-letf (((symbol-function 'md-mode--visual-line-end-position)
                   (lambda () (cl-incf calls) (+ 2 (point)))))
          (md-mode)
          (goto-char (point-min))
          (forward-line 10)
          (setq calls 0)
          (md-mode--truncate-tables-in-region (1+ (point)) (+ 3 (point)))
          (should (= calls 1))
          (should (overlays-in (point) (pos-eol)))
          (delete-region (+ 3 (point)) (+ 4 (point)))
          (md-mode--truncate-tables-in-region (point) (pos-bol 2))
          (should-not (overlays-in (point) (pos-eol)))
          (forward-line -1)
          (should (overlays-in (point) (pos-eol))))))))

(ert-deftest md-mode-long-table-row-faces ()
  "Keep header and stripe faces on cell padding in both layouts."
  (let* ((source (concat "| Head | B |\n|---|---|\n"
                         "| One | a |\n| Two | b |\n| Three | c |"))
         (widget (widget-convert 'md-render-table-widget :value source)))
    (dolist (md-render-table-zebra-stripe '(nil t))
      (dolist (grid (list (md-render--table-widget-layout widget 70)
                          (md-mode-tests--with-table-pixel-mocks
                           (md-render--table-widget-layout widget 70))))
        (dolist (word '("Head" "One" "Two" "Three"))
          (let* ((start (string-search word grid))
                 (face (get-text-property (1- start) 'face grid))
                 (faces (ensure-list face)))
            (should (eq (and (memq 'md-render-table-header faces) t)
                        (equal word "Head")))
            (should (eq (and (memq 'md-render-table-zebra faces) t)
                        (and md-render-table-zebra-stripe
                             (equal word "Two"))))))))))

(ert-deftest md-mode-table-bounds-scan-is-linear ()
  (with-temp-buffer
    (insert "| A | B |\n| --- | --- |\n")
    (dotimes (_ 100)
      (insert "| one | two |\n"))
    (md-mode)
    (goto-char (point-min))
    (let ((parse (symbol-function 'md-mode--table-row-cells))
          (calls 0))
      (cl-letf (((symbol-function 'md-mode--table-row-cells)
                 (lambda ()
                   (setq calls (1+ calls))
                   (funcall parse))))
        (while (not (eobp))
          (should (equal (md-mode--table-bounds)
                         (list (point-min) (point-max) 2)))
          (forward-line 1)))
      (should (< calls 500)))))

(ert-deftest md-mode-table-bounds-cache-tracks-edits-and-restrictions ()
  (with-temp-buffer
    (insert "| A | B |\n| --- | --- |\n| one | two |\n")
    (md-mode)
    (goto-char (point-min))
    (let ((bounds (md-mode--table-bounds)))
      ;; Changing a returned list must not alter the cached result.
      (setcar bounds -1)
      (should (= (car (md-mode--table-bounds)) (point-min))))
    (forward-line 2)
    (save-restriction
      (narrow-to-region (point) (point-max))
      (should-not (md-mode--table-bounds)))
    (should (md-mode--table-bounds))
    (forward-line -1)
    ;; Keep the size unchanged so that only the character tick invalidates.
    (delete-region (point) (line-end-position))
    (insert "| abc | def |")
    (should-not (md-mode--table-bounds))))


(ert-deftest md-mode-setext-source-faces ()
  (with-temp-buffer
    (insert "First\n===\n\nSecond\n---\n")
    (md-mode)
    (font-lock-ensure)
    (should (md-mode-tests--has-face-p "First" 'md-render-header-1))
    (should (md-mode-tests--has-face-p "Second" 'md-render-header-2))))

(ert-deftest md-mode-setext-skips-front-matter-and-code ()
  (with-temp-buffer
    (insert "---\nupdated: date\n---\n\n```\nCode\n===\n```\n")
    (md-mode)
    (font-lock-ensure)
    (should-not (md-mode-tests--has-face-p "updated" 'md-render-header-2))
    (should-not (md-mode-tests--has-face-p "Code" 'md-render-header-1))))

(ert-deftest md-mode-setext-refontifies-after-underline-edit ()
  (with-temp-buffer
    (insert "Title\n===\n")
    (md-mode)
    (font-lock-ensure)
    (goto-char (point-min))
    (forward-line 1)
    (let ((start (point)))
      (delete-region start (line-end-position))
      (insert "---")
      (pcase-let ((`(,begin . ,end)
                   (funcall font-lock-extend-after-change-region-function
                            start (point) 3)))
        (font-lock-flush begin end)
        (font-lock-ensure begin end)))
    (should (md-mode-tests--has-face-p "Title" 'md-render-header-2))
    (goto-char (point-min))
    (forward-line 1)
    (delete-region (point) (line-end-position))
    (pcase-let ((`(,begin . ,end)
                 (funcall font-lock-extend-after-change-region-function
                          (point) (point) 3)))
      (font-lock-flush begin end)
      (font-lock-ensure begin end))
    (should-not (md-mode-tests--has-face-p "Title" 'md-render-header-2))))

(ert-deftest md-mode-issue-11-roundtrip ()
  (let ((source (concat "---\ncreated: 2026-09-04\nupdated: 2026-09-07\n---\n"
                        "\n# Heading level 1\n\n## Heading level 2\n"
                        "\nSetext heading level 1\n===\n"
                        "\nSetext heading level 2\n---\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (font-lock-ensure)
      (md-mode-render)
      (should-not (md-mode-tests--has-face-p
                   "updated:" 'md-render-header-2))
      (should (md-mode-tests--has-face-p
               "Setext heading level 1" 'md-render-header-1))
      (should (md-mode-tests--has-face-p
               "Setext heading level 2" 'md-render-header-2))
      (md-mode-show-source)
      (should (equal (buffer-string) source)))))

(provide 'md-mode-tests)

;;; md-mode-tests.el ends here
