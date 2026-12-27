# md-mode

Markdown in Emacs with live styling, source-preserving tables, a live
document outline, and an Org-inspired editing workflow.

`md-mode` is an opinionated major mode for people who enjoy the direct,
structural editing of Org mode but need their files to remain ordinary
Markdown.

It provides two views of the same buffer:

- **Edit view** keeps the original Markdown as buffer text while font-lock
  styles headings, emphasis, links, blockquotes, callouts, fenced code, and
  tables.
- **Rendered view** removes the visible markup and presents a read-only,
  in-buffer rendering. `C-c C-v` returns to the exact editable source.

## Inline preview in this fork

This fork of [yibie/md-mode](https://github.com/yibie/md-mode) adds an
opt-in Elisp parser for links and emphasis. It keeps source positions
intact and uses Pandoc as an optional comparison. Strikethrough and bare
links follow GitHub’s Markdown preview, with one intentional exception.
The Elisp preview links bare `ftp://` URLs. GitHub leaves them as plain text.
The original regexp renderer remains the default.

Read the [architecture guide and diagram](docs/architecture/inline-preview.md)
for the module boundaries, a worked example and instructions for trying
this checkout. The [inline comparison](test/inline-conformance.md) covers
Pandoc. The [block comparison](test/block-conformance.md) checks prose
grouping and the renderer’s fence and table detection against cmark-gfm.

## Demo

![Moving and promoting Markdown headings in md-mode](docs/demo.gif)

[Watch the complete 87-second demo](docs/demo.mp4).

[Watch rendered tables with mixed CJK, emoji and code cells reflow while the
window is resized](https://github.com/yibie/md-mode/releases/download/v0.4.1/md-mode-0.4.1-table-resize.mp4)
(0.4.1 release).

## Why md-mode?

- **Styled while editable.** Heading scale, emphasis, code, links, quotes,
  callouts, and table decoration are visible without leaving the source
  buffer.
- **Tables that remain Markdown.** Edit view displays the original pipe-table
  syntax without rewriting it on open. Tables stay scrollable when wider than
  the window and can be aligned explicitly, created, or deleted as complete
  structures.
- **Structure beside the document.** A live TOC shows ATX headings in a side
  window and jumps through the same marker-backed index used by Imenu.
- **Org-like structural editing.** Fold sections, navigate headings, promote
  or demote subtrees, continue lists, toggle tasks, and edit table rows and
  columns with familiar keys.
- **No required preview toolchain.** The core in-buffer renderer needs no
  Pandoc, browser, or external Markdown processor. Optional local tools add
  previews for LaTeX math, Mermaid, PlantUML, and Graphviz diagrams.
- **Core dependencies.** Emacs 29.1 or newer and TextUI 0.7.0 or newer.

## Compared with markdown-mode

[`markdown-mode`](https://github.com/jrblevin/markdown-mode) is the mature,
general-purpose choice. It supports more Markdown variants, a large
customization surface, HTML export and preview workflows, and an established
package ecosystem.

`md-mode` makes a narrower set of choices:

|                  | md-mode                                                                          | markdown-mode                                                                                    |
|------------------|----------------------------------------------------------------------------------|--------------------------------------------------------------------------------------------------|
| Primary goal     | A styled, Org-like Markdown workspace                                            | Broad Markdown editing and tooling                                                               |
| Editable display | Live styling is the default experience                                           | Syntax-oriented by default; markup hiding and heading scaling are optional                       |
| Complete preview | Read-only rendering in the same buffer, built in                                 | HTML preview and export through a configured Markdown processor                                  |
| Tables           | Raw while editing; rendered responsively; structurally editable                  | Part of a wider, more configurable editing environment                                           |
| Workflow         | Compact Org-style key set with a built-in per-buffer TOC                          | Extensive command set covering more Markdown conventions                                         |
| Scope            | Common Markdown/GFM authoring, currently focused on .md files and ATX headings | Multiple filename conventions, markdown-mode, gfm-mode, extensions, export, and integrations |

Choose `md-mode` when the editing surface itself matters most: you want a
document that looks structured while it remains editable, and you want
same-buffer rendering without an external command.

Choose `markdown-mode` when format coverage, export pipelines, mature
integrations, or long-term compatibility are more important.

## Requirements

- Emacs 29.1 or newer
- [TextUI](https://github.com/yibie/textui) 0.7.0 or newer. The renderer
  lays out rendered tables through TextUI's block-widget protocol and shares
  column widths out with its layout geometry.

Optional Rendered-view integrations:

- LaTeX math (`\(…\)`, `\[…\]`, `$$…$$`, and fenced `math`/`latex`):
  `latex` plus `dvisvgm`.
- Fenced `mermaid` diagrams: Mermaid CLI (`mmdc`) and a local Chrome or
  Chromium installation.
- Fenced `plantuml`/`puml` diagrams: the local PlantUML CLI.
- Fenced `dot`/`graphviz` diagrams: the local Graphviz `dot` executable.

All integrations render asynchronously and cache generated images under
`md-render-cache-directory`. Missing tools leave math literal or diagrams as
normal source blocks. No document content is sent to a remote service.
PlantUML runs with its `SANDBOX` security profile, and Graphviz runs in its
restricted server mode to limit external resource loading.

## Installation

To test the fork, follow the [checkout instructions](docs/architecture/inline-preview.md#reviewing-changes).
The examples below install upstream md-mode and TextUI.

```text
M-x package-vc-install RET https://github.com/yibie/textui RET
M-x package-vc-install RET https://github.com/yibie/md-mode RET
```

Or clone both repositories and add them to `load-path`:

```sh
git clone https://github.com/yibie/textui.git
git clone https://github.com/yibie/md-mode.git
```

```elisp
(add-to-list 'load-path "/path/to/textui")
(add-to-list 'load-path "/path/to/md-mode")
(require 'md-mode)
```

For `straight.el` users:

```elisp
(use-package textui
  :straight (:type git :host github :repo "yibie/textui"))

(use-package md-mode
  :straight (:type git :host github :repo "yibie/md-mode")
  :mode ("\\.md\\'" . md-mode))
```

Files ending in `.md` will then open in `md-mode`.

## Quick start

Open a Markdown file and edit normally. The source stays writable and is
styled as you type.

- Press `TAB` on a heading, front matter opener, or fenced code opener to fold
  or reveal it.
- Press `C-c C-c` on `- [ ]` to toggle it to `- [x]`.
- Press `M-S-RET` to create another task.
- Press `C-c |` outside a table to create one, or inside a table to align it.
- Press `C-c C-t` to open a live heading TOC beside the document.
- Press `C-c C-v` to enter the complete rendered view; press it again to
  restore the source.

## Key bindings

### Headings and structure

| Key               | Action                                            |
|-------------------|---------------------------------------------------|
| C-c C-n / C-c C-p | Next / previous heading                           |
| TAB / S-TAB       | Cycle a section or block / cycle the whole document |
| C-RET             | Insert a same-level heading                       |
| M-Left / M-Right  | Promote / demote a heading subtree                |
| M-Up / M-Down     | Move the current heading, list item, or table row |
| C-c C-u           | Move to the parent heading                        |
| C-c C-f / C-c C-b | Next / previous same-level heading                |
| C-c C-j           | Jump to a selected heading                        |
| C-c C-t           | Toggle the live heading TOC (`md-mode-toggle-toc`) |
| C-c @             | Mark the current subtree                          |
| M-h               | Mark the current structural element               |

### Rendered view

After `C-c C-v`, the buffer is read-only and these reading-oriented
bindings take precedence over the editing bindings.  They disappear when
the source view is restored.

While the preview is open, md-mode keeps a copy of the original Markdown,
including unsaved edits. When you return to source or save, md-mode checks
the reconstructed text against that copy. If they differ, it warns you
and restores the original. Auto-save also uses the original Markdown
for crash recovery. Returning to source releases the copy.

| Key        | Action                                      |
|------------|---------------------------------------------|
| SPC        | Scroll down one page                         |
| DEL / S-SPC | Scroll up one page                           |
| n / p      | Move to the next / previous heading          |
| TAB        | Move to the next heading, wrapping to first  |
| g          | Re-render from the current Markdown source  |
| C-c C-v    | Return to the editable source view           |

#### Experimental inline parsers

Use `M-x md-mode-toggle-elisp-preview` to try the source-aware Elisp parser
in this buffer. Run it again to return to the default regexp renderer.
To start new buffers with the Elisp parser, set
`(setq-default md-mode-inline-parser 'elisp)`.

The parser handles nested and wrapped emphasis, balanced link destinations
and multiline reference definitions. Both `~single~` and `~~double~~`
produce strikethrough. Inline runs of three or more tildes stay literal.

Bare HTTP, HTTPS and FTP links allow short hosts such as `http://localhost`.
A bare `www.` link can start a line or follow whitespace, `(`, `*`, `_` or
`~`. Open square brackets suppress bare URLs. Explicit Markdown links
keep their own targets. Bare email addresses can include a `mailto:` or
`xmpp:` prefix. Version strings such as `react@18.2.0` and compound prefixes
such as `a-mailto:` stay plain. To make a custom label open an email
address, use an explicit link like `[a-mailto:b@x.org](mailto:b@x.org)`.

Links in angle brackets use separate CommonMark rules.
Inline and reference destinations support escaped
punctuation and HTML character references. Named references load a bundled
Elisp table on demand. Markdown inside HTML blocks and tag attributes
stays literal while text between inline tags can still be styled.
It hides delimiters with text properties so link and emphasis
positions still refer to the original Markdown.

The scanner tracks indentation in list items and footnotes, recognizes
quoted fences and wrapped quoted paragraphs, and splits pipe tables at
unescaped cell boundaries. It has no full block tree. Mixed list and
quote nesting, unusual table layouts and image descriptions still need
more coverage. Bare link destinations accept up to 32 nested parentheses.

### Experimental block parser

The block parser is opt-in independently of the inline parser. In an
editable md-mode buffer, evaluate the following with `M-:` and then
toggle the preview.

```elisp
(setq-local md-render-block-parser 'elisp)
```

This recognizes backtick and tilde fences, including openers on list
markers and inside block quotes. Code panels and the copy command use
the logical body without container prefixes. The same bounds guide
source folding, highlighting and heading navigation. Unclosed blocks
stay protected in source form.

Both native previews draw quote bars from the parsed Markdown. In the
example below, the quote starts inside a list item and continues on the
next line even though that line omits the marker. Switching back to
source keeps the original indentation and the single `>`.

```markdown
- > first line
  and its continuation
```

A literal `>` in indented code or a raw HTML block stays visible.
Callouts keep their padding on continuation lines and resume after a
quoted code panel. Wrapped lines keep the indentation after the last
quote marker. A line that omits an inner marker keeps the bar spacing
of the previous line.

Both native previews use the parsed headings and horizontal rules.
This includes `#` headings inside lists and quotes, multiline underlined
headings, and rules with spaces between the markers. For example, the
first `---` below gives the two preceding lines a level-two heading.
The second draws a rule because a blank line separates it from the text.

```markdown
> A heading
> on two lines
> ---

Text

---
```

In preview, `n`, `p`, `TAB` and the table of contents use the same
heading list. The source outline and structural editing commands still
use ATX (`#`) headings.

Both inline previews now draw GFM tables with or without outer pipes.
For example, the preview renders this as a two-column table with a
right-aligned second column.

```markdown
Name | Count
:--- | ---:
Apples | 12
Pears | 8
```

The header and delimiter must have the same number of cells. Short
body rows get empty cells and extra cells are omitted from the preview.
Switching back restores the original Markdown, including extra cells.
The opt-in change applies to preview layout. Source editing commands
still use the existing table grammar.

With `md-mode-inline-parser` also set to `elisp`, the same pass finds
paragraphs inside nested lists and block quotes. For example, the
emphasis in `- > *first` can continue onto the next line, `  > second*`.
The quote markers remain outside the emphasis. Link labels and
destinations can also continue across quoted lines. The parser collects
reference definitions before resolving links and parses inline styles
separately within each table cell.

With both parsers set to `elisp`, the preview numbers footnotes in order
of first use. For example, both markers below appear as `[1]`. Press
`RET` or click the reference to visit the definition. Activate the
definition to return to the first reference.

```markdown
Use this[^source].

[^source]: A *note*.

    More text.
```

Definitions stay where you wrote them. Repeated references share a
number. If several definitions use the same label, the first to close
wins. A nested definition therefore takes precedence over its parent.
Missing references stay literal. Unused and duplicate definitions remain
visible and their prose skips inline styling. Switching back restores
the original labels.

Use `(setq-local md-render-block-parser 'regexp)` to return to the
default. See the [block report](test/block-conformance.md) for results.

### Pandoc comparison

With Pandoc on PATH and Emacs built with libxml2, use
`M-x md-mode-toggle-pandoc-preview` to compare against Pandoc's
`gfm+sourcepos` reader. Run it again to return to the selected native
parser. Both previews share the same faces and clickable links. Tables,
blocks, images and math still use md-mode's renderer.

### Lists and tasks

| Key              | Action                                   |
|------------------|------------------------------------------|
| M-RET            | Continue an ordered or unordered list    |
| M-S-RET          | Insert an unchecked task                 |
| C-c C-c          | Toggle the task at point                 |
| C-c -            | Cycle unordered and ordered list markers |
| M-Left / M-Right | Outdent / indent a list item             |
| M-Up / M-Down    | Move a list item                         |

### Tables

| Key                        | Action                                      |
|----------------------------|---------------------------------------------|
| C-c \|                     | Create or align (`md-mode-table`)            |
| M-x md-mode-insert-table   | Create a sized table (default: 3 × 2)        |
| TAB                        | Align the table and move to the next cell   |
| C-c C-c                    | Align the table                             |
| M-Left / M-Right           | Move the current column                     |
| M-Up / M-Down              | Move the current row                        |
| M-S-Left / M-S-Right       | Delete / insert a column                    |
| M-S-Up / M-S-Down          | Delete / insert a row                       |
| M-x md-mode-delete-table   | Delete the complete table at point          |

Table commands use the first delimiter whose column count matches the
preceding header. Later rows such as `| - | - |` keep their dashes as cell
contents. Use `|-|-|` or `-|-` for a short delimiter. A leading `- ` in
`- | -` starts a list item. A quote marker (`>`) also ends the table, even
when the quoted text contains pipes. A single column can have a plain
header such as `Name` above `| - |`.

Source commands scan nearby rows. After a malformed delimiter or inside
a continued list item, they can recognize a table where cmark-gfm still
sees paragraph text. A blank line before the header makes the boundary
explicit.

Rows wider than the window overflow the window edge (`truncate-lines`
is enabled) and the view follows the cursor as it moves right — the
source row stays on one line, as Markdown requires.  Prefer the
old fringe-dots clipping?  Set `md-mode-clip-wide-tables` to `t`.
In the rendered view (`C-c C-v`), wide tables wrap to the window
width instead, with long cells spread over several lines.  Set
`md-render-table-wrap-columns` to `nil` to render them at natural
width and scroll with the cursor, as in the edit view.

Graphical table layouts keep words intact when space allows.  If the
combined word widths cannot fit, long words wrap inside their cells rather
than forcing the table wider than the window.  Complete graphemes (such as
combined emoji), cell padding and borders are never dropped; extremely
narrow windows that cannot fit these minimums can still overflow.

Rendered tables are laid out when rendered, when the window width changes,
and after text scaling; ordinary scrolling does not relayout them.  Layout
cost grows roughly linearly with table size.  In a four-column mixed CJK/ASCII
benchmark, a 100-row table took about 43 ms to render and 46 ms to relayout;
300 rows took about 90–95 ms, and 1,000 rows about 290 ms.  Large tables remain
cheap to restore to source (about 2 ms at 1,000 rows).  Window resizes are
debounced: layout runs once the resize has been idle for
`md-mode-table-relayout-delay` seconds (0.15 by default) instead of on every
drag step, and cell measurements are cached per buffer, so repeated relayouts
of the same table only measure text that wraps at new positions.  Column
widths start from each column's longest unbreakable token (capped at half the
available width), so short columns keep their natural width instead of being
squeezed to one character by a very long neighbour.  When the same buffer is visible in windows of different widths,
automatic relayout is skipped because one text buffer cannot hold two
different physical layouts simultaneously.

Other long rendered lines remain horizontally scrollable by default.
Set `md-render-wrap-lines` to `t` to wrap them at the window edge;
list-item continuations align with their content and heading
continuations retain their heading styling.

### Links and blocks

| Key       | Action                                    |
|-----------|-------------------------------------------|
| C-c C-l   | Insert or edit a web, file, or email link |
| C-c C-i   | Insert or edit an image                   |
| C-c C-o   | Open the link at point                    |
| C-c C-s q | Insert a blockquote                       |
| C-c C-s c | Insert inline code or a fenced code block |
| C-c C-s a | Insert a GitHub-style callout             |
| C-c C-v   | Toggle editable source and rendered view  |

## Customization

Use `M-x customize-group RET md RET` for editing behavior and
`M-x customize-group RET md-render RET` for renderer faces and options.
`setopt` is recommended in Emacs configuration because it runs each option's
Custom setter.

### Option reference

Editing and structure:

| Option | Default | Purpose |
|--------|---------|---------|
| `md-mode-auto-align-tables` | `nil` | Align Markdown tables when entering `md-mode` when explicitly enabled |
| `md-mode-clip-wide-tables` | `nil` | Leave wide table rows overflowing the window edge and scrollable; `t` clips them at the edge with fringe dots |
| `md-mode-fold-front-matter-on-open` | `nil` | Start with front matter folded |
| `md-mode-use-markdown-mode-faces` | `t` | Reuse compatible faces when `markdown-mode` faces are already loaded |
| `md-mode-toc-side` | `left` | Open the TOC on the left or right |
| `md-mode-toc-width` | `30` | Set the TOC width in columns |
| `md-mode-heading-scaling-values` | `(2.0 1.7 1.4 1.1 1.0 1.0)` | Set relative sizes for heading levels one through six |
| `md-mode-table-relayout-delay` | `0.15` | Idle seconds to wait after a window resize before relaying out rendered tables; `0` relayouts immediately |

Rendered images and tables:

| Option | Default | Purpose |
|--------|---------|---------|
| `md-render-image-max-width` | `0.4` | Limit inline images and diagram previews by a window-width ratio or pixel count |
| `md-render-prettify-tables` | `t` | Render tables with aligned columns |
| `md-render-table-use-unicode-borders` | `t` | Use Unicode rather than ASCII table borders |
| `md-render-table-wrap-columns` | `t` | Wrap table cells to fit the window; `nil` renders wide tables at natural width (scrollable) |
| `md-render-table-max-width-fraction` | `0.9` | Limit wrapped tables to a fraction of the window width |
| `md-render-table-zebra-stripe` | `t` | Alternate table row backgrounds |
| `md-render-wrap-lines` | `nil` | Wrap long rendered lines; continuation lines preserve list and heading structure |

Local media rendering:

| Option | Default | Purpose |
|--------|---------|---------|
| `md-render-math-enabled` | `t` | Render supported LaTeX math when local tools are available |
| `md-render-math-scale` | `1.0` | Base scale for generated math previews |
| `md-render-display-math-scale` | `1.35` | Extra scale multiplier for display equations |
| `md-render-mermaid-enabled` | `t` | Render Mermaid fenced blocks |
| `md-render-mermaid-command` | `"mmdc"` | Select the Mermaid CLI executable |
| `md-render-mermaid-browser` | `nil` | Select a browser executable, or auto-detect one |
| `md-render-plantuml-enabled` | `t` | Render PlantUML fenced blocks |
| `md-render-plantuml-command` | `"plantuml"` | Select the PlantUML executable |
| `md-render-graphviz-enabled` | `t` | Render Graphviz fenced blocks |
| `md-render-graphviz-command` | `"dot"` | Select the Graphviz executable |
| `md-render-cache-directory` | `(locate-user-emacs-file "md-render/")` | Store generated preview files |

Advanced renderer integration:

| Option | Default | Purpose |
|--------|---------|---------|
| `md-render-source-block-copy-symbol` | `"⎘"` | Symbol after a source block's language label; RET or a click on the label copies the block |
| `md-render-callout-tint` | `0.15` | How strongly a callout's accent color tints its panel background |
| `md-render-language-mapping` | Common language aliases | Map fenced-block language names to Emacs major modes |
| `md-render-render-functions` | `(md-render--render-media)` | Register renderers that claim and freeze regions before styling |

Tables retain their original spacing when `md-mode` starts. Enable automatic
source alignment explicitly if desired:

```elisp
(setq md-mode-auto-align-tables t)
```

The TOC opens on the left at 30 columns. Change either default without
affecting Imenu or heading navigation:

```elisp
(setq md-mode-toc-side 'right
      md-mode-toc-width 36)
```

The TOC works in Edit view and Rendered view. Press `RET` or click an entry to
jump, `g` to refresh manually, and `q` to close its window.

Front matter and fenced code blocks fold with `TAB` on their opening
delimiter. To start with front matter folded:

```elisp
(setq md-mode-fold-front-matter-on-open t)
```

When `markdown-mode` faces are already defined, `md-mode` reuses compatible
emphasis, link, quote, table, and code faces buffer-locally. It does not load
or depend on `markdown-mode`. Disable compatibility with:

```elisp
(setq md-mode-use-markdown-mode-faces nil)
```

### Heading sizes

Customize `md-mode-heading-scaling-values` to set the relative size of heading
levels one through six:

```elisp
(setopt md-mode-heading-scaling-values
        '(1.8 1.6 1.4 1.2 1.0 1.0))
```

Like Org, each level also has its own face. Use `M-x customize-face` with
`md-render-header-1` through `md-render-header-6` to override an individual
level. A saved face customization takes precedence over the scaling values,
which remain independent of `markdown-mode` face compatibility.

Graphical frames keep these faces color-neutral and distinguish levels with
the configured relative heights. Terminal frames cannot vary font size, so
they use separate high-contrast palettes for dark and light backgrounds while
inheriting other attributes from `org-level-1` through `org-level-6`. Users can
override any level with `M-x customize-face`, and themes may customize the
`md-render-header-*` faces directly.

### CJK font sizing

Heading faces use relative heights. If a CJK fallback font is configured with
an absolute `:size`, Emacs keeps that size instead of scaling it with the
heading, so Latin and CJK text can appear at different sizes. Configure the
fallback family without `:size`:

```elisp
(dolist (script '(kana han cjk-misc bopomofo))
  (set-fontset-font
   t script (font-spec :family "Noto Sans CJK SC")))
```

The fallback font will still inherit the default body size, while headings
scale normally. The same rule applies to Org and `markdown-mode` heading
faces.

Rendered tables are measured with the `fixed-pitch` face.  If your
configuration sets only the `default` font (for example Iosevka) and leaves
`fixed-pitch` on its stock family (Courier on macOS), the two fonts have
different character widths and table widths are computed from a mismatched
column count.  md-mode clamps the table to the window's pixel width in that
case, but setting both faces to the same family avoids the mismatch entirely:

```elisp
(set-face-attribute 'default nil :family "Iosevka")
(set-face-attribute 'fixed-pitch nil :family "Iosevka")
```

Here is a ready-to-copy configuration with the main commands grouped under
`C-c m`; replace the keys to match your setup:

```elisp
(use-package md-mode
  :straight (:type git :host github :repo "yibie/md-mode")
  :mode ("\\.md\\'" . md-mode)
  :bind (:map md-mode-map
              ("C-c m v" . md-mode-toggle-markup)
              ("C-c m t" . md-mode-toggle-toc)
              ("C-c m j" . md-mode-goto-heading)
              ("C-c m b" . md-mode-cycle-block)
              ("C-c m |" . md-mode-table))
  :custom
  (md-mode-fold-front-matter-on-open t)
  (md-mode-toc-side 'left)
  (md-mode-toc-width 30))
```

## Current scope

`md-mode` is an early-stage, focused package rather than a drop-in replacement
for every `markdown-mode` workflow. It currently targets common Markdown and
GitHub-style authoring and associates itself with `.md` files.

Browser preview, HTML export, wiki links and the broader dialect coverage
of `markdown-mode` are outside its present scope.

Fenced code receives a block face in Edit view. Language-specific syntax
highlighting remains a Rendered-view feature.

Rendered view also recognizes local LaTeX math and fenced Mermaid, PlantUML,
and Graphviz diagrams when their optional executables are installed. Customize
`md-render-math-enabled`, `md-render-mermaid-enabled`,
`md-render-mermaid-browser`, `md-render-plantuml-enabled`,
`md-render-plantuml-command`, `md-render-graphviz-enabled`,
`md-render-graphviz-command`, and `md-render-cache-directory` to control these
integrations.

The TOC, Imenu, and structural commands index ATX headings (`#` through
`######`) in the current buffer only. Setext headings and project-wide indexes
are not included.

## Development

[GitHub Actions](.github/workflows/ci.yml) runs ERT and byte-compiles the
package with warnings treated as errors on Emacs 29.1 and 30.2. It runs on
pull requests and pushes to `codex/md-mode-integration` or `main`. The Emacs
30.2 job also compares the Elisp parser with Pandoc 3.5 using pinned fixtures
and includes the results in the run summary.

Run the regression tests locally:

```sh
emacs -Q --batch -L . -L /path/to/textui \
  -l test/md-mode-tests.el -l test/md-render-pandoc-tests.el \
  -f ert-run-tests-batch-and-exit
```

The Elisp regression tests run without Pandoc. When Pandoc and libxml2
are available, the suite also compares faces, hidden markup and link
destinations character by character on a shared fixture.

For a broader comparison against Pandoc, run the optional
[upstream inline tests](test/inline-conformance.md). The report separates
missed formatting, unexpected formatting, link or nesting differences and
source-position differences.

A separate [block conformance suite](test/block-conformance.md) checks
the scanner and renderer against cmark-gfm using upstream examples,
reproducible random documents and the Pandoc guides. Run
`sh test/run-block-conformance.sh` with the pinned cmark-gfm, TextUI
and Pandoc source checkouts. GitHub Actions runs this in a separate job.
The reference parser is a test dependency only.

The [long table benchmark](test/table-performance.md) measures source
highlighting, editing and preview with different parser settings.

The renderer is split by concern and built on TextUI:

| File | Owns |
| --- | --- |
| `md-render.el` | Entry points: `md-render-replace-markup`, `md-render-convert` |
| `md-render-core.el` | Faces, options, protected ranges, render context, reconstruction, streaming watermark |
| `md-parse-block.el` | Optional block pass for paragraphs, quotes, definitions, headings, tables and code fences |
| `md-parse-inline.el` | Pure Elisp parser returning source ranges for links and emphasis |
| `md-parse-entities.el` | HTML named character references for link destinations |
| `md-render-inline.el` | Emphasis, headings, inline code, links and source-range styling |
| `md-render-pandoc.el` | Optional Pandoc reader and source-position conversion |
| `md-render-block.el` | Rules, callouts, block quotes, source panels, continuation layout |
| `md-render-media.el` | Images, LaTeX math and diagram previews |
| `md-render-table.el` | Text-grid tables and the TextUI `md-render-table-widget` |

Earlier versions of `md-render.el` were adapted from
[`agent-shell-markdown.el`](https://github.com/xenodium/agent-shell/blob/main/agent-shell-markdown.el).
The renderer has since been rewritten from scratch as the TextUI-based suite
above and no longer reuses any of agent-shell's Markdown rendering code.

`md-mode` and its renderer are licensed under GPLv3 or later.
