-- SPDX-License-Identifier: MIT
-- Fold characters in comparisons and regexes. Array keys and literal FS stay exact.
local edit = ...
edit('tran.c', 'void gawkvar(Cell *vp, bool set)', [[
_Thread_local bool awk_icase;
void gawkvar(Cell *vp, bool set)]], 1)
edit('tran.c', 'else if (set && vp == icloc)\n\t\tFATAL("IGNORECASE (a gawk extension) is not supported; use tolower() or toupper()");',
  'else if (vp == icloc)\n        awk_icase = set;', 1)
edit('main.c', 'IGNORECASE is refused.', 'IGNORECASE folds characters in the active locale.', 1)
for _, f in ipairs({'run.c', 'b.c'}) do
  edit(f, '#include "awk.h"', [[#include "awk.h"
extern _Thread_local bool awk_icase;
static int awk_fold(int c)
{
    if (!awk_icase || (unsigned)c > MAX_CODE_POINT)
        return c;
    if (c < 128 || awk_mb_cur_max == 1)
        return c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;
    return towlower(c);
}]], 1)
end

-- HAT is the synthetic beginning-of-input transition. It must not
-- collide with either a Unicode letter or an invalid-byte transition.
edit('awk.h', '(NCHARS+2)', '(MAX_CODE_POINT+257)', 1)

-- Cache both transitions on the same DFA, above even the invalid-byte keys.
edit('b.c', 'if ((unsigned)ch < GOTO_DIRECT)', [[if (awk_icase)
        ch += 0x200000;
    if ((unsigned)ch < GOTO_DIRECT)]], 2)
edit('b.c', '(c > MAX_CODE_POINT ? c - (MAX_CODE_POINT + 1) : c) == ptoi(f->re[p[i]].lval.np)',
  'awk_fold(c > MAX_CODE_POINT && c != HAT ? c - (MAX_CODE_POINT + 1) : c) == awk_fold(ptoi(f->re[p[i]].lval.np))', 1)
edit('b.c', 'int member(int c, int *sarg)', 'static int exact_member(int c, int *sarg)', 1)
edit('b.c', 'static void resize_gototab(fa *f, int state)\n{', [[
int member(int c, int *sarg)
{
    if (exact_member(c, sarg))
        return 1;
    if (!awk_icase)
        return 0;
    int lower = awk_fold(c);
    if (lower != c && exact_member(lower, sarg))
        return 1;
    int upper = c >= 128 && awk_mb_cur_max == 1 ? c : (int)towupper(c);
    return upper != c && exact_member(upper, sarg);
}

static void resize_gototab(fa *f, int state)
{]], 1)
-- Compare characters rather than byte offsets. Case pairs such as
-- K and the Kelvin sign can have different UTF-8 encoded lengths.
edit('run.c', 'Cell *relop(Node **a, int n)', [[static int awk_next_folded(const char **s)
{
    int c;
    int n = u8_rune(&c, *s);
    *s += n;
    if (n == 1 && c >= 128 && awk_mb_cur_max > 1)
        return c + MAX_CODE_POINT + 1;
    return awk_fold(c);
}

static int awk_compare_folded(const char *s, const char *t, bool prefix)
{
    while (*s && *t) {
        int a = awk_next_folded(&s);
        int b = awk_next_folded(&t);
        if (a != b)
            return a - b;
    }
    return *t ? -1 : (!prefix && *s ? 1 : 0);
}

Cell *relop(Node **a, int n)]], 1)
edit('run.c', 'i = strcmp(getsval(x), getsval(y));', [[i = awk_icase ? awk_compare_folded(getsval(x), getsval(y), false)
                      : strcmp(getsval(x), getsval(y));]], 1)
edit('run.c', "for (p1 = s1; *p1 != '\\0'; p1++) {", [[if (!*s2) {
        v = 1;
    } else if (awk_icase && awk_mb_cur_max > 1) {
        size_t position = 1;
        for (p1 = s1; *p1; p1 += awk_character_len(p1), position++) {
            if (awk_compare_folded(p1, s2, true) == 0) {
                v = position;
                break;
            }
        }
    } else for (p1 = s1; *p1 != '\0'; p1++) {]], 1)
edit('run.c', '*q == *p2; q++, p2++', 'awk_fold((uschar)*q) == awk_fold((uschar)*p2); q++, p2++', 1)
edit('run.c', 'vp_regcomp(&re, pattern, REG_EXTENDED)', 'vp_regcomp(&re, pattern, REG_EXTENDED | (awk_icase ? REG_ICASE : 0))', 1)

-- Arithmetic on a string does not turn it into an input strnum.
-- A nonempty string enables IGNORECASE, even "0". Input numbers
-- and values with a cached numeric representation use numeric truth.
edit('tran.c', 'if (no_trailing && !(vp->tval&CON))\n\t\t\t\tvp->tval |= NUM;\t/* make NUM only sparingly */', '', 1)
edit('tran.c', 'bool no_trailing;', '', 1)
edit('tran.c', '& no_trailing, & fval', 'NULL, & fval', 1)
edit('run.c', 'gawkvar(x, false);', 'gawkvar(x, isnum(x) ? x->fval != 0 : isstr(x) && *x->sval != 0);', 1)
edit('run.c', 'x->fval = yf;\n\t\t\tx->tval |= NUM;', [[x->fval = yf;
            x->tval |= NUM;
            gawkvar(x, yf != 0);]], 1)
edit('lib.c', 'q->fval = result;\n\t\tq->tval |= NUM;', [[q->fval = result;
        q->tval |= NUM;
        gawkvar(q, result != 0);]], 1)

-- A malformed byte still counts as a single character. Warn once when
-- converting bytes to character positions, never in the byte locale.
edit('run.c', 'int u8_strlen(const char *s)', [[static int awk_character_len(const char *s)
{
    static _Thread_local bool warned;
    int len = u8_isutf(s);
    if (!len && !warned) {
        warned = true;
        GAWK_WARNING("Invalid multibyte data detected. There may be a mismatch between your data and your locale");
    }
    return len ? len : 1;
}

int u8_strlen(const char *s)]], 1)
for _, s in ipairs({'&s[i]', 's+i', 'patbeg+i', 's1+i'}) do
  edit('run.c', 'len = u8_nextlen(' .. s .. ');', 'len = awk_character_len(' .. s .. ');', 1)
end

-- Case folding needs a decoded character. Reject malformed dynamic
-- patterns before looking up a DFA compiled during case-sensitive use.
edit('b.c', 'if (setvec == NULL) {', [[if (awk_icase && awk_mb_cur_max > 1) {
        for (const char *q = s; *q;) {
            int c;
            int n = u8_rune(&c, q);
            if (n == 1 && c >= 128)
                GAWK_FATAL("invalid regexp: invalid range endpoint: /%s/", s);
            q += n;
        }
    }
    if (setvec == NULL) {]], 1)

-- A formatted field's width and precision are in characters. Compute
-- the byte length separately before allocating room for text + padding.
-- Plain %s preserves raw bytes even if they do not form valid UTF-8.
local f = assert(io.open(arg[1] .. '/run.c', 'rb'))
local run = f:read('a')
f:close()
local start = assert(run:find("case 's': {", 1, true))
local stop = assert(run:find("case 'c': {", start, true))
edit('run.c', run:sub(start, stop-1), [[case 's': {
            char *spec = fmt + 1;
            bool left = false;
            while (*spec && strchr("-+ #0'", *spec)) {
                if (*spec == '-')
                    left = true;
                spec++;
            }
            unsigned long width = strtoul(spec, &spec, 10);
            if (width > INT_MAX)
                FATAL("invalid printf width");
            bool limited = *spec == '.';
            unsigned long precision = limited ? strtoul(spec + 1, &spec, 10) : ULONG_MAX;
            t = getsval(x);
            size_t bytes = 0, chars = 0;
            if (!width && !limited)
                bytes = strlen(t);
            else {
                while (t[bytes] && chars < precision) {
                    int size = u8_isutf(t + bytes);
                    if (!size)
                        break;
                    bytes += size;
                    chars++;
                }
            }
            size_t pad = width > chars ? width - chars : 0;
            adjbuf(&buf, &bufsize, (p - buf) + bytes + pad + 1, recsize, &p, "format7");
            if (!left)
                memset(p, ' ', pad);
            memcpy(p + (left ? 0 : pad), t, bytes);
            if (left)
                memset(p + bytes, ' ', pad);
            p += bytes + pad;
            *p = 0;
            break;
        }
        ]], 1)
