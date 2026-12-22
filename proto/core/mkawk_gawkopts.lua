-- SPDX-License-Identifier: MIT
-- gawk compatibility that scripts lean on: RS='\0' given with -v or as an operand reads NUL-separated records
-- (find -print0 | awk -v RS='\0'), substr() clamps huge positions and lengths instead of overflowing int, and the
-- gawk options --posix, --re-interval (-r) and --lint[=fatal|invalid|no-ext] are taken (intervals are always on).
local edit = ...

edit('tran.c', 'void syminit(void)', [[_Thread_local bool awk_rs_nul;
void syminit(void)]], 1)
edit('tran.c', 'if (CSV && (vp == rsloc))', [[if (vp == rsloc)
        awk_rs_nul = false;
    if (CSV && (vp == rsloc))]], 1)

edit('lib.c', 'int readrec(char **pbuf, int *pbufsize, FILE *inf, bool newflag)', [[extern _Thread_local bool awk_rs_nul;
int readrec(char **pbuf, int *pbufsize, FILE *inf, bool newflag)]], 1)
edit('lib.c', "\tp = qstring(p, '\\0');\n\tq = setsymtab(s, p, 0.0, STR, symtab);\n\tsetsval(q, p);",
[[    char *raw = p;
    p = qstring(p, '\0');
    q = setsymtab(s, p, 0.0, STR, symtab);
    setsval(q, p);
    if (!strcmp(s, "RS") && !*p && (!strcmp(raw, "\\0") || !strcmp(raw, "\\000")))
        awk_rs_nul = true;]], 1)
edit('lib.c', 'bool paragraph_end = false;\n        if ((sep = *rs) == 0)', [[bool paragraph_end = false;
        if (awk_rs_nul && !*rs)
            sep = 0;
        else if ((sep = *rs) == 0)]], 1)

edit('run.c', 'm = (int) getfval(y);', [[{
        double d = getfval(y);
        m = d != d ? 0 : d > k ? k : d < 0 ? 0 : (int) d;
    }]], 1)
edit('run.c', 'n = (int) getfval(z);', [[{
        double d = getfval(z);
        n = d != d ? 0 : d > k ? k : d < 0 ? 0 : (int) d;
    }]], 1)

-- --lint takes effect once syminit has made LINT (which turns linting off when it is made empty)
edit('main.c', 'int awk_main(int argc, char *argv[])', [[extern _Thread_local int awk_lint;
static _Thread_local int awk_lint_opt;
int awk_main(int argc, char *argv[])]], 1)
edit('main.c', '\trecinit(recsize);\n\tsyminit();', [[    recinit(recsize);
    syminit();
    if (awk_lint_opt)
        awk_lint = awk_lint_opt;]], 1)
edit('main.c', 'if (strcmp(argv[1], "--csv") == 0)', [[if (!strcmp(argv[1], "--posix") || !strcmp(argv[1], "--re-interval") || !strcmp(argv[1], "-r")) {
            argc--;
            argv++;
            continue;
        }
        if (!strcmp(argv[1], "--lint") || !strncmp(argv[1], "--lint=", 7)) {
            awk_lint_opt = !strcmp(argv[1], "--lint=fatal") ? 2 : 1;
            argc--;
            argv++;
            continue;
        }
        if (strcmp(argv[1], "--csv") == 0)]], 1)
