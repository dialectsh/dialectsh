-- SPDX-License-Identifier: MIT
-- The shipped parser already parses a bracketed patlist after a varname.
-- Reuse that shift, then fold the result back to a varname on the stack
-- so another subscript may follow, including in 'in' and 'delete'.
local edit = ...
edit('awkgram.tab.c', 'int yylen = 0;', [[int yylen = 0;
  int subscript = 0;
  for (int i = 0; i < YYNSTATES; i++) {
      if (YY_ACCESSING_SYMBOL(i) != YYSYMBOL_varname)
          continue;
      int slot = yypact[i] + YYTRANSLATE('[');
      if (slot >= 0 && slot <= YYLAST && yycheck[slot] == YYTRANSLATE('[') && yytable[slot] > 0) {
          subscript = yytable[slot];
          break;
      }
  }
  if (!subscript)
      FATAL("missing array subscript state");]], 1)
edit('awkgram.tab.c', 'yybackup:', [=[yybackup:
  if (YY_ACCESSING_SYMBOL(yystate) == YYSYMBOL_varname) {
      if (yychar == YYEMPTY)
          yychar = yylex();
      if (yychar == '[') {
          yystate = subscript;
          *++yyvsp = yylval;
          yychar = YYEMPTY;
          goto yynewstate;
      }
  }
  if (yyssp - yyss >= 3 && yyssp[-2] == subscript &&
      YY_ACCESSING_SYMBOL(yystate) == YYTRANSLATE(']') &&
      YY_ACCESSING_SYMBOL(yyssp[-1]) == YYSYMBOL_patlist &&
      YY_ACCESSING_SYMBOL(yyssp[-3]) == YYSYMBOL_varname) {
      Node *base = yyvsp[-3].p;
      yyvsp[-3].p = op2(ARRAY, makearr(base), yyvsp[-1].p);
      YYPOPSTACK(3);
      yystate = *yyssp;
      goto yybackup;
  }]=], 1)
edit('awkgram.tab.c', 'stat2(DELETE, makearr((yyvsp[0].p)), 0)', [[
            isexpr(yyvsp[0].p) && yyvsp[0].p->nobj == ARRAY
                ? stat2(DELETE, yyvsp[0].p->narg[0], yyvsp[0].p->narg[1])
                : stat2(DELETE, makearr(yyvsp[0].p), 0)]], 1)
edit('awkgram.tab.c', '!isargument(second) && (!isvalue(second)', 'second->nobj != ARRAY && !isargument(second) && (!isvalue(second)', 1)

-- A reference can escape a lookup until its enclosing statement finishes.
-- For example f(a, a[1]) can delete a and keep using the second argument.
-- Link each accessed element once and delay reclamation if it is detached.
edit('awk.h', '} Cell;', [[    struct Cell *borrow;
    bool borrowed, detached;
    struct Node *formals;
} Cell;
extern void awk_dispose(Cell *);
#define AWK_EMPTY 010000]], 1)
edit('tran.c', 'p->csub = CUNK;', [[p->csub = CUNK;
    p->borrowed = p->detached = false;
    p->borrow = NULL;
    p->formals = NULL;]], 1)
edit('tran.c', 'void freesymtab(Cell *ap)', [[void awk_dispose(Cell *p)
{
    if (isarr(p)) {
        if (vp_stackleft() < (512u<<10))
            FATAL("array nesting too deep");
        freesymtab(p);
        if (p->borrowed)
            p->sval = (char *)makesymtab(NSYMTAB);
    }
    if (p->borrowed) {
        p->detached = true;
        return;
    }
    if (freeable(p))
        free(p->sval);
    free(p->nval);
    free(p);
}

void freesymtab(Cell *ap)]], 1)
edit('tran.c', "xfree(cp->nval);\n\t\t\tif (freeable(cp))\n\t\t\t\txfree(cp->sval);\n\t\t\ttemp = cp->cnext;\t/* avoids freeing then using */\n\t\t\tfree(cp);", [[temp = cp->cnext;
            awk_dispose(cp);]], 1)
edit('tran.c', "if (freeable(p))\n\t\t\t\txfree(p->sval);\n\t\t\tfree(p->nval);\n\t\t\tfree(p);", 'awk_dispose(p);', 1)
edit('run.c', 'Cell *execute(Node *u)', [[static _Thread_local Cell *borrowed;

static void awk_read_scalar(Cell *p, Node *node);
static void awk_borrow(Cell *p)
{
    if (!p->borrowed) {
        p->borrowed = true;
        p->borrow = borrowed;
        borrowed = p;
    }
}

Cell *execute(Node *u)]], 1)
edit('run.c', 'x = (*proc)(a->narg, a->nobj);', [[Cell *mark = borrowed;
        x = (*proc)(a->narg, a->nobj);
        if (isargument(a))
            awk_read_scalar(x, a);
        if (a->nobj == ARRAY && (x->tval & AWK_EMPTY))
            x->tval = (x->tval & ~AWK_EMPTY) | AWK_UNASSIGNED;
        if (a->ntype == NSTAT) {
            if ((isargument(a) || a->nobj == ARRAY) && isarr(x))
                FATAL("cannot use an array as a scalar");
            while (borrowed != mark) {
                Cell *v = borrowed;
                borrowed = v->borrow;
                v->borrowed = false;
                if (x == v)
                    x = True;
                if (v->detached)
                    awk_dispose(v);
            }
        }]], 1)

-- An untouched element may later become an array, even after typeof().
edit('tran.c', '~(AWK_UNASSIGNED|AWK_REGEXP|', '~(AWK_EMPTY|AWK_UNASSIGNED|AWK_REGEXP|', 2)
edit('run.c', 'if (isarr(v))\n                type = "array";', [[if (isarr(v))
                type = "array";
            else if ((v->tval & AWK_EMPTY) && !(v->tval & AWK_UNASSIGNED))
                type = "untyped";]], 1)
edit('run.c', 'x = execute(a[0]);\t/* Cell* for symbol table */\n\tbuf =', [[if (a[0]->nobj == ARRAY && vp_stackleft() < (512u<<10))
        FATAL("array nesting too deep");
    x = awk_container(a[0]);
    buf =]], 1)
edit('run.c', 'z = setsymtab(buf, "", 0.0, STR|NUM, (Array *) x->sval);', [[if (x == symtabloc && !lookup(buf, symtab))
        FATAL("uninitialized element of SYMTAB: %s", buf);
    z = setsymtab(buf, "", 0.0, STR|NUM|AWK_EMPTY, (Array *) x->sval);
    awk_borrow(z);]], 1)
edit('run.c', 'Cell *array(Node **a, int n)', [[static void awk_subarray(Cell *x)
{
    if (!isarr(x)) {
        if (!(x->tval & AWK_EMPTY))
            FATAL("cannot use scalar element %s as an array", x->nval);
        if (freeable(x))
            free(x->sval);
        x->tval = ARR;
        x->sval = (char *)makesymtab(NSYMTAB);
    }
}

Cell *array(Node **a, int n)]], 1)
edit('run.c', 'buf = makearraystring(a[1], __func__);\n\tif (!isarr(x))', [[buf = makearraystring(a[1], __func__);
    if (a[0]->nobj == ARRAY)
        awk_subarray(x);
    if (!isarr(x))]], 1)
edit('run.c', 'ap = execute(a[1]);\t/* array name */', [[ap = awk_container(a[1]);
    if (a[1]->nobj == ARRAY)
        awk_subarray(ap);]], 1)
edit('run.c', 'arrayp = execute(a[1]);', [[arrayp = awk_container(a[1]);
    if (a[1]->nobj == ARRAY)
        awk_subarray(arrayp);]], 1)
edit('run.c', '!isvalue(arg) && !isargument(arg)', '!isvalue(arg) && !isargument(arg) && arg->nobj != ARRAY', 1)
edit('run.c', 'ap = execute(a[1]);\n    Array *gaps = NULL;', [[ap = nnn == CALL ? awk_array_arg(a[1]) : awk_container(a[1]);
    if (a[1]->nobj == ARRAY)
        awk_subarray(ap);
    if (ap == symtabloc)
        FATAL("cannot split into SYMTAB");
    Array *gaps = NULL;]], 1)

-- delete a[i][j] must evaluate both keys without creating a missing a[i].
edit('run.c', 'Cell *awkdelete(Node **a, int n)', [[static Cell *awk_delete_parent(Node *p)
{
    if (p->nobj != ARRAY)
        return awk_container(p);
    if (vp_stackleft() < (512u<<10))
        FATAL("array nesting too deep");
    Cell *parent = awk_delete_parent(p->narg[0]);
    char *key = makearraystring(p->narg[1], __func__);
    Cell *child = parent && isarr(parent) ? lookup(key, (Array *)parent->sval) : NULL;
    free(key);
    if (child) {
        if (!isarr(child))
            FATAL("cannot use scalar element %s as an array", child->nval);
        awk_borrow(child);
    }
    return child;
}

Cell *awkdelete(Node **a, int n)]], 1)
edit('run.c', 'x = execute(a[0]);\t/* Cell* for symbol table */', [[x = awk_delete_parent(a[0]);
    if (!x) {
        free(makearraystring(a[1], __func__));
        return True;
    }]], 1)

-- An untyped argument still has scalar pass-by-value semantics, but the
-- first use as an array must be visible to aliases immediately. Keep its
-- caller's location separately from the scalar copy. Never store through a
-- temporary, a literal or a field after its expression has completed.
edit('run.c', 'int nargs;\t/* number of arguments in this call */', [[int nargs;
    Cell **origins;
    Node *actuals;]], 1)
edit('run.c', 'Cell *args[NARGS], *oargs[NARGS];', [[Cell *origins[NARGS] = {0};
    Cell *args[NARGS], *oargs[NARGS];]], 1)
edit('run.c', 'frp->args = args;', [[frp->args = args;
    frp->origins = origins;
    frp->actuals = a[1];]], 1)
edit('run.c', 'static Cell *awk_array_arg(Node *arg)', [[static bool awk_untyped(Cell *p)
{
    return isstr(p) && isnum(p) && !*p->sval && !p->fval && !(p->tval & (CON|FLD|REC));
}

static const char *awk_parameter(struct Frame *f, int n)
{
    Node *p = f->fcncell->formals;
    for (; p && n > 0; n--)
        p = p->nnext;
    return p ? ((Cell *)p->narg[0])->nval : "?";
}

/* Once an untyped parameter is read or assigned as a scalar, its caller
 * and other aliases can no longer promote it to an array. The scalar
 * value itself still belongs solely to the callee. */
static void awk_read_scalar(Cell *p, Node *node)
{
    if (!awk_untyped(p))
        return;
    if (isargument(node)) {
        Cell *owner = frp->origins[ptoi(node->narg[0])];
        if (owner && awk_untyped(owner))
            owner->tval = (owner->tval & ~AWK_EMPTY) | AWK_UNASSIGNED;
    }
    p->tval |= AWK_UNASSIGNED;
}

static Cell *awk_container_for(Node *node, const char *role)
{
    if (node->nobj == ARRAY)
        return array(node->narg, ARRAY);
    if (!isargument(node) && !isvalue(node))
        FATAL("expected an array variable");
    Cell *p = isargument(node) ? arg(node->narg, ARG) : (Cell *)node->narg[0];
    if (isarr(p))
        return p;
    Cell *owner = p;
    if (isargument(node))
        owner = frp->origins[ptoi(node->narg[0])];
    if (!owner || !awk_untyped(p) || !awk_untyped(owner) || ((p->tval | owner->tval) & AWK_UNASSIGNED)) {
        if (role)
            GAWK_FATAL("%s is not an array", role);
        if (isargument(node))
            GAWK_FATAL("attempt to use scalar parameter `%s' as an array", awk_parameter(frp, ptoi(node->narg[0])));
        GAWK_FATAL("attempt to use scalar `%s' as an array", p->nval);
    }
    if (freeable(owner))
        free(owner->sval);
    owner->tval = ARR;
    owner->sval = (char *)makesymtab(NSYMTAB);
    return owner;
}

static Cell *awk_container(Node *node)
{
    return awk_container_for(node, NULL);
}

static Cell *awk_array_arg_for(Node *, const char *);
static Cell *awk_array_arg(Node *arg)
{
    return awk_array_arg_for(arg, NULL);
}

static Cell *awk_array_arg_for(Node *arg, const char *role)]], 1)
edit('run.c', 'Cell *a = execute(arg);', 'Cell *a = awk_container_for(arg, role);', 1)
edit('run.c', 'Cell *fields = awk_array_arg(arg->nnext);',
    'Cell *fields = awk_array_arg_for(arg->nnext, "patsplit: second argument");', 1)
edit('run.c', 'pattern && pattern->nnext ? awk_array_arg(pattern->nnext)',
    'pattern && pattern->nnext ? awk_array_arg_for(pattern->nnext, "patsplit: fourth argument")', 1)
edit('run.c', 'oargs[i] = y;', [[oargs[i] = y;
        if (awk_untyped(y)) {
            if (isargument(x))
                origins[i] = frp->origins[ptoi(x->narg[0])];
            else if (isvalue(x) || x->nobj == ARRAY)
                origins[i] = y;
        }]], 1)
edit('run.c', '*args[i] = newcopycell;', [[*args[i] = newcopycell;
        origins[i] = args[i];]], 1)
edit('run.c', 'return frp->args[n];', [[Cell *owner = frp->origins[n];
    if (owner && isarr(owner) && awk_untyped(frp->args[n]))
        return owner;
    return frp->args[n];]], 1)
-- Like forwarding a parameter, forwarding or inspecting an element
-- leaves it untyped. A scalar read settles it even through a function.
edit('run.c', 'static Cell *awk_actual(Node *node)\n{', [[static Cell *awk_actual(Node *node)
{
    if (node->nobj == ARRAY)
        return array(node->narg, ARRAY);
    if (isvalue(node))
        return (Cell *)node->narg[0];]], 1)
edit('run.c', [[if (isargument(x) && !isarr(t) && (t->tval & AWK_UNASSIGNED))
                oargs[i]->tval |= AWK_UNASSIGNED;]], [[if ((isargument(x) || x->nobj == ARRAY) && awk_untyped(oargs[i]) && !isarr(t) && (t->tval & AWK_UNASSIGNED))
                oargs[i]->tval = (oargs[i]->tval & ~AWK_EMPTY) | AWK_UNASSIGNED;]], 1)
local transfer = 'oargs[i]->tval = t->tval;\n\t\t\t\t\toargs[i]->tval &= ~(STR|NUM|DONTFREE);\n'
    .. '\t\t\t\t\toargs[i]->sval = t->sval;\n\t\t\t\t\ttempfree(t);'
edit('run.c', transfer, [[/* Supplied arrays are already owned by the caller. */
                    if (oargs[i] != t)
                        FATAL("invalid array argument");]], 1)
edit('run.c', 'if (x == y && !(x->tval & (FLD|REC))', [[if (x == y && isarr(x))
            FATAL("cannot assign an array as a scalar");
        if (x == y && !(x->tval & (FLD|REC))]], 1)
edit('run.c', 'x = execute(a[1]);\n    nextarg = a[1]->nnext;', [[x = t == FLENGTH && a[1]->nobj == ARRAY ? awk_actual(a[1]) : execute(a[1]);
    nextarg = a[1]->nnext;]], 1)

-- mkbool marks a numeric value for typeof. Like a typed regexp, the
-- marker survives copies, but arithmetic and string assignments clear it.
edit('awk.h', '#define AWK_EMPTY 010000', [[#define AWK_EMPTY 010000
#define AWK_BOOL 020000]], 1)
edit('run.c', 's = fcn->nval;', [[s = fcn->nval;
    if (!isfcn(fcn) && !strcmp(s, "mkbool")) {
        if (!a[1] || a[1]->nnext)
            FATAL("mkbool requires one argument");
        Cell *v = execute(a[1]);
        bool truth = isnum(v) ? v->fval != 0 : *getsval(v) != 0;
        tempfree(v);
        Cell *result = gettemp();
        setfval(result, truth);
        result->tval |= AWK_BOOL;
        return result;
    }]], 1)
edit('run.c', 'else if (v->tval & AWK_REGEXP)', [[else if (v->tval & AWK_BOOL)
                type = "number|bool";
            else if (v->tval & AWK_REGEXP)]], 1)
edit('run.c', 'y->tval & AWK_REGEXP;', 'y->tval & (AWK_REGEXP|AWK_BOOL);', 2)
edit('run.c', 'p->tval & (STR|NUM|AWK_REGEXP)', 'p->tval & (STR|NUM|AWK_REGEXP|AWK_BOOL)', 1)
edit('run.c', 'ARR|AWK_REGEXP|AWK_EMPTY', 'ARR|AWK_REGEXP|AWK_EMPTY|AWK_BOOL', 1)
edit('tran.c', '~(AWK_EMPTY|AWK_UNASSIGNED|', '~(AWK_BOOL|AWK_EMPTY|AWK_UNASSIGNED|', 2)


-- Do not allocate an array at parse time. A dead branch cannot change
-- typeof(x), and a scalar used before x[i] must diagnose the subscript.
edit('parse.c', 'else if (!isarr(cp)) {\n'
    .. '\t\t\txfree(cp->sval);\n'
    .. '\t\t\tcp->sval = (char *) makesymtab(NSYMTAB);\n'
    .. '\t\t\tcp->tval = ARR;\n'
    .. '\t\t}', 'else cp->tval |= AWK_SUBSCRIPTED;', 1)
edit('awk.h', '#define AWK_EMPTY 010000', [[#define AWK_EMPTY 010000
#define AWK_SUBSCRIPTED 040000]], 1)
edit('parse.c', 'if (isarr(v)) {', 'if (isarr(v) || (v->tval & AWK_SUBSCRIPTED)) {', 1)
edit('parse.c', 'v->tval = FCN;', [[v->tval = FCN;
    v->formals = vl;]], 1)
edit('run.c', 'x = (Cell *) (a->narg[0]);', [[x = (Cell *) (a->narg[0]);
            awk_read_scalar(x, a);]], 1)
edit('run.c', 'if (isexit(y) || isnext(y))\n\t\treturn y;', [[if (isexit(y) || isnext(y)) {
        tempfree(frp->retval);
        frp--;
        return y;
    }]], 1)
edit('run.c', 'WARNING("function %s called with %d args, uses only %d",\n\t\t\ts, ncall, ndef);',
    [[GAWK_WARNING("function `%s' called with more arguments than declared", s);]], 1)

-- Trace array arguments on the error path only. Resolve a borrowed key
-- against live arrays so deleting a parent leaves no dangling name.
edit('awk.h', 'extern void awk_dispose(Cell *);', [[extern void awk_dispose(Cell *);
extern void awk_array_error(Cell *);]], 1)
edit('run.c', 'longjmp(env, 1);', [[frp = frame;
        longjmp(env, 1);]], 1)
edit('run.c', 'static void awk_read_scalar(Cell *p, Node *node)\n{', [=[
static const char *awk_array_name(Cell *p, char *buf, size_t cap)
{
    if (!p->nval)
        return "?";
    if (p->borrowed && lookup(p->nval, symtab) != p) {
        for (int i = 0; i < symtab->size; i++) {
            for (Cell *v = symtab->tab[i]; v; v = v->cnext) {
                if (isarr(v) && lookup(p->nval, (Array *)v->sval) == p) {
                    snprintf(buf, cap, "%s[\"%s\"]", v->nval, p->nval);
                    return buf;
                }
            }
        }
    }
    return p->nval;
}

void awk_array_error(Cell *p)
{
    char path[512], trail[1024] = "";
    const char *name = awk_array_name(p, path, sizeof(path));
    Node *node = curnode;
    struct Frame *f = frp;
    const char *parameter = NULL;
    while (f && f != frame && node && isargument(node)) {
        int n = ptoi(node->narg[0]);
        if (n < 0 || n >= f->nargs || (p != f->args[n] && p != f->origins[n]))
            break;
        const char *current = awk_parameter(f, n);
        if (!parameter)
            parameter = current;
        else {
            size_t len = strlen(trail);
            snprintf(trail + len, sizeof(trail) - len, "from %s, ", current);
        }
        node = f->actuals;
        for (; node && n > 0; n--)
            node = node->nnext;
        f--;
    }
    if (parameter && node)
        GAWK_FATAL("attempt to use array `%s (%sfrom %s)' in a scalar context", parameter, trail, name);
    GAWK_FATAL("attempt to use array `%s' in a scalar context", parameter ? parameter : name);
}

static void awk_read_scalar(Cell *p, Node *node)
{]=], 1)
edit('tran.c', [[FATAL("can't %s %s; it's an array name.", rw, vp->nval);]], 'awk_array_error(vp);', 1)
edit('run.c', [[FATAL("cannot use an array as a scalar");]], 'awk_array_error(x);', 1)
edit('run.c', [[FATAL("cannot assign an array as a scalar");]], 'awk_array_error(x);', 1)
edit('run.c', [[if (!(x->tval & AWK_EMPTY))
            FATAL("cannot use scalar element %s as an array", x->nval);]], [[if (!(x->tval & AWK_EMPTY)) {
            char path[512];
            GAWK_FATAL("attempt to use scalar `%s' as an array", awk_array_name(x, path, sizeof(path)));
        }]], 1)
edit('run.c', 'x = execute(a[0]);\n\ty = execute(a[1]);\n\tx_is_nan =', [[x = execute(a[0]);
    if (isarr(x))
        awk_array_error(x);
    y = execute(a[1]);
    x_is_nan =]], 1)

-- FUNCTAB includes the available builtins even in programs without user
-- functions. Keep the table read-only through aliases as well.
edit('awk.h', 'extern void awk_array_error(Cell *);', [[extern void awk_array_error(Cell *);
extern void awk_init_functions(void);
extern void awk_identifiers(Cell *);
extern _Thread_local Cell *awk_functions;
#define AWK_READONLY 0100000
#define AWK_VARIABLE 0400000
#define AWK_FORMAL 01000000]], 1)
edit('main.c', 'if (errorflag == 0) {', [[if (errorflag == 0) {
        awk_init_functions();]], 1)
edit('lex.c', 'int awk_builtin_id(char *name)', [[
_Thread_local Cell *awk_functions;

void awk_init_functions(void)
{
    Cell *info = lookup("PROCINFO", symtab);
    bool reflect = info && isarr(info) && (info->csub != CUNK || symtabloc->csub != CUNK);
    if (reflect) {
        setsymtab("FUNCTAB", "", 0, STR, symtab);
        setsymtab("RT", "", 0, STR, symtab);
    }
    Cell *v = awk_functions = lookup("FUNCTAB", symtab);
    if (!v || isfcn(v))
        return;
    if (!isarr(v)) {
        if (freeable(v))
            free(v->sval);
        v->sval = (char *)makesymtab(NSYMTAB);
        v->tval = ARR;
    }
    Array *functions = (Array *)v->sval;
    for (int i = 0; i < symtab->size; i++)
        for (Cell *p = symtab->tab[i]; p; p = p->cnext)
            if (isfcn(p))
                setsymtab(p->nval, p->nval, 0, STR, functions);
    for (size_t i = 0; i < sizeof(keywords)/sizeof(keywords[0]); i++) {
        if (keywords[i].type == BLTIN) {
            const char *name = keywords[i].word;
            setsymtab(name, name, 0, STR, functions);
        }
    }
    static const char *const extra[] = {
        "asort", "asorti", "bindtextdomain", "close", "dcgettext", "dcngettext", "gensub",
        "gsub", "index", "isarray", "mkbool", "patsplit", "sprintf", "sub",
        "substr", "typeof"
    };
    for (size_t i = 0; i < sizeof(extra)/sizeof(extra[0]); i++)
        setsymtab(extra[i], extra[i], 0, STR, functions);
    for (int i = 0; i < functions->size; i++)
        for (Cell *p = functions->tab[i]; p; p = p->cnext)
            p->tval |= AWK_READONLY;
    if (reflect)
        awk_identifiers(info);
}

int awk_builtin_id(char *name)]], 1)
for _, start in ipairs({'Awkfloat setfval(Cell *vp, Awkfloat f)', 'char *setsval(Cell *vp, const char *s)'}) do
    local suffix = start:find('Awkfloat', 1, true) and 'float' or 'string'
    local head = start .. '\t/* set ' .. suffix .. ' val of a Cell */\n{'
    edit('tran.c', head, head .. '\n' .. [[
    if (vp->tval & AWK_READONLY)
        GAWK_FATAL("cannot assign to elements of FUNCTAB");
]], 1)
end
edit('run.c', 'x->tval & ~(CON|FLD|REC)', 'x->tval & ~(CON|FLD|REC|AWK_READONLY)', 1)
edit('run.c', 'if (a == symtabloc)', 'if (a == symtabloc || a == awk_functions)', 1)
edit('run.c', 'if (ap == symtabloc)\n        FATAL("cannot split into SYMTAB");', [[if (ap == symtabloc || ap == awk_functions)
        FATAL("cannot split into %s", ap->nval);]], 1)
edit('run.c', 'if (x == symtabloc) {\n\t\tFATAL("cannot delete SYMTAB or its elements");', [[if (x == symtabloc || x == awk_functions) {
        GAWK_FATAL("`delete' is not allowed with %s", x->nval);]], 1)

-- Name-based builtins pass through CALL, leaving placeholder symbols
-- like user function names. Neither represents a user variable.
edit('awk.h', '#define AWK_READONLY 0100000', [[#define AWK_READONLY 0100000
#define AWK_CALLEE 0200000]], 1)
edit('awkgram.tab.c', [[if (*name->nval != '@')
        return op2(CALL, celltonode(name, CVAR), args);]], [[if (*name->nval != '@') {
        name->tval |= AWK_CALLEE;
        return op2(CALL, celltonode(name, CVAR), args);
    }]], 1)

-- SYMTAB shares storage with constants and function definitions. Only
-- variables may be accessed through its public array interface.
edit('run.c', 'Cell *array(Node **a, int n)', [[static bool awk_visible(Cell *p)
{
    return p && p != symtabloc && p != awk_functions && !(p->tval & (CON|FCN|AWK_CALLEE))
        && (!(p->tval & AWK_FORMAL) || (p->tval & AWK_VARIABLE))
        && p->nval && *p->nval != '@';
}

/* Snapshot before BEGIN. A later assignment or subscript must not
 * retroactively change an identifier from untyped to scalar or array. */
void awk_identifiers(Cell *info)
{
    Cell *ids = setsymtab("identifiers", "", 0, ARR, (Array *)info->sval);
    free(ids->sval);
    Array *table = makesymtab(NSYMTAB);
    ids->sval = (char *)table;
    for (int i = 0; i < symtab->size; i++) {
        for (Cell *p = symtab->tab[i]; p; p = p->cnext) {
            if (p != symtabloc && p != awk_functions && !awk_visible(p))
                continue;
            const char *kind = isarr(p) ? "array" : awk_untyped(p) ? "untyped" : "scalar";
            setsymtab(p->nval, kind, 0, STR, table);
        }
    }
    Array *functions = (Array *)awk_functions->sval;
    for (int i = 0; i < functions->size; i++) {
        for (Cell *p = functions->tab[i]; p; p = p->cnext) {
            Cell *fn = lookup(p->nval, symtab);
            setsymtab(p->nval, fn && isfcn(fn) ? "user" : "builtin", 0, STR, table);
        }
    }
}

Cell *array(Node **a, int n)]], 1)
edit('run.c', [[if (x == symtabloc && !lookup(buf, symtab))
        FATAL("uninitialized element of SYMTAB: %s", buf);]], [=[
    if (x == symtabloc || x == awk_functions) {
        Cell *item = lookup(buf, (Array *)x->sval);
        if (x == awk_functions && n == ASSIGN)
            GAWK_FATAL("cannot assign to elements of FUNCTAB");
        if (!item || (x == symtabloc && !awk_visible(item))) {
            if (n == ASSIGN)
                GAWK_FATAL("cannot assign to arbitrary elements of SYMTAB");
            GAWK_FATAL("reference to uninitialized element `%s[\"%s\"] is not allowed'", x->nval, buf);
        }
    }]=], 1)
edit('run.c', 'y = execute(a[1]);\n\tx = execute(a[0]);\n\tif (n == ASSIGN)', [[y = execute(a[1]);
    if (a[0]->nobj == ARRAY) {
        curnode = a[0];
        x = array(a[0]->narg, ASSIGN);
    } else
        x = execute(a[0]);
    if (n == ASSIGN)]], 1)
edit('run.c', 'k = lookup(buf, (Array *) ap->sval);', [[k = lookup(buf, (Array *) ap->sval);
    if (ap == symtabloc && !awk_visible(k))
        k = NULL;]], 1)
edit('run.c', 'setsval(vp, cp->nval);\n\t\t\tncp = cp->cnext;', [[ncp = cp->cnext;
            if (!awk_visible(cp))
                continue;
            setsval(vp, cp->nval);]], 1)

-- A formal shadows the global function of the same name. Reject calls
-- through it at parse time, before any BEGIN block can have side effects.
edit('awkgram.tab.c', 'static Node *awk_call(Cell *name, Node *args)\n{', [=[
#include <stdarg.h>

static void awk_declaration_error(const char *fmt, ...)
{
    extern _Thread_local char *cmdname;
    const char *source = cursource();
    fprintf(stderr, "%s: %s:%d: error: ", cmdname, source ? source : "cmd. line", lineno);
    va_list ap;
    va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    va_end(ap);
    fputc('\n', stderr);
    if (!errorflag)
        errorflag = 1;
}

static Node *awk_variable(Cell *v)
{
    if (isfcn(v) || (curfname && !strcmp(v->nval, curfname)))
        awk_declaration_error("function `%s' called with space between name and `(',\n"
                              "or used as a variable or an array", v->nval);
    v->tval |= AWK_VARIABLE;
    return celltonode(v, CVAR);
}

static Node *awk_call(Cell *name, Node *args)
{
    if (infunc && isarg(name->nval) >= 0)
        awk_declaration_error("attempt to use non-function `%s' in function call", name->nval);]=], 1)
edit('awkgram.tab.c', '(yyval.p) = celltonode((yyvsp[0].cp), CVAR);', '(yyval.p) = awk_variable((yyvsp[0].cp));', 1)
edit('awkgram.tab.c', 'void setfname(Cell *p)\n{', [[void setfname(Cell *p)
{
    if (p->tval & AWK_VARIABLE)
        awk_declaration_error("function name `%s' previously defined", p->nval);]], 1)
edit('parse.c', 'if (isfcn(cp))', 'if (isfcn(cp) && !errorflag)', 1)
edit('parse.c', 'if (isarr(v) || (v->tval & AWK_SUBSCRIPTED)) {', [[if (errorflag)
        return;
    if (isarr(v) || (v->tval & AWK_SUBSCRIPTED)) {]], 1)

-- Check the first parameter too, and retain positions for duplicate names.
edit('awkgram.tab.c', 'arglist = (yyval.p) = celltonode((yyvsp[0].cp),CVAR);', [[checkdup(NULL, yyvsp[0].cp);
            arglist = (yyval.p) = celltonode((yyvsp[0].cp),CVAR);]], 1)
edit('awkgram.tab.c', 'char *s = cp->nval;\n\tfor ( ; vl; vl = vl->nnext) {', [[char *s = cp->nval;
    static const char *const special[] = {
        "ARGC", "ARGIND", "ARGV", "BINMODE", "CONVFMT", "ENVIRON", "ERRNO",
        "FIELDWIDTHS", "FILENAME", "FNR", "FPAT", "FS", "IGNORECASE", "LINT",
        "NF", "NR", "OFMT", "OFS", "ORS", "PREC", "PROCINFO", "RLENGTH",
        "ROUNDMODE", "RS", "RSTART", "RT", "SUBSEP", "TEXTDOMAIN"
    };
    if (!curfname)
        return;
    if (isstr(cp) && isnum(cp) && !*cp->sval && !cp->fval)
        cp->tval |= AWK_FORMAL;
    if (!strcmp(curfname, s))
        awk_declaration_error("function `%s': cannot use function name as parameter name", curfname);
    for (size_t i = 0; i < sizeof(special)/sizeof(special[0]); i++)
        if (!strcmp(special[i], s))
            awk_declaration_error("function `%s': parameter `%s': POSIX disallows using a special variable "
                                  "as a function parameter", curfname, s);
    int position = 1;
    for (Node *p = vl; p; p = p->nnext)
        position++;
    for (int previous = 1; vl; previous++, vl = vl->nnext) {]], 1)
edit('awkgram.tab.c', [[SYNTAX("duplicate argument %s", s);]],
    [[awk_declaration_error("function `%s': parameter #%d, `%s', duplicates parameter #%d",
                                  curfname, position, s, previous);]], 1)
-- Status 1 denotes a well-formed but conflicting declaration. Keep the
-- full list so later errors still use the correct parameter positions.
edit('parse.c', "if (errorflag)\t/* don't link things that are wrong */", 'if (errorflag > 1)', 1)
