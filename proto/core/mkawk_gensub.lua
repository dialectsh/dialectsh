-- SPDX-License-Identifier: MIT
-- Reuse the applet regex engine for POSIX subexpressions. Intercept
-- undefined calls before awk evaluates /re/ against the current record.
local edit = ...
edit('run.c', 'Cell *call(Node **a, int n)', [=[
#include <regex.h>
extern int u8_nextlen(const char *s);

static char *awk_string_arg(Node *arg)
{
    Cell *v = execute(arg);
    char *copy = tostring(getsval(v));
    tempfree(v);
    return copy;
}

static void awk_append(char **buf, int *cap, char **end, const char *s, size_t n)
{
    if (!adjbuf(buf, cap, (*end - *buf) + n + 1, recsize, end, "gensub"))
        FATAL("gensub result too large");
    memcpy(*end, s, n);
    *end += n;
}

static void awk_replace(char **buf, int *cap, char **end, const char *r,
                        const char *s, regmatch_t *m)
{
    while (*r) {
        int group = 0;
        if (*r == '\\' && r[1]) {
            r++;
            if (*r >= '0' && *r <= '9')
                group = *r++ - '0';
            else {
                awk_append(buf, cap, end, r++, 1);
                continue;
            }
        } else if (*r == '&')
            r++;
        else {
            awk_append(buf, cap, end, r++, 1);
            continue;
        }
        if (m[group].rm_so >= 0)
            awk_append(buf, cap, end, s + m[group].rm_so, m[group].rm_eo - m[group].rm_so);
    }
}

static char *awk_pattern(Node *arg)
{
    char *pattern;
    extern _Thread_local Cell *literal0;
    Node *left = isexpr(arg) && arg->nobj == MATCH && !arg->narg[0] ? arg->narg[1] : NULL;
    if (left && left->nobj == INDIRECT && isvalue(left->narg[0]) &&
        (Cell *)left->narg[0]->narg[0] == literal0)
        pattern = tostring((char *)((fa *)arg->narg[2])->restr);
    else
        pattern = awk_string_arg(arg);
    return pattern;
}

static Cell *awk_gensub(Node *arg)
{
    if (!arg || !arg->nnext || !arg->nnext->nnext)
        FATAL("gensub needs a pattern, replacement and selector");
    regex_t re;
    char *pattern = awk_pattern(arg);
    if (vp_regcomp(&re, pattern, REG_EXTENDED))
        FATAL("invalid gensub pattern %s", pattern);
    free(pattern);
    arg = arg->nnext;
    char *replacement = awk_string_arg(arg);
    arg = arg->nnext;
    Cell *how = execute(arg);
    const char *selector = getsval(how);
    bool global = *selector == 'g' || *selector == 'G';
    double nth = global ? 0 : getfval(how);
    if (!global && nth <= 0)
        GAWK_WARNING("gensub: third argument `%s' treated as 1", selector);
    double which = trunc(nth);
    if (which < 1)
        which = 1;
    tempfree(how);
    extern _Thread_local Cell **fldtab;
    char *source = arg->nnext ? awk_string_arg(arg->nnext) : tostring(getsval(fldtab[0]));
    int cap = recsize;
    char *buf = malloc(cap), *end = buf;
    const char *s = source, *last = NULL;
    regmatch_t m[10];
    int status;
    while ((status = regexec(&re, s, 10, m, s == source ? 0 : REG_NOTBOL)) == 0) {
        vp_poll();
        size_t start = m[0].rm_so, stop = m[0].rm_eo;
        bool skip = start == stop && s + start == last;
        bool replace = !skip && (global || --which == 0);
        awk_append(&buf, &cap, &end, s, replace ? start : stop);
        if (replace)
            awk_replace(&buf, &cap, &end, replacement, s, m);
        s += stop;
        if (replace && !global)
            break;
        if (start == stop) {
            if (!*s)
                break;
            size_t n = u8_nextlen(s);
            awk_append(&buf, &cap, &end, s, n);
            s += n;
        } else
            last = s;
    }
    if (status && status != REG_NOMATCH)
        FATAL("gensub match failed");
    vp_regfree(&re);
    awk_append(&buf, &cap, &end, s, strlen(s));
    *end = 0;
    Cell *result = gettemp();
    setsval(result, buf);
    free(buf);
    free(source);
    free(replacement);
    return result;
}

Cell *call(Node **a, int n)]=], 1)
edit('run.c', 's = fcn->nval;', [[s = fcn->nval;
    if (!isfcn(fcn) && !strcmp(s, "gensub"))
        return awk_gensub(a[1]);]], 1)
edit('main.c', 'No gawk extensions such as gensub, asort or', 'Supports gensub. No asort or', 1)
