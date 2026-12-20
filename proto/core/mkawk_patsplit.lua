-- SPDX-License-Identifier: MIT
-- Share FPAT's leftmost-longest scan and zero-length match handling.
local edit, lib, plain = ...
local original = lib:match('int fpatfldbld%(.-\n}\n')
assert(original)
local function field_edit(old, new)
  local n
  lib, n = plain(lib, old, new)
  assert(n == 1, old)
end
lib = original
field_edit('int fpatfldbld(const char *rec, const char *pat)\n{', [[
static void save_piece(Array *out, int i, const char *start, size_t len)
{
    char key[32];
    snprintf(key, sizeof(key), "%d", i);
    char *text = malloc(len + 1);
    if (!text)
        FATAL("out of memory in patsplit");
    memcpy(text, start, len);
    text[len] = 0;
    double number = 0;
    int flags = is_number(text, &number) ? STR|NUM : STR;
    setsymtab(key, text, number, flags, out);
    free(text);
}

int awk_fields(const char *rec, const char *pat, Array *out, Array *seps)
{
    const char *gap = rec;]])
field_edit('need = 2 * (size_t) n + 1;', 'if (!out) {\n    need = 2 * (size_t) n + 1;')
field_edit("fr = fields;\n\t*fr = '\\0';\n\tif (*rec == '\\0')", [[fr = fields;
    *fr = '\0';
    }
    if (*rec == '\0')]])
field_edit('i++;\n\t\tif (i > nfields)\n\t\t\tgrowfldtab(i);\n\t\tif (freeable(fldtab[i]))',
[[if (out) {
            if (seps)
                save_piece(seps, i, gap, patbeg - gap);
            save_piece(out, ++i, patbeg, patlen);
            gap = patbeg + patlen;
        } else {
        i++;
        if (i > nfields)
            growfldtab(i);
        if (freeable(fldtab[i]))]])
field_edit("fr += patlen;\n\t\t*fr++ = '\\0';", "fr += patlen;\n        *fr++ = '\\0';\n        }")
field_edit("*fr = '\\0';\n\tpfa->initstat = tempstat;\n\treturn i;\n}", [[if (seps)
        save_piece(seps, i, gap, end - gap);
    if (!out)
        *fr = '\0';
    pfa->initstat = tempstat;
    return i;
}

int fpatfldbld(const char *rec, const char *pat)
{
    return awk_fields(rec, pat, NULL, NULL);
}]])

edit('lib.c', original, lib, 1)
edit('run.c', 'Cell *call(Node **a, int n)', [[
extern int awk_fields(const char *, const char *, Array *, Array *);

static Cell *awk_patsplit(Node *arg)
{
    if (!arg || !arg->nnext)
        FATAL("patsplit needs text and an output array");
    char *text = awk_string_arg(arg);
    Cell *fields = awk_array_arg(arg->nnext);
    Node *pattern = arg->nnext->nnext;
    char *pat = pattern ? awk_pattern(pattern) : tostring(getsval(fpatloc));
    Cell *seps = pattern && pattern->nnext ? awk_array_arg(pattern->nnext) : NULL;
    if (seps == fields || (seps && pattern->nnext->nnext))
        FATAL("invalid patsplit arguments");
    freesymtab(fields);
    fields->sval = (char *)makesymtab(NSYMTAB);
    if (seps) {
        freesymtab(seps);
        seps->sval = (char *)makesymtab(NSYMTAB);
    }
    int count = awk_fields(text, pat, (Array *)fields->sval, seps ? (Array *)seps->sval : NULL);
    free(text);
    free(pat);
    Cell *result = gettemp();
    setfval(result, count);
    return result;
}

Cell *call(Node **a, int n)]], 1)
edit('run.c', 's = fcn->nval;', [[s = fcn->nval;
    if (!isfcn(fcn) && !strcmp(s, "patsplit"))
        return awk_patsplit(a[1]);]], 1)
