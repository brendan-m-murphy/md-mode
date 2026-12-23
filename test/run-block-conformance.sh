#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Build the test oracle outside the worktree. No installation is needed.
set -eu
cd "$(dirname "$0")/.."
export CMARK_GFM_DIR="${CMARK_GFM_DIR:-$PWD/../cmark-gfm}"
export PANDOC_DIR="${PANDOC_DIR:-$PWD/../pandoc}"
textui="${TEXTUI_DIR:-$PWD/../textui}"
if [ "$(git -C "$PANDOC_DIR" rev-parse HEAD)" != 31e4fabbb29d302eb972d25ce4aa10dd26bfbadc ]; then
    echo "Expected Pandoc 3.5 fixtures in $PANDOC_DIR" >&2
    exit 1
fi
if [ ! -f "$textui/textui.el" ]; then
    echo "Set TEXTUI_DIR to the TextUI source directory" >&2
    exit 1
fi
revision=7fe8904ee31fa24b772ae565c4908b1394850de6
if [ "$(git -C "$CMARK_GFM_DIR" rev-parse HEAD)" != "$revision" ]; then
    echo "Expected cmark-gfm 0.29.0.gfm.14 at $revision in $CMARK_GFM_DIR" >&2
    exit 1
fi
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
cmake -S "$CMARK_GFM_DIR" -B "$build" -DCMAKE_BUILD_TYPE=Release \
    -DCMARK_TESTS=OFF -DCMARK_SHARED=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5 >&2
cmake --build "$build" --parallel 2 >&2
export MD_BLOCK_REFERENCE="$build/block-reference"
"${CC:-cc}" -std=c99 -Wall -Wextra \
    -I"$CMARK_GFM_DIR/src" -I"$CMARK_GFM_DIR/extensions" \
    -I"$build/src" -I"$build/extensions" test/block-reference.c \
    "$build/extensions/libcmark-gfm-extensions.a" "$build/src/libcmark-gfm.a" \
    -o "$MD_BLOCK_REFERENCE"
if [ "$#" = 0 ]; then
    set -- -f ert-run-tests-batch-and-exit
fi
emacs -Q --batch -L . -L "$textui" -l test/md-block-conformance.el "$@"
