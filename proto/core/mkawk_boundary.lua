-- SPDX-License-Identifier: MIT
-- The native DFA consumes a character on every transition. Use the same
-- regex library as gensub for searches that need zero-width word tests.
local edit = ...
edit('run.c', 'static Cell *awk_gensub(Node *arg)', [=[
extern int runetochar(char *, int);
extern int hexstr(const uschar **, int);

static bool awk_compile(regex_t *re, const char *pattern, bool assertions_only)
{
    if (assertions_only && !strchr(pattern, '\\'))
        return false;
    bool assertion = false, bracket = false;
    char *copy = tostring(pattern);
    char *out = copy;
    for (char *p = copy; *p; p++) {
        if (*p == '\\' && p[1]) {
            p++;
            if (!bracket && strchr("yB<>\x60'", *p))
                assertion = true;
            if (strchr("abfnrtv", *p) || (*p == 'u' && isxdigit((uschar)p[1]))) {
                const uschar *next = (uschar *)p;
                int rune;
                if (*p == 'u') {
                    next++;
                    rune = hexstr(&next, 4);
                } else
                    rune = quoted(&next);
                if (rune && rune < 128 && strchr(".^$*+?()[]{}|\\", rune))
                    *out++ = '\\';
                out += runetochar(out, rune);
                p = (char *)next - 1;
                continue;
            }
            *out++ = '\\';
            *out++ = !bracket && *p == 'y' ? 'b' : *p;
        } else {
            if (*p == '[')
                bracket = true;
            if (*p == ']')
                bracket = false;
            *out++ = *p;
        }
    }
    *out = 0;
    bool needed = assertion || !assertions_only;
    if (needed && vp_regcomp(re, copy, REG_EXTENDED | (awk_icase ? REG_ICASE : 0)))
        FATAL("invalid regular expression %s", pattern);
    free(copy);
    return needed;
}

static int awk_search(regex_t *re, const char *text, const char *start, size_t length)
{
    regmatch_t m = {start - text, length};
    int status = regexec(re, text, 1, &m, REG_STARTEND);
    if (status && status != REG_NOMATCH)
        FATAL("regular expression search failed");
    patbeg = status ? start : text + m.rm_so;
    patlen = status ? -1 : m.rm_eo - m.rm_so;
    return !status;
}

static int awk_test(fa *dfa, const char *text, int (*native)(fa *, const char *))
{
    regex_t re;
    if (!awk_compile(&re, (char *)dfa->restr, true))
        return native(dfa, text);
    int matched = awk_search(&re, text, text, strlen(text));
    vp_regfree(&re);
    return matched;
}

static Cell *awk_gensub(Node *arg)]=], 1)
edit('run.c', '(*mf)((fa *) a[2], s)', 'awk_test((fa *) a[2], s, mf)', 1)
edit('run.c', '(*mf)(pfa, s)', 'awk_test(pfa, s, mf)', 1)
edit('run.c', 'while (pmatch(pfa, start)) {', [[regex_t re;
    const char *text = start;
    bool special = awk_compile(&re, (char *)pfa->restr, true);
    size_t length = special ? strlen(text) : 0;
    while (special ? awk_search(&re, text, start, length) : pmatch(pfa, start)) {]], 1)
edit('run.c', 'xfree(repl);', [[if (special)
        vp_regfree(&re);
    xfree(repl);]], 1)
