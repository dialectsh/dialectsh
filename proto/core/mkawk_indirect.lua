-- SPDX-License-Identifier: MIT
-- Reuse CALL's argument grammar. Keep the @ marker until the parser
-- can bind the name to a local parameter or a global variable.
local edit = ...
edit('lex.c', 'for (;;) {\n\t\tc = gettok(&buf, &bufsize);', [[for (;;) {
        c = gettok(&buf, &bufsize);
        if (c == 'a' && !strcmp(buf, "_") && peek() == '"') {
            input();
            return string();
        }
        if (c == '@' && (isalpha(peek()) || peek() == '_')) {
            gettok(&buf, &bufsize);
            if (peek() != '(') {
                unputstr(buf);
                RET('@');
            }
            char *name = malloc(strlen(buf) + 2);
            if (!name)
                FATAL("out of memory parsing indirect call");
            name[0] = '@';
            strcpy(name + 1, buf);
            yylval.cp = setsymtab(name, "", 0, STR, symtab);
            free(name);
            RET(CALL);
        }]], 1)
edit('awkgram.tab.c', '#include "awkgram.tab.h"', [[#include "awkgram.tab.h"

static Node *awk_call(Cell *name, Node *args)
{
    if (*name->nval != '@')
        return op2(CALL, celltonode(name, CVAR), args);
    char *var = name->nval + 1;
    int pos = infunc ? isarg(var) : -1;
    Node *target = pos >= 0 ? op1(ARG, itonp(pos)) :
        celltonode(setsymtab(var, "", 0, STR|NUM|DONTFREE, symtab), CVAR);
    return op3(CALL, NIL, args, target);
}]], 1)
for _, index in ipairs({'-2', '-3'}) do
  local cp = '(yyvsp[' .. index .. '].cp)'
  edit('awkgram.tab.c', 'op2(CALL, celltonode(' .. cp .. ',CVAR),', 'awk_call(' .. cp .. ',', 1)
end

edit('lex.c', 'int word(char *w)', [[int awk_builtin_id(char *name)
{
    int i = binsearch(name, keywords, sizeof(keywords)/sizeof(keywords[0]));
    if (i < 0 || keywords[i].type != BLTIN)
        return 0;
    int id = keywords[i].sub;
    if (id == FSYSTEM && safe)
        FATAL("system is unsafe");
    return id;
}

int word(char *w)]], 1)
edit('run.c', 'fcn = execute(a[0]);', [[Cell indirect = {0};
    if (a[0])
        fcn = execute(a[0]);
    else {
        extern int awk_builtin_id(char *);
        char *name = getsval(execute(a[2]));
        if (!strncmp(name, "awk::", 5))
            name += 5;
        Node *args = a[1];
        int id = awk_builtin_id(name);
        if (id && id != MATCHFCN && id != SPLIT) {
            Node record_arg = {.ntype = NVALUE};
            if (!args) {
                if (id != FFLUSH && id != FRAND && id != FSRAND &&
                    id != FSTRFTIME && id != FSYSTIME)
                    FATAL("%s requires an argument", name);
                record_arg.narg[0] = (Node *)fieldadr(0);
                args = id == FSTRFTIME ? nullnode : &record_arg;
            }
            Node *parts[] = {itonp(id), args};
            Node *site = curnode;
            Cell *result = bltin(parts, BLTIN);
            curnode = site;
            return result;
        }
        if (!strcmp(name, "substr")) {
            if (!args || !args->nnext || (args->nnext->nnext && args->nnext->nnext->nnext))
                FATAL("substr requires two or three arguments");
            Node *parts[] = {args, args->nnext, args->nnext->nnext};
            return substr(parts, SUBSTR);
        }
        fcn = lookup(name, symtab);
        if (!fcn || !isfcn(fcn)) {
            indirect.nval = name;
            fcn = &indirect;
        }
    }]], 1)

-- Lower indirect builtin calls at runtime. Keep argument lists intact
-- because the same call site may be revisited with a different function.
edit('run.c', 'if (id && id != MATCHFCN && id != SPLIT) {', [=[
        Node *second = args ? args->nnext : NULL;
        Node *third = second ? second->nnext : NULL;
        if (!strcmp(name, "close")) {
            if (!args || third)
                GAWK_FATAL("close requires one or two arguments");
            Node *parts[] = {args};
            return closefile(parts, CLOSE);
        }
        if (!strcmp(name, "sprintf")) {
            if (!args)
                GAWK_FATAL("sprintf requires a format");
            Node *parts[] = {args};
            return awksprintf(parts, SPRINTF);
        }
        if (!strcmp(name, "index")) {
            if (!second || third)
                GAWK_FATAL("index requires two arguments");
            Node *parts[] = {args, second};
            return sindex(parts, INDEX);
        }
        if (!strcmp(name, "sub") || !strcmp(name, "gsub")) {
            if (!second || third)
                GAWK_FATAL("%s: can be called indirectly only with two arguments", name);
            Node record = {.ntype = NVALUE, .narg = {(Node *)fieldadr(0)}};
            Node *parts[] = {itonp(1), args, second, &record};
            Node *site = curnode;
            Cell *result = dosub(parts, *name == 'g' ? GSUB : SUB);
            curnode = site;
            return result;
        }
        if (id == MATCHFCN && second && !third) {
            Node *parts[] = {itonp(1), args, second};
            return matchop(parts, MATCHFCN);
        }
        if (id == SPLIT) {
            Node *seps = third ? third->nnext : NULL;
            if (!second || (seps && seps->nnext))
                GAWK_FATAL("split needs two to four arguments");
            Node *parts[] = {args, second, third, itonp(STRING), seps};
            return split(parts, CALL);
        }
        if (id) {]=], 1)
edit('run.c', [[if (a[1]->nnext) {
        Cell *out = awk_array_arg(a[1]->nnext);]], [[Node *seps = nnn == CALL ? a[4] : a[1]->nnext;
    if (seps) {
        Cell *out = awk_array_arg(seps);]], 1)

-- No translation catalogs are loaded by the embedded awk. Evaluate
-- optional domain and category arguments even on the untranslated path.
edit('run.c', 's = fcn->nval;', [[s = fcn->nval;
    if (!isfcn(fcn) && (!strcmp(s, "dcgettext") || !strcmp(s, "dcngettext"))) {
        bool plural = !strcmp(s, "dcngettext");
        Node *node = a[1];
        if (!node || (plural && (!node->nnext || !node->nnext->nnext)))
            GAWK_FATAL("missing argument to %s", s);
        char *one = awk_string_arg(node);
        node = node->nnext;
        char *many = NULL;
        bool use_many = false;
        if (plural) {
            many = awk_string_arg(node);
            node = node->nnext;
            Cell *count = execute(node);
            use_many = trunc(getfval(count)) != 1;
            tempfree(count);
            node = node->nnext;
        }
        for (int i = 0; node; i++, node = node->nnext) {
            if (i == 2)
                GAWK_FATAL("too many arguments to gettext");
            free(awk_string_arg(node));
        }
        Cell *result = gettemp();
        setsval(result, use_many ? many : one);
        free(one);
        free(many);
        return result;
    }]], 1)

-- Catalog-free gettext still has per-domain directory bindings. Keep the
-- directories in this awk invocation, never in the process libc locale.
edit('lex.c', "c = peek();\t/* look for '(' */", [[if (!strcmp(w, "dcgettext") || !strcmp(w, "dcngettext") || !strcmp(w, "bindtextdomain")) {
        while (peek() == ' ' || peek() == '\t')
            input();
    }
    c = peek();]], 1)
edit('run.c', 's = fcn->nval;', [[s = fcn->nval;
    if (!isfcn(fcn) && !strcmp(s, "bindtextdomain")) {
        static _Thread_local Array *bindings;
        Node *node = a[1];
        if (!node || (node->nnext && node->nnext->nnext))
            GAWK_FATAL("bindtextdomain requires one or two arguments");
        char *dir = awk_string_arg(node);
        char *domain = node->nnext ? awk_string_arg(node->nnext) : NULL;
        Cell *def = lookup("TEXTDOMAIN", symtab);
        const char *name = domain ? domain : def ? getsval(def) : "messages";
        if (!bindings)
            bindings = makesymtab(NSYMTAB);
        Cell *binding = setsymtab(name, "/usr/share/locale", 0, STR, bindings);
        if (*dir)
            setsval(binding, dir);
        free(domain);
        free(dir);
        Cell *result = gettemp();
        setsval(result, getsval(binding));
        return result;
    }]], 1)

edit('run.c', 'FATAL("calling undefined function %s", s);',
    [[GAWK_FATAL("function `%s' not defined", s);]], 1)
