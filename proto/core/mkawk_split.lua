-- SPDX-License-Identifier: MIT
-- Preserve native split modes and collect separators where they are consumed.
local edit = ...
edit('lex.c', 'SPLIT,\t\tSPLIT', 'SPLIT,\t\tBLTIN', 1)
edit('awkgram.tab.c', 'Node *second = args->nnext;', [[Node *second = args->nnext;
    if (kind == SPLIT) {
        Node *fs = second ? second->nnext : NULL;
        Node *seps = fs ? fs->nnext : NULL;
        if (!second || (!isargument(second) && (!isvalue(second) || constnode(second))) ||
            (seps && seps->nnext)) {
            SYNTAX("invalid split arguments");
            return args;
        }
        args->nnext = NULL;
        second->nnext = seps;
        if (fs)
            fs->nnext = NULL;
        char *pat = fs ? awk_literal(fs) : NULL;
        return op4(SPLIT, args, makearr(second), pat ? (Node *)makedfa(pat, 1) : fs,
                   itonp(pat ? REGEXPR : STRING));
    }]], 1)
edit('run.c', 'if (t == MATCHFCN)', [[if (t == SPLIT)
        FATAL("split needs text and an output array");
    if (t == MATCHFCN)]], 1)
edit('lib.c', 'static void save_piece(', 'void save_piece(', 1)
edit('run.c', 'Cell *split(Node **a, int nnn)', [[extern void save_piece(Array *, int, const char *, size_t);

Cell *split(Node **a, int nnn)]], 1)
edit('run.c', 'sep = *fs;\n\tap = execute(a[1]);\t/* array name */', [[sep = *fs;
    ap = execute(a[1]);
    Array *gaps = NULL;
    if (a[1]->nnext) {
        Cell *out = awk_array_arg(a[1]->nnext);
        if (out == ap)
            FATAL("split needs distinct output arrays");
        freesymtab(out);
        gaps = makesymtab(NSYMTAB);
        out->sval = (char *)gaps;
    }]], 1)
edit('run.c', 'temp = *patbeg;', [[if (gaps)
                    save_piece(gaps, n, patbeg, patlen);
                temp = *patbeg;]], 1)
edit('run.c', 'while (ISWS(*s))\n\t\t\t\ts++;', [[const char *gap = s;
            while (ISWS(*s))
                s++;
            if (gaps && s != gap)
                save_piece(gaps, n, gap, s - gap);]], 1)
edit('run.c', "setptr(s, temp);\n\t\t\tif (*s != '\\0')\n\t\t\t\ts++;", 'setptr(s, temp);', 1)
edit('run.c', "buf[j] = '\\0';\n\n\t\t\tif (isdigit", [[buf[j] = '\0';
            if (gaps && s[j])
                save_piece(gaps, n, "", 0);

            if (isdigit]], 1)
edit('run.c', "setptr(s, temp);\n\t\t\tif (*s++ == '\\0')", [[setptr(s, temp);
            if (gaps && temp)
                save_piece(gaps, n, s, 1);
            if (*s++ == '\0')]], 1)
