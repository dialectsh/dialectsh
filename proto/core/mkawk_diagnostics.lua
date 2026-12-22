-- SPDX-License-Identifier: MIT
-- Keep one source line for a file diagnostic. Count physical bytes once,
-- even when gettok peeks ahead or puts characters back for the parser.
local edit = ...
edit('lex.c', 'int yylex(void)', [[
static _Thread_local char *source_line;
static _Thread_local int line_size, used, column, token_line;
static _Thread_local bool at_eof;
extern _Thread_local char *cmdname;
extern _Thread_local char yysbuf[], *yysptr;

static void awk_source_byte(int c)
{
    if (c == EOF)
        return;
    if (c == 0) {
        fprintf(stderr, "%s: %s:%d: fatal: error: invalid character '\\000' in source code\n",
            cmdname, cursource(), lineno);
        exit(2);
    }
    if (used && source_line[used-1] == '\n')
        used = 0;
    if (used + 2 > line_size)
        adjbuf(&source_line, &line_size, used + 2, line_size ? line_size : 256, NULL, "program line");
    source_line[used++] = c;
    source_line[used] = 0;
}

void awk_syntax(const char *message, bool function_name)
{
    const char *path = cursource();
    if (!path || active_source || !source_line || !used)
        return;
    if (at_eof) {
        if (source_line[used-1] == '\n') {
            token_line--;
            column = 0;
        } else {
            column = used;
        }
        message = "source files / command-line arguments must contain complete functions or rules";
    } else {
        while (used && source_line[used-1] != '\n' && input())
            ;
    }
    if (used && source_line[used-1] == '\n')
        source_line[--used] = 0;
    const char *line = at_eof ? "(END OF FILE)" : source_line;
    fprintf(stderr, "%s: %s:%d: %s\n", cmdname, path, token_line, line);
    fprintf(stderr, "%s: %s:%d: ", cmdname, path, token_line);
    if (column < 0 || column > used)
        column = 0;
    for (int i = 0; i < column; i++)
        putc(source_line[i] == '\t' ? '\t' : ' ', stderr);
    const char *word = source_line + column;
    int len = 0;
    while (isalnum((uschar)word[len]) || word[len] == '_')
        len++;
    if (function_name && len && !isdigit((uschar)*word))
        fprintf(stderr, "^ `%.*s' is a built-in function, it cannot be redefined\n", len, word);
    else
        fprintf(stderr, "^ %s\n", message);
    exit(1);
}

int yylex(void)]], 1)
edit('lex.c', 'c = gettok(&buf, &bufsize);\n        if (c ==', [[token_line = lineno;
        column = used - (int)(yysptr - yysbuf);
        if (used && column == used && source_line[used-1] == '\n')
            column = 0;
        c = gettok(&buf, &bufsize);
        at_eof = c == 0;
        if (c ==]], 1)
edit('lex.c', 'c = pgetc();', [[{
            c = pgetc();
            awk_source_byte(c);
        }]], 1)
edit('lex.c', 'SYNTAX( "non-terminated string %.10s...", buf );',
    [[awk_syntax("unterminated string", false);
            SYNTAX( "non-terminated string %.10s...", buf );]], 1)
edit('awkgram.tab.c', 'yyerror (YY_("syntax error"));', [[{
          extern void awk_syntax(const char *, bool);
          // A lexer error has no parser token to underline.
          if (yytoken != YYSYMBOL_YYUNDEF)
              awk_syntax("syntax error", YY_ACCESSING_SYMBOL(yystate) == YYSYMBOL_FUNC);
          yyerror (YY_("syntax error"));
      }]], 1)

-- Declaration diagnostics accumulate until parsing finishes. A bad
-- namespace must never affect the scope of any following declarations.
edit('awkgram.tab.c', 'static void awk_declaration_error(', 'void awk_declaration_error(', 1)

-- Count continuation lines for diagnostics without handing a newline
-- to the parser after ? or : or between the separators of for (;;).
edit('lex.c', 'int yylex(void)\n{', [[int yylex(void)
{
    static _Thread_local bool after_separator;]], 1)
edit('lex.c', 'at_eof = c == 0;', [[at_eof = c == 0;
        if (after_separator && c == '\n') {
            lineno++;
            continue;
        }
        if (c != ' ' && c != '\t' && c != '\r' && c != '#')
            after_separator = (c == ';' && parencnt > 0) || c == '?' || c == ':';]], 1)
