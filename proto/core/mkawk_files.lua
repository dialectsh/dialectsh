-- SPDX-License-Identifier: MIT
-- BEGINFILE and ENDFILE share the syntax of BEGIN and END. Keep separate
-- lists, including when a program mixes the four kinds of action.
local edit = ...
edit('awk.h', 'extern _Thread_local Node\t*winner;', [[extern _Thread_local Node *winner;
extern _Thread_local Node *begin_file, *end_file;]], 1)
edit('lex.c', 'int word(char *w)\n{', [[int word(char *w)
{
    if (!strcmp(w, "BEGINFILE") || !strcmp(w, "ENDFILE")) {
        yylval.i = 0;
        RET(*w == 'B' ? XBEGIN : XEND);
    }]], 1)
for _, kind in ipairs({'begin', 'end'}) do
  local loc = kind .. 'loc'
  edit('awkgram.tab.c', loc .. ' = linkum(' .. loc .. ', (yyvsp[-1].p));',
    'Node **list = yyvsp[-3].i ? &' .. loc .. ' : &' .. kind .. '_file;\n                *list = linkum(*list, yyvsp[-1].p);', 1)
end
edit('run.c', 'if (a[1] || a[2])', 'if (a[1] || a[2] || begin_file || end_file)', 1)
edit('lib.c', 'static _Thread_local bool firsttime = true;', [[
#include <sys/stat.h>
_Thread_local Node *begin_file, *end_file;
static _Thread_local bool firsttime = true;
static _Thread_local bool file_action;

static void awk_file_action(Node *actions, bool opening)
{
    if (!actions)
        return;
    if (file_action)
        FATAL("recursive file action");
    file_action = true;
    Cell *x = execute(actions);
    file_action = false;
    if (isjump(x) && !(opening && x->csub == JNEXTFILE))
        FATAL("illegal jump from file action");
    if (istemp(x))
        tfree(x);
}]], 1)
edit('tran.c', 'if (!lookup("PROCINFO", symtab))', [[setsymtab("ARGIND", "", 0, NUM, symtab);
    if (!lookup("PROCINFO", symtab))]], 1)
edit('lib.c', 'if (firsttime) {', [[int error = 0;
    if (file_action)
        FATAL("unredirected getline in file action");
    if (firsttime) {]], 1)
edit('lib.c', '*FILENAME = file;', [[setsval(lookup("FILENAME", symtab), file);
            setfval(setsymtab("ARGIND", "", 0, NUM, symtab), argno);]], 1)
edit('lib.c', 'else if ((infile = fopen(file, "r")) == NULL)', 'else if ((infile = fopen(file, "r")) == NULL && !begin_file)', 1)
edit('lib.c', 'innew = true;\n\t\t\tsetfval(fnrloc, 0.0);', [[error = infile ? 0 : errno;
            innew = true;
            setfval(fnrloc, 0.0);]], 1)
edit('lib.c', 'c = readrec(&buf, &bufsize, infile, innew);', [[if (innew && (begin_file || end_file)) {
            struct stat st;
            if (infile && infile != stdin && !fstat(fileno(infile), &st) && S_ISDIR(st.st_mode)) {
                fclose(infile);
                infile = NULL;
                error = EISDIR;
            }
            int index = argno;
            setsval(setsymtab("ERRNO", "", 0, STR, symtab), error ? strerror(error) : "");
            setsval(fldtab[0], "");
            awk_file_action(begin_file, true);
            buf = *pbuf;
            savebufsize = bufsize = *pbufsize;
            saveb0 = buf[0];
            if (argno != index)
                continue;
            if (!infile)
                FATAL("can't open file %s", *FILENAME);
        }
        c = readrec(&buf, &bufsize, infile, innew);]], 1)
edit('lib.c', '/* EOF arrived on this file; set up next */', [[/* ENDFILE can read and rebuild the last record. */
        if (end_file) {
            buf[0] = saveb0;
            *pbuf = buf;
            *pbufsize = bufsize;
            awk_file_action(end_file, false);
            buf = *pbuf;
            savebufsize = bufsize = *pbufsize;
            saveb0 = buf[0];
        }]], 1)
edit('lib.c', 'void nextfile(void)\n{', [[void nextfile(void)
{
    if (infile && !file_action)
        awk_file_action(end_file, false);]], 1)

-- Match the public process identities used by ps and the shell.
edit('tran.c', 'info->sval = (char *)items;', [[info->sval = (char *)items;
        int parent;
        int pid = vp_identity(&parent);
        setsymtab("pid", "", pid, NUM, items);
        setsymtab("ppid", "", parent, NUM, items);
        setsymtab("uid", "", getuid(), NUM, items);
        setsymtab("euid", "", geteuid(), NUM, items);
        setsymtab("gid", "", getgid(), NUM, items);
        setsymtab("egid", "", getegid(), NUM, items);]], 1)
