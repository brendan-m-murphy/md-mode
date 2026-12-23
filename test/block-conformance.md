# Block boundaries against cmark-gfm

The Elisp scanner agreed with cmark-gfm on prose grouping in **336 of 360
upstream examples** (93.3%). Deliberately awkward combinations of blocks
were harder. In 4,096 generated documents, **62.8%** matched on grouping
and **71.8%** matched on the formatting of marked words.

These are results for [the scanner in the merged inline preview](https://github.com/brendan-m-murphy/md-mode/blob/6760245/md-parse-inline.el).
It returns ranges of prose for inline parsing. It has no block tree, so
this suite cannot say whether headings have the right level, whether a
list is tight or loose, or whether containers have the right parents.
The [Pandoc comparison](inline-conformance.md) measures a different set
of inline behaviors.

## Where to start

**Quotes and tables** account for 627 of the 1,156 generated documents
with formatting differences (54.2%). Three examples show why it helps
to check boundaries and formatting separately.

- **`spec:211`** contains `> bar`, `baz` and `> foo` on consecutive lines.
  The middle line continues the quotation without a marker. cmark-gfm
  sees one paragraph. The scanner splits it into three.
- **`tables:7`** has a two-cell header above a one-cell delimiter row.
  cmark-gfm keeps the lines in a paragraph. The scanner splits the cells,
  losing emphasis that started on the preceding line.
- **`quotes:5`** has a link destination on the next quoted line. Both
  sides group the same words together. The scanner passes the quote
  prefix to inline parsing, which loses the link to `/quote`.

A future block parser will need to preserve both logical paragraph text
and its mapping back to source positions. Start with lazy continuations,
quote prefixes in wrapped links and table column counts. Reuse the same
inputs to measure progress. Once both sides return trees, compare block
types, nesting and source positions separately.

## What the suite measures

The [test adapter](block-reference.c) sends each document to a fresh
cmark-gfm parser with tables, task lists, strikethrough, autolinks,
tag filtering and footnotes enabled. It returns each paragraph, heading
and table cell's Markdown content before inline rendering. Footnotes
are put back in source order. Cells on the same line keep their order.
The adapter runs once for the batch and reads the fixtures as data.

The [ERT suite](md-block-conformance.el) compares those groups with the
source ranges returned by `md-parse-inline--blocks`. It also checks that
the Elisp scanner leaves the source untouched. A match requires every
group in the document to agree in order and contents.

### Upstream examples

The projection keeps alphanumeric words in each range, ignoring
punctuation, whitespace and empty groups. For example, a heading marker
alone is invisible, but a leftover `x` from a checked task can cause
a mismatch. In 90 cases neither side exposed any words. These include
tests where leaving an entire code or HTML block unstyled is correct.
Among the 270 examples with words on at least one side, 246 matched
(91.1%).

| cmark-gfm inputs | Documents | Matching groups |
|---|---:|---:|
| [Spec through container blocks](https://github.com/github/cmark-gfm/blob/7fe8904ee31fa24b772ae565c4908b1394850de6/test/spec.txt) | 304 | 291 |
| [Extensions](https://github.com/github/cmark-gfm/blob/7fe8904ee31fa24b772ae565c4908b1394850de6/test/extensions.txt) | 30 | 23 |
| [Regressions](https://github.com/github/cmark-gfm/blob/7fe8904ee31fa24b772ae565c4908b1394850de6/test/regression.txt) | 26 | 22 |
| **Total** | **360** | **336** |

The spec corpus stops before the Inlines chapter and skips the two
upstream-disabled examples, 279 and 280. IDs follow the pinned files,
including disabled positions. All three files run with the same GFM
extensions. The expected results come from the live reference parser,
independently of the HTML examples in those files.

### Generated documents

Seed 1 produces 512 documents per family, 4,092 distinct inputs in all.
The generator varies blank lines, tabs, indentation, markers, omitted
prefixes, adjacent blocks and up to two extra enclosing lists or quotes.
It includes malformed boundaries, unclosed blocks and prose after them.
Each family describes what the generator varied. A mismatch can originate
in any part of the resulting document.

Each `z1`, `z2` and so on marks one source word. **Groups** compares
which markers reach inline parsing and which share a paragraph, heading
or cell. **Styles** independently compares emphasis, strong emphasis,
strikethrough and link destinations on those markers using `md-parse-inline`
and cmark-gfm's inline nodes. **Both** requires both checks to pass.
Style comparison ignores delimiter positions, nesting order and display
faces. These stress tests do not estimate error rates on everyday files.

| Family | Documents | Groups | Styles | Both |
|---|---:|---:|---:|---:|
| List items | 512 | 379 | 426 | 379 |
| Quotes | 512 | 123 | 125 | 84 |
| Fences | 512 | 401 | 416 | 401 |
| HTML | 512 | 384 | 403 | 384 |
| Tables | 512 | 83 | 272 | 83 |
| References | 512 | 403 | 437 | 400 |
| Headings and breaks | 512 | 393 | 421 | 393 |
| Footnotes | 512 | 405 | 440 | 405 |
| **Total** | **4,096** | **2,571** | **2,940** | **2,529** |

Of the 4,096 documents, 411 differed only on groups, 42 only on styles
and 1,114 on both. A second run with seed 42 and 2,048 documents per family matched
on groups in 10,137 of 16,384 (61.9%) and on styles in 11,580 (70.7%).

## Run and replay

Use a POSIX shell, Git, CMake, a C/C++ toolchain and Emacs 29.1 or newer.
The [runner](run-block-conformance.sh) builds a temporary helper against
[cmark-gfm 0.29.0.gfm.14](https://github.com/github/cmark-gfm/releases/tag/0.29.0.gfm.14)
and invokes `emacs -Q --batch`. No packages are installed. TextUI and
Pandoc are unnecessary. From the md-mode checkout, clone the reference
once or set `CMARK_GFM_DIR` to an existing checkout at that revision.

```sh
git clone --depth 1 --branch 0.29.0.gfm.14 https://github.com/github/cmark-gfm.git ../cmark-gfm
sh test/run-block-conformance.sh
```

Replay a case, including its source, reference leaves, groups and styles,
or try a different seed and sample size without changing the baseline.

```sh
sh test/run-block-conformance.sh --eval "(md-block-conformance-show 'tables 7)"
sh test/run-block-conformance.sh --eval "(md-block-conformance-show 'spec 211)"
sh test/run-block-conformance.sh --eval '(md-block-conformance-report 42 2048)'
sh test/run-block-conformance.sh --eval "(md-block-conformance-show 'quotes 5 42)"
```

The [baseline](block-baseline.txt) stores one character per example.
Each row starts with the family and the first example number. `.` means
agreement, `B` a grouping difference, `F` a formatting difference, `X` both
and `-` a disabled example. Only generated cases get the formatting check.
CI detects changes of category, including improvements. A different
failure in the same category can pass unnoticed.

To review a changed baseline, print the proposed result to a new file.
Replay changed IDs before updating the tracked baseline and this report.

```sh
candidate=$(mktemp)
sh test/run-block-conformance.sh -f md-block-conformance-dump > "$candidate"
diff -u test/block-baseline.txt "$candidate"
```
