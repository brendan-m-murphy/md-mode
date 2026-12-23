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
    (should (eq md-mode-inline-parser 'regexp))
    (cl-letf (((symbol-function 'md-render-pandoc-inline)
               (lambda () (ert-fail "Pandoc called before opt-in"))))
      (md-mode-render)
      (should (equal "example\n" (buffer-substring-no-properties (point-min) (point-max)))))))

(ert-deftest md-render-pandoc-test-links-and-emphasis ()
  "Keep bracket intervals literal and use position data for actual links."
  (skip-unless (and (executable-find "pandoc") (libxml-available-p)))
  (md-render-pandoc-tests--links-and-emphasis #'md-mode-toggle-pandoc-preview))

(ert-deftest md-render-elisp-test-links-and-emphasis ()
  "Check the same preview properties without Pandoc or libxml."
  (cl-letf (((symbol-function 'md-render-pandoc-inline)
             (lambda () (ert-fail "Unexpected Pandoc call")))
            ((symbol-function 'libxml-available-p) #'ignore))
    (md-render-pandoc-tests--links-and-emphasis #'md-mode-toggle-elisp-preview)))

(defun md-render-pandoc-tests--links-and-emphasis (toggle)
  "Check inline properties and source restoration with TOGGLE."
  (let ((source (concat "---\ntitle: Example\n---\n\n# Example\n\n"
                        "café\t[[nested] **marked phrase**](guide.md) and [100, 164).\n"
                        "Compare [96, 160) with [a reference][ref].\n\n"
                        "**a phrase that\ncontinues here** and ***both***.\n\n"
                        "[ref]: notes.md\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (set-buffer-modified-p nil)
      (funcall toggle)
      (if (eq toggle #'md-mode-toggle-pandoc-preview)
          (should md-mode-pandoc-preview)
        (should (eq md-mode-inline-parser 'elisp)))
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
      (funcall toggle)
      (should-not md-mode-pandoc-preview)
      (should (eq md-mode-inline-parser 'regexp))
      (md-mode-show-source)
      (should (equal source (buffer-substring-no-properties (point-min) (point-max)))))))

(defun md-render-pandoc-tests--snapshot ()
  "Return displayed text, inline faces, hidden markup and link destinations."
  (cons (buffer-substring-no-properties (point-min) (point-max))
        (cl-loop for pos from (point-min) below (point-max)
                 collect (list (get-text-property pos 'face)
                               (get-text-property pos 'display)
                               (md-render-link-url-at-point pos)))))

(ert-deftest md-render-elisp-test-compare-pandoc ()
  "Compare both previews character by character and toggle back to Elisp."
  (skip-unless (and (executable-find "pandoc") (libxml-available-p)))
  (let ((source
         (concat "αβé\t[[nested] **marked phrase**](guide.md) and [100, 164).\n\n"
                 "[manual](docs/a(b).md) [title](docs/(x)/a.md \"title\")\n\n"
                 "***both*** __bold__ _em_ ~~strike~~\n\n"
                 "word~~gone~~next and ~~!~~\n\n"
                 "~~**nested**~~ and ~~a~b~~\n\n"
                 "foo_bar_baz x*y*z a**b**c \\*plain\\*\n\n"
                 "a **bold *and em* here** then *a **bold** b*.\n\n"
                 "**wrap\nhere** and [a reference][ref].\n\n"
                 "a `**code**` b **ok** and $5 **between prices** $8\n\n"
                 "[ref][] [REF] [name][ref]\n\n"
                 "[`code` in a label\n](guide.md)\n\n"
                 "See <https://example.org> and https://example.org/a(b).\n\n"
                 "text <a@example.com> and a@example.com\n\n"
                 "see:ftp://a.b/a(x). (www.x.y/a) and www.x.y/b&hl;!\n\n"
                 "<https://a.b/c d> <foo+@a.b> a_b@a.b_ x@a.b\n\n"
                 "[outer [inner](a)](b) and **[hi](url)**\n\n"
                 "[ref]: notes.md\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (md-mode-toggle-elisp-preview)
      (let ((elisp (md-render-pandoc-tests--snapshot)))
        (md-mode-toggle-pandoc-preview)
        (should md-mode-pandoc-preview)
        (should (equal (md-render-pandoc-tests--snapshot) elisp))
        (md-mode-toggle-pandoc-preview)
        (should-not md-mode-pandoc-preview)
        (should (eq md-mode-inline-parser 'elisp))
        (should (equal (md-render-pandoc-tests--snapshot) elisp)))
      (md-mode-show-source)
      (should (equal (buffer-string) source)))))

(ert-deftest md-render-elisp-test-gfm-strikethrough ()
  "Check GFM section 6.5, adapting examples 491 through 493."
  (with-temp-buffer
    (insert "~~old~~ and ~gone~.\n\nAcross ~~two\n\nparagraphs~~.\n\n"
            "Leave ~~~three~~~ alone.\n")
    (should (equal (md-parse-inline)
                   '((strike 1 3 6 8) (strike 13 14 18 19))))))

(ert-deftest md-render-pandoc-test-literal-tilde-bounds ()
  "Recover nested emphasis when Pandoc includes surrounding tildes."
  (skip-unless (and (executable-find "pandoc") (libxml-available-p)))
  (with-temp-buffer
    (insert "With ~**bold**~ text.\n")
    (md-mode)
    (md-mode-toggle-pandoc-preview)
    (should (memq 'md-render-bold
                  (ensure-list (md-render-pandoc-tests--property-at "bold" 'face))))))

(ert-deftest md-render-elisp-test-strikethrough-runs ()
  "Match tilde runs using whitespace, length and the rule of three."
  (pcase-dolist
      (`(,text ,expected)
       '(("a~~!~~b" nil)
         ("a~~…~~b" nil)
         ("~~!~~" ((strike 1 3 4 6)))
         ("a~x~b" ((strike 2 3 4 5)))
         ("a~~x~~b" ((strike 2 4 5 7)))
         ("a~~~x~~~b" nil)
         ("a~~~~x~~~~b" nil)
         ("~~a~b~~" ((strike 1 3 6 8)))
         ("~~a ~~ b~~" ((strike 1 3 9 11)))
         ("~~a~ ~b~~" nil)
         ("~4 **~75 GB.**" ((strong 4 6 13 15)))
         ("~*ok*~" ((em 2 3 5 6) (strike 1 2 6 7)))
         ("~single~" ((strike 1 2 8 9)))
         ("~x~~" nil)
         ("~~x~" nil)
         ("~a ~~b~~ c~" ((strike 4 6 7 9) (strike 1 2 11 12)))
         ("~~a ~b~ c~~" ((strike 5 6 7 8) (strike 1 3 10 12)))
         ("~ space~" nil)
         ("~space ~" nil)
         ("~~ space~~" nil)
         ("~~space ~~" nil)
         ("\\~\\~escaped~~" nil)
         ("`~~code~~`" nil)))
    (ert-info (text)
      (with-temp-buffer
        (insert text)
        (should (equal (md-parse-inline) expected))))))

(ert-deftest md-render-elisp-test-strikethrough-preview ()
  "Hide paired tildes only and keep nested formatting and targets."
  (let ((source (concat "~single~ and ~~!~~ and a~~~x~~~b\n\n"
                        "~~**bold** and [link](url)~~\n\n"
                        "~4 **~75 GB.**\n\n~~a~ ~b~~\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (set-buffer-modified-p nil)
      (md-mode-toggle-elisp-preview)
      (should (eq (md-render-pandoc-tests--property-at "!" 'face)
                  'md-render-strikethrough))
      (should (equal (md-render-pandoc-tests--property-at "~~!" 'display) ""))
      (should-not (md-render-pandoc-tests--property-at "~~~x" 'display))
      (should-not (md-render-pandoc-tests--property-at "x~~~" 'face))
      (should (equal (md-render-pandoc-tests--property-at "~single" 'display) ""))
      (should (eq (md-render-pandoc-tests--property-at "single" 'face)
                  'md-render-strikethrough))
      (dolist (text '("bold" "link"))
        (let ((faces (md-render-pandoc-tests--property-at text 'face)))
          (should (memq 'md-render-strikethrough faces))
          (should (memq (if (equal text "bold") 'md-render-bold 'md-render-link)
                        faces))))
      (should (equal (md-render-pandoc-tests--property-at "link" 'md-render-url)
                     "url"))
      (should (eq (md-render-pandoc-tests--property-at "~75" 'face)
                  'md-render-bold))
      (should-not (md-render-pandoc-tests--property-at "a~ ~b" 'face))
      (should-not (md-render-pandoc-tests--property-at "~ ~b" 'display))
      (should-not (buffer-modified-p))
      (md-mode-show-source)
      (should (equal (buffer-string) source)))))

(ert-deftest md-render-elisp-test-source-ranges ()
  "Keep exact buffer positions inside a narrowed region without styling it."
  (with-temp-buffer
    (insert "α\t**See [this](guide.md)**\nignored")
    (narrow-to-region 3 27)
    (goto-char 8)
    (set-buffer-modified-p nil)
    (should (equal (md-parse-inline)
                   '((link 9 10 14 25 "guide.md") (strong 3 5 25 27))))
    (should (= (point) 8))
    (should-not (buffer-modified-p))
    (should-not (text-properties-at 10))))

(ert-deftest md-render-elisp-test-links ()
  "Check explicit destinations, escapes, references and invalid links."
  (let ((source (concat "[manual](docs/a(b).md \"title\") [escaped](a\\(b\\))\n"
                        "[https://example.com](foo) [label](<a b>)\n"
                        "[first][ A  b ] [a b][] [shortcut] [missing][unknown]\n"
                        "[outer [inner](inside)](outside) [bad](unbalanced(abc)\n\n"
                        "[a b]: one.md\n[A B]: two.md\n[shortcut]: three.md\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (md-mode-toggle-elisp-preview)
      (pcase-dolist (`(,text ,url) '(("manual" "docs/a(b).md")
                                     ("escaped" "a(b)")
                                     ("https://example.com" "foo")
                                     ("label" "a b")
                                     ("first" "one.md") ("a b][]" "one.md")
                                     ("shortcut" "three.md")
                                     ("missing" nil) ("outer" nil)
                                     ("inner" "inside") ("bad" nil)))
        (ert-info (text)
          (should (equal (md-render-pandoc-tests--property-at text 'md-render-url)
                         url))))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-render-elisp-test-destination-escapes ()
  "Balance only unescaped parentheses and preserve the original source."
  (let ((source (concat "[one](foo\\(and\\(bar\\)) [two](foo\\)\\:) "
                        "[three](a(b\\)c)d \"title\") [four](a\\\\) "
                        "[five](<a\\>b&amp;c>) [six][ref]\n\n"
                        "[ref]: docs/\\(file&#41;.md\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (set-buffer-modified-p nil)
      (md-mode-toggle-elisp-preview)
      (pcase-dolist (`(,label ,target) '(("one" "foo(and(bar)")
                                         ("two" "foo):")
                                         ("three" "a(b)c)d")
                                         ("four" "a\\")
                                         ("five" "a>b&c")
                                         ("six" "docs/(file).md")))
        (ert-info (label)
          (should (equal target (md-render-pandoc-tests--property-at
                                 label 'md-render-url)))))
      (should-not (buffer-modified-p))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-render-elisp-test-destination-entities ()
  "Decode references once, retaining escaped ampersands and unknown names."
  (pcase-dolist (`(,raw ,url)
                 '(("f&ouml;%20b&auml;" "fö%20bä")
                   ("&lt;&gt;&amp;&apos;&quot;" "<>&'\"")
                   ("&#33;&#x21;&#X1F680;" "!!🚀")
                   ("&NotEqualTilde;" "\u2242\u0338")
                   ("&lpar;foo&rpar;&rpar;" "(foo))")
                   ("\\&#33;\\&amp;" "&#33;&amp;")
                   ("\\\\&amp;" "\\&")
                   ("&amp;amp;&#38;ouml;" "&amp;&ouml;")
                   ("&#0;&#xD800;&#1114112;" "\uFFFD\uFFFD\uFFFD")
                   ("&#12345678;&#x1234567;" "&#12345678;&#x1234567;")
                   ("&aMp;&notanentity;&amp" "&aMp;&notanentity;&amp")
                   ("x?a=b&c=d" "x?a=b&c=d")
                   ("\\é\\z" "\\é\\z")))
    (ert-info (raw)
      (with-temp-buffer
        (insert "[direct](" raw ") [reference][r]\n\n[r]: " raw "\n")
        (should (equal (mapcar (lambda (span) (nth 5 span)) (md-parse-inline))
                       (list url url)))))))

(ert-deftest md-render-elisp-test-destination-boundaries ()
  "Keep autolinks literal and reject a missing closing parenthesis."
  (with-temp-buffer
    (insert "[broken](a\\)\n\n<https://example.org/?x&amp;y>\n")
    (let ((spans (md-parse-inline)))
      (should (= (length spans) 1))
      (should (equal (nth 5 (car spans)) "https://example.org/?x&amp;y")))))

(ert-deftest md-render-elisp-test-autolink-ranges ()
  "Check the exact clickable range around punctuation and partial angles."
  (pcase-dolist
      (`(,prefix ,text ,suffix ,url)
       '(("see:" "http://one.test" "!" "http://one.test")
         ("a(" "www.two.test" ")." "http://www.two.test")
         (" " "www.three.test/a]" "" "http://www.three.test/a]")
         ("(" "ftp://four.test/a(b)" ")." "ftp://four.test/a(b)")
         ("<" "https://five.test/foo" " bar>" "https://five.test/foo")
         ("~" "www.six.test/a[b]c" "~" "http://www.six.test/a[b]c")
         ("" "www.x.test/a?q=x" "&hl;!" "http://www.x.test/a?q=x")
         ("" "www.x.test/?a=1&amp;b=2" "." "http://www.x.test/?a=1&amp;b=2")
         ("" "a.b-c_d@a.b" "." "mailto:a.b-c_d@a.b")
         ("<" "a@x-.y" ">" "mailto:a@x-.y")
         ("" "a\\_@a.b" "" "mailto:a_@a.b")
         ("" "ftp://a..b" "" "ftp://a..b")
         ("" "www.bad-" "" "http://www.bad-")
         ("" "www.bad" "_" "http://www.bad")
         ("é" "c@d.org" "é" "mailto:c@d.org")
         ("" "a\\@b.c" "" "mailto:a@b.c")
         ("" "http://a.b/a)b" "." "http://a.b/a)b")
         ("x@" "b.org@x" "" "mailto:b.org@x")
         ("x@" "a.b@c.d" "" "mailto:a.b@c.d")
         ("" "mailto:b@x.org" "" "mailto:b@x.org")
         ("" "xmpp:b@x.org" "" "xmpp:b@x.org")
         ("foo:" "xmpp:b@x.org/chat" "?" "xmpp:b@x.org/chat")
         ("_" "b@x.org" "_" "mailto:b@x.org")
         ("xmailto:" "b@x.org" "" "mailto:b@x.org")
         ("[" "a@b.org" "]" "mailto:a@b.org")
         ("" "foo\\+bar@a_b.c" "" "mailto:foo+bar@a_b.c")
         ("<" "foo\\+@bar.example.com" ">" "mailto:foo+@bar.example.com")
         ("8" "HTTP://x.org" "" "HTTP://x.org")
         ("α" "hTtPs://x" "" "hTtPs://x")
         ("" "http://localhost:3000/a" "" "http://localhost:3000/a")
         ("_" "www.x.org" "_" "http://www.x.org")
         ("*" "www.x.org" "*" "http://www.x.org")
         ("α" "FTP://localhost" "" "FTP://localhost")))
    (let ((source (concat prefix text suffix "\n")))
      (ert-info (source)
        (with-temp-buffer
          (insert source)
          (md-mode)
          (set-buffer-modified-p nil)
          (md-mode-toggle-elisp-preview)
          (let* ((start (1+ (length prefix)))
                 (end (+ start (length text))))
            (cl-loop for pos from (point-min) below (point-max)
                     do (should (equal (md-render-link-url-at-point pos)
                                       (and (<= start pos) (< pos end) url)))))
          (should-not (buffer-modified-p))
          (md-mode-show-source)
          (should (equal source (buffer-string))))))))

(ert-deftest md-render-elisp-test-autolink-boundaries ()
  "Reject invalid email endings, host underscores and embedded prefixes."
  (dolist (text '("react@18.2.0" "b@x.1" "b@x.org1" "é@d.org" "c@d.é"
                  "a.b-c_d@a.b-" "a.b-c_d@a.b_" "a@b..c" "a@b" "xwww.a.b"
                  "<a@-x>" "a@b.c-foo_" "foo@mail+xyz.example"
                  "http://x_y.org" "https://a.b_c.org" "http://a.org_x"
                  "ftp://x_y.org" "www.x_y.org" "www.x.org_z"
                  "a-mailto:a@x.org" "a-xmpp:b@x.org" "\\@a.b" "a\\\\@b.c"
                  "xHTTP://a.b" "xftp://a.b" "http://" "http://-x" "www."
                  "WWW.a.b" "a-www.foo.com" "see:www.x.org" "\"www.x.org\""
                  "αwww.x.org" "8www.x.org" "[www.x.org/a]" "[http://x"
                  "[before http://x.org after]" "[before www.x.org after]"
                  "[unclosed [a] https://x.org" "![ftp://x.org]"))
    (ert-info (text)
      (with-temp-buffer
        (insert text)
        (should-not (md-parse-inline))))))

(ert-deftest md-render-elisp-test-autolink-hosts ()
  "Allow short hosts and underscores before the last two labels."
  (with-temp-buffer
    (insert "http://localhost http://x https://127.0.0.1:8080/path "
            "http://x_y.a.org/p_q www.x_y.org.uk ftp://a_b.x.org "
            "9ftp://x [label]https://example.org")
    (should (equal (mapcar (lambda (span) (nth 5 span)) (md-parse-inline))
                   '("http://localhost" "http://x" "https://127.0.0.1:8080/path"
                     "http://x_y.a.org/p_q" "http://www.x_y.org.uk"
                     "ftp://a_b.x.org" "ftp://x" "https://example.org")))))

(ert-deftest md-render-elisp-test-autolink-precedence ()
  "Keep explicit URLs and angle links distinct from bare autolinks."
  (with-temp-buffer
    (insert "[www.example.com](local) [https://a.b][ref] [a@b.c](mail) "
            "<foo!@example.com> <https://localhost> <a@b> "
            "`ftp://a.b` <span title=\"www.a.b\">text</span>\n\n"
            "[ref]: notes.md\n")
    (should (equal (mapcar (lambda (span) (nth 5 span)) (md-parse-inline))
                   '("local" "notes.md" "mail" "mailto:foo!@example.com"
                     "https://localhost" "mailto:a@b")))))

(ert-deftest md-render-elisp-test-boundaries ()
  "Keep delimiters inside prose blocks and outside code and math."
  (with-temp-buffer
    (insert "**open\n\nclose**\n\n**other\n- item**\n\n"
            "\\*escaped\\* foo_bar_baz `**code**` $a *b* c$\n\n"
            "```md\n**fenced**\n[ref]: false\n```\n"
            "~~~\n[no](url)\n~~~\n\n    [indented](url)\n\n"
            "[ref] [unfinished](url\n\n**good**\n")
    (let ((spans (md-parse-inline)))
      (should (= (length spans) 1))
      (pcase-let ((`(,kind ,_start ,left ,right ,_end) (car spans)))
        (should (eq kind 'strong))
        (should (equal "good" (buffer-substring left right)))))))

(ert-deftest md-render-elisp-test-list-continuations ()
  "Use the item content column for continuation paragraphs and code."
  (let ((source (concat "- item\n\n    para *visible* [one](u)\n\n"
                        "      *code* [hidden](bad)\n\n"
                        "    - nested **bold**\n\n      [ref]: /nested\n\n"
                        "  back [ref]\n\noutside\n\n    *top-code*\n\n"
                        "10. item\n\n    [ordered](ok)\n\n        *more-code*\n\n"
                        "- tab\n\n\t*tabbed*\n\n"
                        "[^n]: note\n\n    *footnote* [two](v)\n\n"
                        "        [hidden](bad)\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (set-buffer-modified-p nil)
      (md-mode-toggle-elisp-preview)
      (dolist (text '("visible" "tabbed" "footnote"))
        (ert-info (text)
          (should (eq (md-render-pandoc-tests--property-at text 'face)
                      'md-render-italic))))
      (should (eq (md-render-pandoc-tests--property-at "bold" 'face)
                  'md-render-bold))
      (pcase-dolist (`(,text ,target) '(("one" "u") ("back [ref]" nil)
                                        ("ref]\n\noutside" "/nested")
                                        ("ordered" "ok") ("two" "v")
                                        ("hidden" nil)))
        (ert-info (text)
          (should (equal (md-render-pandoc-tests--property-at text 'md-render-url)
                         target))))
      (dolist (text '("code" "top-code" "more-code"))
        (should-not (md-render-pandoc-tests--property-at text 'face)))
      (should-not (buffer-modified-p))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-render-elisp-test-list-block-interruptions ()
  "End outdented items before a new block takes over the scanner."
  (dolist (block '("```bash\nx = *p*\n```" "~~~\n*p*\n~~~"
                   "<div>\n*p*\n</div>" "<!-- c\n\n*p*\n-->"
                   "# Heading" "---" "___" "***" "- - -" "* * *" "_ _ _"))
    (ert-info (block)
      (with-temp-buffer
        (insert "1. Install:\n" block "\n\n    code *hidden*\n\n"
                "Then *read* the [docs](u).\n")
        (let ((spans (md-parse-inline)))
          (should (= (length spans) 2))
          (should (member '(em "read" nil)
                          (cl-loop for (kind _ left right _ url) in spans
                                   collect (list kind (buffer-substring left right) url))))
          (should (equal (nth 5 (assq 'link spans)) "u")))))))

(ert-deftest md-render-elisp-test-list-block-depth ()
  "Keep the parent item and lazy continuation text inside its paragraph."
  (with-temp-buffer
    (insert "- outer\n  - inner\n  ```\n  *hidden*\n  ```\n\n"
            "    *outer*\n\n      *code*\n\n"
            "- *one\n```inline``` two*\n\n"
            "> - quoted\n> ~~~\n> *hidden*\n> ~~~\n>\n> *after*\n")
    (should (equal (cl-loop for (kind _ left right) in (md-parse-inline)
                            collect (list kind (buffer-substring left right)))
                   '((em "outer") (em "one\n```inline``` two") (em "after"))))))

(ert-deftest md-render-elisp-test-lazy-footnote ()
  "Keep a wrapped label together when footnote text loses indentation."
  (with-temp-buffer
    (insert "[^n]: A [wrapped\n  label](url).\n\n    *more*\n\n"
            "ordinary\n\n    *code*\n")
    (let ((spans (md-parse-inline)))
      (should (equal (mapcar #'car spans) '(link em)))
      (should (equal (nth 5 (car spans)) "url")))))

(ert-deftest md-render-elisp-test-quote-continuations ()
  "Respect quoted fences and allow wrapped labels and emphasis in prose."
  (with-temp-buffer
    (insert "```md\n> *example* [quoted](x)\n```\n\n"
            "> ```md\n> *literal* [hidden](x)\n> > *nested*\n> ```\n"
            "> *wrapped\n> text* [a\n> link](url)\n>\n"
            "> > ~~~\n> > **literal**\n> > ~~~\n"
            "> *separate\n>\n> paragraphs*\n"
            "> ```\n> [hidden](x)\n\n[after](ok)\n")
    (let ((spans (sort (md-parse-inline) (lambda (a b) (< (cadr a) (cadr b))))))
      (should (equal (mapcar #'car spans) '(em link link)))
      (should (equal (mapcar (lambda (span) (nth 5 span)) spans)
                     '(nil "url" "ok"))))))

(ert-deftest md-render-elisp-test-table-cell-boundaries ()
  "Isolate cells while keeping escaped pipes and ordinary prose intact."
  (dolist (edges '(nil t))
    (with-temp-buffer
      (dolist (line '("*x | y*" "--- | ---" "[z | w](bad)"
                      "*a\\|b* | [good](url)" "x\\\\|*right*"))
        (insert (if edges "| " "") line (if edges " |" "") "\n"))
      (insert "\nA *pipe | in prose*.\n\n> | A | B |\n> | - | - |\n"
              "> | *x | y* |\n")
      (let ((spans (md-parse-inline)))
        (should (equal (mapcar #'car spans) '(em link em em)))
        (should (equal (nth 5 (cadr spans)) "url"))))))

(ert-deftest md-render-elisp-test-ordered-interruption ()
  "Only an ordered list starting at one may interrupt a paragraph."
  (with-temp-buffer
    (insert "It was *in\n2020. It* was\n\n*before\n1. after*\n\n"
            "It was **in\n2) May**\n\n*before\n1) after*\n")
    (should (equal (mapcar #'car (md-parse-inline)) '(em strong)))))

(ert-deftest md-render-elisp-test-nested-label-autolinks ()
  "Suppress URLs in open brackets and prefer explicit email labels."
  (with-temp-buffer
    (insert "[[a] http://x.com b](y) [[a] www.x.com][r] "
            "[x@y.org [b]](z) [a [b@x.org] c](w) [[a] http://x.com b]\n\n"
            "[r]: /ref\n")
    (should (equal (mapcar (lambda (s) (nth 5 s)) (md-parse-inline))
                   '("y" "/ref" "z" "w")))))

(ert-deftest md-render-elisp-test-destination-depth ()
  "Bound nested destination scans and recover at subsequent good links."
  (with-temp-buffer
    (let ((url (concat (make-string 32 ?\() "ok" (make-string 32 ?\)))))
      (insert "[ok](" url ") [deep]((" url ")) "
              (apply #'concat (make-list 1024 "[a](")) "[end](final)")
      (should (equal (mapcar (lambda (s) (nth 5 s)) (md-parse-inline))
                     (list url "final"))))))

(ert-deftest md-render-elisp-test-reference-lines ()
  "Resolve forward links and skip all lines of a valid definition."
  (let ((source (concat "[first][mixed case] [empty][] [next] [ẞ] [last][two\nlines]\n\n"
                        "   [Mixed\n  Case]:\n      <a b>\n"
                        "   'title with **no style**\n[ignored](url)'\n"
                        "[empty]: <>\n[next]: guide.md\n  (wrapped title)\n"
                        "[ss]: alpha\n[two lines]: beta\n[mixed case]: duplicate\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (set-buffer-modified-p nil)
      (md-mode-toggle-elisp-preview)
      (pcase-dolist (`(,text ,url) '(("first" "a b") ("empty" "")
                                     ("next" "guide.md") ("ẞ" "alpha")
                                     ("last" "beta") ("ignored" nil)))
        (should (equal (md-render-pandoc-tests--property-at text 'md-render-url)
                       url)))
      (should-not (md-render-pandoc-tests--property-at "no style" 'face))
      (should-not (buffer-modified-p))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-render-elisp-test-reference-boundaries ()
  "Reject invalid definitions without swallowing later paragraphs."
  (dolist (definition '("[bad]:\n\nurl" "[bad]: /url 'one\n \ntwo'"
                        "[bad]: /url \"title\" junk" "[bad]: <url>(title)"
                        "[bad]:\n> url" "[bad]:\n---" "    [bad]: code"
                        "[bad]:\n***" "[bad]:\n```\n```" "[bad]:\n<div>"
                        "[bad]: url 'one\n# heading'"
                        "paragraph\n[bad]: /url" "[bad]:"
                        "[ba\n\nd]: /url"))
    (ert-info (definition)
      (with-temp-buffer
        (insert definition "\n\n[bad] [ba d] [valid]\n\n[valid]: ok")
        (let ((spans (md-parse-inline)))
          (should (equal (mapcar #'car spans) '(link)))
          (should (equal (nth 5 (car spans)) "ok")))))))

(ert-deftest md-render-elisp-test-reference-title-fallback ()
  "Treat a malformed title on the next line as ordinary prose."
  (with-temp-buffer
    (insert "[a]: /url\n\"**not a title**\" extra\n\n[a]\n")
    (let ((spans (md-parse-inline)))
      (should (equal (mapcar #'car spans) '(strong link)))
      (should (equal (nth 5 (cadr spans)) "/url")))))

(ert-deftest md-render-elisp-test-reference-containers ()
  "Share quoted and list definitions globally and keep footnotes separate."
  (with-temp-buffer
    (insert "[a] [b] [c] [long label] [^note]\n\n"
            "> [long\n> label]: /long\n> [a]: /quoted\n> [b]:\n>   /wrapped\n>   \"title\"\n\n"
            "- [c]: /list\n\n[^note]:/footnote\n")
    (should (equal (mapcar (lambda (span) (nth 5 span)) (md-parse-inline))
                   '("/quoted" "/wrapped" "/list" "/long")))))

(ert-deftest md-render-elisp-test-html-blocks ()
  "Skip raw HTML through its closing line or blank line, then resume."
  (dolist (block '("   <DIV class=x>\n*raw*\n</div>\n[raw](x)\n\n"
                   "<widget data-x='>' />\n*raw*\n\n"
                   "</widget>\n**raw**\n\n"
                   "<TEXTAREA>\n\n*raw*\n</textarea> *raw*\n"
                   "<pre>**raw**</pre>\n"
                   "<script>\n\n[raw](x)\n</SCRIPT>\n"
                   "<style>\n\n*raw*\n</style>\n"
                   "<!--\n\n*raw*\n--> [raw](x)\n"
                   "<?xml\n\n*raw* ?>\n"
                   "<!DOCTYPE\n\n*raw*>\n"
                   "<![CDATA[\n\n*raw*]]>\n"))
    (ert-info (block)
      (with-temp-buffer
        (insert block "**after**")
        (let ((start (1+ (length block))))
          (should (equal (md-parse-inline)
                         (list (list 'strong start (+ start 2)
                                     (+ start 7) (+ start 9))))))))))

(ert-deftest md-render-elisp-test-html-boundaries ()
  "Keep HTML block contents out of references and respect paragraph starts."
  (with-temp-buffer
    (insert "before\n<widget>\n*visible*\n"
            "<div>\n*raw*\n[id]: hidden.md\n\n"
            "[no][id]\n\n<pre>\n\n[unclosed](x)")
    (let ((spans (md-parse-inline)))
      (should (= (length spans) 1))
      (pcase-let ((`(,kind ,_ ,left ,right ,_) (car spans)))
        (should (eq kind 'em))
        (should (equal (buffer-substring left right) "visible"))))))

(ert-deftest md-render-elisp-test-inline-html ()
  "Ignore tag attributes while preserving surrounding Markdown and autolinks."
  (let ((source (concat "Text <a title='> **hidden**' href=\"[skip](url)\">"
                        "*visible*</a> and <https://example.org>.\n"
                        "Before [broken <tag data=\"](bad)\"> "
                        "[real <b>label</b>](good)\n"
                        "Text <!-- *comment* --> <?pi *body* ?> "
                        "<![CDATA[**payload**]]> <!D *decl*> **after**\n")))
    (with-temp-buffer
      (insert source)
      (md-mode)
      (md-mode-toggle-elisp-preview)
      (dolist (text '("hidden" "skip" "broken" "comment" "body" "payload" "decl"))
        (should-not (md-render-pandoc-tests--property-at text 'face)))
      (should (eq (md-render-pandoc-tests--property-at "visible" 'face)
                  'md-render-italic))
      (should (eq (md-render-pandoc-tests--property-at "after" 'face)
                  'md-render-bold))
      (should (equal (md-render-pandoc-tests--property-at "label" 'md-render-url)
                     "good"))
      (should (equal (md-render-pandoc-tests--property-at "https" 'md-render-url)
                     "https://example.org"))
      (md-mode-show-source)
      (should (equal source (buffer-string))))))

(ert-deftest md-render-elisp-test-html-incomplete ()
  "Leave invalid inline tags and incomplete comments in prose."
  (with-temp-buffer
    (insert "2 < 3 *yes* <tag a='unclosed **yes** <!-- [ok](url)")
    (should (equal (sort (mapcar #'car (md-parse-inline)) #'string-lessp)
                   '(em link strong)))))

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
                     '(regexp elisp pandoc)
                   '(regexp elisp))))
    (dolist (parser parsers)
      (ert-info ((format "%s parser" parser))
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
                  (if (eq parser 'pandoc)
                      (setq-local md-mode-pandoc-preview t)
                    (setq-local md-mode-inline-parser parser))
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
