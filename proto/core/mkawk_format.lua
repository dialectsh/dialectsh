-- SPDX-License-Identifier: MIT
-- A negative precision means no precision. In particular, substituting
-- a negative * verbatim produces an invalid libc conversion like %.-1f.
local edit = ...
edit('run.c', '/* Ignore size specifiers */', [[if (*s == '.' && s[1] == '-' && isdigit((uschar)s[2])) {
                t--;
                s++;
                while (isdigit((uschar)s[1]))
                    s++;
                continue;
            }
            /* Ignore size specifiers */]], 1)
edit('run.c', 'snprintf(t - 1, FMTSZ(t - 1),\n\t\t\t\t    "%d", fmtwd=(int) getfval(x));', [[double arg = getfval(x);
                if (!(arg > -INT_MAX && arg < INT_MAX))
                    FATAL("invalid printf width or precision");
                fmtwd = (int)arg;
                if (fmtwd < 0 && t >= fmt + 2 && t[-2] == '.') {
                    t -= 2;
                    tempfree(x);
                    continue;
                }
                snprintf(t - 1, FMTSZ(t - 1), "%d", fmtwd);]], 1)

-- Resolve numbered arguments before sending a single conversion to libc.
-- Copy evaluated arguments in source order so repeated indexes never
-- repeat side effects and later assignments cannot change earlier values.
edit('run.c', 'int format(char **pbuf', [[static int awk_position(const char **cursor)
{
    const char *digits = *cursor + 1;
    const char *end = digits + strspn(digits, "0123456789");
    if (*end != '$')
        return 0;
    long pos = strtol(digits, NULL, 10);
    if (pos <= 0 || pos >= INT_MAX)
        FATAL("invalid printf argument index");
    *cursor = end;
    return (int)pos;
}

static Cell *awk_format_arg(Node **args, Cell **saved, int count, int pos,
                            const char *format, const char *cursor, bool width)
{
    if (saved && !pos)
        GAWK_FATAL("must use `count$' on all formats or none");
    if (pos > count && !width)
        GAWK_FATAL("argument index %d greater than total number of supplied arguments", pos);
    if (!pos && !*args)
        FATAL("not enough args in printf(%s)", format);
    if (pos > count)
        GAWK_FATAL("not enough arguments to satisfy format string\n\t`%s'\n\t%*s^ ran out for this one",
                   format, (int)(cursor - format), "");
    if (pos)
        return saved[pos - 1];
    Cell *x = execute(*args);
    *args = (*args)->nnext;
    return x;
}

int format(char **pbuf]], 1)
edit('run.c', 'int fmtwd; /* format width */', [[int fmtwd;
    Cell **saved = NULL;
    char *stable = NULL;
    int count = 0;
    bool sequential = false;]], 1)
edit('run.c', 'fmtwd = atoi(s+1);', [[int pos = awk_position(&s);
        if (!pos)
            sequential = true;
        else if (sequential)
            GAWK_FATAL("must use `count$' on all formats or none");
        else if (!saved) {
            stable = tostring(os);
            s = stable + (s - os);
            os = stable;
            for (Node *arg = a; arg; arg = arg->nnext)
                count++;
            saved = calloc(count + 1, sizeof(*saved));
            if (!saved)
                FATAL("out of memory saving printf arguments");
            for (int i = 0; i < count; i++, a = a->nnext) {
                x = execute(a);
                if (isarr(x) || isfcn(x))
                    FATAL("expected scalar printf argument");
                saved[i] = copycell(x);
                tempfree(x);
            }
        }
        fmtwd = atoi(s+1);]], 1)
edit('run.c', 'for (t = fmt; (*t++ = *s)', [[*fmt = '%';
        s++;
        for (t = fmt + 1; (*t++ = *s)]], 1)
local missing = 'FATAL("not enough args in printf(%s)", os);'
edit('run.c', 'if (a == NULL) {\n\t\t\t\t\t' .. missing .. '\n\t\t\t\t}\n\t\t\t\tx = execute(a);\n\t\t\t\ta = a->nnext;',
  [[int star = awk_position(&s);
                if (!pos && star)
                    GAWK_FATAL("must use `count$' on all formats or none");
                x = awk_format_arg(&a, saved, count, star, os, s, true);]], 1)
edit('run.c', 'if (a == NULL)\n\t\t\t' .. missing .. '\n\t\tx = execute(a);\n\t\ta = a->nnext;',
  'x = awk_format_arg(&a, saved, count, pos, os, s, false);', 1)
edit('run.c', 'free(fmt);\n\tfor ( ; a;', [[free(fmt);
    for (int i = 0; i < count; i++) {
        saved[i]->csub = CTEMP;
        tempfree(saved[i]);
    }
    free(saved);
    free(stable);
    for ( ; a;]], 1)

-- A format built from input can contain an unrecognized conversion.
-- Emit it literally and leave the next argument for the next conversion.
-- A truncated final conversion with a supplied value keeps the native
-- fallback of the format fragment followed by the value.
edit('run.c', 'WARNING("weird printf conversion %s", fmt);', [[if (*s || (!a && !saved)) {
                size_t len = strlen(fmt);
                if (!adjbuf(&buf, &bufsize, (p - buf) + len + 1, recsize, &p, "literal format"))
                    FATAL("format too long");
                memcpy(p, fmt, len);
                p += len;
                if (*s)
                    s++;
                continue;
            }
            WARNING("weird printf conversion %s", fmt);]], 1)

-- Avoid converting a double outside int range directly to int. Values
-- whose low 32 bits represent a negative int use the byte conversion.
edit('run.c', 'int charval = (int) getfval(x);', [[double number = getfval(x);
                double reduced = isfinite(number) ? fmod(trunc(number), 4294967296.0) : 0;
                if (reduced >= 2147483648.0)
                    reduced -= 4294967296.0;
                if (reduced < -2147483648.0)
                    reduced += 4294967296.0;
                int charval = (int)reduced;]], 1)

-- A percent conversion ends the format item even after a field width.
-- It takes no value and must not swallow a following letter.
edit('run.c', 'if (isalpha((uschar)*s))', [[if (!isdigit((uschar)*s) && !strchr("-+ #'.*$", *s))]], 1)
edit('run.c', 'switch (*s) {\n\t\tcase \'a\': case \'A\':', [[if (*s == '%') {
            *p++ = '%';
            s++;
            continue;
        }
        switch (*s) {
        case 'a': case 'A':]], 1)

-- Only print defaults to $0. A missing printf format is an error when
-- executed, and must never interpret the input record as a format.
edit('awkgram.tab.c', '(yyval.p) = rectonode();',
    '(yyval.p) = yyvsp[0].i == PRINTF ? NIL : rectonode();', 1)
-- The lexer has already counted the line break ending a bare print.
local print_stmt = '(yyval.p) = stat3((yyvsp[-1].i), (yyvsp[0].p), NIL, NIL);'
edit('awkgram.tab.c', print_stmt, print_stmt .. [[
    if (!yyvsp[0].p && yychar == NL)
        (yyval.p)->lineno--;]], 1)
edit('run.c', 'FATAL("out of memory in awkprintf");', [[FATAL("out of memory in awkprintf");
    if (!a[0])
        GAWK_FATAL("printf: no arguments");]], 1)
assert(loadfile('core/mkawk_numeric.lua'))(edit)
