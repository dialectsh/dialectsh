-- SPDX-License-Identifier: MIT
-- A strongly typed regexp carries its source like a string, but keeps
-- regexp semantics even when a separator is a single character.
local edit = ...
edit('awk.h', '#define AWK_UNASSIGNED 02000', [[#define AWK_UNASSIGNED 02000
#define AWK_REGEXP 04000]], 1)
edit('lex.c', "if (c == '@' && (isalpha(peek())", [[if (c == '@' && peek() == '/') {
            input();
            regexpr();
            input();
            char *pattern = yylval.s;
            char *key = malloc(strlen(pattern) + 4);
            if (!key)
                FATAL("out of memory parsing regexp");
            sprintf(key, "@/%s/", pattern);
            yylval.cp = setsymtab(key, pattern, 0, STR|CON|AWK_REGEXP, symtab);
            free(key);
            free(pattern);
            RET(STRING);
        }
        if (c == '@' && (isalpha(peek())]], 1)
edit('tran.c', 'vp->tval &= ~(AWK_UNASSIGNED|', 'vp->tval &= ~(AWK_UNASSIGNED|AWK_REGEXP|', 2)
edit('run.c', 'else if (v->tval & AWK_UNASSIGNED)', [[else if (v->tval & AWK_REGEXP)
                type = "regexp";
            else if (v->tval & AWK_UNASSIGNED)]], 1)
edit('run.c', 'funnyvar(y, "read value of");', [[funnyvar(y, "read value of");
        x->tval |= y->tval & AWK_REGEXP;]], 1)
edit('run.c', 'FATAL("bad type variable %d", y->tval);', [[FATAL("bad type variable %d", y->tval);
            frp->retval->tval |= y->tval & AWK_REGEXP;]], 1)
edit('run.c', 'p->tval & (STR|NUM), output', 'p->tval & (STR|NUM|AWK_REGEXP), output', 1)

edit('lib.c', 'void savefs(void)', [[static _Thread_local bool inputRegexp;
void savefs(void)]], 1)
edit('lib.c', 'inputfpat = fpatmode;', [[inputfpat = fpatmode;
    inputRegexp = (fsloc->tval & AWK_REGEXP) != 0;]], 1)
edit('lib.c', 'strlen(inputFS) > 1', '(strlen(inputFS) > 1 || (inputRegexp && *inputFS))', 1)
edit('lib.c', '*rs && rs[1]', '*rs && (rs[1] || (rsloc->tval & AWK_REGEXP))', 1)
edit('run.c', 'arg3type = ptoi(a[3]);', [[arg3type = ptoi(a[3]);
    bool regexp = !a[2] && (fsloc->tval & AWK_REGEXP);]], 1)
edit('run.c', 'fs = origfs = strdup(getsval(x));', [[fs = origfs = strdup(getsval(x));
        regexp = (x->tval & CON) && (x->tval & AWK_REGEXP) != 0;]], 1)
edit('run.c', 'strlen(fs) > 1 || arg3type', 'strlen(fs) > 1 || (regexp && *fs) || arg3type', 1)

-- A successful sub or gsub edits the pattern in place.
edit('run.c', 'setsval(x, buf);\n\t\tfree(buf);\n\t}\n\n\ttempfree(x);', [[int type = x->tval & AWK_REGEXP;
        setsval(x, buf);
        x->tval |= type;
        free(buf);
    }

    tempfree(x);]], 1)

-- Decode numeric escapes before tokenizing both dynamic and literal
-- patterns. In particular, \135 may end a bracket list. Keep the
-- original spelling in the cache and for error messages.
edit('b.c', 'fa *mkdfa(const char *s, bool anchor)', [=[
char *awk_decode_pattern(const char *s)
{
    char *buf = tostring(s);
    char *out = buf;
    const uschar *p = (const uschar *)s;
    while (*p) {
        if (*p != '\\' || !p[1]) {
            *out++ = *p++;
            continue;
        }
        p++;
        if ((*p >= '0' && *p <= '7') || (*p == 'x' && isxdigit(p[1]))) {
            int value = quoted(&p) & 255;
            if (value)
                *out++ = value;
            else {
                *out++ = '\\';
                *out++ = '0';
            }
        } else {
            *out++ = '\\';
            *out++ = *p++;
        }
    }
    *out = 0;
    return buf;
}

static _Thread_local const char *awk_pattern_source;

fa *mkdfa(const char *s, bool anchor)]=], 1)
edit('b.c', 'firstbasestr = (const uschar *) s;', [[awk_pattern_source = s;
    char *decoded = strchr(s, '\\') ? awk_decode_pattern(s) : NULL;
    firstbasestr = (const uschar *)(decoded ? decoded : s);]], 1)
edit('b.c', 'p = reparse(s);', 'p = reparse((const char *)firstbasestr);', 1)
edit('b.c', 'return f;\n}\n\nint makeinit', [[free(decoded);
    return f;
}

int makeinit]], 1)
edit('run.c', 'char *copy = tostring(pattern);', [[extern char *awk_decode_pattern(const char *);
    char *copy = awk_decode_pattern(pattern);]], 1)

-- A single-character collating symbol or equivalence class is an
-- element of its outer list. Keep it alongside other members and ranges.
local f = assert(io.open(arg[1] .. '/b.c', 'rb'))
local b = f:read('a')
f:close()
local a = assert(b:find("} else if (c == '[' && *prestr == '.') {", 1, true))
local z = assert(b:find("} else if (c == '\\0') {", a, true))
edit('b.c', b:sub(a, z-1), [=[
            } else if (c == '[' && (*prestr == '.' || *prestr == '=')) {
                int marker = *prestr++;
                if (!*prestr)
                    FATAL("missing collating element in %.20s", lastre);
                n = u8_rune(&rlxval, (const char *)prestr);
                if (prestr[n] != marker || prestr[n+1] != ']')
                    FATAL("invalid collating element in %.20s", lastre);
                if (*prestr == '-' || *prestr == '\\' || *prestr == '[')
                    *bp++ = '\\';
                while (n--)
                    *bp++ = *prestr++;
                prestr += 2;
            ]=], 1)

-- Literal regex errors are compile errors. Dynamic patterns are fatal
-- at the expression being evaluated, including its input record.
edit('b.c', 'int *cclenter(const char *argp)', [[static void awk_pattern_error(const char *message)
{
    extern _Thread_local char *cmdname;
    if (compile_time == RUNNING)
        GAWK_FATAL("invalid regexp: %s: /%s/", message, awk_pattern_source);
    const char *source = cursource();
    fprintf(stderr, "%s: %s:%d: error: %s: /%s/\n", cmdname,
            source ? source : "cmd. line", lineno, message, awk_pattern_source);
    exit(1);
}

int *cclenter(const char *argp)]], 1)
edit('b.c', 'FATAL("nonterminated character class %.20s", lastre);',
    'awk_pattern_error("unbalanced [");', 1)
-- A malformed byte is not a valid range endpoint in a UTF-8 locale.
edit('b.c', 'n = u8_rune(&c, (const char *) p);', [[n = u8_rune(&c, (const char *) p);
        if (n == 1 && c >= 128 && awk_mb_cur_max > 1 && p[1] == '-' && p[2])
            awk_pattern_error("invalid range endpoint");]], 1)
edit('b.c', 'n = u8_rune(&c2, (const char *) p);', [[n = u8_rune(&c2, (const char *) p);
                if (n == 1 && c2 >= 128 && awk_mb_cur_max > 1)
                    awk_pattern_error("invalid range endpoint");]], 1)
edit('b.c', 'if (c > c2) {\t/* empty; ignore */\n\t\t\t\t\tbp--;\n\t\t\t\t\ti--;\n\t\t\t\t\tcontinue;\n\t\t\t\t}',
    [[if (c > c2)
                    awk_pattern_error("invalid range endpoint");]], 1)

-- Diagnose unrecognized literal escapes once per character per program.
-- Leave recognized escapes intact for the DFA and the POSIX engine.
edit('lex.c', 'int regexpr(void)', [=[
static bool awk_plain_escape(int c)
{
    static _Thread_local bool warned[128];
    extern _Thread_local char *cmdname;
    if (c < ' ' || c >= 127 || strchr("$'()*+-./01234567<>?BSW[\\]^`abfnrstvwy{|}", c))
        return false;
    bool hex = c == 'x' || c == 'u';
    if (hex && isxdigit((uschar)peek()))
        return false;
    if (!warned[c]) {
        warned[c] = true;
        const char *path = cursource();
        fprintf(stderr, "%s: %s:%d: warning: ", cmdname, path ? path : "cmd. line", lineno);
        if (hex)
            fprintf(stderr, "no hex digits in `\\%c' escape sequence\n", c);
        else if (c == '8' || c == '9')
            fprintf(stderr, "regexp escape sequence `\\%c' treated as plain `%c'\n", c, c);
        else
            fprintf(stderr, "regexp escape sequence `\\%c' is not a known regexp operator\n", c);
    }
    return true;
}

int regexpr(void)]=], 1)
edit('lex.c', [=[*bp++ = '\\';
                *bp++ = next;]=], [=[if (!awk_plain_escape(next))
                    *bp++ = '\\';
                *bp++ = next;]=], 1)

-- A named class must be nested inside a bracket expression. Check at
-- the opening bracket only, so [] and [^] initial members stay valid.
edit('b.c', 'int relex(void)', [=[
static void awk_warn_class(const uschar *p)
{
    static _Thread_local bool warned[sizeof(classnames) / sizeof(classnames[0])];
    extern _Thread_local char *cmdname;
    int index = namedclass(p);
    if (!index || warned[index])
        return;
    warned[index] = true;
    const char *name = classnames[index - 1];
    const char *message = "regexp component `[:%s:]' should probably be `[[:%s:]]'";
    if (compile_time == RUNNING)
        GAWK_WARNING(message, name, name);
    else {
        const char *path = cursource();
        fprintf(stderr, "%s: %s:%d: warning: ", cmdname, path ? path : "cmd. line", lineno);
        fprintf(stderr, message, name, name);
        fprintf(stderr, "\n");
    }
}

int relex(void)]=], 1)
edit('b.c', "case '[':\n\t\tif (buf == NULL", [[case '[':
        if (*prestr == ':')
            awk_warn_class(prestr);
        if (buf == NULL]], 1)
