-- SPDX-License-Identifier: MIT
local edit = ...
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
    Cell *item;
    const char *text;
    double number;
    int numeric, direction;
} AwkEntry;

static int awk_compare(const void *left, const void *right)
{
    const AwkEntry *a = left, *b = right;
    int cmp = b->numeric - a->numeric;
    if (!cmp && a->numeric)
        cmp = (a->number > b->number) - (a->number < b->number);
    if (!cmp && a->text && b->text) {
        if (awk_icase)
            cmp = strcasecmp(a->text, b->text);
        if (!cmp)
            cmp = strcmp(a->text, b->text);
    }
    if (!cmp)
        cmp = strcmp(a->item->nval, b->item->nval);
    return a->direction * ((cmp > 0) - (cmp < 0));
}

static AwkEntry *awk_order(Array *src, const char *order)
{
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

    AwkEntry *entries = calloc(src->nelem + 1, sizeof(*entries));
    if (!entries)
        FATAL("out of memory sorting array");
    int n = 0;
    for (int i = 0; i < src->size; i++) {
        for (Cell *p = src->tab[i]; p; p = p->cnext) {
            AwkEntry *e = &entries[n++];
            e->direction = direction;
            e->item = p;
            e->numeric = number || (type && isnum(p));
            if (index)
                e->text = p->nval;
            else if (!e->numeric)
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
    Cell *src = awk_array_arg(arg);
    Node *next = arg->nnext;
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
        else
            setsymtab(key, isstr(p) ? p->sval : "", p->fval, p->tval & (STR|NUM), output);
    }
    free(items);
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
-- directly in index order. Leave mixed and sparse keys in hash order.
edit('run.c', 'Cell *instat(Node **a, int n)', [[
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

-- Snapshot the ordered keys before the loop body can delete or add entries.
edit('run.c', 'tempfree(arrayp);\n\tfor (i = 0; i < tp->size; i++)', [[tempfree(arrayp);
    Cell *info = lookup("PROCINFO", symtab);
    Cell *mode = info && isarr(info) ? lookup("sorted_in", (Array *)info->sval) : NULL;
    const char *order = mode ? getsval(mode) : "";
    int base = !*order && tp != symtab ? awk_dense_base(tp) : -1;
    if (base >= 0 || (*order && strcmp(order, "@unsorted") && tp != symtab)) {
        int count = tp->nelem;
        char **keys = NULL;
        if (base < 0) {
            AwkEntry *items = awk_order(tp, order);
            keys = calloc(count + 1, sizeof(*keys));
            if (!keys)
                FATAL("out of memory sorting keys");
            for (i = 0; i < count; i++)
                keys[i] = tostring(items[i].item->nval);
            free(items);
        }
        Cell *result = True;
        for (i = 0; i < count; i++) {
            char index[32];
            if (!keys)
                snprintf(index, sizeof(index), "%d", base + i);
            const char *key = keys ? keys[i] : index;
            if (!isarr(arrayp) || !lookup(key, (Array *)arrayp->sval))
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
