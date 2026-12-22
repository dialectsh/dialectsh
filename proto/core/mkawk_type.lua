-- SPDX-License-Identifier: MIT
-- The initial record and missing fields aren't assigned empty strings.
-- Reading a record or splitting fields replaces the whole flag word.
local edit = ...
edit('lib.c', '*fldtab[0] = dollar0;', [[*fldtab[0] = dollar0;
    donerec = true;]], 1)
edit('awk.h', '/* Cell.tval values: */', [[/* Cell.tval values: */
#define AWK_UNASSIGNED 02000]], 1)
for _, kind in ipairs({'REC', 'FLD'}) do
  local flags = kind .. '|STR|DONTFREE, NULL, NULL'
  edit('lib.c', flags, 'AWK_UNASSIGNED|' .. flags, 1)
end
edit('lib.c', 'p->tval = FLD | STR | DONTFREE;', 'p->tval = AWK_UNASSIGNED | FLD | STR | DONTFREE;', 1)
edit('tran.c', 'vp->tval &= ~(STR|CONVC|CONVO)', 'vp->tval &= ~(AWK_UNASSIGNED|STR|CONVC|CONVO)', 1)
edit('tran.c', 'vp->tval &= ~(NUM|DONTFREE|CONVC|CONVO)', 'vp->tval &= ~(AWK_UNASSIGNED|NUM|DONTFREE|CONVC|CONVO)', 1)

-- Inspecting a parameter or forwarding it to a function doesn't consume
-- it as a scalar. Ordinary ARG evaluation does, even in a bare statement.
edit('run.c', 'Cell *call(Node **a, int n)', [[
static Cell *awk_actual(Node *node)
{
    if (isargument(node))
        return arg(node->narg, ARG);
    return execute(node);
}

Cell *call(Node **a, int n)]], 1)
edit('run.c', 'Cell *v = execute(a[1]);', 'Cell *v = awk_actual(a[1]);', 1)
edit('run.c', 'y = execute(x);\n\t\toargs[i] = y;', [[y = awk_actual(x);
        oargs[i] = y;]], 1)
edit('run.c', 'x = (*proc)(a->narg, a->nobj);', [[x = (*proc)(a->narg, a->nobj);
        if (isargument(a) && isstr(x) && isnum(x) && !*x->sval)
            x->tval |= AWK_UNASSIGNED;]], 1)

-- Pass scalar use back through forwarded parameters. Only caller
-- parameters are stable here, since an array element may have been deleted.
edit('run.c', 'for (i = 0; i < ndef; i++) {\n\t\tCell *t = frp->args[i];', [[
    x = a[1];
    for (i = 0; i < ndef; i++) {
        Cell *t = frp->args[i];
        if (x) {
            if (isargument(x) && !isarr(t) && (t->tval & AWK_UNASSIGNED))
                oargs[i]->tval |= AWK_UNASSIGNED;
            x = x->nnext;
        }]], 1)

-- A number may already have a formatted string cache (e.g. after use
-- as an array key). Copy the number, not that cache as input text.
edit('run.c', 'else if ((y->tval & (STR|NUM)) == (STR|NUM)) {', [[else if (y->tval & (CONVC|CONVO))
            setfval(x, getfval(y));
        else if ((y->tval & (STR|NUM)) == (STR|NUM)) {]], 1)
edit('run.c', 'if ((y->tval & (STR|NUM)) == (STR|NUM)) {\n\t\t\t\tsetsval(frp->retval', [[if (y->tval & (CONVC|CONVO))
                setfval(frp->retval, getfval(y));
            else if ((y->tval & (STR|NUM)) == (STR|NUM)) {
                setsval(frp->retval]], 1)

-- The parser pre-creates 0 for implicit $0 expressions. Numeric literals
-- must not acquire the STR flag of numeric input just because they are shared.
edit('tran.c', 'setsymtab("0", "0", 0.0, NUM|STR|CON|DONTFREE, symtab)',
    'setsymtab("0", "0", 0.0, NUM|CON|DONTFREE, symtab)', 1)
