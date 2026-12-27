# Inline parsing in the md-mode fork

The goal is to preview Markdown in Emacs with accurate links and emphasis
while preserving the editable source. Pandoc is an optional reference.
For strikethrough and bare links, compare edge cases with cmark-gfm
and use GitHub’s Markdown API to settle differences. This fork also
links bare FTP URLs, which GitHub leaves plain.

The parser lives in this fork of [md-mode](https://github.com/yibie/md-mode).
It is an Elisp library within the existing package. There is one major mode, one
set of rendering commands and one distribution.

## Preview flow

```mermaid
flowchart TD
    Source["Markdown buffer"] --> Mode["md-mode-render"]
    Mode --> Render["md-render-replace-markup"]
    Render -->|Opt-in| Blocks["md-parse-block-document"]
    Blocks -->|Paragraph slices and definitions| Parser
    Blocks -->|Fence index| Fences["md-parse-block-fences"]
    Fences -->|Code bodies and source bounds| Native
    Blocks -->|Heading titles, levels and rules| Native
    Blocks -->|Quote markers and continuation depth| Native
    Blocks -->|Table index| Rows["md-parse-block-tables"]
    Rows -->|Rows and cell bounds| Native
    Render --> Choice{"Inline parser"}
    Choice -->|Default| Regex["Original regexp passes"]
    Choice -->|Elisp| Parser["md-parse-inline"]
    Choice -->|Pandoc| Adapter["md-render-pandoc-inline"]
    Parser --> Spans["Source ranges, styles and link targets"]
    Adapter --> Spans
    Spans --> Style["md-render--style-span"]
    Style --> Native["Native md-mode rendering"]
    Regex --> Native
    Native --> Text["Emacs text properties and keymaps"]
    Native --> Tables["TextUI table widgets"]
    Native --> Media["Optional media previews"]
    Text --> View["Read-only rendered buffer"]
    Tables --> View
    Media --> View
    View -->|md-mode-show-source| Source
```

The diagram shows responsibilities. For the exact order of passes see
[`md-render-replace-markup`](../../md-render.el). The Elisp and Pandoc
previews run on fresh Markdown before other passes can replace text.
The default regexp renderer runs its emphasis and link passes among the
other native passes. The editable view still uses Font Lock.

## Where a change belongs

| Module | Responsibility |
| --- | --- |
| [md-mode.el](../../md-mode.el) | Choose the preview per buffer, switch views and attach table widgets. |
| [md-parse-block.el](../../md-parse-block.el) | Track ordered containers and collect prose, headings, rules, definitions, tables and fences with source positions. |
| [md-parse-inline.el](../../md-parse-inline.el) | Resolve links and emphasis, map logical spans to source positions and retain the default scanner. |
| [md-parse-entities.el](../../md-parse-entities.el) | Supply named HTML references on demand for link destinations. |
| [md-render-pandoc.el](../../md-render-pandoc.el) | Run the optional Pandoc reader and convert HTML source positions to buffer positions. |
| [md-render-inline.el](../../md-render-inline.el) | Style heading titles and inline spans, hide delimiters and make links clickable. Also own the original regexp passes. |
| [md-render-core.el](../../md-render-core.el) and [md-render.el](../../md-render.el) | Identify protected ranges, coordinate passes and reconstruct Markdown. |
| [Blocks](../../md-render-block.el), [tables](../../md-render-table.el) and [media](../../md-render-media.el) | Present block content, lay out tables with TextUI and render images, math and diagrams. |

### Shared block pass

With `md-render-block-parser` set to `elisp`, `md-parse-block-document`
caches one document per character tick and accessible region. The pass
continues open containers, opens new ones and records each line. Its
`:nodes` list holds active paragraphs, headings, thematic breaks, cells
and fences in source order. Each node stores its ordered `:parents` path.
Nodes with content have `:lines` of `(begin end padding)` slices. A quote
uses the symbol `quote`, a list item uses its width and a footnote uses
its definition plist.

For example, `1. > - *a` followed by `   >   b*` has the parent path
`(3 quote 2)`. Its logical text is `*a\nb*`. A lazy continuation
can omit a marker while still contributing a line to the same paragraph.

The `:quote-lines` index records the line start, explicit marker positions
and the number of omitted quote levels on each quoted line outside fences.
The renderer tracks those positions through inline edits. It replaces
each marker visually with a bar and uses `line-prefix` for a line with
no markers. Wrapped text keeps the bars and indentation through
`wrap-prefix`. Fenced code panels handle their own prefixes.

Closing a paragraph collects leading definitions into `:references`.
The second pass can then resolve forward links with the first matching
definition.

A heading records its level and full block bounds separately from its
title slices. An ATX title excludes the opening hashes and any closing
hashes separated by whitespace. A Setext title can span several lines.
The parser removes leading link definitions before assigning an underline
to a title. A thematic break has no inline content.

The renderer protects rules before regexp emphasis can consume a pair
of stars. It tracks heading bounds with markers while inline replacements
change the buffer. Each title slice gets the heading face, leaving quote
and list prefixes alone. The first character carries `md-render-heading`
with the level and title for preview navigation and the table of contents.

The `:footnotes` list records every definition in source order. The
scan also records definitions in closing order, so a nested definition
wins over its parent if both use the same label. Fence and table lookups
use this scan directly. Source highlighting never needs to number notes.

The first call to `md-parse-block-document` for the cached scan resolves
footnotes once. It runs the inline scanner on prose containing `[^` to
keep escapes, code and link targets out of the reference count. Each
resolved definition records its number in order of first use and the
source ranges of its references. The renderer displays numbered markers
in place and looks up jump targets after layout, since a table or panel
can move them.

Unused and duplicate definitions contribute no prose to `:nodes`.
The `:fences` and `:tables` indexes still cover the entire source so
that editing and layout can protect blocks inside those definitions.

The renderer uses the logical fence body for a panel or media backend
and keeps the physical source for reconstruction. Source navigation
and folding use the same original positions.

The `:tables` index records each table’s bounds, parent path, column
count and rows of cell ranges. The first two rows are the header and
delimiter. Inline parsing and layout use the same cell boundaries,
including when a row omits its outer pipes. The renderer copies ranges
into markers before replacing inline code or links. Replacements stay
within one cell. Once styling finishes, the widget keeps offsets into
its styled string so resizing can lay out the same cells again.
The original source includes container prefixes and surplus cells
that the grid omits.

### The inline parser contract

`(md-parse-inline)` reads the accessible portion of the current buffer.
Its only dependencies for ordinary text are built-in Emacs libraries.
It returns spans of the form `(kind begin left right end [url])`.
Positions are Emacs buffer positions and the right endpoints are
exclusive. The range from `begin` to `end` includes the markup. The
range from `left` to `right` holds the visible content.

For example, in a fresh buffer containing `**[go](docs)**`, the parser
returns the inner link before its enclosing bold span.

```elisp
((link 3 4 6 13 "docs")
 (strong 1 3 13 15))
```

The renderer styles the word **go** and attaches the target
`docs` to the visible characters. Neither the parser nor the inline
styler deletes the delimiters. Other native passes can replace markup
and store its original text for reconstruction.

Pass `'regexp` or omit the argument for the default scanner. Pass
`'elisp` for the shared block parser. The earlier `#'md-parse-block-fences`
argument still selects `'elisp`. Custom fence callbacks are no longer
supported.

With `(md-parse-inline 'elisp)`, contiguous paragraphs are parsed in
place. For disjoint slices, the parser assembles logical text in a
temporary buffer. A text property on each copied line records the offset
back to the source buffer. The parser splits each span at these offsets
before returning it. A slice containing only a hidden link destination
has equal `left` and `right`. Prefixes receive no inline styling,
click targets or hidden text.

The scanner recognizes bare URLs while reading the paragraph. It skips
them inside open square brackets. For email, it records each candidate
`@` and discards candidates inside a completed link label. Once emphasis
has been resolved, it checks each address within the surrounding text.
This keeps the underscores in `_user@x.org_` outside the link while
allowing an underscore in `first_last@x.org`.

## Reviewing changes

Load this checkout with TextUI on the load path. From the repository root,
run `emacs -Q -L /path/to/textui -L . -l md-mode.el README.md`, then
`M-x md-mode`. Use `M-x md-mode-toggle-elisp-preview` to try the parser.
With Pandoc and libxml2 available, `M-x md-mode-toggle-pandoc-preview`
switches to the comparison preview and back. Use `M-x md-mode-show-source`
to inspect the original text.

- For recognition bugs, test the returned spans, including their boundaries.
- For preview bugs, check the visible text, clickable target and round trip
  to the original source. Include surrounding paragraphs for container bugs.
- Run the [regular tests](../../README.md#development) and the optional
  [Pandoc comparison](../../test/inline-conformance.md). Inspect any changed
  fixture IDs before updating the baseline.

## Scope and next steps

The opt-in pass records ordered paths for each leaf. A full tree with
explicit list and quote nodes is still future work. The comparison
measures links, italics, bold and strikethrough. It cannot establish
full CommonMark or GFM compliance.

Use the [cmark-gfm block suite](../../test/block-conformance.md) to
review prose ranges, formatting on generated documents and the
renderer’s fence and table spans. The suite also checks that switching
back from either preview restores the original source on the issue
examples. cmark-gfm runs only in the test suite.

The table pass targets fresh source in the preview. Source editing
commands and incremental extension of a displayed table still use
separate logic. The default detector retains its streaming behavior.
The block parser stays independent of TextUI.
