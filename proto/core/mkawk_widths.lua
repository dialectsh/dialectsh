-- SPDX-License-Identifier: MIT
-- Remember the splitting mode with the record, just like FS and FPAT.
local edit = ...
local old = table.concat({
  "if (vp == fsloc)",
  "\t\tfpatmode = false;",
  "\telse if (vp == fpatloc)",
  "\t\tfpatmode = true;",
  "\telse if (vp == fwloc)",
  "\t\tFATAL(\"FIELDWIDTHS (gawk's fixed-width fields) is not supported; use substr() or FPAT\");"
}, "\n")
-- Validate the new value at assignment, including an unused END-time
-- setting, before a subsequent record can be read with a bad spec.
edit('tran.c', 'gawkvar(vp, f != 0);', '', 1)
edit('tran.c', 'return vp->fval = f;', [[vp->fval = f;
    gawkvar(vp, f != 0);
    return f;]], 1)
edit('tran.c', ' && strcmp(s, "0") != 0', '', 1)
edit('tran.c', "gawkvar(vp, s != NULL && *s != '\\0');", '', 1)
edit('tran.c', 'vp->sval = t;', [[vp->sval = t;
    gawkvar(vp, *t != 0);]], 1)
edit('tran.c', old, [[if (vp == fsloc || vp == fpatloc || vp == fwloc) {
        widthmode = vp == fwloc;
        fpatmode = vp == fpatloc;
        if (widthmode) {
            extern int fixed_fields(const char *, const char *);
            fixed_fields(NULL, getsval(vp));
        }
        Cell *info = lookup("PROCINFO", symtab);
        if (info && isarr(info))
            setsval(setsymtab("FS", "", 0, STR, (Array *)info->sval), vp->nval);
    }]], 1)
edit('tran.c', 'setsymtab("errno", "", 0, NUM, items);', [[setsymtab("errno", "", 0, NUM, items);
        setsymtab("FS", widthmode ? "FIELDWIDTHS" : fpatmode ? "FPAT" : "FS", 0, STR, items);]], 1)
edit('tran.c', '_Thread_local bool\tfpatmode', '_Thread_local bool widthmode;\n_Thread_local bool\tfpatmode', 1)
edit('lib.c', 'void savefs(void)', [[
extern _Thread_local bool widthmode;
static _Thread_local char *inputWidths;
void savefs(void)]], 1)
edit('lib.c', 'inputfpat = fpatmode;', [[inputfpat = fpatmode;
    xfree(inputWidths);
    inputWidths = widthmode ? tostring(getsval(lookup("FIELDWIDTHS", symtab))) : NULL;]], 1)
edit('lib.c', 'void fldbld(void)', [[
static long awk_width(const char **spec, int field)
{
    char *end;
    errno = 0;
    long width = strtol(*spec, &end, 10);
    if (!isdigit((unsigned char)**spec) || width <= 0 || width > INT_MAX || errno == ERANGE)
        GAWK_FATAL("invalid FIELDWIDTHS value, for field %d, near `%s'", field, *spec);
    *spec = end;
    return width;
}

/* A NULL record checks the entire specification without splitting. */
int fixed_fields(const char *s, const char *spec)
{
    int count = 0, field = 0;
    while (*spec) {
        spec += strspn(spec, " \t\n\r\f\v");
        if (!*spec)
            break;
        field++;
        const char *start_width = spec;
        long width = *spec == '*' ? 0 : awk_width(&spec, field);
        if (*spec == ':') {
            start_width = ++spec;
            while (s && *s && width-- > 0)
                s += u8_nextlen(s);
            width = *spec == '*' ? 0 : awk_width(&spec, field);
        }
        if (*start_width == '*') {
            spec++;
            width = INT_MAX;
            if (spec[strspn(spec, " \t\n\r\f\v")])
                GAWK_FATAL("`*' must be the last designator in FIELDWIDTHS");
        }
        if (*spec && !isspace((unsigned char)*spec))
            GAWK_FATAL("invalid FIELDWIDTHS value, for field %d, near `%s'", field, start_width);
        if (!s || !*s)
            continue;
        const char *start = s;
        while (*s && width-- > 0)
            s += u8_nextlen(s);
        if (++count > nfields)
            growfldtab(count);
        Cell *field = fldtab[count];
        if (freeable(field))
            xfree(field->sval);
        size_t len = s - start;
        field->sval = malloc(len + 1);
        memcpy(field->sval, start, len);
        field->sval[len] = 0;
        field->tval = FLD | STR;
    }
    return count;
}

void fldbld(void)]], 1)
edit('lib.c', 'if (!CSV && inputfpat && inputFPAT != NULL)', [[if (!CSV && inputWidths)
        i = fixed_fields(r, inputWidths);
    else if (!CSV && inputfpat && inputFPAT != NULL)]], 1)
edit('main.c', 'PROCINFO; FIELDWIDTHS and IGNORECASE are refused.', 'full PROCINFO; FIELDWIDTHS is supported. IGNORECASE is refused.', 1)

-- -v runs before syminit knows which cells select the field mode.
edit('main.c', 'cmdname = argv[0];', [[cmdname = argv[0];
    const char *splitter = NULL;]], 1)
edit('main.c', 'setclvar(vn);', [[{
                    setclvar(vn);
                    if (!strncmp(vn, "FS=", 3))
                        splitter = "FS";
                    else if (!strncmp(vn, "FPAT=", 5))
                        splitter = "FPAT";
                    else if (!strncmp(vn, "FIELDWIDTHS=", 12))
                        splitter = "FIELDWIDTHS";
                }]], 1)
edit('main.c', 'syminit();', [[syminit();
    if (splitter)
        gawkvar(lookup(splitter, symtab), true);]], 1)
-- FS = FS is the usual way back to ordinary splitting.
edit('run.c', ";	/* self-assignment: leave alone unless it's a field or NF */",
  'gawkvar(x, false);', 1)
