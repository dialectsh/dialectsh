-- SPDX-License-Identifier: MIT
-- Sed adjustments in the build copy, applied before mktoybox makes globals thread-local.
local ed = ...
local sed = 'toys/posix/sed.c'

-- Compare directory entries, preserving a final symlink because rename replaces it.
-- Do this before parsing the script, which can itself open files for writing.
ed(sed,
  {'static void do_sed_file', [[static char *backup_name(char *name)
{
  char *p, *result, *out;
  size_t len = strlen(name), size = 1;

  if (!strchr(TT.i, '*')) return xmprintf("%s%s", name, TT.i);
  for (p = TT.i; *p; p++) {
    size_t add = *p=='*' ? len : 1;
    if (add > SIZE_MAX-size) error_exit("backup name too long");
    size += add;
  }
  out = result = xmalloc(size);
  for (p = TT.i; *p; p++) {
    if (*p=='*') {
      memcpy(out, name, len);
      out += len;
    } else *out++ = *p;
  }
  *out = 0;
  return result;
}

static void do_sed_file]]},
  {'void sed_main(void)', [[static void check_backup_names(char **args)
{
  size_t i, n = 0;
  char **p, **names;

  for (p = args; *p; p++) n++;
  if (!n) return;
  names = xmalloc(2*n*sizeof(*names));
  n = 0;
  for (p = args; *p; p++) {
    char *backup = backup_name(*p);

    names[n++] = xabspath(*p, ABS_LAST);
    names[n++] = xabspath(backup, ABS_LAST);
    if (!names[n-2] || !names[n-1]) {
      toys.exitval = 4;
      perror_exit("cannot check backup for %s", *p);
    }
    free(backup);
  }
  qsort(names, n, sizeof(*names), qstrcmp);
  for (i = 1; i<n; i++) {
    if (!strcmp(names[i-1], names[i])) {
      toys.exitval = 4;
      error_exit("conflicting in-place names: %s; no file was edited", names[i]);
    }
  }
  while (n) free(names[--n]);
  free(names);
}

void sed_main(void)]]},
  {'  // -e and -f care', [[  if (FLAG(i) && TT.i && *TT.i) check_backup_names(args);

  // -e and -f care]]})

-- Close the completed output before moving the original. Keep the existing
-- tempfile cleanup registration until the final rename has succeeded.
ed('lib/lib.c',
  {'fd = xtempfile(name, tempname);', [[if (!strcmp(toys.which->name, "sed")) {
    char *slash = strrchr(name, '/');
    char *prefix = slash ? xmprintf("%.*ssed", (int)(slash-name+1), name) : xstrdup("./sed");

    // (GNU sed's words and status 4 when no temporary file can be made)
    *tempname = xmprintf("%sXXXXXX", prefix);
    if (-1 == (fd = mkstemp(*tempname))) {
      toys.exitval = 4;
      perror_exit("couldn't open temporary file %s", *tempname);
    }
    free(prefix);
  } else fd = xtempfile(name, tempname);]]},
  {'char *temp = xstrdup(*tempname);', 'char *temp = xstrdup(target ? target : *tempname);'},
  {'temp[strlen(temp)-6]=0;', 'if (!target) temp[strlen(temp)-6]=0;'},
  {'void replace_tempfile(int fdin, int fdout, char **tempname)', [[void tb_replace_tempfile_backup(int fdin, int fdout, char **tempname, char *backup, char *target)]]},
  {'  xrename(*tempname, temp);', [[  if (backup) xrename(temp, backup);
  if (rename(*tempname, temp)) {
    int saved = errno;

    if (backup && rename(backup, temp))
      perror_exit("cannot restore %s from %s", temp, backup);
    errno = saved;
    // (GNU sed's words and status 4 for sed -i; other applets keep theirs)
    if (!strcmp(toys.which->name, "sed")) {
      toys.exitval = 4;
      perror_exit("cannot rename %s", *tempname);
    }
    perror_exit("rename %s -> %s", *tempname, temp);
  }]]},
  {'// Create a 256 entry CRC32 lookup table.', [[void replace_tempfile(int fdin, int fdout, char **tempname)
{
  tb_replace_tempfile_backup(fdin, fdout, tempname, NULL, NULL);
}

// Create a 256 entry CRC32 lookup table.]]})
ed('lib/lib.h', {'void replace_tempfile(', [[void tb_replace_tempfile_backup(int, int, char **, char *, char *);
void replace_tempfile(]]})
ed(sed,
  {[[    if (TT.i && *TT.i) {
      xrename(name, s = xmprintf("%s%s", name, TT.i));
      free(s);
    }
    sed_tmp = 0;
    replace_tempfile(-1, TT.fdout, &tmp);]], [[    s = TT.i && *TT.i ? backup_name(name) : NULL;
    sed_tmp = 0;
    int status = toys.exitval;
    toys.exitval = 4;
    tb_replace_tempfile_backup(-1, TT.fdout, &tmp, s, name);
    toys.exitval = status;
    free(s);]]},
  {'s = xmprintf("%s%s", name, TT.i)', 's = backup_name(name)'})

-- Leading long options leave the existing flag bits and argument slots intact.
for _, file in ipairs{'generated/newtoys.h', 'generated/flags.h'} do
  ed(file, {'(help)(version)(tarxform)', '(line-length)#(sandbox)(posix)(follow-symlinks)(help)(version)(tarxform)'})
end
-- (line-length)# is the leftmost option with an argument: the last slot of the arguments, after e
ed('generated/globals.h', {'struct arg_list *f, *e;\n\n  // processed pattern list', [[struct arg_list *f, *e;
  long line_length;

  // processed pattern list]]})
ed('generated/flags.h', {'#define FLAG_tarxform', [[#define FLAG_line_length (1LL<<14)
#define FLAG_sandbox (1LL<<13)
#define FLAG_posix (1LL<<12)
#define FLAG_follow_symlinks (1LL<<11)
#define FLAG_tarxform]]})
ed('generated/globals.h', {'char delim, xftype, quit, hold_eol, script_started;', [[char delim, xftype, quit, hold_eol, script_started;
  int expression, script_line;
  char *script_file;]]})
ed(sed,
  {'      "  -s, --separate', [[      "  --follow-symlinks  Edit the target of a symbolic link with -i\n"
      "  --posix  Use POSIX command syntax\n"
      "  --sandbox  Disable e, r and w commands\n"
      "  -s, --separate]]},
  {'  if (FLAG(i) && TT.i && *TT.i) check_backup_names(args);', [[  if (TT.i && !strcmp(TT.i, "*")) TT.i = NULL;
  if (FLAG(i) && !*args) {
    toys.exitval = 4;
    error_exit("no input files");
  }
  if (FLAG(i) && FLAG(follow_symlinks)) {
    for (aa = args; *aa; aa++) {
      char *target = xabspath(*aa, ABS_FILE);
      if (target) *aa = target;
    }
  }
  if (FLAG(i) && TT.i && *TT.i) check_backup_names(args);]]},
  {'      parse_pattern(&TT.e->arg', [[      TT.expression++;
      TT.script_file = NULL;
      parse_pattern(&TT.e->arg]]},
  {'      do_lines(xopenro(TT.f->arg), TT.delim, parse_pattern);', [[      TT.script_file = TT.f->arg;
      TT.script_line = 0;
      do_lines(sed_script(TT.f->arg), '\n', parse_pattern);]]},
  {'  line = errstart = pline ? *pline : "";', [[  line = errstart = pline ? *pline : "";
  TT.script_line++;]]},
  {'static void parse_pattern(char **pline, long len)', [[// A file of commands (-f): GNU's message and status 4 when it cannot be opened
static int sed_script(char *name)
{
  int fd = strcmp(name, "-") ? xnotstdio(open(name, O_RDONLY|O_CLOEXEC)) : 0;

  if (fd < 0) {
    toys.exitval = 4;
    perror_exit("couldn't open file %s", name);
  }
  return fd;
}

static void script_error(long pos, char *message)
{
  if (TT.script_file)
    error_exit("file %s line %d: %s", TT.script_file, TT.script_line, message);
  error_exit("-e expression #%d, char %ld: %s", TT.expression, pos, message);
}

static void sandbox_error(long pos)
{
  script_error(pos, "e/r/w commands disabled in sandbox mode");
}

// A regex that does not compile: GNU's message, at the place of the command
static void sed_regcomp(regex_t *re, char *s, int flags, long pos)
{
  int rc;

  // (as xregcomp: the BSD engine refuses the empty regex glibc takes)
  if (!*s) {
    s = "()";
    flags |= REG_EXTENDED;
  }
  if ((rc = regcomp(re, s, flags))) {
    regerror(rc, re, libbuf, sizeof(libbuf));
    script_error(pos, libbuf);
  }
}

static void parse_pattern(char **pline, long len)]]},
  {'    c = command->c = *(line++);', [[    c = command->c = *(line++);
    if (FLAG(sandbox) && strchr("erRwW", c)) sandbox_error(line-*pline);
    if (FLAG(posix) && strchr("QT", c))
      script_error(line-*pline, xmprintf("unknown command: `%c'", c));]]},
  {'        long l;', [[        long l;

        if (FLAG(sandbox) && strchr("ew", *line)) sandbox_error(line-*pline+1);
        // x (extended) is a flag of tar's --transform alone
        if ((*line == 'x' && !FLAG(tarxform)) || (FLAG(posix) && strchr("iI", *line)))
          script_error(line-*pline+1, "unknown option to `s'");]]},
  {'    if (command->zero && !command->rmatch[1]) goto error;', [[    if (command->zero && !command->rmatch[1]) goto error;
    if (FLAG(posix) && command->zero)
      script_error(line-*pline+!!*line, "invalid usage of line address 0");]]},
  {'      // (dialectsh: in GNU', [[      if (FLAG(posix) && strchr("aci", c) && *line != '\\')
        script_error(line-*pline+!!*line, "expected \\ after `a', `c' or `i'");
      // (dialectsh: in GNU]]},
  {'    // Pending append goes out right after N', [[    if (FLAG(posix) && line) {
        free(line);
        line = NULL;
      }
      // Pending append goes out right after N]]})

-- Only the queued text gets LF. A pending separator for an unterminated
-- record still uses the input delimiter.
ed(sed,
  {[[  // TODO: should "sed -z ax" use \n instead of NUL?]], ""},
  {'if (eol) line[len++] = TT.delim;', [[if (eol) line[len++] = eol == 2 ? '\n' : TT.delim;]]},
  {'emit(append->str, strlen(append->str), 1)', 'emit(append->str, strlen(append->str), 2)'},
  -- GNU sed emits the low byte of WEOF for each non-ASCII byte converted in C.
  {'l2[l2used+mlen++] = upper ? toupper(*src) : tolower(*src);',
   [[l2[l2used+mlen++] = (*src&128) && MB_CUR_MAX == 1
                ? 0xff : upper ? toupper(*src) : tolower(*src);]]})

ed(sed,
  {'xputs("sed (dialectsh) " DSH_VERSION);',
   [[xputs("sed (GNU sed) 4.9\ndialectsh " DSH_VERSION " supports --sandbox");]]},
  {'error_exit("no :%s", label);', [[error_exit("can't find label for jump to `%s'", label);]]},
  {'static int sed_read(struct sed_input *in, int peek)', [[static int sed_open(char *name)
{
  int fd;

  if (!strcmp(name, "-")) return 0;
  fd = xnotstdio(open(name, O_RDONLY|O_CLOEXEC));
  if (fd < 0) perror_msg("can't read %s", name);
  return fd;
}

static int sed_read(struct sed_input *in, int peek)]]},
  {'openro(*in->args++, O_RDONLY)', 'sed_open(*in->args++)'},
  {[[  if (FLAG(i) || FLAG(s))
    loopfiles_rw(args, O_RDONLY|WARN_ONLY|LOOPFILES_ANYWAY, 0, do_sed_file);]],
   [[  if (FLAG(i) || FLAG(s)) {
    if (!*args) do_sed_file(0, "-");
    for (; *args; args++) do_sed_file(sed_open(*args), *args);
  }]]},
  {'&command->arg2))) goto error;', [[&command->arg2)))
        script_error(len, "unterminated `s' command");]]},
  {'if (!*end) goto error;', [[if (!*end) script_error(len, "unterminated `s' command");]]},
  {'} else if (!strchr("dDgGhHlnNpPx=", c)) break;', [[} else if (!strchr("dDgGhHlnNpPx=", c))
      script_error(line-*pline, xmprintf("unknown command: `%c'", c));]]},
  {[[if (*line && !strchr(";\n#}", *line)) goto error;]], [[if (*line && !strchr(";\n#}", *line))
        script_error(line-*pline+1, c == 's' ? "unknown option to `s'" : "extra characters after command");]]})

ed(sed,
  {'if (from[1] == d) from++;', [[if (from[1] == d) from++;
      else if (offset && !mode && FLAG(posix) && !FLAG(r)
          && strchr("+?|", from[1])) from++;]]})

-- Even an empty unterminated pattern space counts as an output record.
-- Defer its separator until another record is actually written.
ed(sed, {'    if (!len) return 0;', [[    if (!len) {
      TT.noeol = 1;
      return 0;
    }]]})

-- Quit's automatic print always terminates the pattern space, unlike normal EOF.
ed(sed,
  {"      TT.quit = 1;", "      TT.quit = 1;\n      if (c=='q') eol = 1;"},
  {'char **args;\n};', 'char **args;\n  char *name;\n};'},
  {'      if (!in->args || !*in->args) return 0;',
   '      if (!in->args || !*in->args) return 0;\n      in->name = *in->args;'},
  {'  struct sed_input in = {fp, args};', '  struct sed_input in = {fp, args, TT.input_name};'},
  {'  char *tmp, *s;', '  char *tmp, *s;\n\n  TT.input_name = name;'},
  {"dDgGhHlnNpPx=", "dDgGhHlnNpPx=F"},
  {"    } else if (c=='=') {", [[    } else if (c=='F') {
      char *name = xstrdup(in->name ? in->name : "-");
      int failed = emit(name, strlen(name), 1);

      free(name);
      if (failed) break;
    } else if (c=='=') {]]})
ed('generated/globals.h', {'  char *script_file;', '  char *script_file, *input_name;'})
