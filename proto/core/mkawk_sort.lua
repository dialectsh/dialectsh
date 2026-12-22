-- SPDX-License-Identifier: MIT
local edit = ...

-- Special variable defaults visible through SYMTAB. RT's record tracking
-- is optional for programs which never inspect RT or the symbol table.
edit('tran.c', '"FIELDWIDTHS", "", 0.0, STR|NUM|DONTFREE', '"FIELDWIDTHS", "", 0.0, STR|DONTFREE', 1)
edit('tran.c', '"IGNORECASE", "0", 0.0, STR|NUM|DONTFREE', '"IGNORECASE", "0", 0.0, NUM|DONTFREE', 1)
edit('tran.c', 'symtabloc->sval = (char *) symtab;', [[symtabloc->sval = (char *) symtab;
    setsymtab("BINMODE", "", 0, NUM, symtab);
    setsymtab("LINT", "", 0, NUM, symtab);
    setsymtab("PREC", "", 53, NUM, symtab);
    setsymtab("ROUNDMODE", "N", 0, STR, symtab);
    setsymtab("TEXTDOMAIN", "messages", 0, STR, symtab);
    setsymtab("ERRNO", "", 0, STR, symtab);]], 1)
edit('main.c', 'yyparse();', [[yyparse();
    if (symtabloc->csub != CUNK)
        setsymtab("RT", "", 0, STR, symtab);
    Cell *rt = lookup("RT", symtab);
    if (rt && (rt->tval & (STR|NUM)) == (STR|NUM) && !*rt->sval && !rt->fval)
        rt->tval &= ~NUM;]], 1)

edit('main.c', 'Supports gensub. No asort or', 'Supports gensub, asort and asorti. No', 1)
edit('run.c', 'Cell *call(Node **a, int n)', [=[
static Cell *awk_array_arg(Node *arg)
{
    if (!arg || (!isvalue(arg) && !isargument(arg)))
        FATAL("expected an array variable");
    Cell *a = execute(arg);
    if (a == symtabloc)
        FATAL("expected an ordinary array");
    if (!isarr(a)) {
        if ((a->tval & (CON|FLD|REC|FCN)) || !isstr(a) || !isnum(a) || *a->sval || a->fval)
            FATAL("expected an array");
        if (freeable(a))
            free(a->sval);
        a->sval = (char *)makesymtab(NSYMTAB);
        a->tval = ARR;
    }
    return a;
}

typedef struct {
    Cell *item, *callback;
    const char *text;
    double number;
    int numeric, direction;
    bool subarray, integer_keys;
} AwkEntry;

/* Keep the callback and its inputs local to this sort. A comparator
 * can start another sort or even delete entries from the source. */
static int awk_user_compare(const void *left, const void *right)
{
    const AwkEntry *a = left, *b = right;
    Cell i = {.ctype = OCELL, .tval = STR, .sval = a->item->nval};
    Cell j = {.ctype = OCELL, .tval = STR, .sval = b->item->nval};
    Cell *values[] = {a->callback, &i, a->item, &j, b->item};
    Node nodes[5] = {0};
    for (int k = 0; k < 5; k++) {
        nodes[k].ntype = NVALUE;
        nodes[k].narg[0] = (Node *)values[k];
        if (k > 1)
            nodes[k-1].nnext = &nodes[k];
    }
    Node *args[] = {nodes, nodes+1};
    Node *saved = curnode;
    Cell *result = call(args, CALL);
    if (isjump(result))
        FATAL("invalid control transfer in sort comparator");
    double cmp = getfval(result);
    tempfree(result);
    curnode = saved;
    return (cmp > 0) - (cmp < 0);
}

/* The destination may be the source. Keep a separate tree, including
 * when a user comparator removes an element during the sort. */
static bool awk_visible(Cell *);
static Array *awk_clone_array(Array *src)
{
    if (vp_stackleft() < (512u<<10))
        FATAL("array nesting too deep");
    Array *dst = makesymtab(NSYMTAB);
    for (int i = 0; i < src->size; i++) {
        for (Cell *p = src->tab[i]; p; p = p->cnext) {
            if (src == symtab && !awk_visible(p))
                continue;
            Cell *v = setsymtab(p->nval, isstr(p) ? p->sval : "", p->fval,
                                p->tval & (STR|NUM|ARR|AWK_REGEXP|AWK_EMPTY), dst);
            if (isarr(p)) {
                free(v->sval);
                v->sval = (char *)awk_clone_array((Array *)p->sval);
            }
        }
    }
    return dst;
}

static void awk_free_order(AwkEntry *entries, int count)
{
    for (int i = 0; i < count && entries[i].callback; i++) {
        Cell *copy = entries[i].item;
        if (isarr(copy))
            freesymtab(copy);
        free(copy->nval);
        copy->csub = CTEMP;
        tempfree(copy);
    }
    free(entries);
}

static int awk_compare_folded(const char *, const char *, bool);

static int awk_compare_text(const char *a, const char *b)
{
    if (awk_icase) {
        int cmp = awk_compare_folded(a, b, false);
        if (cmp)
            return cmp;
    }
    return strcmp(a, b);
}

static int awk_compare(const void *left, const void *right)
{
    const AwkEntry *a = left, *b = right;
    int cmp = a->subarray - b->subarray;
    if (!cmp)
        cmp = b->numeric - a->numeric;
    if (!cmp && a->numeric) {
        /* NaNs follow all real values. Treating every numeric comparison
         * with a NaN as a tie would make the text tiebreaker nontransitive. */
        cmp = !!isnan(a->number) - !!isnan(b->number);
        if (!cmp)
            cmp = (a->number > b->number) - (a->number < b->number);
    }
    if (!cmp && a->text && b->text)
        cmp = awk_compare_text(a->text, b->text);
    /* For sequences, retain the input index order across equal
     * values, including in descending sorts. */
    if (!cmp && a->integer_keys) {
        long i = atol(a->item->nval);
        long j = atol(b->item->nval);
        return (i > j) - (i < j);
    }
    if (!cmp)
        cmp = awk_compare_text(a->item->nval, b->item->nval);
    return a->direction * ((cmp > 0) - (cmp < 0));
}

static bool awk_integer_keys(Array *table);

static AwkEntry *awk_order(Array *src, const char *order)
{
    if (*order != '@') {
        Cell *fn = lookup(order, symtab);
        if (!fn || !isfcn(fn))
            FATAL("unknown sorting function %s", order);
        AwkEntry *items = calloc(src->nelem + 1, sizeof(*items));
        if (!items)
            FATAL("out of memory sorting array");
        int n = 0;
        for (int i = 0; i < src->size; i++) {
            for (Cell *p = src->tab[i]; p; p = p->cnext) {
                items[n].callback = fn;
                items[n].item = copycell(p);
                if (isarr(p)) {
                    items[n].item->csub = CVAR;
                    items[n].item->sval = (char *)awk_clone_array((Array *)p->sval);
                }
                items[n++].item->nval = tostring(p->nval);
            }
        }
        qsort(items, n, sizeof(*items), awk_user_compare);
        return items;
    }
    bool index = !strncmp(order, "@ind_", 5);
    if (!index && strncmp(order, "@val_", 5))
        FATAL("unsupported awk sorting order %s", order);
    const char *mode = order + 5;
    bool type = !index && !strncmp(mode, "type_", 5);
    bool number = !strncmp(mode, "num_", 4);
    if (!type && !number && strncmp(mode, "str_", 4))
        FATAL("unsupported awk sorting order %s", order);
    const char *dir = mode + (type ? 5 : 4);
    int direction = !strcmp(dir, "desc") ? -1 : 1;
    if (direction == 1 && strcmp(dir, "asc"))
        FATAL("unsupported awk sorting order %s", order);

    bool integer_keys = !index && awk_integer_keys(src);
    AwkEntry *entries = calloc(src->nelem + 1, sizeof(*entries));
    if (!entries)
        FATAL("out of memory sorting array");
    int n = 0;
    for (int i = 0; i < src->size; i++) {
        for (Cell *p = src->tab[i]; p; p = p->cnext) {
            AwkEntry *e = &entries[n++];
            e->direction = direction;
            e->integer_keys = integer_keys;
            e->item = p;
            if (!index && isarr(p)) {
                e->subarray = true;
                continue;
            }
            e->numeric = number || (type && isnum(p));
            if (index)
                e->text = p->nval;
            else if (!type || !e->numeric)
                e->text = getsval(p);
            if (e->numeric)
                e->number = index ? atof(p->nval) : getfval(p);
        }
    }
    qsort(entries, n, sizeof(*entries), awk_compare);
    return entries;
}

static Cell *awk_sort(Node *arg, bool indices)
{
    Cell *src = NULL;
    if (arg && (isargument(arg) || isvalue(arg)))
        src = awk_container(arg);
    if (!src)
        src = awk_array_arg(arg);
    Node *next = arg->nnext;
    Cell snapshot = {.tval = ARR};
    if (src == symtabloc || src == awk_functions) {
        if (!next)
            FATAL("cannot sort %s in place", src->nval);
        snapshot.sval = (char *)awk_clone_array((Array *)src->sval);
        src = &snapshot;
    }
    Cell *dst = next ? awk_array_arg(next) : src;
    if (next && next->nnext && next->nnext->nnext)
        FATAL("too many arguments to array sort");
    char *order = next && next->nnext ? awk_string_arg(next->nnext) : NULL;
    Array *input = (Array *)src->sval;
    int count = input->nelem;
    AwkEntry *items = awk_order(input, order && *order ? order : indices ? "@ind_str_asc" : "@val_type_asc");
    Array *output = makesymtab(NSYMTAB);
    for (int i = 0; i < count; i++) {
        char key[32];
        snprintf(key, sizeof(key), "%d", i+1);
        Cell *p = items[i].item;
        if (indices)
            setsymtab(key, p->nval, 0, STR, output);
        else if (isarr(p)) {
            Cell *v = setsymtab(key, "", 0, ARR, output);
            free(v->sval);
            v->sval = (char *)awk_clone_array((Array *)p->sval);
        } else
            setsymtab(key, isstr(p) ? p->sval : "", p->fval, p->tval & (STR|NUM), output);
    }
    awk_free_order(items, count);
    if (src == &snapshot)
        freesymtab(src);
    free(order);
    freesymtab(dst);
    dst->sval = (char *)output;
    Cell *result = gettemp();
    setfval(result, count);
    return result;
}

Cell *call(Node **a, int n)]=], 1)
edit('run.c', 's = fcn->nval;', [[s = fcn->nval;
    if (!isfcn(fcn) && (!strcmp(s, "asort") || !strcmp(s, "asorti")))
        return awk_sort(a[1], !strcmp(s, "asorti"));]], 1)

-- Dense integer arrays (including split results) can be traversed
-- directly in index order. Sort sparse integer keys without walking holes.
edit('run.c', 'Cell *instat(Node **a, int n)', [[
static bool awk_integer_keys(Array *table)
{
    for (int i = 0; i < table->size; i++) {
        for (Cell *p = table->tab[i]; p; p = p->cnext) {
            const char *key = p->nval;
            if (!*key || (*key == '0' && key[1]))
                return false;
            size_t digits = strspn(key, "0123456789");
            if (key[digits] || digits > 10 || (digits == 10 && strcmp(key, "2147483647") > 0))
                return false;
        }
    }
    return true;
}

static int awk_dense_base(Array *table)
{
    int base = lookup("0", table) ? 0 : 1;
    char key[32];
    for (int i = 0; i < table->nelem; i++) {
        snprintf(key, sizeof(key), "%d", base + i);
        if (!lookup(key, table))
            return -1;
    }
    return base;
}

Cell *instat(Node **a, int n)]], 1)

-- Snapshot the keys before the loop body can delete or add entries.
edit('run.c', 'tempfree(arrayp);\n\tfor (i = 0; i < tp->size; i++)', [[tempfree(arrayp);
    Cell *info = lookup("PROCINFO", symtab);
    Cell *mode = info && isarr(info) ? lookup("sorted_in", (Array *)info->sval) : NULL;
    const char *order = mode ? getsval(mode) : "";
    int base = !*order && tp != symtab ? awk_dense_base(tp) : -1;
    if (base < 0 && !*order && tp != symtab && awk_integer_keys(tp))
        order = "@ind_num_asc";
    if (tp != symtab || *order) {
        Cell snapshot = {.tval = ARR};
        if (tp == symtab) {
            tp = awk_clone_array(tp);
            snapshot.sval = (char *)tp;
        }
        int count = tp->nelem;
        char **keys = NULL;
        if (base < 0) {
            keys = calloc(count + 1, sizeof(*keys));
            if (!keys)
                FATAL("out of memory sorting keys");
            if (*order && strcmp(order, "@unsorted")) {
                AwkEntry *items = awk_order(tp, order);
                for (i = 0; i < count; i++)
                    keys[i] = tostring(items[i].item->nval);
                awk_free_order(items, count);
            } else {
                int k = 0;
                for (i = 0; i < tp->size; i++)
                    for (cp = tp->tab[i]; cp; cp = cp->cnext)
                        keys[k++] = tostring(cp->nval);
            }
        }
        if (snapshot.sval)
            freesymtab(&snapshot);
        Cell *result = True;
        for (i = 0; i < count; i++) {
            char index[32];
            if (!keys)
                snprintf(index, sizeof(index), "%d", base + i);
            const char *key = keys ? keys[i] : index;
            if (!isarr(arrayp) || (!arrayp->detached && !lookup(key, (Array *)arrayp->sval)))
                continue;
            setsval(vp, key);
            x = execute(a[2]);
            if (isjump(x)) {
                if (isnext(x) || isexit(x) || isret(x))
                    result = x;
                if (!iscont(x))
                    break;
            }
            tempfree(x);
        }
        for (i = 0; keys && i < count; i++)
            free(keys[i]);
        free(keys);
        return result;
    }
    for (i = 0; i < tp->size; i++)]], 1)

-- Small string-indexed arrays use GNU awk's initial 13 buckets and
-- the sdbm string hash. Retain the native load factor as tables grow.
-- Use odd bucket counts so collisions in the low bits do not dominate.
edit('awk.h', '#define\tNSYMTAB\t50', '#define NSYMTAB 13', 1)
edit('tran.c', 'hashval = (*s + 31 * hashval);', 'hashval = (unsigned char)*s + 65599u * hashval;', 1)
edit('tran.c', '#include "awk.h"', '#include "awk.h"\n#include <limits.h>', 1)
edit('tran.c', 'nsz = GROWTAB * tp->size;', [[if (tp->size > (INT_MAX - 1) / GROWTAB)
        FATAL("array too large");
    nsz = GROWTAB * tp->size + 1;]], 1)
