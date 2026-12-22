-- SPDX-License-Identifier: MIT
-- Pretty-print from source with structural marks supplied by the parser's
-- lexer. Retain comments, spelling and expression grouping, including the
-- significant distinction between f(x) and f (x). Don't run BEGIN actions.
local edit = ...
edit('main.c', 'cmdname = argv[0];', [[cmdname = argv[0];
    extern _Thread_local const char *awk_pretty;
    extern void awk_write_program(void);]], 1)
edit('main.c', 'if (strcmp(argv[1], "--csv") == 0)', [[if (!strncmp(argv[1], "-o", 2) ||
            !strcmp(argv[1], "--pretty-print") || !strncmp(argv[1], "--pretty-print=", 15)) {
            const char *name = argv[1] + (argv[1][1] == 'o' ? 2 : 14);
            if (argv[1][1] == '-' && *name)
                name++;
            awk_pretty = *name ? name : "awkprof.out";
            argc--;
            argv++;
            continue;
        }
        if (strcmp(argv[1], "--csv") == 0)]], 1)
edit('main.c', 'awk_init_functions();', [[if (awk_pretty) {
            if (safe)
                FATAL("pretty printing is unsafe");
            awk_write_program();
            return 0;
        }
        awk_init_functions();]], 1)
edit('lex.c', 'int yylex(void)', [[
_Thread_local const char *awk_pretty;
struct source_char {
    unsigned char byte;
    bool structural;
};
static _Thread_local struct source_char *pretty_source;
static _Thread_local size_t program_size, program_cap;

static void remember_char(int c)
{
    if (program_size == program_cap) {
        size_t cap = program_cap ? 2 * program_cap : 1024;
        if (cap <= program_cap || cap > (size_t)-1 / sizeof(*pretty_source))
            FATAL("program too long");
        pretty_source = realloc(pretty_source, cap * sizeof(*pretty_source));
        if (!pretty_source)
            FATAL("out of memory saving program");
        program_cap = cap;
    }
    pretty_source[program_size++] = (struct source_char){ c, false };
}

static void mark_separator(int c)
{
    size_t pushed = yysptr - yysbuf;
    if (awk_pretty && !active_source && program_size > pushed) {
        struct source_char *at = &pretty_source[program_size - pushed - 1];
        if (at->byte == c)
            at->structural = true;
    }
}

void awk_write_program(void)
{
    FILE *fp = !strcmp(awk_pretty, "-") ? stdout : fopen(awk_pretty, "w");
    if (!fp)
        FATAL("can't open %s for writing", awk_pretty);
    int depth = 0;
    bool line_start = true, split = false;
    for (size_t i = 0; i < program_size; i++) {
        int c = pretty_source[i].byte;
        bool mark = pretty_source[i].structural;
        if (c == '\n') {
            putc(c, fp);
            /* A continued string can start its next line with significant spaces. */
            line_start = !i || pretty_source[i-1].byte != '\\';
            split = false;
            continue;
        }
        if (c == ' ' || c == '\t') {
            if (line_start || split)
                continue;
            size_t end = i + 1;
            while (end < program_size && (pretty_source[end].byte == ' ' || pretty_source[end].byte == '\t'))
                end++;
            if (end < program_size && !(pretty_source[end].structural && pretty_source[end].byte == '}')) {
                while (i < end)
                    putc(pretty_source[i++].byte, fp);
            }
            i = end - 1;
            continue;
        }
        if (mark && c == '}') {
            depth--;
            split = true;
        }
        if (split && !line_start) {
            putc('\n', fp);
            line_start = true;
        }
        if (line_start) {
            for (int j = 0; j < depth; j++)
                putc('\t', fp);
        } else if (mark && c == '{' && i && !isspace(pretty_source[i-1].byte)) {
            putc(' ', fp);
        }
        putc(c, fp);
        line_start = false;
        split = mark && (c == '{' || c == ';');
        if (mark && c == '{')
            depth++;
    }
    if (!line_start)
        putc('\n', fp);
    int failed = ferror(fp);
    if ((fp == stdout ? fflush(fp) : fclose(fp)) || failed)
        FATAL("error writing %s", awk_pretty);
}

int yylex(void)]], 1)
-- Record only physical source characters. Replayed tokens and @include
-- contents must not be duplicated in the emitted program.
edit('lex.c', 'if (yysptr > yysbuf)\n\t\tc = (uschar)*--yysptr;', [[bool record = awk_pretty && yysptr == yysbuf && !active_source;
    if (yysptr > yysbuf)
        c = (uschar)*--yysptr;]], 1)
edit('lex.c', 'if (ep >= ebuf + sizeof ebuf)', [[if (record && c)
        remember_char(c);
    if (ep >= ebuf + sizeof ebuf)]], 1)
edit('lex.c', "case ';':\n\t\t\tRET(';');", [[case ';':
            if (!parencnt)
                mark_separator(c);
            RET(';');]], 1)
edit('lex.c', 'if (--bracecnt < 0)', 'mark_separator(c);\n            if (--bracecnt < 0)', 1)
edit('lex.c', 'bracecnt++;', 'mark_separator(c);\n            bracecnt++;', 1)
