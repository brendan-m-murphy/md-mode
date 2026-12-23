;;; md-inline-conformance.el --- Compare inline parsers on upstream inputs -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Optional developer test.  See test/inline-conformance.md for checkouts,
;; invocation and interpretation.  Read fixtures as text only.  Never run
;; command lines from the Pandoc test tree or follow links in the samples.

;;; Code:

(require 'cl-lib)
(require 'json)
(require 'ert)
(require 'md-mode)
(require 'md-parse-inline)
(require 'md-parse-entities)
(require 'md-render-pandoc)
(require 'subr-x)

(defconst md-inline-conformance--root
  (expand-file-name "../.." (file-name-directory load-file-name))
  "Default parent directory of the three checkouts.")

(defun md-inline-conformance--spec (file suite)
  "Read examples from FILE in commonmark-hs format, labelled by SUITE."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8-unix))
      (insert-file-contents file))
    (let ((fence (make-string 32 ?`)) (number 0) section cases)
      (while (re-search-forward (concat "^\\(?:#+ +\\(.*\\)\\|" fence " example\\)$")
                                nil t)
        (if (match-beginning 1)
            (setq section (match-string 1))
          (forward-line)
          (let ((start (point)))
            (re-search-forward "^\\.$")
            (push (list (format "%s:%d" suite (cl-incf number))
                        (if (equal suite "spec") section suite)
                        (subst-char-in-string ?→ ?\t
                                              (buffer-substring start (match-beginning 0))))
                  cases))
          (re-search-forward (concat "^" fence "$"))))
      (unless cases (error "No examples in %s" file))
      (nreverse cases))))

(defun md-inline-conformance--commands (directory)
  "Read standard input from Pandoc GFM command fixtures in DIRECTORY."
  (let (cases)
    (dolist (file (directory-files directory t "\\.md\\'"))
      (with-temp-buffer
        (insert-file-contents file)
        (while (re-search-forward "^% pandoc .*\\(?:-f +\\|--from=\\)gfm\\(?:[+ -].*\\)?$" nil t)
          (let ((id (format "pandoc/%s:%d" (file-name-base file) (line-number-at-pos))))
            (forward-line)
            (let ((start (point)))
              (unless (and (re-search-forward "^\\^D$\\|^```$" nil t)
                           (eq (char-after (match-beginning 0)) ?^))
                (error "Missing standard input terminator in %s" id))
              (push (list id "pandoc" (buffer-substring start (match-beginning 0)))
                    cases))))))
    (unless cases (error "No GFM command inputs in %s" directory))
    (nreverse cases)))

(defun md-inline-conformance--cases ()
  "Load Markdown examples from both upstream checkouts."
  (let ((commonmark (or (getenv "COMMONMARK_HS_DIR")
                        (expand-file-name "commonmark-hs" md-inline-conformance--root)))
        (pandoc (or (getenv "PANDOC_DIR")
                    (expand-file-name "pandoc" md-inline-conformance--root))))
    (append
     (md-inline-conformance--spec
      (expand-file-name "commonmark/test/spec.txt" commonmark) "spec")
     (md-inline-conformance--spec
      (expand-file-name "commonmark/test/regression.md" commonmark) "regression")
     (cl-loop for suite in '("strikethrough" "autolinks" "math" "pipe_tables"
                             "task_lists" "footnotes")
              append (md-inline-conformance--spec
                      (expand-file-name (concat "commonmark-extensions/test/" suite ".md")
                                        commonmark)
                      suite))
     (md-inline-conformance--commands (expand-file-name "test/command" pandoc)))))

(defun md-inline-conformance--tree (node)
  "Project Pandoc JSON NODE onto nested emphasis and link targets.
Ignore image descriptions, which are invisible in the inline preview."
  (cond
   ((listp node) (cl-mapcan #'md-inline-conformance--tree node))
   ((hash-table-p node)
    (let ((body (gethash "c" node)))
      (pcase (gethash "t" node)
        ("Image" nil)
        ("Link" (list (cons (car (nth 2 body))
                            (md-inline-conformance--tree (nth 1 body)))))
        ("Strong" (list (cons 'strong (md-inline-conformance--tree body))))
        ("Emph" (list (cons 'em (md-inline-conformance--tree body))))
        ("Strikeout" (list (cons 'strike (md-inline-conformance--tree body))))
        (_ (md-inline-conformance--tree body)))))))

(defun md-inline-conformance--pandoc (source)
  "Read SOURCE with the preview dialect before any HTML conversion."
  (with-temp-buffer
    (insert source)
    (let ((coding-system-for-read 'utf-8-unix)
          (coding-system-for-write 'utf-8-unix))
      (unless (eql 0 (call-process-region
                      (point-min) (point-max) "pandoc" t '(t nil) nil
                      "--sandbox" "-f" "gfm+sourcepos+tex_math_dollars-raw_html"
                      "-t" "json"))
        (error "Pandoc JSON reader failed")))
    (goto-char (point-min))
    (md-inline-conformance--tree
     (gethash "blocks" (json-parse-buffer :array-type 'list)))))

(defun md-inline-conformance--spans (spans)
  "Project Elisp SPANS onto the same nested structure in source order."
  (let ((pending (sort spans (lambda (a b) (< (cadr a) (cadr b))))))
    (cl-labels ((collect (limit)
                  (cl-loop while (and pending (< (cadar pending) limit))
                           for span = (pop pending)
                           collect (cons (or (nth 5 span) (car span))
                                         (collect (nth 4 span))))))
      (collect (point-max)))))

(defun md-inline-conformance--preview (source renderer)
  "Return inline properties for each character of SOURCE using RENDERER."
  (with-temp-buffer
    (insert source)
    (delay-mode-hooks (md-mode))
    (funcall renderer)
    (unless (equal source (buffer-string))
      (error "Inline renderer changed the source"))
    (cl-loop for pos from (point-min) below (point-max)
             collect (list (get-text-property pos 'face)
                           (get-text-property pos 'display)
                           (md-render-link-url-at-point pos)))))

(defun md-inline-conformance--compare (source)
  "Compare structure and per-character preview properties on SOURCE.
Return (RESULT EXPECTED ACTUAL FIRST-DIFFERENCE)."
  (let* ((expected (md-inline-conformance--pandoc source))
         (actual (with-temp-buffer
                   (insert source)
                   (delay-mode-hooks (md-mode))
                   (md-inline-conformance--spans (md-parse-inline))))
         (reference (md-inline-conformance--preview source #'md-render-pandoc-inline))
         (preview (md-inline-conformance--preview source #'md-render-elisp-inline))
         (diff (cl-mismatch reference preview :test #'equal)))
    (list (cond ((and actual (not expected)) 'extra)
                ((and expected (not actual)) 'missed)
                ((not (equal expected actual)) 'changed)
                (diff 'properties)
                (expected 'match)
                (t 'plain))
          expected actual (and diff (1+ diff)))))

(defconst md-inline-conformance--categories
  '(match plain missed extra changed properties)
  "Order of the result columns in the report.")

(defun md-inline-conformance-report ()
  "Print results and return the total counts and differing example IDs."
  (unless (and (executable-find "pandoc") (libxml-available-p))
    (user-error "Install Pandoc and use an Emacs build with libxml2"))
  (let* ((counts (make-hash-table :test #'equal))
         (categories md-inline-conformance--categories)
         (totals (make-vector (length categories) 0))
         (print-escape-newlines t)
         groups differences)
    (pcase-dolist (`(,id ,group ,source) (md-inline-conformance--cases))
      (unless (gethash group counts)
        (push group groups)
        (puthash group (make-vector (length categories) 0) counts))
      (pcase-let* ((`(,status ,expected ,actual ,pos)
                    (md-inline-conformance--compare source))
                   (index (cl-position status categories)))
        (cl-incf (aref (gethash group counts) index))
        (cl-incf (aref totals index))
        (unless (memq status '(match plain))
          (push id differences)
          (princ (format "%s %s %s %S\n" id group status source))
          (princ (format "  Pandoc %S  Elisp %S  first property difference %s\n"
                         expected actual (or pos "none"))))))
    (let ((row "%-40s %6s %6s %6s %6s %7s %10s\n"))
      (princ (apply #'format row "Section" categories))
      (dolist (group (nreverse groups))
        (princ (apply #'format row group (append (gethash group counts) nil))))
      (princ (apply #'format row "Total" (append totals nil))))
    (cons totals (nreverse differences))))

(defconst md-inline-conformance--differences
  '("spec:520" "spec:575" "spec:606" "regression:36" "strikethrough:2"
    "strikethrough:6" "strikethrough:7" "autolinks:2" "autolinks:6"
    "pipe_tables:3")
  "Known differences for the pinned upstream revisions and Pandoc 3.5.")

(ert-deftest md-inline-conformance-strikethrough ()
  "Check all eight extension inputs against GitHub-style formatting.
These expected trees were recorded with cmarkgfm 2025.10.22."
  (let* ((root (or (getenv "COMMONMARK_HS_DIR")
                   (expand-file-name "commonmark-hs" md-inline-conformance--root)))
         (file (expand-file-name "commonmark-extensions/test/strikethrough.md" root))
         (cases (md-inline-conformance--spec file "strikethrough"))
         (expected '(((strike (em))) ((strike)) ((strike)) ((strike))
                     ((strike) (strike)) nil ((strong)) nil)))
    (should (= (length cases) (length expected)))
    (cl-loop for (id _ source) in cases
             for tree in expected
             do (ert-info (id)
                  (with-temp-buffer
                    (insert source)
                    (should (equal (md-inline-conformance--spans (md-parse-inline))
                                   tree)))))))

(ert-deftest md-inline-conformance-autolinks ()
  "Check the 15 extension inputs against GitHub's Markdown API.
Use decoded URLs and include the fork's bare FTP exception in case 10."
  (let* ((root (or (getenv "COMMONMARK_HS_DIR")
                   (expand-file-name "commonmark-hs" md-inline-conformance--root)))
         (file (expand-file-name "commonmark-extensions/test/autolinks.md" root))
         (cases (md-inline-conformance--spec file "autolinks"))
         (expected
          '(("http://www.commonmark.org")
            ("http://www.foo.com" "http://example.com")
            ("http://www.commonmark.org/help")
            ("http://www.commonmark.org" "http://www.commonmark.org/a.b"
             "http://www.commonmark.org/~jm/foo/bar.pdf")
            ("http://www.google.com/search?q=Markup+(business)"
             "http://www.google.com/search?q=Markup+(business)")
            ("http://www.example.com/a[b]c" "http://www.example.com/a]b"
             "http://www.example.com/a(b]c")
            ("https://baidu.com")
            ("http://www.google.com/search?q=commonmark&hl=en"
             "http://www.google.com/search?q=commonmark")
            ("http://www.commonmark.org/he")
            ("http://commonmark.org"
             "https://encrypted.google.com/search?q=Markup+(business)"
             "ftp://foo.bar.baz")
            ("mailto:foo@bar.baz")
            ("mailto:hello+xyz@mail.example")
            ("mailto:a.b-c_d@a.b" "mailto:a.b-c_d@a.b")
            ("http://www.google.com/")
            ("https://en.wikipedia.org/wiki/St._Petersburg_paradox"
             "https://en.wikipedia.org/wiki/Liaison_(French)"
             "https://en.wikipedia.org/wiki/Frederick_III,_German_Emperor"))))
    (should (= (length cases) (length expected)))
    (cl-loop for (id _ source) in cases
             for urls in expected
             do (ert-info (id)
                  (with-temp-buffer
                    (insert source)
                    (should (equal (mapcar (lambda (span) (nth 5 span))
                                           (md-parse-inline))
                                   urls)))))))

(ert-deftest md-inline-conformance-named-references ()
  "Compare every bundled HTML name to Pandoc in a single document."
  (let* ((names (sort (hash-table-keys md-parse-entities-table) #'string<))
         (source (mapconcat (lambda (name) (concat "[x](" name ")"))
                            names "\n\n"))
         (expected (md-inline-conformance--pandoc source))
         (actual (with-temp-buffer
                   (insert source)
                   (md-inline-conformance--spans (md-parse-inline)))))
    (should (= (length names) 2125 (length actual) (length expected)))
    (cl-loop for name in names
             for pandoc in expected
             for elisp in actual
             do (ert-info (name) (should (equal pandoc elisp))))))

(ert-deftest md-inline-conformance-documents ()
  "Check inline preview properties across complete Pandoc documents."
  (let ((directory (or (getenv "PANDOC_DIR")
                       (expand-file-name "pandoc" md-inline-conformance--root))))
    (dolist (file '("MANUAL.txt" "doc/filters.md" "doc/lua-filters.md" "doc/faqs.md"))
      (ert-info (file)
        (let* ((source (with-temp-buffer
                         (insert-file-contents (expand-file-name file directory))
                         (buffer-string)))
               (expected (md-inline-conformance--preview source #'md-render-pandoc-inline))
               (actual (md-inline-conformance--preview source #'md-render-elisp-inline))
               (offset (cl-mismatch expected actual :test #'equal)))
          (when offset
            (ert-fail (format "%s differs on line %d" file
                              (1+ (cl-count ?\n source :end offset))))))))))

(ert-deftest md-inline-conformance-upstream ()
  "Detect changes in the known differences, including improvements."
  (pcase-let ((`(,totals . ,differences) (md-inline-conformance-report)))
    (should (equal differences md-inline-conformance--differences))
    (should (equal totals [249 544 1 5 2 2]))))

(provide 'md-inline-conformance)
;;; md-inline-conformance.el ends here
