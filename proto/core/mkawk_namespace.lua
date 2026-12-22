-- SPDX-License-Identifier: MIT
-- Qualify names before symbol lookup, leaving ordinary keywords, all-uppercase
-- globals and function parameters alone. The symbol table and call paths
-- then use the same names that an indirect caller passes as strings.
local edit = ...
edit('lex.c', 'struct awk_source {', [[
_Thread_local const char *awk_namespace;
static int binsearch(char *, const Keyword *, int);

static bool awk_extension(const char *s)
{
    static const char *const names[] = {
        "and", "compl", "lshift", "mktime", "or", "rshift",
        "strftime", "strtonum", "systime", "xor", NULL
    };
    for (int i = 0; names[i]; i++)
        if (!strcmp(names[i], s))
            return true;
    return false;
}

static bool awk_keyword(char *s)
{
    return binsearch(s, keywords, sizeof(keywords)/sizeof(keywords[0])) >= 0 && !awk_extension(s);
}

extern void awk_declaration_error(const char *, ...);

static void awk_set_namespace(void)
{
    int c;
    do {
        c = input();
    } while (c == ' ' || c == '\t');
    if (c != '"' || string() != STRING)
        FATAL("@namespace requires a quoted name");
    char *s = yylval.cp->sval;
    if (awk_keyword(s)) {
        awk_declaration_error("using reserved identifier `%s' as a namespace is not allowed", s);
        return;
    }
    if (!*s || isdigit((uschar)*s) || s[strspn(s, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")]) {
        awk_declaration_error("namespace name `%s' must meet identifier naming rules", s);
        return;
    }
    awk_namespace = strcmp(s, "awk") ? s : NULL;
}

static void awk_prefix(char **buf, int *size, const char *prefix)
{
    size_t n = strlen(prefix);
    size_t len = strlen(*buf) + 1;
    adjbuf(buf, size, n + 2 + len, 100, NULL, "qualified name");
    memmove(*buf + n + 2, *buf, len);
    memcpy(*buf, prefix, n);
    memcpy(*buf + n, "::", 2);
}

static void awk_qualify(char **buf, int *size)
{
    extern _Thread_local char *curfname;
    const char *prefix = awk_namespace;
    char *s = *buf;
    if (peek() == ':') {
        input();
        if (peek() == ':') {
            input();
            bool reserved = awk_keyword(s);
            if (reserved)
                awk_declaration_error("using reserved identifier `%s' as a namespace is not allowed", s);
            char *space = tostring(s);
            if (gettok(buf, size) != 'a')
                FATAL("invalid qualified identifier");
            if (awk_keyword(*buf)) {
                awk_declaration_error("using reserved identifier `%s' as second component of a qualified name is not allowed", *buf);
                reserved = true;
            }
            if (reserved) {
                free(space);
                **buf = 0;
                return;
            }
            if (strcmp(space, "awk"))
                awk_prefix(buf, size, space);
            free(space);
            return;
        }
        unput(':');
    }
    if (!prefix || (curfname && !infunc) || (infunc && isarg(s) >= 0) || awk_keyword(s))
        return;
    if (!strpbrk(s, "abcdefghijklmnopqrstuvwxyz"))
        return;
    awk_prefix(buf, size, prefix);
}

struct awk_source {
    const char *space;]], 1)
edit('lex.c', '(struct awk_source){sources,', '(struct awk_source){awk_namespace, sources,', 1)
edit('lex.c', 'active_source = sources = src;', 'active_source = sources = src;\n    awk_namespace = NULL;', 1)
edit('lex.c', 'active_source = src->parent;', 'active_source = src->parent;\n    awk_namespace = src->space;', 1)
edit('lex.c', 'if (!strcmp(buf, "include")', [[if (!strcmp(buf, "namespace") && peek() != '(') {
                awk_set_namespace();
                continue;
            }
            if (!strcmp(buf, "include")]], 1)
edit('lex.c', 'char *name = malloc(strlen(buf) + 2);', [[awk_qualify(&buf, &bufsize);
            char *name = malloc(strlen(buf) + 2);]], 1)
edit('lex.c', 'if (isalpha(c) || c == \'_\')\n\t\t\treturn word(buf);', [[if (isalpha(c) || c == '_') {
            awk_qualify(&buf, &bufsize);
            if (!*buf)
                continue;
            return word(buf);
        }]], 1)
edit('lex.c', 'yylval.cp = setsymtab(buf, "", 0.0, STR|NUM, symtab);', [[awk_qualify(&buf, &bufsize);
                yylval.cp = setsymtab(buf, "", 0.0, STR|NUM, symtab);]], 1)
edit('main.c', 'curpfile++;', [[curpfile++;
        extern _Thread_local const char *awk_namespace;
        awk_namespace = NULL;]], 1)
