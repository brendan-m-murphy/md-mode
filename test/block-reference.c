// SPDX-License-Identifier: GPL-3.0-or-later
// Batch adapter for cmark-gfm. No Markdown parsing or rendering here.
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <cmark-gfm.h>
#include <cmark-gfm-core-extensions.h>
#include <cmark-gfm-extension_api.h>

// When a table interrupts prose, cmark-gfm reuses the paragraph's
// position. Find the header from the row count and the delimiter line.
struct header {
    int line, column, end, shift;
};

static struct header table_header(cmark_node *table, const char *input) {
    int line = cmark_node_get_end_line(table);
    for (cmark_node *row = cmark_node_first_child(table); row;
         row = cmark_node_next(row))
        --line;
    if (line <= cmark_node_get_start_line(table))
        return (struct header){0};

    const char *start = input;
    for (int i = 1; i < line; ++i) {
        start = strchr(start, '\n');
        if (!start)
            exit(EXIT_FAILURE);
        ++start;
    }
    const char *content = start + strspn(start, " \t");
    for (cmark_node *p = cmark_node_parent(table); p; p = cmark_node_parent(p)) {
        if (cmark_node_get_type(p) == CMARK_NODE_BLOCK_QUOTE && *content == '>') {
            ++content;
            content += strspn(content, " \t");
        }
    }
    int end = (int)strcspn(start, "\r\n");
    int shift = end - cmark_node_get_end_column(cmark_node_first_child(table));
    return (struct header){line, (int)(content - start) + 1, end, shift};
}

// Each document is a series of NUL-terminated triples followed by an
// empty kind. Block records carry kind, depth (top level is zero),
// inclusive source coordinates, heading level for headings only,
// and raw Markdown for prose leaves.
static void emit(cmark_node *node, const char *input, struct header *header) {
    const char *kind = cmark_node_get_type_string(node);
    cmark_node_type type = cmark_node_get_type(node);
    if ((type & CMARK_NODE_TYPE_MASK) == CMARK_NODE_TYPE_BLOCK) {
        if (type == CMARK_NODE_DOCUMENT)
            return;
        int depth = 0;
        for (cmark_node *p = cmark_node_parent(node); cmark_node_parent(p);
             p = cmark_node_parent(p))
            ++depth;
        if (type == CMARK_NODE_FOOTNOTE_DEFINITION)
            kind = "footnote_definition";
        if (type == CMARK_NODE_CODE_BLOCK) {
            int length, offset;
            char character;
            if (cmark_node_get_fenced(node, &length, &offset, &character))
                kind = "fence";
        }
        // Empty headings and padded cells can have allocated but unwritten
        // content buffers. Only read Markdown for leaves with inline children.
        const char *content = "";
        if ((type == CMARK_NODE_PARAGRAPH || type == CMARK_NODE_HEADING ||
             !strcmp(kind, "table_cell")) && cmark_node_first_child(node))
            content = cmark_node_get_string_content(node);
        int line = cmark_node_get_start_line(node);
        int column = cmark_node_get_start_column(node);
        int end = cmark_node_get_end_line(node);
        int last = cmark_node_get_end_column(node);
        // A fence implicitly closed by a container exit is finalized on
        // the next line. Its extent cannot exceed its enclosing block.
        cmark_node *parent = cmark_node_parent(node);
        if (!strcmp(kind, "fence") && end > cmark_node_get_end_line(parent)) {
            end = cmark_node_get_end_line(parent);
            last = cmark_node_get_end_column(parent);
        }
        // A paragraph split off before a table has no source position.
        // Its next sibling inherited the original paragraph start. Recover
        // that start for source ordering without inventing an end position.
        if (!line && type == CMARK_NODE_PARAGRAPH) {
            cmark_node *next = cmark_node_next(node);
            if (next && !strcmp(cmark_node_get_type_string(next), "table")) {
                line = cmark_node_get_start_line(next);
                column = cmark_node_get_start_column(next);
            }
        }
        if (!strcmp(kind, "table")) {
            *header = table_header(node, input);
            if (header->line) {
                line = header->line;
                column = header->column;
            }
        } else if (header->line && !strcmp(kind, "table_header")) {
            line = end = header->line;
            column = header->column;
            last = header->end;
        } else if (header->line && !strcmp(kind, "table_cell") &&
                   cmark_gfm_extensions_get_table_row_is_header(cmark_node_parent(node))) {
            line = end = header->line;
            column += header->shift;
            last += header->shift;
        }
        printf("block%c%s %d %d %d %d %d", 0, kind, depth, line,
               column, end, last);
        if (type == CMARK_NODE_HEADING)
            printf(" %d", cmark_node_get_heading_level(node));
        printf("%c%s%c", 0, content, 0);
    } else if (type == CMARK_NODE_TEXT) {
        const char *text = cmark_node_get_literal(node);
        for (node = cmark_node_parent(node); node; node = cmark_node_parent(node)) {
            kind = cmark_node_get_type_string(node);
            if (!strcmp(kind, "link"))
                printf("link%c%s%c%s%c", 0, cmark_node_get_url(node), 0, text, 0);
            else if (!strcmp(kind, "emph") || !strcmp(kind, "strong") ||
                     !strcmp(kind, "strikethrough"))
                printf("%s%c%c%s%c", kind, 0, 0, text, 0);
        }
    }
}

int main(void) {
    const char *extensions[] = {"table", "tasklist", "autolink", "strikethrough",
                                "tagfilter", NULL};
    cmark_gfm_core_extensions_ensure_registered();
    char *input = NULL;
    size_t size = 0;
    ssize_t n;
    while ((n = getdelim(&input, &size, 0, stdin)) > 0) {
        if (input[n - 1] != 0)
            return EXIT_FAILURE;
        cmark_parser *parser = cmark_parser_new(CMARK_OPT_FOOTNOTES);
        for (int i = 0; extensions[i]; ++i) {
            cmark_syntax_extension *ext = cmark_find_syntax_extension(extensions[i]);
            if (!ext || !cmark_parser_attach_syntax_extension(parser, ext))
                return EXIT_FAILURE;
        }
        cmark_parser_feed(parser, input, n - 1);
        cmark_node *root = cmark_parser_finish(parser);
        cmark_iter *it = cmark_iter_new(root);
        struct header header = {0};
        cmark_event_type event;
        while ((event = cmark_iter_next(it)) != CMARK_EVENT_DONE)
            if (event == CMARK_EVENT_ENTER)
                emit(cmark_iter_get_node(it), input, &header);
        putchar(0);
        cmark_iter_free(it);
        cmark_node_free(root);
        cmark_parser_free(parser);
    }
    free(input);
    return ferror(stdin) || fflush(stdout) || ferror(stdout) ? EXIT_FAILURE : 0;
}
