# Long table performance

The [benchmark](md-table-benchmark.el) compares the merge of PR #9
(`eb48202`) with the changes for [issue #10](https://github.com/brendan-m-murphy/md-mode/issues/10).
Each entry shows **before → after** in milliseconds. Smaller is faster.

| Operation | 250 rows | 1,000 rows | 4,000 rows |
| --- | ---: | ---: | ---: |
| Highlight source | 6.18 → 3.16 | 59.20 → 12.37 | 765.29 → 49.92 |
| Edit and find table bounds | 3.21 → 0.17 | 12.33 → 0.80 | 48.63 → 3.19 |
| Preview, both parsers set to Elisp | 26.62 → 14.78 | 273.48 → 57.19 | 3,606.71 → 261.91 |
| Preview, both parsers set to regexp | 27.50 → 12.50 | 265.66 → 51.28 | 3,636.91 → 258.67 |
| Preview, Elisp inline and regexp blocks (mixed) | 29.93 → 15.35 | 273.38 → 64.26 | 3,683.60 → 292.60 |

With 500 body rows and a short delimiter (`|--|--|--|`), activation time for
`md-mode` fell from 1,073.72 to 0.02 ms. The time to highlight the whole buffer
after activation fell from 2,184.16 to 6.22 ms. Previously these rows
triggered repeated backward searches. Source commands now recognize one
or more hyphens per column, and a failed lookup lets the next row stop
searching at that line.
Activation can skip the table scan entirely when clipping and automatic
alignment are off.

## What was timed

Emacs 30.2 ran byte-compiled code in batch mode with TextUI `f3bf191`.
Each operation had a 30-row warm-up. Each result is the median of three
fresh buffers with garbage collection just before timing and a 96 MiB
collection threshold. Machine load and the contents of each cell affect
the timings.

- Each body row contains `| *apple* | 10 | [available](/stock) |`.
  The main table uses three hyphens per column.
- Highlighting calls `font-lock-ensure`. The edit inserts one character
  in the last row and looks up the table bounds again. Both use the
  default parsers.
- Preview calls `md-mode-render` with media hooks disabled. Both text and
  pixel layout now reuse the face chosen when preprocessing each row.
- These timings exclude graphical redisplay. The regression test
  `md-mode-long-table-partial-redraw` simulates a narrow window and checks
  that refreshing part of one row measures only that row. In a separate
  4,000-row check with clipping enabled, calls to measure the visible line
  end fell from 4,002 (including header and delimiter) to one per refresh.

## Reproduce

Run from the repository root with a neighboring TextUI checkout or set
`TEXTUI_DIR`. Both revisions use the same benchmark file from the current
checkout. The temporary directory holds the compiled files.

```sh
set -eu
textui=${TEXTUI_DIR:-"$PWD/../textui"}
build=$(mktemp -d)
for revision in eb48202 HEAD; do
    dir="$build/$revision"
    mkdir "$dir"
    git archive "$revision" -- 'md-*.el' | tar -x -C "$dir"
    emacs -Q --batch -L "$dir" -L "$textui" -f batch-byte-compile "$dir"/md-*.el
    emacs -Q --batch -L "$dir" -L "$textui" \
        -l test/md-table-benchmark.el -f md-table-benchmark-run
done
```
