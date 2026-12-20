-- SPDX-License-Identifier: MIT
-- Fold ASCII in comparisons and regexes. Array keys and literal FS stay exact.
local edit = ...
edit('tran.c', 'void gawkvar(Cell *vp, bool set)', [[
_Thread_local bool awk_icase;
void gawkvar(Cell *vp, bool set)]], 1)
edit('tran.c', 'else if (set && vp == icloc)\n\t\tFATAL("IGNORECASE (a gawk extension) is not supported; use tolower() or toupper()");',
  'else if (vp == icloc)\n        awk_icase = set;', 1)
edit('main.c', 'IGNORECASE is refused.', 'IGNORECASE folds ASCII.', 1)
for _, f in ipairs({'run.c', 'b.c'}) do
  edit(f, '#include "awk.h"', [[#include "awk.h"
extern _Thread_local bool awk_icase;
static int awk_fold(int c)
{
    return awk_icase && c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c;
}]], 1)
end

-- Cache both transitions on the same DFA, above even the invalid-byte keys.
edit('b.c', 'if ((unsigned)ch < GOTO_DIRECT)', [[if (awk_icase)
        ch += 0x200000;
    if ((unsigned)ch < GOTO_DIRECT)]], 2)
edit('b.c', '(c > MAX_CODE_POINT ? c - (MAX_CODE_POINT + 1) : c) == ptoi(f->re[p[i]].lval.np)',
  'awk_fold(c > MAX_CODE_POINT ? c - (MAX_CODE_POINT + 1) : c) == awk_fold(ptoi(f->re[p[i]].lval.np))', 1)
edit('b.c', 'int member(int c, int *sarg)', 'static int exact_member(int c, int *sarg)', 1)
edit('b.c', 'static void resize_gototab(fa *f, int state)\n{', [[
int member(int c, int *sarg)
{
    if (exact_member(c, sarg))
        return 1;
    int lower = awk_fold(c);
    return awk_icase && lower >= 'a' && lower <= 'z' && exact_member(c ^ 32, sarg);
}

static void resize_gototab(fa *f, int state)
{]], 1)
edit('run.c', 'i = strcmp(getsval(x), getsval(y));', [[i = awk_icase ? strcasecmp(getsval(x), getsval(y))
                      : strcmp(getsval(x), getsval(y));]], 1)
edit('run.c', '*q == *p2; q++, p2++', 'awk_fold(*q) == awk_fold(*p2); q++, p2++', 1)
edit('run.c', 'vp_regcomp(&re, pattern, REG_EXTENDED)', 'vp_regcomp(&re, pattern, REG_EXTENDED | (awk_icase ? REG_ICASE : 0))', 1)

-- Arithmetic on a string does not turn it into an input strnum.
-- A nonempty string enables IGNORECASE, even "0". Input numbers
-- and values with a cached numeric representation use numeric truth.
edit('tran.c', 'if (no_trailing && !(vp->tval&CON))\n\t\t\t\tvp->tval |= NUM;\t/* make NUM only sparingly */', '', 1)
edit('tran.c', 'bool no_trailing;', '', 1)
edit('tran.c', '& no_trailing, & fval', 'NULL, & fval', 1)
edit('tran.c', ' && strcmp(s, "0") != 0', '', 1)
edit('run.c', 'gawkvar(x, false);', 'gawkvar(x, isnum(x) ? x->fval != 0 : isstr(x) && *x->sval != 0);', 1)
edit('run.c', 'x->fval = yf;\n\t\t\tx->tval |= NUM;', [[x->fval = yf;
            x->tval |= NUM;
            gawkvar(x, yf != 0);]], 1)
edit('lib.c', 'q->fval = result;\n\t\tq->tval |= NUM;', [[q->fval = result;
        q->tval |= NUM;
        gawkvar(q, result != 0);]], 1)
