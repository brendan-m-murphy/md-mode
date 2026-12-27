;;; md-block-conformance.el --- Check block boundaries -*- lexical-binding: t; -*-

;; SPDX-License-Identifier: GPL-3.0-or-later

;;; Commentary:

;; Developer tests only.  See block-conformance.md for the measured
;; projections, baselines and replay commands.  Use temporary buffers
;; and pinned fixtures, without loading user configuration.

;;; Code:

(require 'cl-lib)
(require 'ert)
(require 'md-parse-inline)
(require 'md-parse-block)
(require 'md-mode)
(require 'subr-x)

(defconst md-block-conformance--directory
  (file-name-directory (or load-file-name buffer-file-name)))

;;;; Each case is (FAMILY NUMBER SOURCE).  Keep upstream example numbers.

(defconst md-block-conformance--review
  (list (concat "- ```sh\n  ls\n  ```\n\n## Next\n\nThen [read](u) this.\n\n"
                "```sh\npwd\n```\n\n| a | b |\n|---|---|\n| c | d |\n")
        "~~~sh\n# not a heading\n~~~\n"
        "> ```\n> a\n> ```\n"
        "a | b\n---|---\nc | d\n"
        "```sh\npwd\n```\n\n## Next\n\n| a | b |\n|---|---|\n| c | d |\n")
  "Issue #3 examples in order, followed by a working preview control.")

(defconst md-block-conformance--documents
  '("MANUAL.txt" "doc/custom-readers.md" "doc/custom-writers.md"
    "doc/customizing-pandoc.md" "doc/epub.md" "doc/extras.md" "doc/faqs.md"
    "doc/filters.md" "doc/getting-started.md" "doc/jats.md"
    "doc/libraries.md" "doc/lua-filters.md" "doc/nix.md" "doc/org.md"
    "doc/pandoc-lua.md" "doc/pandoc-server.md" "doc/press.md"
    "doc/short-guide-to-pandocs-sources.md" "doc/typst-property-output.md"
    "doc/using-the-pandoc-api.md")
  "Pinned Pandoc files in replay order.  Append new files at the end.")

(defun md-block-conformance--fixtures (family)
  "Return the numbered inputs for FAMILY."
  (pcase family
    ('review
     (cl-loop for source in md-block-conformance--review
              for number from 1 collect (list family number source)))
    ('pandoc
     (cl-loop for file in md-block-conformance--documents
              for number from 1
              collect (list family number
                            (with-temp-buffer
                              (insert-file-contents
                               (expand-file-name file (getenv "PANDOC_DIR")))
                              (buffer-string)))))
    (_ (md-block-conformance--examples family))))

(defun md-block-conformance--examples (family)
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
                     (append md-block-conformance--upstream '(review pandoc)))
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

(defun md-block-conformance--span (kind start end &optional parents)
  "Convert renderer bounds START to END to a KIND nested under PARENTS.
Use one-based lines and inclusive UTF-8 byte columns like cmark-gfm.
The renderer includes leading indentation and, for fences, a newline."
  (save-excursion
    (goto-char start)
    (skip-chars-forward " \t" end)
    (let ((line (line-number-at-pos))
          (column (1+ (- (position-bytes (point)) (position-bytes (pos-bol))))))
      (goto-char end)
      (when (eq (char-before) ?\n) (backward-char))
      ;; cmark-gfm moves each referenced definition to the document root.
      (list kind (cl-loop with depth = 0
                          for parent in parents
                          do (cond ((consp parent) (setq depth 1))
                                   ((eq parent 'quote) (cl-incf depth))
                                   (t (cl-incf depth 2)))
                          finally return depth)
            line column (line-number-at-pos)
            (- (position-bytes (point)) (position-bytes (pos-bol)))))))

(defun md-block-conformance--renderer ()
  "Collect the blocks used for preview layout and formatting."
  (let* ((blocks (md-render--source-blocks))
         (ranges (md-render--block-ranges blocks))
         (tables (md-render--find-tables (md-render-sort-ranges ranges))))
    (append (cl-loop for block in blocks
                     for (start . end) in ranges
                     for node = (alist-get :fence block)
                     collect (md-block-conformance--span
                              "fence" (or (plist-get node :open) start) end
                              (plist-get node :parents)))
            (cl-loop for table in tables
                     collect (md-block-conformance--span
                              "table" (plist-get table :start)
                              (plist-get table :end)
                              (plist-get table :parents)))
            (when (eq md-render-block-parser 'elisp)
              (cl-loop for node in (plist-get (md-parse-block-document) :nodes)
                       for type = (plist-get node :type)
                       for start = (plist-get node :start)
                       for parents = (plist-get node :parents)
                       when (eq type 'heading)
                       collect (append
                                (md-block-conformance--span
                                 "heading" (plist-get node :block-start)
                                 (plist-get node :block-end) parents)
                                (list (plist-get node :level)
                                      (md-parse-block-body node)))
                       when (eq type 'thematic-break)
                       collect (md-block-conformance--span
                                "thematic_break" start (plist-get node :end)
                                parents))))))

(defun md-block-conformance--note-lines ()
  "Return referenced definition line numbers in order of first use."
  (let* ((notes (plist-get (md-parse-block-document) :footnotes))
         (used (seq-filter (lambda (note) (plist-get note :number)) notes)))
    (cl-loop for note in (seq-sort-by (lambda (note) (plist-get note :number))
                                      #'< used)
             collect (line-number-at-pos (plist-get note :start)))))

(defun md-block-conformance--actual (source probes)
  "Project the current scanner's prose ranges and optional PROBES in SOURCE."
  (with-temp-buffer
    (insert source)
    (let* ((case-fold-search t)
           (parsed (eq md-render-block-parser 'elisp))
           (groups
            (if parsed
                (cl-loop for node in (plist-get (md-parse-block-document) :nodes)
                         unless (eq (plist-get node :type) 'fence)
                         when (md-block-conformance--tokens
                               (md-parse-block-body node) probes)
                         collect it)
              (cl-loop for (begin end) in (md-parse-inline--blocks
                                           (make-hash-table :test #'equal))
                       for tokens = (md-block-conformance--tokens
                                     (buffer-substring begin end) probes)
                       when tokens collect tokens)))
           (styles
            (when probes
              (cl-loop for (kind _ left right _ url)
                       in (md-parse-inline md-render-block-parser)
                       append (md-block-conformance--styles
                               (symbol-name kind) url
                               (buffer-substring left right))))))
      (let ((blocks (md-block-conformance--renderer)))
        (unless (equal source (buffer-string))
          (error "Block detection changed the input"))
        (list groups (sort styles #'string<) blocks nil
              (and parsed (md-block-conformance--note-lines)))))))

(defun md-block-conformance--field ()
  "Read one NUL-terminated field, failing on truncated output."
  (let ((start (point)))
    (search-forward "\0")
    (buffer-substring start (1- (point)))))

;; Both results are (GROUPS STYLES BLOCKS LEAVES FOOTNOTE-LINES).
;; Only the reference includes LEAVES.  BLOCKS are records with a type,
;; depth, start line and column, and end line and column.  Renderer
;; records include headings and rules in the opt-in parser.  Heading
;; records also carry the level and unrendered title.
(defun md-block-conformance--expected (probes)
  "Read a document from the adapter and project text and optional PROBES."
  (let (leaves styles blocks)
    (cl-loop for kind = (md-block-conformance--field)
             until (string-empty-p kind)
             for value = (md-block-conformance--field)
             for text = (md-block-conformance--field)
             do (if (equal kind "block")
                    (pcase-let* ((`(,name . ,coords) (split-string value))
                                 (span (cons name (mapcar #'string-to-number
                                                          coords))))
                      (when (equal name "heading")
                        (setq span (append span (list text))))
                      (push span blocks)
                      (when (member name '("paragraph" "heading" "table_cell"))
                        (push (list (nth 2 span) name text) leaves)))
                  (when probes
                    (let ((name (pcase kind
                                  ("emph" "em") ("strikethrough" "strike")
                                  ((or "strong" "link") kind)
                                  (_ (error "Unknown node %s" kind)))))
                      (setq styles (nconc (md-block-conformance--styles
                                           name value text) styles))))))
    ;; cmark moves referenced footnotes to the end.  Keep source order,
    ;; including the original order of cells on the same line.
    (setq leaves (cl-stable-sort (nreverse leaves) #'< :key #'car)
          blocks (nreverse blocks))
    (list (cl-loop for (_ _ text) in leaves
                   for tokens = (md-block-conformance--tokens text probes)
                   when tokens collect tokens)
          (sort styles #'string<)
          blocks leaves
          (cl-loop for (kind _ line) in blocks
                   when (equal kind "footnote_definition") collect line))))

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

(defun md-block-conformance--spans (result kind)
  "Return the block spans of KIND in RESULT in source order.
Compare starts and depths for headings and rules.  cmark-gfm sometimes
ends these on the following line.  Also check heading levels and titles
without trailing whitespace."
  (cl-stable-sort
   (cl-loop for span in (nth 2 result)
            when (equal kind (car span))
            collect (pcase kind
                      ("heading"
                       (append (cl-subseq span 0 4)
                               (list (nth 6 span)
                                     (string-trim-right (nth 7 span)))))
                      ("thematic_break" (cl-subseq span 0 4))
                      (_ span)))
   #'< :key #'caddr))

(defun md-block-conformance--view-result (expected actual)
  "Compare positions in EXPECTED and ACTUAL before checking depth.
D means every span was found but at least one depth was wrong."
  (let ((fences (md-block-conformance--spans expected "fence"))
        (tables (md-block-conformance--spans expected "table"))
        (code (md-block-conformance--spans actual "fence"))
        (grid (md-block-conformance--spans actual "table")))
    (cond ((not (or fences tables code grid)) ?-)
          ((and (equal fences code) (equal tables grid)) ?.)
          ((equal (mapcar #'cddr fences) (mapcar #'cddr code))
           (if (equal (mapcar #'cddr tables) (mapcar #'cddr grid)) ?D ?T))
          ((equal (mapcar #'cddr tables) (mapcar #'cddr grid)) ?C)
          (t ?X))))

(defun md-block-conformance--scores (seed count &optional check)
  "Return results for SEED and COUNT samples per family.
When supplied, call CHECK with the case and both projections."
  (let ((previous 0) scores)
    (md-block-conformance--compare
     (md-block-conformance--cases seed count)
     (lambda (case expected actual)
       (when check (funcall check case expected actual))
       (pcase-let ((`(,family ,number ,_) case))
         (unless (eq family (caar scores))
           (push (list family nil nil) scores)
           (setq previous 0))
         (let ((entry (car scores)))
           (dotimes (_ (- number previous 1))
             (push ?- (cadr entry))
             (push ?- (caddr entry)))
           (setq previous number)
           (push (md-block-conformance--result expected actual) (cadr entry))
           (push (md-block-conformance--view-result expected actual)
                 (caddr entry))))))
    (cl-loop for (family scanner view) in (nreverse scores)
             collect (list family (concat (nreverse scanner))
                           (concat (nreverse view))))))

(defun md-block-conformance--row (name scores view generated)
  "Print SCORES and VIEW results under NAME, with styles when GENERATED."
  (let* ((count (- (length scores) (cl-count ?- scores)))
         (both (cl-count ?. scores))
         (groups (+ both (cl-count ?F scores)))
         (styles (+ both (cl-count ?B scores)))
         (checked (- (length view) (cl-count ?- view)))
         (exact (cl-count ?. view))
         (position (+ exact (cl-count ?D view))))
    (princ (format "%-16s %6d %8d %8s %8s %12s %10s\n" name count groups
                   (if generated styles "-") (if generated both "-")
                   (if (zerop checked) "-"
                     (format "%d/%d" position checked))
                   (if (zerop position) "-" (format "%d/%d" exact position))))))

(defun md-block-conformance--summary (scores)
  "Print the per-family and separate aggregate results for SCORES."
  (princ "Family            Cases   Groups   Styles     Both    Positions      Depth\n")
  (dolist (families (list md-block-conformance--upstream
                          md-block-conformance--families '(review pandoc)))
    (let ((generated (eq families md-block-conformance--families)) rows views)
      (dolist (family families)
        (pcase-let ((`(,scanner ,view) (alist-get family scores)))
          (md-block-conformance--row family scanner view generated)
          (push scanner rows)
          (push view views)))
      (when (or generated (eq families md-block-conformance--upstream))
        (md-block-conformance--row (if generated "Generated" "Upstream")
                                   (apply #'concat rows) (apply #'concat views)
                                   generated)))))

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
       (princ (format "%s:%d [scanner %c, renderer %c]\n%s\n" family number
                      (md-block-conformance--result expected actual)
                      (md-block-conformance--view-result expected actual)
                      (if (eq family 'pandoc)
                          (nth (1- number) md-block-conformance--documents)
                        (nth 2 case))))
       (if (eq family 'pandoc)
           (dolist (kind '("fence" "table"))
             (princ (format "cmark-gfm %s: %S\nmd-mode %s: %S\n"
                            kind (md-block-conformance--spans expected kind)
                            kind (md-block-conformance--spans actual kind))))
         (princ (format "cmark-gfm blocks (kind depth L C L C [level title]): %S\n"
                        (nth 2 expected)))
         (princ (format "md-mode blocks: %S\n" (nth 2 actual)))
         (let ((print-escape-newlines t))
           (princ (format "cmark-gfm leaves (line, kind, text): %S\n"
                          (nth 3 expected)))
           (princ (format "cmark-gfm groups: %S\nmd-mode groups:   %S\n"
                          (car expected) (car actual)))
           (when (memq family md-block-conformance--families)
             (princ (format "cmark-gfm styles: %S\nmd-mode styles:   %S\n"
                            (cadr expected) (cadr actual))))))))))

(defun md-block-conformance--baseline (scores)
  "Serialize SCORES into rows of at most 64 examples."
  (with-temp-buffer
    (pcase-dolist (`(,family ,scanner ,view) scores)
      (cl-loop for offset from 0 below (length scanner) by 64
               for end = (min (length scanner) (+ offset 64))
               for rendered = (substring view offset end)
               do (insert (format "%-12s %4d %s" family (1+ offset)
                                  (substring scanner offset end)))
               unless (string-match-p "\\`-+\\'" rendered)
               do (insert " " rendered)
               do (insert "\n")))
    (buffer-string)))

(defun md-block-conformance-dump ()
  "Print the selected parser's baseline to stdout for review."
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
         (should (equal result (cl-subseq actual 0 2))))))
    (should-not results)))

(ert-deftest md-block-conformance-empty-leaves ()
  "Keep an empty heading and a padded table cell free of stray text."
  (md-block-conformance--compare
   '((spec 1 "#\n\n| a | b |\n|---|---|\n| c |\n"))
   (lambda (_ expected actual)
     (should (equal (mapcar #'caddr (nth 3 expected)) '("" "a" "b" "c" "")))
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

(defun md-block-conformance--outcomes (text)
  "Index baseline TEXT by family and example, preserving disabled IDs."
  (let ((cases (make-hash-table :test #'equal)))
    (dolist (line (split-string text "\n" t))
      (pcase-let* ((`(,family ,number ,scanner . ,rest) (split-string line))
                   (view (or (car rest) (make-string (length scanner) ?-))))
        (unless (and (string-match-p "\\`[.BFX-]+\\'" scanner)
                     (string-match-p "\\`[.CDTX-]+\\'" view)
                     (= (length scanner) (length view)))
          (error "Malformed baseline row %s" line))
        (dotimes (i (length scanner))
          (let ((key (cons family (+ (string-to-number number) i))))
            (puthash key (string (aref scanner i) (aref view i)) cases)))))
    cases))

(defun md-block-conformance--failures (status)
  "List what failed in two-character STATUS."
  (when status
    (append (pcase (aref status 0)
              (?B '(groups)) (?F '(styles)) (?X '(groups styles)))
            (pcase (aref status 1)
              (?C '(fences)) (?T '(tables)) (?X '(fences tables))))))

(defun md-block-conformance--changes (before after &optional guard)
  "Compare BEFORE and AFTER, including partial fixes.
Count each document once per direction, even if several checks changed.
With GUARD, report all changes and fail on any regression."
  (let* ((old (md-block-conformance--outcomes before))
         (new (md-block-conformance--outcomes after))
         (keys (delete-dups (append (hash-table-keys old)
                                    (hash-table-keys new))))
         totals lines)
    (dolist (key keys)
      (let ((from (gethash key old)) (to (gethash key new)))
        (unless (equal from to)
          (let* ((family (car key))
                 (a (md-block-conformance--failures from))
                 (b (md-block-conformance--failures to))
                 (fixed (and to (/= (aref to 0) ?-)
                             (cl-set-difference a b)))
                 (broken (cl-set-difference b a)))
            ;; Only compare depth when both versions located every span.
            (when (and from to)
              (pcase (list (aref from 1) (aref to 1))
                (`(?. ?D) (push 'depth broken))
                (`(?D ?.) (push 'depth fixed))))
            (unless (assoc family totals)
              (push (list family 0 0) totals))
            (when fixed (cl-incf (cadr (assoc family totals))))
            (when broken (cl-incf (caddr (assoc family totals))))
            (push (format "%s:%d %s -> %s%s%s\n" family (cdr key)
                          (or from "absent") (or to "absent")
                          (if fixed (format " fixed %s" fixed) "")
                          (if broken (format " broken %s" broken) ""))
                  lines)))))
    (with-temp-buffer
      (pcase-dolist (`(,family ,fixed ,broken) (reverse totals))
        (insert (format "%s  %d fixed  %d broken\n" family fixed broken)))
      (dolist (line (nreverse lines)) (insert line))
      (when (and guard (cl-some (lambda (row) (> (caddr row) 0)) totals))
        (princ (buffer-string))
        (ert-fail "A previously passing block check regressed"))
      (buffer-string))))

(ert-deftest md-block-conformance-changes ()
  "Report mixed changes, new failures and later rows even at equal totals."
  (let ((report (md-block-conformance--changes
                 "spec 1 .B -C\nitems 65 XB.\n"
                 "spec 1 B. --\nitems 65 .FX\n")))
    (dolist (message '("spec  1 fixed  1 broken" "items  2 fixed  2 broken"
                       "spec:1 .- -> B- broken (groups)"
                       "spec:2 BC -> .- fixed (groups fences)"
                       "items:65 X- -> .- fixed (groups styles)"
                       "items:66 B- -> F- fixed (groups) broken (styles)"
                       "items:67 .- -> X- broken (groups styles)"))
      (should (string-search message report)))))

(ert-deftest md-block-conformance-structure ()
  "Distinguish nested fences, indentation, byte columns and table cells."
  (md-block-conformance--compare
   (list (list 'review 1 (concat "> - ~~~\n>   x\n>   ~~~\n\n    code\n\n"
                                 "| é | b |\n|---|---|\n| é | d |\n")))
   (lambda (_ expected actual)
     (should (equal (cl-subseq (nth 2 expected) 0 5)
                    '(("block_quote" 0 1 1 3 7)
                      ("list" 1 1 3 3 7)
                      ("item" 2 1 3 3 7)
                      ("fence" 3 1 5 3 7)
                      ("code_block" 0 5 5 6 0))))
     (should (equal (nth 2 actual) '(("table" 0 7 1 9 10))))
     (should (eq ?C (md-block-conformance--view-result expected actual)))))
  (let ((flat '(nil nil (("fence" 0 1 1 3 3)))))
    (should (eq ?C (md-block-conformance--view-result
                    '(nil nil (("fence" 0 1 1 3 4))) flat)))
    (should (eq ?D (md-block-conformance--view-result
                    '(nil nil (("fence" 1 1 1 3 3))) flat)))))

(ert-deftest md-block-conformance-table-source-order ()
  "Keep earlier prose ahead of a paragraph split off before a table."
  (md-block-conformance--compare
   '((spec 1 "first\n\nsecond\nthird\na | b\n-|-\nc | d\n"))
   (lambda (_ expected _actual)
     (should (equal (car expected)
                    '(("first") ("second" "third") ("a") ("b") ("c") ("d")))))))

(ert-deftest md-block-conformance-table-after-paragraph ()
  "Locate a table and its header after prose, including in a quote."
  (md-block-conformance--compare
   '((spec 1 "intro\nmore\n  | a | b |\n  |---|---|\n  | c | d |\n")
     (spec 2 "> intro\n> more\n>   | a | b |\n>   |---|---|\n>   | c | d |\n"))
   (lambda (case expected actual)
     (let* ((depth (1- (cadr case)))
            (column (+ 3 (* depth 2)))
            (end (+ column 8))
            (table (list "table" depth 3 column 5 end))
            (header (list "table_header" (1+ depth) 3 column 3 end)))
       (should (member table (nth 2 expected)))
       (should (member header (nth 2 expected)))
       (if (zerop depth)
           (should (eq ?. (md-block-conformance--view-result expected actual)))
         (setf (cadr table) 0)
         (should (eq ?D (md-block-conformance--view-result
                         expected (list nil nil (list table))))))))))

(ert-deftest md-block-conformance-depth-changes ()
  "Credit a newly located nested fence even if the detector is flat."
  (let ((report (md-block-conformance--changes
                 "review 1 .... CDD.\n" "review 1 .... DC.D\n")))
    (dolist (message '("review  2 fixed  2 broken"
                       "review:1 .C -> .D fixed (fences)"
                       "review:2 .D -> .C broken (fences)"
                       "review:3 .D -> .. fixed (depth)"
                       "review:4 .. -> .D broken (depth)"))
      (should (string-search message report)))))

(ert-deftest md-block-conformance-preview ()
  "Check the issue examples with both block and inline parser settings."
  (dolist (block '(regexp elisp))
    (dolist (inline '(regexp elisp))
      (cl-loop for source in md-block-conformance--review
               for number from 1
               do (ert-info ((format "%s/%s review:%d" block inline number))
                    (with-temp-buffer
                      (insert source)
                      (md-mode)
                      (setq-local md-mode-inline-parser inline
                                  md-render-block-parser block)
                      (let ((md-render-render-functions nil))
                        (md-mode-render))
                      (let ((parsed (eq block 'elisp))
                            (panel (text-property-not-all
                                    1 (point-max) 'md-render-source-block-body nil))
                            (table (text-property-not-all
                                    1 (point-max) 'md-render-table-source nil)))
                        (should (equal (and panel t)
                                       (if parsed (/= number 4)
                                         (or (= number 1) (= number 5)))))
                        (should (equal (and table t)
                                       (if parsed (not (memq number '(2 3)))
                                         (= number 5))))
                        (goto-char (point-min))
                        (pcase number
                          (1 (should (eq parsed
                                         (not (search-forward "## Next" nil t)))))
                          (2 (should (eq parsed
                                         (and (search-forward
                                               "# not a heading" nil t) t))))
                          (5 (should-not (search-forward "## Next" nil t)))))
                      (should (equal source (md-render-reconstruct
                                             (point-min) (point-max))))
                      (md-mode-show-source)
                      (should (equal (buffer-string) source))))))))

(defun md-block-conformance--differences (reference detected)
  "List missing, extra and unmet depth expectations in REFERENCE and DETECTED.
A missing nested span also lacks its required depth.  Finding its position
alone clears the missing entry without introducing a new failure."
  (let (differences)
    (dolist (span reference)
      (let ((found (cl-find (cddr span) detected :key #'cddr :test #'equal)))
        (unless found (push (cons 'missing span) differences))
        (unless (= (cadr span) (or (cadr found) 0))
          (push (cons 'depth span) differences))))
    (dolist (span detected)
      (unless (cl-find (cddr span) reference :key #'cddr :test #'equal)
        (push (cons 'extra span) differences)))
    (nreverse differences)))

(ert-deftest md-block-conformance-document-depth ()
  "Keep the depth expectation stable as a missing fence becomes flat."
  (let* ((nested '(("fence" 1 349 3 351 5)))
         (flat '(("fence" 0 349 3 351 5)))
         (missing (md-block-conformance--differences nested nil))
         (located (md-block-conformance--differences nested flat)))
    (should (equal (mapcar #'car missing) '(missing depth)))
    (should (equal (cdr missing) located))
    (should-not (md-block-conformance--differences nested nested))))

(defun md-block-conformance-document-diff ()
  "Print position and depth differences in the pinned real documents."
  (md-block-conformance--compare
   (md-block-conformance--fixtures 'pandoc)
   (lambda (case expected actual)
     (dolist (kind '("fence" "table"))
       (pcase-dolist (`(,issue ,_ ,depth ,line ,column ,end ,last)
                      (md-block-conformance--differences
                       (md-block-conformance--spans expected kind)
                       (md-block-conformance--spans actual kind)))
         (princ (format "%s %s %s %d %d:%d-%d:%d\n"
                        (nth (1- (cadr case)) md-block-conformance--documents)
                        issue kind depth line column end last)))))))

(ert-deftest md-block-conformance-documents ()
  "Catch new span differences even in documents with known misses."
  (let* ((baseline (with-temp-buffer
                     (insert-file-contents
                      (expand-file-name "block-documents.txt"
                                        md-block-conformance--directory))
                     (split-string (buffer-string) "\n" t)))
         (actual (split-string
                  (with-output-to-string (md-block-conformance-document-diff))
                  "\n" t))
         (fixed (cl-set-difference baseline actual :test #'equal))
         (broken (cl-set-difference actual baseline :test #'equal)))
    (when (or fixed broken)
      (princ (format "Pandoc spans  %d fixed  %d broken\n"
                     (length fixed) (length broken)))
      (dolist (item fixed) (princ (concat "Fixed " item "\n")))
      (dolist (item broken) (princ (concat "Broken " item "\n")))
      (ert-fail "Pandoc renderer spans changed"))))

(ert-deftest md-block-conformance-container-exit ()
  "Exclude the first unquoted line when an open fence leaves its quote."
  (md-block-conformance--compare
   '((spec 1 "> ~~~\n> raw\n# Visible\n"))
   (lambda (_ expected _actual)
     (should (equal (md-block-conformance--spans expected "fence")
                    '(("fence" 1 1 3 2 5)))))))

(ert-deftest md-block-conformance-parsed-blocks ()
  "Check parsed blocks and footnote order and guard earlier successes."
  (let* ((md-render-block-parser 'elisp)
         (baseline (with-temp-buffer
                     (insert-file-contents
                      (expand-file-name "block-baseline.txt"
                                        md-block-conformance--directory))
                     (buffer-string)))
         mismatches
         (scores
          (md-block-conformance--scores
           1 512
           (lambda (case expected actual)
             (unless (equal (nth 4 expected) (nth 4 actual))
               (push (format "%s:%d footnotes" (car case) (cadr case))
                     mismatches))
             (dolist (kind '("fence" "table" "heading" "thematic_break"))
               (unless (equal (md-block-conformance--spans expected kind)
                              (md-block-conformance--spans actual kind))
                 (push (format "%s:%d %s" (car case) (cadr case) kind)
                       mismatches)))))))
    (princ "\nOpt-in Elisp blocks\n")
    (md-block-conformance--summary scores)
    (let ((actual (md-block-conformance--baseline scores))
          (previous (with-temp-buffer
                      (insert-file-contents
                       (expand-file-name "block-elisp-baseline.txt"
                                         md-block-conformance--directory))
                      (buffer-string))))
      (md-block-conformance--changes baseline actual t)
      (unless (equal previous actual)
        (princ (md-block-conformance--changes previous actual))
        (ert-fail "Opt-in block baseline changed")))
    (when mismatches
      (ert-fail (concat "Block mismatches in "
                        (string-join (nreverse mismatches) ", "))))))

(ert-deftest md-block-conformance-footnotes ()
  "Check resolution, numbering and nested blocks against cmark-gfm."
  (let ((md-render-block-parser 'elisp))
    (md-block-conformance--compare
     `((footnotes 1 "z1[^B][^b] z2[^a]\n\n[^a]: *z3*\n[^b]:z4\n[^A]: z5\n")
       (footnotes 2 "z1[^a]\n\n> [^a]:\n>     ~~~\n>     z2\n>     ~~~\n")
       (footnotes 3 "z1[^a]\n\n- [^a]:\n      h|b\n      -|-\n      z2|z3\n")
       (footnotes 4 "z1[^a]\n\n[^a]: z2[^b]\n\n[^b]: **z3**\n")
       (footnotes 5 "`[^a]` \\[^b] [^c](/u)\n\n[^a]: z1\n[^b]: z2\n[^c]: z3\n")
       (footnotes 6 ,(concat "z1[^a<b] [^x<i>] [^a`b`]\n\n"
                             "[^a<b]: z2\n[^x<i>]: z3\n[^a`b`]: z4\n"))
       (footnotes 7 "[^m]:[^m]:z1[^m]\n")
       (footnotes 8 "z1[^m]\n\n[^m]: z2\n    [^M]: *z3*\n\n[^m]: z4\n")
       (footnotes 9 "[^m]: z1[^m]\n\n[^m]:[^m]: *z2*\n"))
     (lambda (case expected actual)
       (ert-info ((nth 2 case))
         (should (equal (nth 4 expected) (nth 4 actual)))
         (should (eq ?. (md-block-conformance--result expected actual)))
         (dolist (kind '("fence" "table"))
           (should (equal (md-block-conformance--spans expected kind)
                          (md-block-conformance--spans actual kind)))))))))

(ert-deftest md-block-conformance-heading-markers ()
  "Separate Setext underlines from rules and literal dashes in containers."
  (let ((md-render-block-parser 'elisp))
    (md-block-conformance--compare
     '((headings 1 "> z1\n--\n> =\n")
       (headings 2 "- z1\n--\n---\n")
       (headings 3 "[r]: /url\n---\n=\n")
       (headings 4 "[r]: /url\nz1\n==\n")
       (headings 5 "- > #### z1 ###\n  > _ _ _\n")
       (headings 6 "  # z1 \\###\n\n## ###\n\n####### z2\n\n### z3#")
       (headings 7 "- [ ] \nz1\n---\n")
       (headings 8 "1. [X]\t\nz1\n===\n")
       (headings 9 "- [x]   \n  z1\n  ---\n")
       (headings 10 "- [ ]\nz1\n---\n")
       (headings 11 "> - [ ] \n> z1\n> ---\n"))
     (lambda (case expected actual)
       (ert-info ((nth 2 case))
         (dolist (kind '("heading" "thematic_break"))
           (should (equal (md-block-conformance--spans expected kind)
                          (md-block-conformance--spans actual kind)))))))))

(defun md-block-conformance--preview-outline ()
  "Return heading probe levels and the number of visible horizontal rules."
  (goto-char (point-min))
  (let (titles (rules 0))
    (while (re-search-forward "z[0-9]+" nil t)
      (let* ((pos (match-beginning 0))
             (faces (ensure-list (get-text-property pos 'face)))
             (level (cl-position-if (lambda (face) (memq face faces))
                                    md-mode--heading-faces)))
        (when level
          (push (cons (match-string-no-properties 0) (1+ level)) titles))))
    (goto-char (point-min))
    (while-let ((match (text-property-search-forward 'display)))
      (let ((text (prop-match-value match)))
        (when (and (stringp text) (not (string-empty-p text))
                   (equal (get-text-property 0 'face text) '(:underline t)))
          (cl-incf rules))))
    (list (nreverse titles) rules)))

(defun md-block-conformance--expected-outline (expected)
  "Project heading probes and rule count from the EXPECTED block tree."
  (list (cl-loop for (_ _ _ _ level title)
                 in (md-block-conformance--spans expected "heading")
                 append (mapcar (lambda (token) (cons token level))
                                (md-block-conformance--tokens title t)))
        (length (md-block-conformance--spans expected "thematic_break"))))

(ert-deftest md-block-conformance-heading-round-trips ()
  "Check the rendered outline and restoration in both native previews."
  (let ((md-render-render-functions nil))
    (md-block-conformance--compare
     (cl-loop for i from 1 to 512
              collect (list 'headings i
                            (md-block-conformance--generate 'headings i 1)))
     (lambda (case expected _actual)
       (dolist (parser '(regexp elisp))
         (ert-info ((format "%s headings:%d" parser (cadr case)))
           (with-temp-buffer
             (insert (nth 2 case))
             (md-mode)
             (setq-local md-mode-inline-parser parser
                         md-render-block-parser 'elisp)
             (md-mode-render)
             (should (equal (md-block-conformance--expected-outline expected)
                            (md-block-conformance--preview-outline)))
             (should (equal (nth 2 case)
                            (md-render-reconstruct (point-min) (point-max))))
             (md-mode-show-source)
             (should (equal (nth 2 case) (buffer-string))))))))))

(defun md-block-conformance--quote-bars ()
  "Count the preview bars per line and check the same depth on wraps."
  (goto-char (point-min))
  (let (depths)
    (while (not (eobp))
      (let ((bars (cl-count ?┃ (or (get-text-property (point) 'line-prefix) "")))
            (wrap (get-text-property (point) 'wrap-prefix))
            (end (pos-eol)))
        (while (< (point) end)
          (let ((display (get-text-property (point) 'display)))
            (when (stringp display)
              (cl-incf bars (cl-count ?┃ display))))
          (goto-char (next-single-property-change (point) 'display nil end)))
        (should (= bars (cl-count ?┃ (or wrap ""))))
        (push bars depths))
      (forward-line))
    (nreverse depths)))

(defun md-block-conformance--quote-depths (expected lines)
  "Count enclosing quotes in EXPECTED for each of the LINES of source."
  (let ((spans (md-block-conformance--spans expected "block_quote")))
    (cl-loop for line from 1 to lines
             collect (cl-count-if (lambda (span)
                                    (<= (nth 2 span) line (nth 4 span)))
                                  spans))))

(ert-deftest md-block-conformance-quote-round-trips ()
  "Compare rendered quote depth with cmark-gfm and restore the source."
  (let ((md-render-render-functions nil))
    (md-block-conformance--compare
     (cl-loop for i from 1 to 512
              collect (list 'quotes i
                            (md-block-conformance--generate 'quotes i 1)))
     (lambda (case expected _actual)
       (let ((source (nth 2 case)))
         (dolist (parser '(regexp elisp))
           (ert-info ((format "%s quotes:%d" parser (cadr case)))
             (with-temp-buffer
               (insert source)
               (md-mode)
               (setq-local md-mode-inline-parser parser
                           md-render-block-parser 'elisp)
               (let ((lines (count-lines (point-min) (point-max))))
                 (md-mode-render)
                 ;; Regexp links can collapse a multiline destination.
                 (when (eq parser 'elisp)
                   (should (equal (md-block-conformance--quote-bars)
                                  (md-block-conformance--quote-depths
                                   expected lines)))))
               (should (equal source (md-render-reconstruct
                                      (point-min) (point-max))))
               (md-mode-show-source)
               (should (equal source (buffer-string)))))))))))

(ert-deftest md-block-conformance-table-round-trips ()
  "Render every generated table and reconstruct without a snapshot."
  (let ((md-render-render-functions nil))
    (cl-loop for number from 1 to 512
             for source = (md-block-conformance--generate 'tables number 1)
             do (dolist (parser '(regexp elisp))
                  (ert-info ((format "%s tables:%d" parser number))
                    (with-temp-buffer
                      (insert source)
                      (md-mode)
                      (setq-local md-mode-inline-parser parser
                                  md-render-block-parser 'elisp)
                      (let ((count (length (md-parse-block-tables))))
                        (md-mode-render)
                        (should (= count (length md-mode--table-widgets))))
                      (should (equal source (md-render-reconstruct
                                             (point-min) (point-max))))
                      (md-mode-show-source)
                      (should (equal source (buffer-string)))))))))

(ert-deftest md-block-conformance-fence-round-trips ()
  "Restore all generated fence documents with either inline preview."
  (let ((md-render-render-functions nil))
    (cl-loop for number from 1 to 512
             for source = (md-block-conformance--generate 'fences number 1)
             do (dolist (parser '(regexp elisp))
                  (ert-info ((format "%s fences:%d" parser number))
                    (with-temp-buffer
                      (insert source)
                      (setq-local md-render-block-parser 'elisp)
                      (md-render-replace-markup
                       :render-images nil :highlight-blocks nil :defer-tables t
                       :inline-renderer (when (eq parser 'elisp)
                                          #'md-render-elisp-inline))
                      (should (equal source (md-render-reconstruct
                                             (point-min) (point-max))))))))))

(ert-deftest md-block-conformance-corpus ()
  "Report every changed case before failing the baseline check."
  (let* ((scores (md-block-conformance-report))
         (baseline (with-temp-buffer
                     (insert-file-contents
                      (expand-file-name "block-baseline.txt"
                                        md-block-conformance--directory))
                     (buffer-string)))
         (result (md-block-conformance--baseline scores)))
    (unless (equal result baseline)
      (princ (md-block-conformance--changes baseline result))
      (ert-fail "Block baseline changed.  Use md-block-conformance-show."))))

(provide 'md-block-conformance)
;;; md-block-conformance.el ends here
