-- SPDX-License-Identifier: MIT
-- Gawk coprocess redirection. The grammar already carries the pipe token's
-- semantic value to print and getline. A single files entry owns both ends.
local edit = ...
edit('awk.h', '#define\tFFLUSH\t14', [[#define FFLUSH 14
enum { AWK_COPIPE = 1001, AWK_COREAD, AWK_COPRINTF };]], 1)
edit('lex.c', "input(); RET(BOR);", [[input(); RET(BOR);
            } else if (peek() == '&') {
                input();
                yylval.i = AWK_COPIPE;
                RET('|');]], 1)

-- Route parenthesized close through the variable-length argument list.
edit('lex.c', 'CLOSE,\t\tCLOSE', 'CLOSE,\t\tBLTIN', 1)
edit('lex.c', 'if (kp->sub == FSYSTEM && safe)', [[if (kp->sub == CLOSE) {
                while (peek() == ' ' || peek() == '\t')
                    input();
                if (peek() != '(')
                    RET(CLOSE);
            }
            if (kp->sub == FSYSTEM && safe)]], 1)
edit('awkgram.tab.c', 'if (kind == SPLIT) {', [[if (kind == CLOSE) {
        if (second && second->nnext)
            SYNTAX("close expects one or two arguments");
        return op1(CLOSE, args);
    }
    if (kind == SPLIT) {]], 1)
edit('run.c', "if (mode == '|')", [[if (mode == AWK_COPIPE)
            mode = AWK_COREAD;
        else if (mode == '|')]], 1)
edit('run.c', '_Thread_local struct files {', [[_Thread_local struct files {
    FILE *reader;
    struct pipe_input *input;
    int child, status;
    bool unread;]], 1)
edit('run.c', 'fp = redirect(ptoi(a[1]), a[2]);\n\t\tif (!fp)', [=[int mode = ptoi(a[1]);
        fp = redirect(mode == AWK_COPIPE ? AWK_COPRINTF : mode, a[2]);
        if (!fp)]=], 1)
edit('run.c', 'int m, fdn = -1;', [[int m, fdn = -1;
    bool reading = a == AWK_COREAD;
    bool formatted = a == AWK_COPRINTF;
    if (reading || formatted)
        a = AWK_COPIPE;]], 1)
edit('run.c', 'if (pnewflag)\n\t\t\t\t*pnewflag = false;', [=[
            if (files[i].mode == AWK_COPIPE) {
                FILE *side = reading ? files[i].reader : files[i].fp;
                if (!side) {
                    if (a == FFLUSH)
                        GAWK_WARNING("fflush: cannot flush: two-way pipe `%s' has closed write end", s);
                    else if (!awk_nonfatal(s)) {
                        close_copipe(&files[i], BOTH);
                        if (reading)
                            GAWK_FATAL("getline: attempt to read from closed read end of two-way pipe");
                        GAWK_FATAL("%s: attempt to write to closed write end of two-way pipe",
                            formatted ? "printf" : "print");
                    }
                    errno = EBADF;
                    return NULL;
                }
                if (reading) {
                    *pnewflag = files[i].unread;
                    files[i].unread = false;
                }
                return side;
            }
            if (pnewflag)
                *pnewflag = false;]=], 1)
edit('run.c', 'if (files[i].fp == NULL)', 'if (files[i].fname == NULL)', 1)
edit('run.c', "else if (a == '|') {", [[else if (a == AWK_COPIPE) {
        /* Neither a socket nor a terminal can safely fall back to a
         * shell command with ordinary pipes. */
        if (awk_io_option(s, "pty", false)) {
            errno = ENOTSUP;
            return NULL;
        }
        if (!strncmp(s, "/inet/", 6) || !strncmp(s, "/inet4/", 7) || !strncmp(s, "/inet6/", 7)) {
            errno = ENOTSUP;
            return NULL;
        }
        int id = vp_copipe(s, &files[i].reader, &files[i].fp);
        if (id < 0)
            return NULL;
        files[i].fname = tostring(s);
        files[i].mode = a;
        files[i].child = id;
        files[i].unread = !reading;
        if (pnewflag)
            *pnewflag = true;
        return reading ? files[i].reader : files[i].fp;
    } else if (a == '|') {]], 1)
edit('run.c', '_Thread_local size_t nfiles;', [[
enum pipe_end { BOTH, TO_CHILD, FROM_CHILD };

static void drop_input(struct files *f)
{
    if (f->input) {
        fclose(f->input->stream);
        free(f->input->pending);
        free(f->input);
        f->input = NULL;
    }
}

static int close_copipe(struct files *f, enum pipe_end end)
{
    if (end != FROM_CHILD && f->fp) {
        vp_coclose(f->fp);
        f->fp = NULL;
    }
    if (end != TO_CHILD && f->reader) {
        drop_input(f);
        vp_coclose(f->reader);
        f->reader = NULL;
        /* Gawk waits on close(cmd, "from"). A later close(cmd) returns
         * the same status, even if the child has already been reaped. */
        f->status = vp_waitid(f->child);
    }
    if (f->reader)
        return 0;
    if (!f->fp) {
        xfree(f->fname);
        f->fname = NULL;
    }
    return f->status;
}

_Thread_local size_t nfiles;]], 1)
edit('run.c', 'name = appu_devfd(x->sval, &fdn);', [[enum pipe_end end = BOTH;
    if (a[0]->nnext) {
        char *saved = tostring(x->sval);
        tempfree(x);
        Cell *d = execute(a[0]->nnext);
        char *direction = getsval(d);
        if (!strcasecmp(direction, "to"))
            end = TO_CHILD;
        else if (!strcasecmp(direction, "from"))
            end = FROM_CHILD;
        else
            GAWK_FATAL("close: second argument must be to or from");
        tempfree(d);
        x = gettemp();
        x->sval = saved;
        x->tval = STR;
    }
    name = appu_devfd(x->sval, &fdn);]], 1)
edit('run.c', 'if (!files[i].fname || strcmp(name, files[i].fname) != 0)\n\t\t\tcontinue;', [=[
        if (!files[i].fname || strcmp(name, files[i].fname) != 0)
            continue;
        if (files[i].mode == AWK_COPIPE) {
            pstat = close_copipe(&files[i], end);
            stat = false;
            break;
        }]=], 1)
edit('run.c', 'if (! files[i].fp)', [=[
        if (files[i].fname && files[i].mode == AWK_COPIPE) {
            close_copipe(&files[i], BOTH);
            continue;
        }
        if (! files[i].fp)]=], 1)

-- Poll beneath stdio buffering. A poll before each getline would miss
-- already buffered lines and could still block halfway through a record.
edit('run.c', 'Cell *awkgetline(Node **a, int n)', [=[
#include <poll.h>
extern FILE *vp_cookie_r(void *, ssize_t (*)(void *, char *, size_t), int (*)(void *));
struct pipe_input {
    FILE *stream;
    const char *name;
    int fd;
    bool timedout;
    char *pending;
    size_t pos, size;
};

static ssize_t pipe_fill(void *cookie, char *out, size_t count)
{
    struct pipe_input *in = cookie;
    if (in->pending) {
        size_t n = in->size - in->pos;
        if (n > count)
            n = count;
        memcpy(out, in->pending + in->pos, n);
        in->pos += n;
        if (in->pos == in->size) {
            free(in->pending);
            in->pending = NULL;
        }
        return n;
    }
    if (in->timedout)
        return 0;
    Cell *setting = awk_io_option(in->name, "READ_TIMEOUT", false);
    if (setting) {
        double ms = getfval(setting);
        if (ms > 0) {
            struct pollfd p = {in->fd, POLLIN, 0};
            int ready;
            do {
                vp_poll();
                ready = poll(&p, 1, ms >= INT_MAX ? INT_MAX : (int)ms);
            } while (ready < 0 && errno == EINTR);
            if (ready < 0)
                return -1;
            if (!ready) {
                in->timedout = true;
                return 0;
            }
        }
    }
    return vp_read(in->fd, out, count);
}

static int pipe_record(char **buf, int *capacity, FILE *fp, bool first);

Cell *awkgetline(Node **a, int n)]=], 1)
edit('run.c', 'n = readrec(&buf, &bufsize, fp, newflag);', [[n = mode == LE || mode == AWK_COREAD ?
                pipe_record(&buf, &bufsize, fp, newflag) : readrec(&buf, &bufsize, fp, newflag);]], 1)
edit('run.c', '_Thread_local size_t nfiles;', [=[
_Thread_local size_t nfiles;

static int pipe_record(char **buf, int *capacity, FILE *fp, bool first)
{
    size_t i;
    for (i = 0; i < nfiles; i++)
        if (fp == files[i].fp || fp == files[i].reader)
            break;
    if (i == nfiles)
        GAWK_FATAL("missing input pipe");
    struct pipe_input *in = files[i].input;
    if (!in) {
        in = calloc(1, sizeof(*in));
        if (!in || !(in->stream = vp_cookie_r(in, pipe_fill, NULL)))
            GAWK_FATAL("cannot allocate input pipe buffer");
        in->fd = fileno(fp);
        in->name = files[i].fname;
        files[i].input = in;
    }
    if (in->timedout)
        return 0;
    int result = readrec(buf, capacity, in->stream, first);
    if (!in->timedout)
        return result;
    awk_io_error(ETIMEDOUT);
    if (!awk_io_option(in->name, "RETRY", false))
        return -1;
    /* Replay an incomplete record before waiting for its remaining bytes.
     * The destination variable is untouched until readrec succeeds. */
    if (result && **buf) {
        in->pending = tostring(*buf);
        in->size = strlen(*buf);
        in->pos = 0;
    }
    clearerr(in->stream);
    in->timedout = false;
    return -2;
}

static int close_command(struct files *f)
{
    drop_input(f);
    return pclose(f->fp);
}]=], 1)
edit('run.c', 'pclose(files[i].fp)', 'close_command(&files[i])', 2)

-- A pipe followed by getline is also a term. The ordinary term state
-- handles arithmetic on its return code before reducing it to a pattern.
-- For an unparenthesized filename, do not fold adjacent string literals
-- across the end of the redirection.
local f = assert(io.open(arg[1] .. '/awkgram.tab.c', 'rb'))
local parser = f:read('a')
f:close()
local function rule(text)
  local n = parser:match('case (%d+): /%* ' .. text:gsub('(%W)', '%%%1') .. '  %*/')
  return assert(n, text)
end
local withvar = rule("pattern: pattern '|' GETLINE var")
local bare = rule("pattern: pattern '|' GETLINE")
local term = rule('term: string')
edit('awkgram.tab.c', 'const int yylhs = yyr1[yyn] - YYNTOKENS;',
    'const int yylhs = (yyn == ' .. withvar .. ' || yyn == ' .. bare ..
    ' || yyr1[yyn] == YYSYMBOL_re ? YYSYMBOL_term : yyr1[yyn]) - YYNTOKENS;', 1)
edit('awkgram.tab.c', 'yybackup:', [[yybackup:
  if (YY_ACCESSING_SYMBOL(yystate) == YYSYMBOL_string && yyssp - yyss >= 2 &&
      YY_ACCESSING_SYMBOL(yyssp[-1]) == YYSYMBOL_LT &&
      (YY_ACCESSING_SYMBOL(yyssp[-2]) == YYSYMBOL_GETLINE ||
       (yyssp - yyss >= 3 && YY_ACCESSING_SYMBOL(yyssp[-2]) == YYSYMBOL_var &&
        YY_ACCESSING_SYMBOL(yyssp[-3]) == YYSYMBOL_GETLINE))) {
      yyn = ]] .. term .. [[;
      goto yyreduce;
  }]], 1)

-- A regexp literal in an arithmetic operand or field index tests the
-- current record. The ordinary slash action still wins for division
-- and for calls which take the pattern itself (split, sub, match).
edit('awkgram.tab.c', 'yyerrlab:', [[yyerrlab:
  if (yychar == '/') {
      int slot = yypact[yystate] + YYSYMBOL_NUMBER;
      if (slot >= 0 && slot <= YYLAST && yycheck[slot] == YYSYMBOL_NUMBER && yytable[slot] > 0) {
          startreg();
          if (yylex() != REGEXPR)
              YYABORT;
          char *pattern = yylval.s;
          if (yylex() != '/')
              YYABORT;
          yychar = YYEMPTY;
          (++yyvsp)->p = op3(MATCH, NIL, rectonode(), (Node *)makedfa(pattern, 0));
          free(pattern);
          int lhs = YYSYMBOL_term - YYNTOKENS;
          int next = yypgoto[lhs] + *yyssp;
          yystate = next >= 0 && next <= YYLAST && yycheck[next] == *yyssp
                  ? yytable[next] : yydefgoto[lhs];
          goto yynewstate;
      }
  }]], 1)

-- Only consume the equals sign of /= in a grammar state that accepts
-- assignment. Otherwise, reduce the current term (including any field
-- reference) and allow a following /=.../ to begin a regexp.
edit('lex.c', "case '/':\n\t\t\tRET('/');", [[case '/':
            yylval.i = peek() == '=' ? DIVEQ : DIVIDE;
            RET('/');]], 1)
edit('awkgram.tab.c', 'yyn += yytoken;', [[if (yychar == '/' && yylval.i == DIVEQ) {
      yysymbol_kind_t current = YY_ACCESSING_SYMBOL(yystate);
      int slot = yyn + YYSYMBOL_ASGNOP;
      if (current == YYSYMBOL_var && slot >= 0 && slot <= YYLAST &&
          yycheck[slot] == YYSYMBOL_ASGNOP && yytable[slot] > 0) {
          input();
          yychar = ASGNOP;
          yytoken = YYSYMBOL_ASGNOP;
      } else if (current == YYSYMBOL_term) {
          goto yydefault;
      } else if (current == YYSYMBOL_pattern || current == YYSYMBOL_ppattern) {
          goto yyerrlab;
      }
  }
  yyn += yytoken;]], 1)
