-- SPDX-License-Identifier: MIT
local ed, source = ...
local grep = 'toys/posix/grep.c'
for _, file in ipairs{'generated/newtoys.h', 'generated/flags.h'} do
  ed(file, {'(label):(line-buffered)', '(initial-tab)(directories):(group-separator):(no-group-separator)(label):(line-buffered)'})
end
-- Keep the new options ahead of label so the existing flag bits do not move.
ed('generated/globals.h', {'char *color, *label;', [[char *color, *label, *group, *directories;
  int width, printed_group;]]})
ed('generated/flags.h', {'#define FLAG_label', [[#define FLAG_initial_tab (1LL<<37)
#define FLAG_no_group_separator (1LL<<34)
#define FLAG_label]]})

-- A binary record can contain several NUL-separated lines. Keep their offsets
-- for -m, and let the existing matcher handle empty lines, inversion and -x.
ed(grep,
  {'  // Loop through lines of input', [[  char *records = NULL, *remaining = NULL;
  size_t pending = 0;

  // Loop through lines of input]]},
  {'    ulen = len = getdelim(&line, &ulen, TT.delim, file);', [[    if (pending) {
      ulen = len = pending;
      line = remaining;
    } else {
      free(records);
      records = NULL;
      ulen = len = getdelim(&line, &ulen, TT.delim, file);
    }]]},
  {'    if (line[ulen-1] == TT.delim)', [[    if (!FLAG(a) && !FLAG(z) && !FLAG(I)) {
      char *end = memchr(line, 0, ulen);
      if (end || pending) {
        bin = 1;
        if (!records) records = line;
        size_t total = ulen;
        if (end) ulen = len = end-line+1;
        pending = end ? total-ulen : 0;
        remaining = line+ulen;
        line = xmalloc(ulen+1);
        memcpy(line, remaining-ulen, ulen);
        line[ulen] = 0;
        if (end) line[ulen-1] = TT.delim;
      }
    }
    if (line[ulen-1] == TT.delim)]]},
  {'free(line);\n        fclose(file);', 'free(records);\n        free(line);\n        fclose(file);'},
  {'free(line);\n          fclose(file);', 'free(records);\n          free(line);\n          fclose(file);'},
  {'  if (badenc) {', [[  free(records);
  if (badenc) {]]},
  {'if (*ss && (TT.S || TT.M))', 'if (*ss && (TT.S || TT.M || TT.directories))'},
  {'if (strcmp(*src, "-") && grep_skip(*src))', [[struct stat st;

        if (strcmp(*src, "-") && (grep_skip(*src) ||
            (TT.directories && !stat(*src, &st) && S_ISDIR(st.st_mode))))]]},
  {'        xputs(bars);', [[        if (!FLAG(no_group_separator)) xputs(TT.group ? TT.group : bars);]]},
  {'char *bars = 0;', [[int groups = (FLAG(A) || FLAG(B) || FLAG(C))
    && !FLAG(c) && !FLAG(l) && !FLAG(L) && !FLAG(q) && !FLAG(o);
  char *bars = groups && TT.printed_group ? "--" : NULL;]]},
  {'      if (bars) {', [[      if (groups) TT.printed_group = 1;
      if (bars) {]]},
  {'int discard = (after || TT.B);', 'int discard = groups;'},
  {"outline(line, '-', name, lcount, 0, ulen);", "outline(line, '-', name, lcount, offset-len+1, ulen);"})

ed(grep,
  {'  if (!FLAG(r)) TT.tried++;', [[  if (FLAG(initial_tab)) {
    struct stat st;
    long limit = fstat(fd, &st) || !S_ISREG(st.st_mode) ? LONG_MAX : st.st_size;

    TT.width = snprintf(NULL, 0, "%ld", limit);
  }
  if (!FLAG(r)) TT.tried++;]]},
  {'printf("%s%ld%s%c", TT.green, num, TT.cyan, dash);',
   'printf("%s%*ld%s%c", TT.green, TT.width, num, TT.cyan, dash);'},
  {'  if (line) {\n    if (FLAG(color))', [[  if (FLAG(initial_tab) && !FLAG(c) && (FLAG(H) || FLAG(n) || FLAG(b))) xputc('\t');
  if (line) {
    if (FLAG(color))]]})

-- SGR parameters come from the command environment. Only digits and
-- semicolons are parameters, never emit arbitrary escape sequences.
ed('generated/globals.h', {'char *purple, *cyan, *red, *green, *grey;', [[char *purple, *cyan, *red, *green, *grey;
  char *selected, *context, *byte_color;]]})
local defaults = assert(source:match('  if %(FLAG%(color%)%) {\n    TT.purple = ".-TT.grey = "";'))
ed(grep,
  {'static void numdash', [[static char *sgr(char *code, int ne)
{
  return *code ? xmprintf("\033[%sm%s", code, ne ? "" : "\033[K") : "";
}

static void grep_colors(void)
{
  char *legacy = getenv("GREP_COLOR"), *env = getenv("GREP_COLORS");
  char *fn = "35", *se = "36", *ln = "32", *bn = "32", *sl = "", *cx = "";
  char *ms = "01;31", *mc = ms, *item, *rest;
  int ne = 0, rv = 0;

  if (legacy && *legacy && strspn(legacy, "0123456789;")==strlen(legacy))
    ms = mc = legacy;
  rest = xstrdup(env ? env : "");
  while ((item = strsep(&rest, ":"))) {
    char *value = strchr(item, '=');

    if (!value) {
      if (!strcmp(item, "ne")) ne = 1;
      if (!strcmp(item, "rv")) rv = 1;
      continue;
    }
    *value++ = 0;
    if (strspn(value, "0123456789;")!=strlen(value)) break;
    if (!strcmp(item, "mt")) ms = mc = value;
    if (!strcmp(item, "ms")) ms = value;
    if (!strcmp(item, "mc")) mc = value;
    if (!strcmp(item, "fn")) fn = value;
    if (!strcmp(item, "se")) se = value;
    if (!strcmp(item, "ln")) ln = value;
    if (!strcmp(item, "bn")) bn = value;
    if (!strcmp(item, "sl")) sl = value;
    if (!strcmp(item, "cx")) cx = value;
  }
  TT.purple = sgr(fn, ne);
  TT.cyan = sgr(se, ne);
  TT.green = sgr(ln, ne);
  TT.byte_color = sgr(bn, ne);
  TT.red = sgr(FLAG(v) ? mc : ms, ne);
  TT.selected = sgr(FLAG(v) && rv ? cx : sl, ne);
  TT.context = sgr(FLAG(v) && rv ? sl : cx, ne);
  TT.grey = ne ? "\033[m" : "\033[m\033[K";
}

static char *reset_color(char *color)
{
  return *color ? TT.grey : "";
}

static void separator(char dash)
{
  if (dash) printf("%s%c%s", TT.cyan, dash, reset_color(TT.cyan));
  else xputc(0);
}

static void filename(char *name)
{
  printf("%s%s%s", TT.purple, name, reset_color(TT.purple));
}

static void numdash]]},
  {'if (mm->rm_so == (move = mm->rm_eo)) break;', [[if (mm->rm_so == (move = mm->rm_eo)) {
        if (FLAG(color) && !FLAG(o) && !FLAG(c)) {
          start += move;
          if (start<line+ulen) {
            move = grep_clen(start, ulen-(start-line));
            xputsl(start, move);
            continue;
          }
        }
        break;
      }]]},
  {defaults, [[  if (FLAG(color)) grep_colors();
  else {
    TT.purple = TT.cyan = TT.red = TT.green = TT.grey = "";
    TT.selected = TT.context = TT.byte_color = "";
  }]]},
  {'(!TT.color || !strcmp(TT.color, "auto")) && !isatty(1)',
   'TT.color && (!strcmp(TT.color, "auto") || !strcmp(TT.color, "tty")) && (!isatty(1) || !getenv("TERM") || !strcmp(getenv("TERM"), "dumb"))'},
  {'static void numdash(long num, char dash)', 'static void numdash(long num, char dash, char *color)'},
  {'printf("%s%*ld%s%c", TT.green, TT.width, num, TT.cyan, dash);', [[printf("%s%*ld%s", color, TT.width, num, reset_color(color));
  separator(dash);]]},
  {'numdash(lcount, dash)', 'numdash(lcount, dash, TT.green)'},
  {'numdash(bcount-1, dash)', 'numdash(bcount-1, dash, TT.byte_color)'},
  {'printf("%s%s%s%c", TT.purple, name, TT.cyan, FLAG(Z) ? 0 : dash);', [[{
    filename(name);
    separator(FLAG(Z) ? 0 : dash);
  }]]},
  {[=[xprintf("%s%c", name, '\n'*!FLAG(Z));]=], [[{
      filename(name);
      xputc(FLAG(Z) ? 0 : '\n');
    }]]},
  {'xprintf("%s%ld%c", TT.grey, lcount', 'xprintf("%ld%c", lcount'},
  {'if (FLAG(color)) xputsn(FLAG(o) ? TT.red : TT.grey);', [[char *color = FLAG(o) ? TT.red : TT.context;
    if (*color) xputsn(color);]]},
  {'else xputsl(line, trim);', [[else xputsl(line, trim);
    if (*color) xputsn(TT.grey);]]},
  {'if (!FLAG(no_group_separator)) xputs(TT.group ? TT.group : bars);', [[if (!FLAG(no_group_separator))
          xprintf("%s%s%s\n", TT.cyan, TT.group ? TT.group : bars, reset_color(TT.cyan));]]},
  {[[            xputsn(TT.grey);
            if (mm->rm_so) xputsl(start, mm->rm_so);
            xputsn(TT.red);
            xputsl(start+mm->rm_so, mm->rm_eo-mm->rm_so);]], [[            xputsn(TT.selected);
            if (mm->rm_so) xputsl(start, mm->rm_so);
            if (mm->rm_eo>mm->rm_so) {
              char *color = FLAG(v) ? "" : TT.red;
              xputsn(color);
              xputsl(start+mm->rm_so, mm->rm_eo-mm->rm_so);
              xputsn(reset_color(color));
            }]]},
  {[[      if (FLAG(color) && !FLAG(o) && !left) {
        xputsn(TT.grey);
        if (ulen > start-line) xputsl(start, ulen-(start-line));]], [[      if (FLAG(color) && !FLAG(o) && !FLAG(c) && !left) {
        if (ulen > start-line) {
          xputsn(TT.selected);
          xputsl(start, ulen-(start-line));
          xputsn(reset_color(TT.selected));
        } else if (FLAG(v) || !*TT.red || !move) xputsn(reset_color(TT.selected));]]})

-- Normalize each expression after splitting -e and -f, before selecting
-- either the literal fast path or the regex compiler.
ed(grep, {'static void parse_regex(void)', [=[
static char *grep_expression(char *s)
{
  char *p, *out, *q;
  int start = 1;

  if (FLAG(F) || !strpbrk(s, FLAG(E) ? "[*+?{" : "[")) return s;
  q = out = xmalloc(2*strlen(s)+1);
  for (p = s; *p; p++) {
    if (*p == '\\' && p[1]) {
      *q++ = *p++;
      start = 0;
    } else if (*p == '[') {
      char *end = p+1, *first;
      int plain = 1, named = 0;

      if (*end == '^') end++;
      first = end;
      if (*end == ']') end++;
      while (*end && *end != ']') {
        if (*end == '[' && end[1] && strchr(":.=", end[1])) {
          char marker[] = {end[1], ']', 0};
          char *last = strstr(end+2, marker);
          if (last) end = last+1;
          plain = 0;
        } else if (*end == '-') plain = 0;
        else if (*end != ':') named = 1;
        end++;
      }
      // GNU's rule: a set of single characters between two colons is taken
      // for a class; one with a range or a class in it ([:0-9:]) is a set
      if (*end && plain && named && *first == ':' && end[-1] == ':')
        error_exit("character class syntax is [[:space:]], not [:space:]");
      while (p < end) *q++ = *p++;
      if (!*p) break;
      start = 0;
    } else if (FLAG(E)) {
      if (start && strchr("*+?", *p)) {
        fprintf(stderr, "grep: warning: %c at start of expression\n", *p);
        continue;
      }
      if (*p == '{' && isdigit(p[1])) {
        char *end = p+1+strspn(p+1, "0123456789,");
        if (*end != '}') *q++ = '\\';
      }
      start = *p == '(' || *p == '|' || *p == '^';
    }
    *q++ = *p;
  }
  *q = 0;
  return out;
}

static void parse_regex(void)]=]},
  {'      new->arg = s;', '      new->arg = grep_expression(s);'})
