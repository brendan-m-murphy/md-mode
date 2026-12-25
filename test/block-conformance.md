# Scanner and renderer checks against cmark-gfm

With default fence detection, the Elisp scanner agreed with cmark-gfm
on prose grouping in **339 of 360 upstream examples** (94.2%).
Deliberately awkward combinations of blocks
were harder. In 4,096 generated documents, **64.5%** matched on grouping
and **71.8%** matched on the formatting of marked words.

These are results for [the default scanner](../md-parse-inline.el).
It returns ranges of prose for inline parsing. The suite separately checks
heading levels and selected block positions with the opt-in parser. It
does not check list tightness or every parent relationship.
The [Pandoc comparison](inline-conformance.md) measures a different set
of inline behaviors.

## What reaches the preview

The scanner grouped prose correctly in all four examples from
[issue #3](https://github.com/brendan-m-murphy/md-mode/issues/3).
The default renderer missed a fence or table in every one. With
`md-render-block-parser` set to `elisp`, both inline previews render
all four examples, including the table without outer pipes.

The suite runs `md-render--source-blocks` and `md-render--find-tables`
on unmodified source, excluding tables inside the detected fences.
**Positions** counts documents where every fence and table matches by
type and coordinates. The denominator includes documents where either
side found at least one of these blocks, including false positives.
**Depth** checks nesting only among the position matches.

| Corpus | Documents | Default positions | Default depth | Elisp positions | Elisp depth |
|---|---:|---:|---:|---:|---:|
| Upstream | 360 | 36/58 | 33/36 | 56/56 | 56/56 |
| Generated | 4,096 | 115/736 | 60/115 | 726/726 | 726/726 |
| Issue examples and control | 5 | 1/5 | 1/1 | 5/5 | 5/5 |
| Pandoc manual and 19 guides | 20 | 10/13 | 10/10 | 13/13 | 13/13 |

Removing false positives changes the denominators. Requiring a matching
header and delimiter removed 70 false positives from the default renderer
in the 512 generated table documents. It still misses at least one
position in each of the 229 documents containing tables. The opt-in
renderer matches all 229 on position and depth and finds none in the
other 283. Its fence results remain exact in all 497 generated documents
containing fences.

### Opt-in block quotes

With both parsers set to `elisp`, **512 of 512 generated quote documents**
match cmark-gfm on every line, up from 37 at `23f1569`. The check covers
3,017 source lines, including lines outside quotes. It counts the
enclosing `block_quote` nodes for each line and compares that depth
with the bars in the preview's line prefix and display strings. It also
checks the wrap prefix. Adjacent markers sharing one display object
count as a single replacement.

This checks Emacs text properties in batch mode. It does not measure
pixel alignment or exercise graphical redisplay. The regexp inline
renderer can collapse a multiline link destination onto one line, so
only the Elisp inline renderer gets the line-by-line comparison. Both
renderers must reconstruct the exact source and switch back cleanly.

### Opt-in headings and horizontal rules

In the 512 generated heading documents, **both native previews match
all 512**, up from 339 at `4ff7556`. The test renders each document,
checks the heading face on every marked word and counts displayed
rules. It also checks exact source reconstruction and switching back
to the editable view. The previous renderer differed on heading levels
or membership in 96 documents and on rule counts in 80, with three
documents in both groups.

The suite also compares parsed blocks with cmark-gfm before rendering.
All the following counts match. These are individual blocks, so a
document with two headings contributes two to the heading count.

| Corpus | Headings | Thematic breaks |
|---|---:|---:|
| Upstream | 61 | 33 |
| Generated, seed 1 | 123 | 86 |
| Issue examples and control | 2 | 0 |
| Pandoc manual and 19 guides | 775 | 27 |

The comparison checks type, nesting depth, starting line and byte
column. For headings it also checks the level and Markdown title,
ignoring trailing whitespace. cmark-gfm sometimes ends an underlined
heading or rule on the next line. It can also trim the end column of a
hash heading with closing hashes. The comparison omits end coordinates
for these two types. Focused preview tests check which markers disappear
and whether links, code spans and container prefixes survive.

### Opt-in paragraphs and footnotes

The opt-in parser matches cmark-gfm on prose grouping in all 360
upstream examples and all 20 Pandoc files. The footnote changes closed
the last three upstream gaps (`extensions:23`, `extensions:25` and
`regression:25`). A definition can start immediately after the colon.
The first matching definition to close supplies the body, including
when a nested definition reuses its parent's label. Only referenced
definitions contribute prose.

The generated checks compare grouping and the inline styles of marked
words. All previous misses were in the footnote family.

| Generated documents | Before | With footnotes |
|---|---:|---:|
| Seed 1, footnotes only | 471/512 | 512/512 |
| Seed 1, all families | 4,055/4,096 | 4,096/4,096 |
| Seed 42, footnotes only | 1,870/2,048 | 2,048/2,048 |
| Seed 42, all families | 16,206/16,384 | 16,384/16,384 |

A continuation needs four columns relative to the enclosing container,
regardless of label width or indentation before the label. An empty
physical line can keep a definition open. A line with only a quote
marker or one to three spaces can end it. A wrapped paragraph also
allows lazy continuation.

All 1,964 fence and 892 table documents in the second run matched on
positions and depth. These checks cover selected properties of the
documents. They do not establish full tree or visual equivalence.
The scanner tables below describe the default configuration.

When a fence ends implicitly at the edge of a quote or list item,
cmark-gfm can finalize it on the following line. The adapter caps its
end at the enclosing block’s last position. For example, `spec:98`
ends its quoted code on line 2, before the blank line. This correction
removes seven apparent position matches from the previous default score
of 122. Both modes use the same corrected reference.

The reference adapter records every block in tree order with its type,
depth, start and end lines, and inclusive byte columns. Top-level depth
is zero. The default renderer returns flat ranges. We trim leading indentation
and a terminal newline and compare the ordered spans for each type,
then check depth separately. This gives the flat detector credit for
finding a nested fence. Replay prints the reference tree for small
examples. Comparing parents across the full tree will require a parser
that returns them.

When a table interrupts prose, cmark-gfm can give the table and header
the preceding paragraph’s start. The adapter subtracts the row count
(including the header) from the last line, allowing for the delimiter.
It reads the header column from that source line after indentation and
quote prefixes. All 259 reference tables have a delimiter on the next
line, including 229 generated tables.

cmark-gfm gives the preceding paragraph no source position when it
splits a table out of that paragraph. Sorting by line number moved this
text before earlier prose. The adapter recovers the paragraph start from
its table sibling before sorting. With the parser unchanged at `ec489e5`,
this corrects 102 opt-in and 69 default grouping results for seed 1.
Formatting and renderer positions are unaffected.

**Preview checks** cover the four examples in issue order and a working
fence, heading and table. They exercise `md-mode-render` with both
`regexp` and `elisp`, check the current panel, heading and table behavior,
and require exact source reconstruction before and after switching back.
The suite also counts the widgets created in all 512 generated table
documents. Separate layout tests cover cell contents, links, alignment,
container prefixes and resizing with simulated pixel measurements.

### Real documents

The [Pandoc sources](https://github.com/jgm/pandoc/tree/31e4fabbb29d302eb972d25ce4aa10dd26bfbadc)
provide input. cmark-gfm supplies the expected interpretation throughout.
The default detector differs in three files. The opt-in parser clears
all 17 fence differences and the one remaining extra table, an indented
code example in the manual (lines 4731–4735).
Every fence and table now matches on position and depth across these
20 files. The table below lists the default detector’s differences.

| Replay ID | File | Differences |
|---|---|---|
| `pandoc:1` | `MANUAL.txt` | 7 extra fences and 1 extra table |
| `pandoc:8` | `doc/filters.md` | 8 missed tilde fences |
| `pandoc:12` | `doc/lua-filters.md` | 2 extra fences |

The [span baseline](block-documents.txt) records every difference by
file, type and coordinates. A missing nested block has both a `missing`
entry and an unmet `depth` entry. Locating it with a flat detector clears
the first entry. Reporting its correct depth clears the second. A new
miss fails the test even when a fix elsewhere cancels it out.

## Default scanner examples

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

The opt-in pass now matches all three examples. It preserves paragraph
continuations, removes quote prefixes from logical text and checks that
the header and delimiter have the same number of columns.

## What the suite measures

The [test adapter](block-reference.c) sends each document to a fresh
cmark-gfm parser with tables, task lists, strikethrough, autolinks,
tag filtering and footnotes enabled. It returns each paragraph, heading
and table cell's Markdown content before inline rendering. Footnotes
are put back in source order. Cells on the same line keep their order.
The adapter runs once for the batch and reads the fixtures as data.

The [ERT suite](md-block-conformance.el) compares those groups with the
default ranges from `md-parse-inline--blocks` or the logical prose in
`md-parse-block-document` for the opt-in pass. It also checks that
the Elisp scanner leaves the source untouched. A match requires every
group in the document to agree in order and contents.

For the opt-in parser, the suite separately compares the source lines
of referenced definitions in first-use order with cmark-gfm’s tree
order before sorting prose. This catches numbering errors even when
both parsers find the same paragraphs. Focused cases include repeated
references, notes pointing to other notes, nested fences and tables,
and labels containing markup. The [preview tests](md-mode-tests.el)
check navigation and exact source restoration in batch Emacs.

### Upstream examples

The projection keeps alphanumeric words in each range, ignoring
punctuation, whitespace and empty groups. For example, a heading marker
alone is invisible, but a leftover `x` from a checked task can cause
a mismatch. In 90 cases neither side exposed any words. These include
tests where leaving an entire code or HTML block unstyled is correct.
Among the 270 examples with words on at least one side, 249 matched
(92.2%).

| cmark-gfm inputs | Documents | Matching groups |
|---|---:|---:|
| [Spec through container blocks](https://github.com/github/cmark-gfm/blob/7fe8904ee31fa24b772ae565c4908b1394850de6/test/spec.txt) | 304 | 291 |
| [Extensions](https://github.com/github/cmark-gfm/blob/7fe8904ee31fa24b772ae565c4908b1394850de6/test/extensions.txt) | 30 | 23 |
| [Regressions](https://github.com/github/cmark-gfm/blob/7fe8904ee31fa24b772ae565c4908b1394850de6/test/regression.txt) | 26 | 25 |
| **Total** | **360** | **339** |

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
| Tables | 512 | 152 | 272 | 152 |
| References | 512 | 403 | 437 | 400 |
| Headings and breaks | 512 | 393 | 421 | 393 |
| Footnotes | 512 | 405 | 440 | 405 |
| **Total** | **4,096** | **2,640** | **2,940** | **2,598** |

Of the 4,096 documents, 342 differed only on groups, 42 only on styles
and 1,114 on both. A second run with seed 42 and 2,048 documents per family matched
on groups in 10,398 of 16,384 (63.5%) and on styles in 11,580 (70.7%).

## Run and replay

Use a POSIX shell, Git, CMake, a C/C++ toolchain and Emacs 29.1 or newer.
The [runner](run-block-conformance.sh) builds a temporary helper against
[cmark-gfm 0.29.0.gfm.14](https://github.com/github/cmark-gfm/releases/tag/0.29.0.gfm.14)
and invokes `emacs -Q --batch`. The preview tests load TextUI. Only
the Pandoc source files are needed. From the md-mode checkout, clone
the dependencies below or set `CMARK_GFM_DIR`, `PANDOC_DIR` and
`TEXTUI_DIR` to existing checkouts.

```sh
git clone --depth 1 --branch 0.29.0.gfm.14 https://github.com/github/cmark-gfm.git ../cmark-gfm
git clone --depth 1 --branch 3.5 https://github.com/jgm/pandoc.git ../pandoc
git clone https://github.com/yibie/textui.git ../textui
git -C ../textui checkout --detach f3bf19109a1e5304ffcadd61809e975b47350e7c
sh test/run-block-conformance.sh
```

Replay a case, including its source, reference leaves, groups and styles,
or try a different seed and sample size without changing the baseline.

```sh
sh test/run-block-conformance.sh --eval "(md-block-conformance-show 'review 1)"
sh test/run-block-conformance.sh --eval "(setq-default md-render-block-parser 'elisp)" \
  --eval "(md-block-conformance-show 'review 1)"
sh test/run-block-conformance.sh --eval "(md-block-conformance-show 'pandoc 8)"
sh test/run-block-conformance.sh --eval "(md-block-conformance-show 'tables 7)"
sh test/run-block-conformance.sh --eval "(setq-default md-render-block-parser 'elisp)" \
  --eval "(md-block-conformance-show 'headings 8)"
sh test/run-block-conformance.sh --eval "(md-block-conformance-show 'spec 211)"
sh test/run-block-conformance.sh --eval '(md-block-conformance-report 42 2048)'
sh test/run-block-conformance.sh --eval "(md-block-conformance-show 'quotes 5 42)"
```

## Reviewing changes

The suite checks the default results against the recorded baseline.
It then checks every opt-in fence and table span and depth against the live
reference and reports any regressions from the default. A separate
[opt-in baseline](block-elisp-baseline.txt) tracks per-case gains beyond
the default and catches regressions that aggregate totals hide. Both inline
previews must reconstruct all 512 generated inputs in each of the fence,
table and heading families exactly. The heading, rule and footnote checks
compare directly with the reference and fail on any mismatch. The
two baseline columns below keep their original meanings.

Each [baseline](block-baseline.txt) row starts with the family and
first example number. Each character in a column represents one case.

- The scanner column uses `B` for grouping differences, `F` for formatting
  differences and `X` for both. Only generated cases get style checks.
- The optional renderer column uses `C` for code fence differences,
  `T` for table differences and `X` for both. `D` means every position
  matched but at least one depth differed. A change from `C` to `D` fixes
  fence detection. The reverse is a regression.
- `.` means agreement. `-` marks a disabled scanner example or a case
  with no fences or tables on either side. An omitted renderer column
  is equivalent to all dashes.

CI prints counts by family and every changed ID with the old and new
pair of codes. For instance, `B- -> F-` fixes grouping and breaks styles.
The document counts once in each direction. A change within the same
failure category can still go unnoticed outside the real-file span check.

Replay changed IDs and inspect both diffs before updating the baselines.

```sh
candidate=$(mktemp)
sh test/run-block-conformance.sh -f md-block-conformance-dump > "$candidate"
diff -u test/block-baseline.txt "$candidate"
sh test/run-block-conformance.sh --eval "(setq-default md-render-block-parser 'elisp)" \
  -f md-block-conformance-dump > "$candidate"
diff -u test/block-elisp-baseline.txt "$candidate"
sh test/run-block-conformance.sh -f md-block-conformance-document-diff > "$candidate"
diff -u test/block-documents.txt "$candidate"
```
