-- SPDX-License-Identifier: MIT
-- Runtime linting is per awk invocation. Existing unconditional warnings
-- remain independent of the LINT variable.
local edit = ...
edit('awk.h', 'extern _Thread_local Cell *awk_functions;', [[extern _Thread_local Cell *awk_functions;
extern _Thread_local int awk_lint;
extern _Thread_local Cell *lintloc;
#define AWK_LINTED 02000000
#define AWK_LINT(...) do { \
    if (awk_lint == 2) GAWK_FATAL(__VA_ARGS__); \
    if (awk_lint) GAWK_WARNING(__VA_ARGS__); \
} while (0)]], 1)
edit('tran.c', 'void syminit(void)', [[_Thread_local int awk_lint;
_Thread_local Cell *lintloc;

void syminit(void)]], 1)
edit('tran.c', 'setsymtab("LINT", "", 0, NUM, symtab);', [[lintloc = setsymtab("LINT", "", 0, NUM, symtab);
    gawkvar(lintloc, isnum(lintloc) ? lintloc->fval != 0 : *lintloc->sval != 0);]], 1)
edit('tran.c', 'awk_icase = set;', [[awk_icase = set;
    else if (vp == lintloc) {
        if (awk_lint && !set)
            GAWK_WARNING("turning off `--lint' due to assignment to `LINT'");
        awk_lint = !set ? 0 : isstr(vp) && !strcmp(vp->sval, "fatal") ? 2 : 1;
    }]], 1)
-- A strnum assignment sets the text before restoring its numeric flag.
-- LINT must compare the original setting with the final numeric truth value.
edit('run.c', 'yf = getfval(y);\n\t\t\tsetsval(x, getsval(y));', [[yf = getfval(y);
            int previous = awk_lint;
            setsval(x, getsval(y));
            if (x == lintloc)
                awk_lint = previous;]], 1)

edit('run.c', 'freeelem(x, buf);', [[if (awk_lint && !lookup(buf, (Array *)x->sval))
            AWK_LINT("delete: index `%s' not in array `%s'", buf, x->nval);
        freeelem(x, buf);]], 1)

-- Warn on first use of a value. Evaluating a destination, including the
-- target of a failed getline, must not itself count as a read.
edit('tran.c', 'Awkfloat setfval(Cell *vp, Awkfloat f)', [[static void lint_read(Cell *v)
{
    if (awk_lint && (v->tval & AWK_UNASSIGNED) && !(v->tval & AWK_LINTED)
            && v->nval && lookup(v->nval, symtab) == v) {
        v->tval |= AWK_LINTED;
        AWK_LINT("reference to uninitialized variable `%s'", v->nval);
    }
}

Awkfloat setfval(Cell *vp, Awkfloat f)]], 1)
edit('tran.c', 'funnyvar(vp, "read value of");', [[funnyvar(vp, "read value of");
    if (awk_lint)
        lint_read(vp);]], 2)
edit('run.c', 'nextarg = a[1]->nnext;\n\tswitch (t)', [[nextarg = a[1]->nnext;
    if (awk_lint && !isnum(x)) {
        const char *name = NULL;
        switch (t) {
        case FEXP: name = "exp"; break;
        case FLOG: name = "log"; break;
        case FINT: name = "int"; break;
        case FSQRT: name = "sqrt"; break;
        case FSIN: name = "sin"; break;
        case FCOS: name = "cos"; break;
        }
        if (name)
            AWK_LINT("%s: received non-numeric argument", name);
    }
    switch (t)]], 1)

-- APPEND shares GT's handle. Retain the operation that originally opened
-- the file so that either direction of a > / >> change is visible.
edit('run.c', 'bool unread;', 'bool unread, append;', 1)
edit('run.c', 'files[i].mode = m;', [[files[i].mode = m;
        files[i].append = a == APPEND;]], 1)
edit('run.c', 'FILE *openfile(int a, const char *us, bool *pnewflag)', [=[
static int lint_kind(int mode)
{
    switch (mode) {
    case LT: return 0;
    case LE: return 1;
    case GT: case APPEND: return 2;
    case '|': return 3;
    default: return 4;
    }
}

static void lint_redirect(const char *s, int mode)
{
    static const char *const kind[] = {
        "input file", "input pipe", "output file", "output pipe", "two-way pipe"
    };
    for (size_t i = 3; i < nfiles; i++) {
        struct files *f = &files[i];
        if (!f->fname || strcmp(s, f->fname))
            continue;
        int a = lint_kind(f->mode);
        int b = lint_kind(mode);
        if (a == b) {
            if (f->mode == GT && (mode == APPEND) != f->append)
                AWK_LINT("unnecessary mixing of `>' and `>>' for file `%s'", s);
            continue;
        }
        int first = a < b ? a : b;
        int last = a < b ? b : a;
        const char *join = first == 0 && last == 2 ? "and for" : "and";
        AWK_LINT("`%s' used for %s %s %s", s, kind[first], join, kind[last]);
    }
}

FILE *openfile(int a, const char *us, bool *pnewflag)]=], 1)
edit('run.c', 's = appu_devfd(s, &fdn);', [[s = appu_devfd(s, &fdn);
    if (awk_lint && a != FFLUSH)
        lint_redirect(s, a);]], 1)

-- The computed name can belong to a temporary. Report it before
-- releasing the argument, without disturbing close's ERRNO handling.
edit('run.c', 'tempfree(x);\n \tx = gettemp();\n\tif (i == nfiles)', [[if (i == nfiles)
        AWK_LINT("close: `%s' is not an open file, pipe or co-process", name);
    tempfree(x);
    x = gettemp();
    if (i == nfiles)]], 1)

-- A literal used as a redirection name takes its line from the token,
-- even when lookahead for concatenation consumed a newline.
local constant = '(yyval.p) = celltonode((yyvsp[0].cp), CCON);'
edit('awkgram.tab.c', constant, constant .. [[
    if (yychar == NL)
        (yyval.p)->lineno--;]], 2)
