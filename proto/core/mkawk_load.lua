-- SPDX-License-Identifier: MIT
-- Statically linked awk extensions. Enable names per interpreter at parse
-- time, then share the ordinary CALL path for direct and indirect calls.
local edit = ...
edit('lex.c', 'static void awk_include(void)', [[
struct awk_extension {
    const char *module, *function;
    int minargs, maxargs;
    Cell *(*call)(const char *, Node *);
};
extern Cell *awk_ordchr(const char *, Node *);
extern Cell *awk_time(const char *, Node *);
extern Cell *awk_filefunc(const char *, Node *);
extern Cell *awk_fts(const char *, Node *);
extern Cell *awk_fnmatch(const char *, Node *);
extern void awk_fnmatch_init(void);
extern Cell *awk_intdiv(const char *, Node *);
extern Cell *awk_readfile(const char *, Node *);
_Thread_local bool awk_readfile_enabled;
_Thread_local bool awk_readdir_enabled;
static const struct awk_extension extensions[] = {
    {"ordchr", "ord", 1, 1, awk_ordchr},
    {"ordchr", "chr", 1, 1, awk_ordchr},
    {"time", "gettimeofday", 0, 0, awk_time},
    {"time", "sleep", 1, 1, awk_time},
    {"time", "strptime", 2, 2, awk_time},
    {"filefuncs", "chdir", 1, 1, awk_filefunc},
    {"filefuncs", "stat", 2, 3, awk_filefunc},
    {"filefuncs", "statvfs", 2, 2, awk_filefunc},
    {"filefuncs", "fts", 3, 3, awk_fts},
    {"fnmatch", "fnmatch", 3, 3, awk_fnmatch},
    {"intdiv", "intdiv", 3, 3, awk_intdiv},
    {"readfile", "readfile", 1, 1, awk_readfile},
};
#define EXT_COUNT (sizeof(extensions) / sizeof(*extensions))
static _Thread_local bool loaded[EXT_COUNT];

static void awk_load(void)
{
    if (safe)
        FATAL("@load is unsafe");
    int c;
    do {
        c = input();
    } while (c == ' ' || c == '\t');
    if (c != '"' || string() != STRING)
        FATAL("@load requires a quoted module name");
    const char *module = yylval.cp->sval;
    bool found = false;
    for (size_t i = 0; i < EXT_COUNT; i++)
        if (!strcmp(module, extensions[i].module))
            found = loaded[i] = true;
    if (!strcmp(module, "readfile"))
        awk_readfile_enabled = true;
    if (!strcmp(module, "readdir"))
        found = awk_readdir_enabled = true;
    if (!strcmp(module, "fnmatch"))
        awk_fnmatch_init();
    if (!found)
        FATAL("unsupported awk extension %s", module);
}

Cell *awk_extension_call(const char *name, Node *arg)
{
    for (size_t i = 0; i < EXT_COUNT; i++) {
        const struct awk_extension *ext = &extensions[i];
        if (!loaded[i] || strcmp(name, ext->function))
            continue;
        int n = 0;
        for (Node *p = arg; p; p = p->nnext)
            n++;
        if (n < ext->minargs || n > ext->maxargs)
            FATAL("wrong number of arguments to %s", name);
        return ext->call(name, arg);
    }
    return NULL;
}

static void awk_include(void)]], 1)
edit('lex.c', 'if (!strcmp(buf, "include")', [[if (!strcmp(buf, "load") && peek() != '(') {
                awk_load();
                continue;
            }
            if (!strcmp(buf, "include")]], 1)
edit('lex.c', 'Array *functions = (Array *)v->sval;', [[Array *functions = (Array *)v->sval;
    for (size_t i = 0; i < EXT_COUNT; i++) {
        const char *name = extensions[i].function;
        if (loaded[i])
            setsymtab(name, name, 0, STR, functions);
    }]], 1)
edit('run.c', 'if (!isfcn(fcn) && !strcmp(s, "mkbool"))', [[if (!isfcn(fcn)) {
        extern Cell *awk_extension_call(const char *, Node *);
        Cell *value = awk_extension_call(s, a[1]);
        if (value)
            return value;
    }
    if (!isfcn(fcn) && !strcmp(s, "mkbool"))]], 1)
edit('run.c', 'Cell *call(Node **a, int n)', [[
Cell *awk_ordchr(const char *name, Node *arg)
{
    extern int u8_rune(int *, const char *);
    Cell *x = execute(arg);
    Cell *result = gettemp();
    if (*name == 'o') {
        int rune;
        const char *str = getsval(x);
        u8_rune(&rune, str);
        setfval(result, *str ? rune : 0xfffd);
    } else {
        double n = getfval(x);
        int rune = n >= 0 && n <= MAX_CODE_POINT ? (int)n : 0xfffd;
        if (rune >= SURROGATE_FIRST && rune <= 0xdfff)
            rune = 0xfffd;
        char buf[5] = {0};
        if (awk_mb_cur_max == 1)
            buf[0] = (unsigned char)rune;
        else
            runetochar(buf, rune);
        setsval(result, buf);
    }
    tempfree(x);
    return result;
}

Cell *call(Node **a, int n)]], 1)

edit('run.c', 'Cell *call(Node **a, int n)', [[
#include "tz.h"

static double awk_delay(double seconds)
{
    if (!(seconds >= 0 && seconds <= INT_MAX)) {
        Cell *err = setsymtab("ERRNO", "", 0, STR, symtab);
        setsval(err, seconds < 0 ? "sleep: argument is negative" : "sleep: invalid argument");
        return -1;
    }
    struct timespec delay = {(time_t)seconds, (long)((seconds - (time_t)seconds) * 1e9)};
    vp_poll();
    if (nanosleep(&delay, NULL)) {
        vp_poll();
        return -1;
    }
    return 0;
}

Cell *awk_time(const char *name, Node *arg)
{
    Cell *result = gettemp();
    if (!arg) {
        struct timespec now;
        setfval(result, clock_gettime(CLOCK_REALTIME, &now) ? -1 : now.tv_sec + now.tv_nsec / 1e9);
        return result;
    }
    Cell *x = execute(arg);
    if (!strcmp(name, "sleep")) {
        setfval(result, awk_delay(getfval(x)));
    } else {
        char *input = tostring(getsval(x));
        Cell *fmt = execute(arg->nnext);
        struct tm tm = {.tm_isdst = -1};
        setfval(result, strptime(input, getsval(fmt), &tm) ? vp_mktime(&tm) : -1);
        tempfree(fmt);
        free(input);
    }
    tempfree(x);
    return result;
}

Cell *call(Node **a, int n)]], 1)

assert(loadfile('core/mkawk_filefuncs.lua'))(edit)
assert(loadfile('core/mkawk_readfile.lua'))(edit)

-- Match ordinary gawk's floating-point mode. Truncate the operands
-- separately before computing either result.
edit('run.c', 'Cell *call(Node **a, int n)', [[
Cell *awk_intdiv(const char *name, Node *arg)
{
    Cell *a = execute(arg);
    double x = trunc(getfval(a));
    tempfree(a);
    Cell *b = execute(arg->nnext);
    double y = trunc(getfval(b));
    tempfree(b);
    Array *out = awk_clear_output(awk_array_arg(arg->nnext->nnext));
    Cell *result = gettemp();
    if (!y) {
        GAWK_WARNING("intdiv: division by zero attempted");
        setfval(result, -1);
        return result;
    }
    setsymtab("quotient", "", trunc(x / y), NUM, out);
    setsymtab("remainder", "", fmod(x, y), NUM, out);
    setfval(result, 0);
    return result;
}

Cell *call(Node **a, int n)]], 1)

edit('run.c', 'Cell *call(Node **a, int n)', [[
#include <fnmatch.h>
static const struct {
    const char *name;
    int mask;
} awk_match_flags[] = {
    {"PATHNAME", FNM_PATHNAME},
    {"FILE_NAME", FNM_PATHNAME},
    {"NOESCAPE", FNM_NOESCAPE},
    {"PERIOD", FNM_PERIOD},
#ifdef FNM_CASEFOLD
    {"CASEFOLD", FNM_CASEFOLD},
#endif
#ifdef FNM_LEADING_DIR
    {"LEADING_DIR", FNM_LEADING_DIR},
#endif
    {NULL, 0}
};

void awk_fnmatch_init(void)
{
    Cell *flags = setsymtab("FNM", "", 0, STR, symtab);
    if (isarr(flags))
        return;
    if (isfcn(flags))
        FATAL("FNM already defined as a function");
    if (freeable(flags))
        free(flags->sval);
    flags->tval = ARR;
    Array *table = makesymtab(NSYMTAB);
    flags->sval = (char *)table;
    for (int i = 0; awk_match_flags[i].name; i++)
        setsymtab(awk_match_flags[i].name, "", awk_match_flags[i].mask, NUM, table);
    setsymtab("FNM_NOMATCH", "", FNM_NOMATCH, NUM, symtab);
}

Cell *awk_fnmatch(const char *name, Node *arg)
{
    char *pattern = awk_string_arg(arg);
    char *path = awk_string_arg(arg->nnext);
    Cell *flags = execute(arg->nnext->nnext);
    double value = getfval(flags);
    tempfree(flags);
    int supported = 0;
    for (int i = 0; awk_match_flags[i].name; i++)
        supported |= awk_match_flags[i].mask;
    int bits = value >= 0 && value <= INT_MAX ? (int)value : 0;
    Cell *result = gettemp();
    setfval(result, fnmatch(pattern, path, bits & supported));
    free(pattern);
    free(path);
    return result;
}

Cell *call(Node **a, int n)]], 1)
