# Inline compatibility with Pandoc 3.5

Of 254 examples where Pandoc found links or emphasis, **249 matched** in
both structure and preview properties (98.0%). The Elisp parser also left
544 of 549 negative examples alone (99.1%). These numbers describe this
test corpus. They do not estimate how often an entire document will render
correctly.

## What the comparison checks

The [optional ERT test](md-inline-conformance.el) runs each input in isolation.
It compares the nesting of links, italics, bold and strikethrough, including
link destinations, against Pandoc's JSON tree. It ignores image descriptions.
Separately, it compares the two inline previews at every source character
for faces, hidden delimiters and link URLs. This second check uses md-mode's
Pandoc adapter, which interprets HTML source positions. It also verifies that
neither inline pass changes the underlying text.

The comparison runs Pandoc with `gfm+sourcepos+tex_math_dollars-raw_html`
on upstream **inputs**. It never executes fixture commands. The score
covers inline structure and preview properties. Code, math, tables,
images and block layout are outside the score. Examples containing
those features help detect stray inline formatting.

## Results by section

Each row counts whole examples, including those with several links. **Match**
means Pandoc found at least one relevant node and both checks agreed.
**Plain** means neither side found any relevant nodes and the properties
agreed. **Missed** and **Extra** mean only Pandoc or only Elisp found nodes.
**Changed** means both found nodes but the structure or a URL differed.
**Props** means only the character-level check differed.

| Section | Match | Plain | Missed | Extra | Changed | Props |
|---|---:|---:|---:|---:|---:|---:|
| CommonMark emphasis and strong emphasis | 89 | 43 | 0 | 0 | 0 | 0 |
| CommonMark links | 69 | 20 | 0 | 1 | 0 | 0 |
| CommonMark link reference definitions | 17 | 10 | 0 | 0 | 0 | 0 |
| CommonMark autolinks | 15 | 3 | 0 | 1 | 0 | 0 |
| CommonMark HTML blocks | 8 | 36 | 0 | 0 | 0 | 0 |
| CommonMark entities | 3 | 14 | 0 | 0 | 0 | 0 |
| CommonMark images | 1 | 20 | 0 | 1 | 0 | 0 |
| Other CommonMark sections | 12 | 289 | 0 | 0 | 0 | 0 |
| commonmark-hs regressions | 13 | 26 | 0 | 0 | 0 | 1 |
| Extended autolinks | 13 | 0 | 0 | 0 | 2 | 0 |
| Strikethrough | 4 | 1 | 1 | 2 | 0 | 0 |
| Pipe tables | 0 | 14 | 0 | 0 | 0 | 1 |
| Footnotes | 3 | 3 | 0 | 0 | 0 | 0 |
| Math and task lists | 0 | 40 | 0 | 0 | 0 | 0 |
| Pandoc GFM command inputs | 2 | 25 | 0 | 0 | 0 | 0 |
| **Total** | **249** | **544** | **1** | **5** | **2** | **2** |

## Effect of HTML handling

The number of exact matches rose from 748 to 770 of 803 (93.2% to 95.9%).
The parser now skips whole raw HTML blocks and protects tags in prose
while still parsing Markdown between inline tags. This resolved 17 HTML
block cases, three emphasis cases and two link cases. Of these, 19 removed
unwanted formatting and three corrected the structure around genuine
formatting.

The block scanner tracks list indentation and quote prefixes. Complex
combinations of containers and HTML still need more coverage.

## Effect of reference definitions

Exact matches rose from 770 to 783 of 803 (95.9% to 97.5%). All 27
reference-definition examples agree with Pandoc, including 17 with
formatting and 10 without. Seven differences in this section and six in
the links, regression and footnote suites disappeared. No new ones appeared.

The parser accepts wrapped labels, destinations and titles, including an
explicit empty angle destination. It keeps the first definition of each
normalized label. It also recognizes definitions in simple block quotes
and list items, and keeps footnote labels separate. The tests cover sharp
S matching SS. Full Unicode case folding and nested containers remain
outside the tested scope.

## Effect of link destination decoding

Exact matches rose from 783 to 789 of 803 (97.5% to 98.3%). Escaped
parentheses no longer change delimiter nesting. The parser decodes
punctuation escapes and HTML character references together after finding
the destination boundaries. This preserves percent escapes and prevents
a literal ampersand from starting a second decoding pass.

The six resolved differences are CommonMark examples 32, 33, 498, 500
and 503 plus commonmark-hs regression 26. A separate ERT test compares
all 2,125 semicolon-terminated [HTML names](https://html.spec.whatwg.org/entities.json)
against Pandoc in one document. These checks do not affect the 803-example
score.

## Bare autolinks

GitHub’s Markdown API in `gfm` mode is the reference for bare links.
**Bare FTP is an intentional exception.** GitHub leaves `ftp://foo.bar.baz`
plain. The Elisp preview links it under the same rules as HTTP and HTTPS.

A separate ERT test compares the link targets in all 15
[upstream autolink examples](https://github.com/jgm/commonmark-hs/blob/53c6a80ba8d00ab11d9f7bd7326952ae69f6e652/commonmark-extensions/test/autolinks.md)
with recorded GitHub results, decoding HTML and URL escapes. All 15 pass
with the FTP link included in example 10. CI needs no API access.

The earlier autolink work raised agreement with Pandoc 3.5 from 789 to
796 of 803. Following GitHub moves it to **793 of 803** (98.8%). The
three new differences are intentional.

| Input | GitHub and Elisp | Pandoc 3.5 |
|---|---|---|
| CommonMark 606, `<foo\+@bar.example.com>` | Link the email inside the angles to `mailto:foo+@bar.example.com` | Plain text |
| Autolinks 2, `a-www.foo.com` | Plain text | Link `www.foo.com` |
| Autolinks 6, `[www.example.com/a]` | Plain text | Include the closing bracket in the bare URL |

A development check compared link text and destinations on 6,000 generated
paragraphs (4,790 distinct inputs, Python 3.12 random seed 1). It varied
schemes, host labels, email endings, paths, punctuation, emphasis and
bracket contexts. After decoding escapes for comparison, agreement with
cmarkgfm 2025.10.22 rose from 3,160 to 5,979 cases. The remaining 21
involved compound prefixes such as `a-mailto:` or `a-xmpp:`. GitHub and
the Elisp preview leave these plain. In a separate check of 208 distinct
inputs against the API, only three bare FTP examples differed.

## Strikethrough

[GitHub Flavored Markdown section 6.5](https://github.github.com/gfm/#strikethrough-extension-)
defines strikethrough as an extension to CommonMark. The Elisp preview
accepts matching runs of one or two tildes. Longer inline runs stay
literal. A blank line breaks a pair.

The regular suite adapts GFM examples 491–493. A separate optional test
uses the eight [commonmark-hs extension inputs](https://github.com/jgm/commonmark-hs/blob/53c6a80ba8d00ab11d9f7bd7326952ae69f6e652/commonmark-extensions/test/strikethrough.md)
and compares their formatting trees against results recorded with
[cmarkgfm 2025.10.22](https://pypi.org/project/cmarkgfm/2025.10.22/).
**All eight match GitHub’s parser.** Running these tests requires neither
the Python package nor Pandoc.

At the strikethrough step, agreement with Pandoc 3.5 stayed at 796 of 803.
Example 8 (`~~a~ ~b~~`)
now stays literal in both parsers. Example 2 now differs. All three
remaining differences in this section reflect GitHub’s behavior.

| Example | Source | GitHub and Elisp | Pandoc 3.5 |
|---|---|---|---|
| 2 | `~This is nothing~` | Strikethrough | Literal |
| 6 | `point~~!~~.` | Literal | Strike the exclamation mark |
| 7 | `~4 **~75 GB.**` | Bold `~75 GB.` | Literal |

In a separate development check, 1,604 of 2,025 generated paragraphs
matched cmark-gfm before the change and all 2,025 matched afterward.
Each input had the form `p` + left context + opening run + body +
closing run + right context + `p`. The two contexts independently used
a letter, punctuation (comma on the left and period on the right) or
space. Each run had one to five tildes. Bodies were `x`, `!`, `a~b`,
`a ~b~ c`, `**bold**`, `a~ ~b`, `a~~b`, and `x` with a leading or
trailing space. This check compared the paragraph markup reconstructed
from the emphasis spans. It is separate from the 803-example score.

## Whole documents and container boundaries

The optional suite also compares both previews character by character
on Pandoc's `MANUAL.txt`, `doc/filters.md`, `doc/lua-filters.md` and
`doc/faqs.md`. These checks use the pinned Pandoc checkout below and
are separate from the 803 examples. They compare inline properties and
source preservation, without scoring block layout.

The regular suite covers indented list and footnote content, wrapped
quotes, code fences, pipe table cells, nested labels and ordered lists
in wrapped prose. These cases can change while the snippet score stays
constant. A depth test checks recovery from many unfinished link targets.
Unescaped parentheses in a bare destination are limited to 32 levels.

## Where to improve

1. **Images.** Two examples expose links inside image descriptions.
   These include the only remaining difference in the CommonMark links section.
2. **Source ranges.** The two property-only differences involve an escaped
   pipe in a table and a title immediately after an angle destination.
   The Elisp parser requires whitespace before a title as in commonmark-hs
   regression 36. Pandoc 3.5 accepts the adjacent title.

## Reproduce

The baseline uses Emacs 30.2 with libxml2, TextUI 0.9.0 and Pandoc 3.5 on
PATH. Place these checkouts alongside md-mode or set `COMMONMARK_HS_DIR`
and `PANDOC_DIR` to their roots.

- [commonmark-hs at 53c6a80](https://github.com/jgm/commonmark-hs/tree/53c6a80ba8d00ab11d9f7bd7326952ae69f6e652)
  supplies 652 CommonMark 0.31.2 examples, 40 regressions and 84 extension
  inputs. IDs use the suite name and one-based example number.
- [Pandoc 3.5 at 31e4fab](https://github.com/jgm/pandoc/tree/31e4fabbb29d302eb972d25ce4aa10dd26bfbadc/test/command)
  supplies 27 GFM command inputs. IDs use the file stem and command line number.

From the md-mode checkout, run the optional suite separately from fast tests.

```sh
emacs -Q --batch -L . -L /path/to/textui \
  -l test/md-inline-conformance.el \
  -f ert-run-tests-batch-and-exit
```

To run one extension check without Pandoc, replace the last line with
`--eval '(ert-run-tests-batch-and-exit "conformance-autolinks")'` or
`--eval '(ert-run-tests-batch-and-exit "conformance-strikethrough")'`.

For an exploratory report on other revisions, replace the last line with
`-f md-inline-conformance-report`. Each difference includes its input,
the two projected trees and the first differing Emacs character position.
The ERT test checks the exact list of differing IDs and aggregate counts.
A fix can therefore fail the baseline check. Review the changed cases,
then update the baseline and this report together.
