-- SPDX-License-Identifier: MIT
-- Use the grammar's variable-length builtin argument list. Lower the
-- two-argument form back to the native match operation.
local edit = ...
edit('lex.c', 'MATCHFCN,\tMATCHFCN', 'MATCHFCN,\tBLTIN', 1)
edit('awkgram.tab.c', '#include "awkgram.tab.h"', [[#include "awkgram.tab.h"

static char *awk_literal(Node *arg)
{
    extern _Thread_local Cell *literal0;
    Node *left = isexpr(arg) && arg->nobj == MATCH && !arg->narg[0] ? arg->narg[1] : NULL;
    if (left && left->nobj == INDIRECT && isvalue(left->narg[0]) &&
        (Cell *)left->narg[0]->narg[0] == literal0)
        return (char *)((fa *)arg->narg[2])->restr;
    return NULL;
}

static Node *awk_builtin(int kind, Node *args)
{
    Node *second = args->nnext;
    if (kind == MATCHFCN && second && !second->nnext) {
        char *pat = awk_literal(second);
        args->nnext = NULL;
        if (pat || constnode(second))
            return op3(MATCHFCN, NIL, args, (Node *)makedfa(pat ? pat : strnode(second), 1));
        return op3(MATCHFCN, (Node *)1, args, second);
    }
    return op2(BLTIN, itonp(kind), args);
}]], 1)
edit('awkgram.tab.c', 'op2(BLTIN, itonp((yyvsp[-3].i)), (yyvsp[-1].p))',
  'awk_builtin((yyvsp[-3].i), (yyvsp[-1].p))', 1)
edit('run.c', 'Cell *bltin(Node **a, int n)', [=[
static void awk_capture(Array *out, size_t i, char *text, regmatch_t m)
{
    const char *sep = getsval(subseploc);
    size_t size = strlen(sep) + 48;
    char *key = malloc(size);
    if (!key)
        FATAL("out of memory in match");
    int start = u8_byte2char(text, m.rm_so);
    char *value = text + m.rm_so;
    char end = text[m.rm_eo];
    text[m.rm_eo] = 0;
    int length = u8_strlen(value);
    snprintf(key, size, "%zu", i);
    double number = 0;
    int flags = is_number(value, &number) ? STR|NUM : STR;
    setsymtab(key, value, number, flags, out);
    text[m.rm_eo] = end;
    snprintf(key, size, "%zu%sstart", i, sep);
    setsymtab(key, "", start, NUM, out);
    snprintf(key, size, "%zu%slength", i, sep);
    setsymtab(key, "", length, NUM, out);
    free(key);
}

static Cell *awk_captures(Node *args)
{
    Node *pat = args->nnext;
    if (!pat || !pat->nnext || pat->nnext->nnext)
        FATAL("match needs two or three arguments");
    char *text = awk_string_arg(args);
    char *pattern = awk_pattern(pat);
    Cell *array = awk_array_arg(pat->nnext);
    freesymtab(array);
    array->sval = (char *)makesymtab(NSYMTAB);
    regex_t re;
    awk_compile(&re, pattern, false);
    size_t count = re.re_nsub + 1;
    regmatch_t *groups = calloc(count, sizeof(*groups));
    if (!groups)
        FATAL("out of memory in match");
    int status = regexec(&re, text, count, groups, 0);
    int start = 0, length = -1;
    if (!status) {
        start = u8_byte2char(text, groups[0].rm_so);
        length = u8_byte2char(text, groups[0].rm_eo) - start;
        for (size_t i = 0; i < count; i++)
            if (groups[i].rm_so >= 0)
                awk_capture((Array *)array->sval, i, text, groups[i]);
    } else if (status != REG_NOMATCH)
        FATAL("match failed");
    vp_regfree(&re);
    free(groups);
    free(pattern);
    free(text);
    setfval(rstartloc, start);
    setfval(rlengthloc, length);
    Cell *result = gettemp();
    setfval(result, start);
    return result;
}

Cell *bltin(Node **a, int n)]=], 1)
edit('run.c', 't = ptoi(a[0]);\n\tx = execute(a[1]);\n\tnextarg', [[t = ptoi(a[0]);
    if (t == MATCHFCN)
        return awk_captures(a[1]);
    x = execute(a[1]);
    nextarg]], 1)
