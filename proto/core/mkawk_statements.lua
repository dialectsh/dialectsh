-- SPDX-License-Identifier: MIT
local edit = ...
-- An NVALUE has a Cell, no operation to dispatch as a statement.
edit('parse.c', 'a->ntype = NSTAT;', [[if (isvalue(a))
        return stat2(PASTAT, NIL, a);
    a->ntype = NSTAT;]], 1)

-- A braced statement can itself be a list. Cache its last node so
-- the next append doesn't overwrite the rest of the block.
edit('parse.c', 'prev_tail->nnext = b;\n\t\tprev_tail = b;', 'prev_tail->nnext = b;', 1)
edit('parse.c', 'prev_head = a;\n\t\tprev_tail = b;\n\t}', [[prev_head = a;
    }
    prev_tail = b;
    while (prev_tail->nnext)
        prev_tail = prev_tail->nnext;]], 1)

-- Keep the source name with its node. At execution time cursource() has
-- already advanced past includes and earlier -f arguments.
edit('awk.h', 'int\tlineno;\n\tint\tnobj;', 'int\tlineno;\n    const char *source;\n    int nobj;', 1)
edit('parse.c', 'x->lineno = lineno;', [[x->lineno = lineno;
    x->source = cursource();]], 1)
-- Preserve One True Awk diagnostics for ordinary single-file programs.
-- GNU extensions and multi-file scripts benefit from a source location.
edit('main.c', 'char *cursource(void)', [[bool awk_multiple_sources(void)
{
    return npfile > 1;
}

char *cursource(void)]], 1)
edit('proto.h', 'extern\tvoid\terror(void);', [[extern void error(void);
extern bool awk_multiple_sources(void);
extern noreturn void GAWK_FATAL(const char *, ...) __attribute__((__format__(__printf__, 1, 2)));
extern void GAWK_WARNING(const char *, ...) __attribute__((__format__(__printf__, 1, 2)));]], 1)
edit('lib.c', 'void FATAL(const char *fmt, ...)', [[static bool awk_location(const char *kind)
{
    extern _Thread_local Node *curnode;
    if (compile_time != RUNNING || !curnode || !curnode->source)
        return false;
    fprintf(stderr, "%s:%d: ", curnode->source, curnode->lineno);
    if (NR && *NR > 0 && FNR && FILENAME && *FILENAME)
        fprintf(stderr, "(FILENAME=%s FNR=%.0f) ", *FILENAME, *FNR);
    fprintf(stderr, "%s: ", kind);
    return true;
}

static void awk_diagnostic(const char *kind, const char *fmt, va_list args)
{
    extern _Thread_local char *cmdname;
    fflush(stdout);
    fprintf(stderr, "%s: ", cmdname);
    bool located = awk_location(kind);
    vfprintf(stderr, fmt, args);
    if (located)
        fprintf(stderr, "\n");
    else
        error();
}

void GAWK_FATAL(const char *fmt, ...)
{
    va_list args;
    va_start(args, fmt);
    awk_diagnostic("fatal", fmt, args);
    va_end(args);
    exit(2);
}

void GAWK_WARNING(const char *fmt, ...)
{
    va_list args;
    va_start(args, fmt);
    awk_diagnostic("warning", fmt, args);
    va_end(args);
}

void FATAL(const char *fmt, ...)]], 1)
for _, kind in ipairs({'fatal', 'warning'}) do
  local fn = 'void ' .. kind:upper() .. '(const char *fmt, ...)\n{\n'
    .. '\textern _Thread_local char *cmdname;\n\tva_list varg;\n\n'
    .. '\tfflush(stdout);\n\tfprintf(stderr, "%s: ", cmdname);'
  edit('lib.c', fn, fn .. '\n    bool located = awk_multiple_sources() && awk_location("' .. kind .. '");', 1)
end
edit('lib.c', 'va_end(varg);\n\terror();', [[va_end(varg);
    if (located)
        fprintf(stderr, "\n");
    else
        error();]], 2)
