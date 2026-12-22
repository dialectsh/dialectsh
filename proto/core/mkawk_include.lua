-- SPDX-License-Identifier: MIT
-- Push source at the lexer, so quoted text, regexps and comments never
-- introduce directives. Return to the original -f stream or command line.
local edit = ...
edit('lex.c', 'int yylex(void)', [[
#include <sys/stat.h>
struct awk_source {
    struct awk_source *seen, *parent;
    FILE *stream;
    char *name;
    dev_t device;
    ino_t inode;
    int line;
};
static _Thread_local struct awk_source *sources, *active_source;

static FILE *awk_find_source(const char *name, const char *suffix)
{
    const char *path = getenv("AWKPATH");
    bool explicit_path = strchr(name, '/') != NULL;
    if (explicit_path || !path)
        path = "";
    for (;;) {
        size_t n = strcspn(path, ":");
        size_t size = n + strlen(name) + strlen(suffix) + 2;
        char *file = malloc(size);
        if (!file)
            FATAL("out of memory searching AWKPATH");
        memcpy(file, path, n);
        if (n)
            file[n++] = '/';
        strcpy(file + n, name);
        strcat(file, suffix);
        FILE *fp = fopen(file, "r");
        free(file);
        if (fp || explicit_path)
            return fp;
        path = strchr(path, ':');
        if (!path)
            return NULL;
        path++;
    }
}

static void awk_include(void)
{
    int c;
    if (safe)
        FATAL("@include is unsafe");
    do {
        c = input();
    } while (c == ' ' || c == '\t');
    if (c != '"' || string() != STRING)
        FATAL("@include requires a quoted filename");
    const char *name = yylval.cp->sval;
    if (!*name)
        FATAL("empty @include filename");
    FILE *fp = awk_find_source(name, "");
    if (!fp)
        fp = awk_find_source(name, ".awk");
    struct stat st;
    if (!fp || fstat(fileno(fp), &st) || S_ISDIR(st.st_mode))
        FATAL("cannot include %s", name);
    for (struct awk_source *p = sources; p; p = p->seen) {
        if (p->device == st.st_dev && p->inode == st.st_ino) {
            fclose(fp);
            return;
        }
    }
    struct awk_source *src = malloc(sizeof(*src));
    if (!src)
        FATAL("out of memory including %s", name);
    *src = (struct awk_source){sources, active_source, fp, tostring(name), st.st_dev, st.st_ino, lineno};
    active_source = sources = src;
    lineno = 1;
}

char *awk_include_name(void)
{
    return active_source ? active_source->name : NULL;
}

static int awk_source_char(void)
{
    struct awk_source *src = active_source;
    int c = getc_unlocked(src->stream);
    if (c != EOF)
        return c;
    if (ferror(src->stream))
        FATAL("error reading included program");
    fclose(src->stream);
    active_source = src->parent;
    lineno = src->line - 1;
    return '\n';
}

int yylex(void)]], 1)
edit('lex.c', "if (peek() != '(') {", [[if (!strcmp(buf, "include") && peek() != '(') {
                awk_include();
                continue;
            }
            if (peek() != '(') {]], 1)
edit('lex.c', 'else if (lexprog != NULL)', [[else if (active_source)
        c = awk_source_char();
    else if (lexprog != NULL)]], 1)

edit('main.c', 'if (npfile > 0)', [[extern char *awk_include_name(void);
    char *source = awk_include_name();
    if (source)
        return source;
    if (npfile > 0)]], 1)
