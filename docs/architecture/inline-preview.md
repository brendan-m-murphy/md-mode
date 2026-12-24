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
    Render -->|Optional| Fences["md-parse-block-fences"]
    Fences -->|Protected ranges| Parser
    Fences -->|Code bodies and source bounds| Native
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
| [md-parse-block.el](../../md-parse-block.el) | Parse fence nodes, list and quote parents, and logical code lines with source positions. |
| [md-parse-inline.el](../../md-parse-inline.el) | Collect reference definitions and prose ranges, then resolve links and emphasis in the original buffer. |
| [md-parse-entities.el](../../md-parse-entities.el) | Supply named HTML references on demand for link destinations. |
| [md-render-pandoc.el](../../md-render-pandoc.el) | Run the optional Pandoc reader and convert HTML source positions to buffer positions. |
| [md-render-inline.el](../../md-render-inline.el) | Apply faces, hide delimiters and make links clickable. Also own the original regexp passes. |
| [md-render-core.el](../../md-render-core.el) and [md-render.el](../../md-render.el) | Identify protected ranges, coordinate passes and reconstruct Markdown. |
| [Blocks](../../md-render-block.el), [tables](../../md-render-table.el) and [media](../../md-render-media.el) | Present block content, lay out tables with TextUI and render images, math and diagrams. |

### Shared fence nodes

With `md-render-block-parser` set to `elisp`, `md-parse-block-fences`
returns fence nodes in source order. A node records the original range,
delimiter positions, language, enclosing quote markers and item widths.
Each body line records an original slice and any spaces left by a split
tab. The parser caches nodes per buffer until the text or accessible
bounds change.

The Elisp inline scanner skips these nodes. The renderer turns the same
bounds into markers that follow edits by earlier passes. It uses the
logical body for a panel or media backend and keeps the physical source
for reconstruction. Source navigation and folding use the original
positions. Other block types still have independent detectors.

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

The current scanner tracks enough list indentation, quote depth, fences
and table boundaries to find prose. It returns no block tree. The
comparison measures links, italics, bold and strikethrough. It cannot
establish full CommonMark or GFM compliance.

Use the [cmark-gfm block suite](../../test/block-conformance.md) to
review prose ranges, formatting on generated documents and the
renderer’s fence and table spans. The suite also checks that switching
back from either preview restores the original source on the issue
examples. cmark-gfm runs only in the test suite.

Extending this pass to prose would let the scanner and renderer share
logical text and source ranges for paragraphs, headings and tables.
Keeping this interface independent of TextUI would also make a later
library extraction possible if a second consumer needs it.
