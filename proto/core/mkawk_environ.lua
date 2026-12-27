-- SPDX-License-Identifier: MIT
-- What a program changes in ENVIRON is the environment of the commands it starts from then on, as in GNU awk: system(),
-- print | cmd, cmd | getline and |&. With --posix or POSIXLY_CORRECT it is not (there too as in GNU awk).
--
-- The commands run in a shell strand, which takes its variables from the strand's list of NAME=value strings
-- (vp_environ()). awk gives it a list of its own for the time of the launch and changes nothing else: neither the
-- strand's own list (awk's TZ and locale) nor the process's environ. The shell strand has the names as if its caller had
-- exported them, so a policy and --untrusted judge them where they judge every command (core/vp_env.c), not here.
local edit = ...
edit('proto.h', 'extern\tvoid\tenvinit(char **);', [[extern void envinit(char **);
extern void awk_env_start(bool);
extern char **awk_command_env(void);]], 1)

-- The hash of a name, up to its end or to another byte: one loop for both, which the compiler makes two of.
edit('tran.c', 'int hash(const char *s, int n)\t/* form hash value for string s */', 'static int hash_until(const char *s, char end, int n)', 1)
edit('tran.c', "for (hashval = 0; *s != '\\0'; s++)", "for (hashval = 0; *s != '\\0' && *s != end; s++)", 1)
edit('tran.c', 'return hashval % n;\n}', [[return hashval % n;
}

int hash(const char *s, int n)
{
    return hash_until(s, '\0', n);
}]], 1)
-- A name that is there twice (a caller's mistake) has its last value, which is also what the command gets.
edit('tran.c', '*p++ = 0;\t/* split into two strings at = */', [[*p++ = 0;
        cp = lookup(*envp, ap);
        if (cp)
            awk_env_drop(cp, ap);]], 1)
edit('tran.c', 'cp->sval = (char *) ap;\n\tfor ( ; *envp; envp++) {', [[cp->sval = (char *) ap;
    awk_environ = cp;
    for ( ; *envp; envp++) {]], 1)

-- Every way to change an array ends in its cells, so ENVIRON is compared with the list when a command starts. That needs
-- no mark on each assignment, and a list is made only when they differ.
edit('tran.c', 'void envinit(char **envp)\t/* set up ENVIRON variable */\n{', [=[
static int hash_until(const char *, char, int);
static _Thread_local Cell *awk_environ;	/* ENVIRON; NULL with -safe */
static _Thread_local bool awk_env_fixed;	/* commands get the environment awk was started with */
static _Thread_local char **awk_envlist;	/* the list made last; NULL while ENVIRON is as it was */

/* The program is parsed. One that names neither ENVIRON nor SYMTAB cannot change it: AWK_VARIABLE marks the names a
 * program has. */
void awk_env_start(bool posix)
{
    awk_env_fixed = posix || !awk_environ || !((awk_environ->tval | symtabloc->tval) & AWK_VARIABLE);
}

static void awk_env_drop(Cell *cp, Array *ap)
{
    Cell **p = &ap->tab[hash(cp->nval, ap->size)];
    while (*p != cp)
        p = &(*p)->cnext;
    *p = cp->cnext;
    ap->nelem--;
    awk_dispose(cp);
}

/* The value a command gets for an element, NULL for none: a name no environment can hold, or an element that was only
 * looked at. A number is written as in a string expression. An array as an element counts as empty, as in GNU awk. */
static const char *awk_env_value(Cell *cp)
{
    if (!*cp->nval || strchr(cp->nval, '='))
        return NULL;
    if (isarr(cp))
        return "";
    if (cp->tval & (AWK_EMPTY | AWK_UNASSIGNED))
        return NULL;
    return getsval(cp);
}

/* The element for the name of an entry NAME=value. */
static Cell *awk_env_cell(const char *entry, size_t n, Array *ap)
{
    Cell *cp = ap->tab[hash_until(entry, '=', ap->size)];
    while (cp && (strncmp(cp->nval, entry, n) || cp->nval[n]))
        cp = cp->cnext;
    return cp;
}

/* Every variable of the list is in ENVIRON with its value, and ENVIRON has no other. */
static bool awk_env_same(char **list, Array *ap)
{
    size_t count = 0;
    for (int i = 0; i < ap->size; i++)
        for (Cell *cp = ap->tab[i]; cp; cp = cp->cnext)
            count += awk_env_value(cp) != NULL;
    for (; *list; list++) {
        const char *is = strchr(*list, '=');
        if (!is || is == *list)
            continue;
        Cell *cp = awk_env_cell(*list, is - *list, ap);
        const char *value = cp ? awk_env_value(cp) : NULL;
        if (!value || strcmp(value, is + 1))
            return false;
        count--;
    }
    return count == 0;
}

/* The environment of the next command. A list is one block, the pointers and then the strings, so it is there whole or
 * (malloc ends awk with a message) not at all. */
char **awk_command_env(void)
{
    char **list = awk_envlist ? awk_envlist : vp_environ();
    if (awk_env_fixed)
        return list;
    Array *ap = (Array *)awk_environ->sval;
    if (awk_env_same(list, ap))
        return list;
    size_t entries = 1, bytes = 0;
    for (char **e = list; *e; e++) {
        if (**e == '=' || !strchr(*e, '=')) {
            entries++;
            bytes += strlen(*e) + 1;
        }
    }
    for (int i = 0; i < ap->size; i++) {
        for (Cell *cp = ap->tab[i]; cp; cp = cp->cnext) {
            const char *value = awk_env_value(cp);
            if (!value)
                continue;
            entries++;
            bytes += strlen(cp->nval) + strlen(value) + 2;
        }
    }
    char **made = malloc(entries * sizeof(*made) + bytes);
    if (!made)
        FATAL("out of memory for the environment of a command");
    char **slot = made;
    char *text = (char *)(made + entries);
    /* what is no variable stays as it came */
    for (char **e = list; *e; e++) {
        if (**e == '=' || !strchr(*e, '=')) {
            *slot++ = text;
            text = stpcpy(text, *e) + 1;
        }
    }
    for (int i = 0; i < ap->size; i++) {
        for (Cell *cp = ap->tab[i]; cp; cp = cp->cnext) {
            const char *value = awk_env_value(cp);
            if (!value)
                continue;
            *slot++ = text;
            text = stpcpy(stpcpy(stpcpy(text, cp->nval), "="), value) + 1;
        }
    }
    *slot = NULL;
    free(awk_envlist);
    return awk_envlist = made;
}

void envinit(char **envp)
{]=], 1)

-- The three calls that start a command. The list is put in place for the call only.
edit('run.c', 'Cell *execute(Node *u)\t/* execute a node of the parse tree */', [[
#include <errno.h>
static int awk_system(const char *cmd)
{
    char **list = awk_command_env();
    char **own = *vp_environp();
    *vp_environp() = list;
    int status = system(cmd);
    *vp_environp() = own;
    return status;
}

static FILE *awk_popen(const char *cmd, const char *mode)
{
    char **list = awk_command_env();
    char **own = *vp_environp();
    *vp_environp() = list;
    FILE *fp = popen(cmd, mode);
    int error = errno;
    *vp_environp() = own;
    errno = error;
    return fp;
}

static int awk_copipe(const char *cmd, FILE **reader, FILE **writer)
{
    char **list = awk_command_env();
    char **own = *vp_environp();
    *vp_environp() = list;
    int id = vp_copipe(cmd, reader, writer);
    *vp_environp() = own;
    return id;
}

Cell *execute(Node *u)]], 1)
edit('run.c', 'status = system(getsval(x));', 'status = awk_system(getsval(x));', 1)
edit('run.c', 'fp = popen(s, "w");', 'fp = awk_popen(s, "w");', 1)
edit('run.c', 'fp = popen(s, "r");', 'fp = awk_popen(s, "r");', 1)
edit('run.c', 'int id = vp_copipe(s,', 'int id = awk_copipe(s,', 1)
edit('main.c', 'if (errorflag == 0) {', [[if (errorflag == 0) {
        awk_env_start(awk_posix_opt || getenv("POSIXLY_CORRECT"));]], 1)
edit('main.c', 'if (!strcmp(argv[1], "--posix") ||', [[if (!strcmp(argv[1], "--posix"))
            awk_posix_opt = true;
        if (!strcmp(argv[1], "--posix") ||]], 1)
edit('main.c', 'static _Thread_local int awk_lint_opt;', [[static _Thread_local int awk_lint_opt;
static _Thread_local bool awk_posix_opt;]], 1)
