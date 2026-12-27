-- SPDX-License-Identifier: MIT
-- PROCINFO can opt in to recoverable output errors globally or by
-- destination. Presence of the key is enough, even with no assigned value.
local edit = ...
edit('run.c', 'Cell *awkgetline(Node **a, int n)', [[
static Cell *awk_io_option(const char *name, const char *option, bool global)
{
    Cell *info = lookup("PROCINFO", symtab);
    if (!info || !isarr(info))
        return NULL;
    Array *options = (Array *)info->sval;
    if (global) {
        Cell *setting = lookup(option, options);
        if (setting)
            return setting;
    }
    const char *separator = getsval(subseploc);
    size_t size = strlen(name) + strlen(separator) + strlen(option) + 1;
    char *key = malloc(size);
    if (!key)
        FATAL("out of memory looking up output options");
    snprintf(key, size, "%s%s%s", name, separator, option);
    Cell *found = lookup(key, options);
    free(key);
    return found;
}

static bool awk_nonfatal(const char *name)
{
    return awk_io_option(name, "NONFATAL", true);
}

static void awk_write_error(FILE *fp)
{
    int code = errno;
    const char *name = filename(fp);
    if (!awk_nonfatal(name))
        FATAL("write error on %s", name);
    clearerr(fp);
    awk_io_error(code ? code : EIO);
}

Cell *awkgetline(Node **a, int n)]], 1)
edit('run.c', [[FATAL("write error on %s", filename(fp));]], 'awk_write_error(fp);', 2)
edit('run.c', [[if (fp == NULL)]] .. '\n\t\t' .. [[FATAL("can't open file %s", fname);]], [[if (fp == NULL) {
        int code = errno;
        if (!awk_nonfatal(fname))
            FATAL("can't open file %s", fname);
        awk_io_error(code ? code : EIO);
    }]], 1)
edit('run.c', '/* fputs(buf, fp); */', [[if (!fp) {
            free(buf);
            return True;
        }]], 1)
edit('run.c', 'fp = redirect(ptoi(a[1]), a[2]);\n\tint count = 0;', [[fp = redirect(ptoi(a[1]), a[2]);
    if (!fp) {
        for (x = a[0]; x; x = x->nnext) {
            y = execute(x);
            tempfree(y);
        }
        return True;
    }
    int count = 0;]], 1)

-- Name the failed redirection, especially useful when a filename is
-- computed from an unset variable or an empty field.
edit('run.c', 'FATAL("null file name in print or getline");',
  [[GAWK_FATAL("expression for `%s' redirection has null string value",
            a == GT ? ">" : a == LT ? "<" : a == APPEND ? ">>" : a == AWK_COPIPE ? "|&" : "|");]], 1)

-- The grammar reduces a print destination after one arithmetic term.
-- If the next token can start another term, reuse the state immediately
-- after the redirection operator. This leaves precedence within each term
-- to the parser, including subscripts, calls and postfix increments.
edit('awkgram.tab.c', 'yyreduce:', [=[yyreduce:
  if (yyssp - yyss >= 4 && yyr1[yyn] == YYSYMBOL_simple_stmt &&
      yyr2[yyn] == 4 && YY_ACCESSING_SYMBOL(yystate) == YYSYMBOL_term &&
      (YY_ACCESSING_SYMBOL(yyssp[-1]) == YYSYMBOL_GT ||
       YY_ACCESSING_SYMBOL(yyssp[-1]) == YYSYMBOL_APPEND ||
       YY_ACCESSING_SYMBOL(yyssp[-1]) == YYTRANSLATE('|'))) {
      if (yyssp - yyss >= 6 && yyssp[-3] == yyssp[-1] &&
          YY_ACCESSING_SYMBOL(yyssp[-2]) == YYSYMBOL_term) {
          yyvsp[-2].p = op2(CAT, yyvsp[-2].p, yyvsp[0].p);
          YYPOPSTACK(2);
          yystate = *yyssp;
      }
      if (yychar == YYEMPTY)
          yychar = yylex();
      int token = YYTRANSLATE(yychar);
      int slot = yypact[yyssp[-1]] + token;
      if (YY_ACCESSING_SYMBOL(yyssp[-2]) == YYSYMBOL_prarg &&
          YY_ACCESSING_SYMBOL(yyssp[-3]) == YYSYMBOL_print &&
          yychar > 0 && yychar != NL && yychar != ';' &&
          slot >= 0 && slot <= YYLAST && yycheck[slot] == token && yytable[slot] > 0) {
          yystate = yyssp[-1];
          yyvsp[1] = yyvsp[-1];
          ++yyvsp;
          goto yynewstate;
      }
  }]=], 1)
