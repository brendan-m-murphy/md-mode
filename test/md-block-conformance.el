;;; md-block-conformance.el --- Check prose boundaries -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Developer tests only.  See block-conformance.md for the measured
;; projection, baseline and replay commands.  No user configuration,
;; TextUI, Pandoc or Markdown rendering is involved.

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'md-parse-inline)
(require 'subr-x)

(defconst md-block-conformance--directory
  (file-name-directory (or load-file-name buffer-file-name)))

;;;; Each case is (FAMILY NUMBER SOURCE).  Keep upstream example numbers.

(defun md-block-conformance--fixtures (family)
  "Read the block examples from cmark-gfm test file FAMILY."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8-unix))
      (insert-file-contents
       (expand-file-name (format "test/%s.txt" family)
                         (getenv "CMARK_GFM_DIR"))))
    (when (eq family 'spec)
      (re-search-forward "^# Inlines$")
      (narrow-to-region (point-min) (match-beginning 0)))
    (goto-char (point-min))
    (let ((fence (make-string 32 ?`)) (number 0) cases)
      (while (re-search-forward (concat "^" fence " example\\(.*\\)$") nil t)
        (cl-incf number)
        (let ((disabled (member "disabled" (split-string (match-string 1)))))
          (forward-line)
          (let ((start (point)))
            (re-search-forward "^\\.$")
            (unless disabled
              (let ((source (buffer-substring start (match-beginning 0))))
                (push (list family number
                            (replace-regexp-in-string
                             "\r\n?" "\n" (subst-char-in-string ?→ ?\t source)))
                      cases))))
          (re-search-forward (concat "^" fence "$"))))
      (nreverse cases))))

(defconst md-block-conformance--upstream '(spec extensions regression)
  "Upstream suites, in report order.")

(defconst md-block-conformance--families
  '(items quotes fences html tables references headings footnotes)
  "Generated families in seed order.  Append new families at the end.")

(defun md-block-conformance--generate (family number seed)
  "Generate a document for FAMILY, NUMBER and SEED independently.
Use a local Park-Miller sequence so replay ignores Emacs random state.
Every @ marks a distinct probe, including those in protected text."
  (let* ((offset (cl-position family md-block-conformance--families))
         (state (1+ (mod (+ seed (* 104729 number) (* 1000003 offset))
                         2147483646)))
         (index 0))
    (cl-labels
        ((pick (&rest choices)
           (setq state (mod (* state 48271) 2147483647))
           (nth (mod state (length choices)) choices))
         (gap () (pick "\n" "\n" "\n\n"))
         (pad () (pick "" " " "  " "   " "    " "      " "\t"))
         (marker () (pick "- " "* " "1. " "2) " "10. " "- [x] "))
         (wrap (text)
           (let* ((prefix (pick "> " "> > " "- " "1. " "  - " ""))
                  (continuation (if (string-prefix-p ">" prefix) prefix
                                  (make-string (length prefix) ?\s))))
             (concat prefix (replace-regexp-in-string
                             "\n" (concat "\n" continuation) text t t)))))
      (let* ((body
              (pcase family
                ('items
                 (concat (marker) "@ *@" (gap) (pad) (marker) "@*"
                         (gap) (pad) "**@** [@](/item)"))
                ('quotes
                 (concat (pick "> " ">> " "> - ") "@ *@" (gap)
                         (pick "" "> " ">> " "  ") "@* [@](" "\n"
                         (pick "" "> " "> > " "    ") "/quote) ~@~"))
                ('fences
                 (let ((fence (pick "```" "~~~" "````")))
                   (concat (marker) "*@" (gap) (pad) fence (pick "" "elisp")
                           "\n" (pad) "@* [@](/code)" (gap)
                           (pad) (pick fence (concat fence "`") "") "\n**@**")))
                ('html
                 (pcase-let ((`(,open ,close)
                              (pick '("<div>" "</div>") '("<!--" "-->")
                                    '("<pre>" "</pre>") '("<x>" "</x>"))))
                   (concat (marker) "*@" (gap) (pad) open (gap)
                           (pad) "@* **@**" "\n" close (gap) "[ @ ](/after)")))
                ('tables
                 (concat "@ *@" (gap) (pick "| " "") "@* | **@**\n"
                         (pick "---|---" "|:--|--:|" "|--|" "--- | -- | -")
                         "\n" (pick "| * @ | @ |" "| *@ | @* |" "@ | @ | * @"
                                    "| @\\|@ | [@](/cell) |" "*@*")))
                ('references
                 (concat "[@][r]" (gap) (pad) "[r]: " (pick "" "\n  ")
                         "/target" (pick "" " \"*@*\"" "\n  \"*@*\"")
                         (gap) (pad) "[@][r]"))
                ('headings
                 (concat "@ *@" (gap) (pad)
                         (pick "===" "---" "- - -" "# **@**" "##@" "1. @")
                         (gap) (pad) "@* ~@~"))
                ('footnotes
                 (concat "@[^n]" (gap) "[^n]: *@" (gap) (pad)
                         "@* [@](/note)" (gap) (pad) "**@**"))))
             (wrapped (pcase (pick 0 0 1 2)
                        (0 body) (1 (wrap body)) (2 (wrap (wrap body)))))
             (source (concat (pick "" "*@*\n" "- @\n" "> @\n\n"
                                   "1. @\n" "@\n\n")
                             wrapped (gap) (pad)
                             (pick "after *@*" "after [@](/after)"
                                   "**@** after" "~@~ after")
                             "\n")))
        (replace-regexp-in-string
         "@" (lambda (_) (format "z%d" (cl-incf index))) source t t)))))

(defun md-block-conformance--cases (seed count)
  "Return the fixtures and COUNT documents per family for SEED."
  (append (cl-mapcan #'md-block-conformance--fixtures
                     md-block-conformance--upstream)
          (cl-loop for family in md-block-conformance--families
                   append (cl-loop for number from 1 to count
                                   collect (list family number
                                                 (md-block-conformance--generate
                                                  family number seed))))))

;;;; Shared projection

(defun md-block-conformance--tokens (text probes)
  "Extract words from TEXT, or just numbered PROBES."
  (if probes
      (let ((start 0) tokens)
        (while (string-match "z[0-9]+" text start)
          (push (match-string 0 text) tokens)
          (setq start (match-end 0)))
        (nreverse tokens))
    (split-string text "[^[:alnum:]]+" t)))

(defun md-block-conformance--styles (kind url text)
  "Associate probes in TEXT with their formatting KIND and link URL."
  (cl-loop for token in (md-block-conformance--tokens text t)
           collect (concat token ":" kind url)))

(defun md-block-conformance--actual (source probes)
  "Project the current scanner's prose ranges and optional PROBES in SOURCE."
  (with-temp-buffer
    (insert source)
    (let* ((case-fold-search t)
           (ranges (md-parse-inline--blocks (make-hash-table :test #'equal)))
           (groups
            (cl-loop for (begin . end) in ranges
                     for tokens = (md-block-conformance--tokens
                                   (buffer-substring begin end) probes)
                     when tokens collect tokens))
           (styles
            (when probes
              (cl-loop for (kind _ left right _ url) in (md-parse-inline)
                       append (md-block-conformance--styles
                               (symbol-name kind) url
                               (buffer-substring left right))))))
      (unless (equal source (buffer-string))
        (error "Scanner changed the input"))
      (list groups (sort styles #'string<)))))

(defun md-block-conformance--field ()
  "Read one NUL-terminated field, failing on truncated output."
  (let ((start (point)))
    (search-forward "\0")
    (buffer-substring start (1- (point)))))

(defun md-block-conformance--expected (probes)
  "Read a document from the adapter and project text and optional PROBES."
  (let (leaves styles)
    (cl-loop for kind = (md-block-conformance--field)
             until (string-empty-p kind)
             for value = (md-block-conformance--field)
             for text = (md-block-conformance--field)
             do (if (member kind '("paragraph" "heading" "table_cell"))
                    (push (list (string-to-number value) kind text) leaves)
                  (when probes
                    (let ((name (pcase kind
                                  ("emph" "em") ("strikethrough" "strike")
                                  ((or "strong" "link") kind)
                                  (_ (error "Unknown node %s" kind)))))
                      (setq styles (nconc (md-block-conformance--styles
                                           name value text) styles))))))
    ;; cmark moves referenced footnotes to the end.  Keep source order,
    ;; including the original order of cells on the same line.
    (setq leaves (cl-stable-sort (nreverse leaves) #'< :key #'car))
    (list (cl-loop for (_ _ text) in leaves
                   for tokens = (md-block-conformance--tokens text probes)
                   when tokens collect tokens)
          (sort styles #'string<)
          leaves)))

(defun md-block-conformance--compare (cases function)
  "Compare CASES and pass each case and both results to FUNCTION."
  (with-temp-buffer
    (dolist (case cases)
      (when (string-search "\0" (nth 2 case)) (error "NUL in fixture"))
      (insert (nth 2 case) "\0"))
    (let ((coding-system-for-read 'utf-8-unix)
          (coding-system-for-write 'utf-8-unix)
          (program (or (getenv "MD_BLOCK_REFERENCE")
                       (error "Use test/run-block-conformance.sh"))))
      (unless (eql 0 (call-process-region (point-min) (point-max) program
                                          t '(t nil) nil))
        (error "The cmark-gfm adapter failed")))
    (goto-char (point-min))
    (dolist (case cases)
      (let ((probes (memq (car case) md-block-conformance--families)))
        (funcall function case (md-block-conformance--expected probes)
                 (md-block-conformance--actual (nth 2 case) probes))))
    (unless (eobp) (error "Unexpected trailing cmark-gfm output"))))

;;;; Reporting and replay

(defun md-block-conformance--result (expected actual)
  "Classify the differences between EXPECTED and ACTUAL."
  (let ((groups (equal (car expected) (car actual)))
        (styles (equal (cadr expected) (cadr actual))))
    (cond ((and groups styles) ?.)
          (groups ?F)
          (styles ?B)
          (t ?X))))

(defun md-block-conformance--scores (seed count)
  "Return per-family result strings for COUNT samples each with SEED.
A dash preserves the position of disabled upstream examples."
  (let ((previous 0) scores)
    (md-block-conformance--compare
     (md-block-conformance--cases seed count)
     (lambda (case expected actual)
       (pcase-let ((`(,family ,number ,_) case))
         (unless (eq family (caar scores))
           (push (list family) scores)
           (setq previous 0))
         (dotimes (_ (- number previous 1)) (push ?- (cdar scores)))
         (setq previous number)
         (push (md-block-conformance--result expected actual) (cdar scores)))))
    (cl-loop for (family . values) in (nreverse scores)
             collect (cons family (concat (nreverse values))))))

(defun md-block-conformance--row (name scores generated)
  "Print one row of SCORES under NAME, including styles when GENERATED."
  (let* ((count (- (length scores) (cl-count ?- scores)))
         (both (cl-count ?. scores))
         (groups (+ both (cl-count ?F scores)))
         (styles (+ both (cl-count ?B scores))))
    (princ (format "%-16s %6d %8d %8s %8s\n" name count groups
                   (if generated styles "-") (if generated both "-")))))

(defun md-block-conformance--summary (scores)
  "Print the per-family and separate aggregate results for SCORES."
  (princ "Family            Cases   Groups   Styles     Both\n")
  (dolist (families (list md-block-conformance--upstream
                          md-block-conformance--families))
    (let ((generated (eq families md-block-conformance--families)) rows)
      (dolist (family families)
        (let ((values (alist-get family scores)))
          (md-block-conformance--row family values generated)
          (push values rows)))
      (md-block-conformance--row (if generated "Generated" "Upstream")
                                 (apply #'concat rows) generated))))

(defun md-block-conformance-report (&optional seed count)
  "Print comparison totals for SEED and COUNT documents per family.
Return the per-case scores without updating the checked-in baseline."
  (let ((scores (md-block-conformance--scores (or seed 1) (or count 512))))
    (md-block-conformance--summary scores)
    scores))

(defun md-block-conformance-show (family number &optional seed)
  "Replay one document by FAMILY and NUMBER with optional SEED."
  (let ((case (if (memq family md-block-conformance--families)
                  (list family number (md-block-conformance--generate
                                       family number (or seed 1)))
                (cl-find number (md-block-conformance--fixtures family)
                         :key #'cadr))))
    (unless case (error "No active example %s:%d" family number))
    (md-block-conformance--compare
     (list case)
     (lambda (_ expected actual)
       (princ (format "%s:%d [%c]\n%s\n" family number
                      (md-block-conformance--result expected actual)
                      (nth 2 case)))
       (let ((print-escape-newlines t))
         (princ (format "cmark-gfm leaves (line, kind, text): %S\n"
                        (nth 2 expected)))
         (princ (format "cmark-gfm groups: %S\nmd-mode groups:   %S\n"
                        (car expected) (car actual)))
         (when (memq family md-block-conformance--families)
           (princ (format "cmark-gfm styles: %S\nmd-mode styles:   %S\n"
                          (cadr expected) (cadr actual)))))))))

(defun md-block-conformance--baseline (scores)
  "Serialize SCORES into rows of at most 64 examples."
  (with-temp-buffer
    (pcase-dolist (`(,family . ,values) scores)
      (cl-loop for offset from 0 below (length values) by 64
               do (insert (format "%-12s %4d %s\n" family (1+ offset)
                                  (substring values offset
                                             (min (length values)
                                                  (+ offset 64)))))))
    (buffer-string)))

(defun md-block-conformance-dump ()
  "Print the default baseline to stdout for review."
  (princ (md-block-conformance--baseline (md-block-conformance--scores 1 512))))

(ert-deftest md-block-conformance-reference ()
  "Verify cell order, protected ranges, links and document isolation."
  (let* ((source (concat "> *z1*\n> z2\n\n"
                         "| z3 | **z4** |\n| --- | --- |\n\n"
                         "```\n*z5*\n```\n\n<div>\n*z6*\n\n"
                         "[z7][r]\n\n[r]: /target\n"))
         (cases (list (list 'tables 1 source) '(references 1 "[z8][r]\n")))
         (results '(((("z1" "z2") ("z3") ("z4") ("z7"))
                     ("z1:em" "z4:strong" "z7:link/target"))
                    ((("z8")) nil))))
    (md-block-conformance--compare
     cases
     (lambda (_ expected actual)
       (let ((result (pop results)))
         (should (equal result (cl-subseq expected 0 2)))
         (should (equal result actual)))))
    (should-not results)))

(ert-deftest md-block-conformance-empty-leaves ()
  "Keep an empty heading and a padded table cell free of stray text."
  (md-block-conformance--compare
   '((spec 1 "#\n\n| a | b |\n|---|---|\n| c |\n"))
   (lambda (_ expected actual)
     (should (equal (mapcar #'caddr (nth 2 expected)) '("" "a" "b" "c" "")))
     (should (equal (car expected) '(("a") ("b") ("c"))))
     (should (equal (car expected) (car actual))))))

(ert-deftest md-block-conformance-classification ()
  "Distinguish a split paragraph from lost formatting on the same words."
  (let ((expected '((("z1" "z2")) ("z1:em"))))
    (should (eq ?. (md-block-conformance--result expected expected)))
    (should (eq ?B (md-block-conformance--result
                    expected '((("z1") ("z2")) ("z1:em")))))
    (should (eq ?F (md-block-conformance--result
                    expected '((("z1" "z2")) nil))))
    (should (eq ?X (md-block-conformance--result
                    expected '((("z2")) nil))))))

(ert-deftest md-block-conformance-corpus ()
  "Identify changed cases, including improvements, against the baseline."
  (let* ((scores (md-block-conformance-report))
         (baseline (with-temp-buffer
                     (insert-file-contents
                      (expand-file-name "block-baseline.txt"
                                        md-block-conformance--directory))
                     (buffer-string)))
         (result (md-block-conformance--baseline scores)))
    (when-let* ((pos (cl-mismatch result baseline)))
      (with-temp-buffer
        (insert result)
        (goto-char (1+ pos))
        (beginning-of-line)
        (if (looking-at "\\([a-z]+\\) +\\([0-9]+\\) ")
            (ert-fail
             (format "First change at %s:%d.  Run md-block-conformance-show."
                     (match-string 1)
                     (+ (string-to-number (match-string 2))
                        (- (1+ pos) (match-end 0)))))
          (ert-fail "Block baseline length changed"))))))

(provide 'md-block-conformance)
;;; md-block-conformance.el ends here
