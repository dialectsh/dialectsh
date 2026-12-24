/* sed.c - stream editor. Thing that does s/// and other stuff.
 *
 * Copyright 2014 Rob Landley <rob@landley.net>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/sed.html
 *
 * xform See https://www.gnu.org/software/tar/manual/html_section/transform.html
 *
 * TODO: lines > 2G could wrap signed int length counters. Not just getline()
 * but N and s///
 * TODO: unicode delimiters
 * TODO: handle error return from emit(), error_msg/exit consistently
 *       What's the right thing to do for -i when write fails? Skip to next?
 * test '//q' with no previous regex, also repeat previous regex?
 *
 * Deviations from POSIX: allow extended regular expressions with -r,
 * editing in place with -i, separate with -s, NUL-delimited strings with -z,
 * printf escapes in text, line continuations, semicolons after all commands,
 * 2-address anywhere an address is allowed, "T" command, multiline
 * continuations for [abc], \; to end [abc] argument before end of line.
 * Explicit violations of stuff posix says NOT to do: N at EOF does default
 * print, l escapes \n
 * Added --tarxform mode to support tar --xform

USE_SED(NEWTOY(sed, "(help)(version)(tarxform)e(expression)*f(file)*i(in-place):;n(quiet)(silent)E(regexp-extended)rz(null-data)s(separate)[+Er]", TOYFLAG_BIN|TOYFLAG_AUTOCONF))

config SED
  bool "sed"
  default y
  help
    usage: sed [-inrszE] [-e SCRIPT]...|SCRIPT [-f SCRIPT_FILE]... [FILE...]

    Stream editor. Apply editing SCRIPTs to lines of input.

    -e	Add SCRIPT to list
    -f	Add contents of SCRIPT_FILE to list
    -i	Edit each file in place (-iEXT keeps backup file with extension EXT)
    -n	No default output (use the p command to output matched lines)
    -r	Use extended regular expression syntax
    -E	POSIX alias for -r
    -s	Treat input files separately (implied by -i)
    -z	Use \0 rather than \n as input line separator

    A SCRIPT is one or more COMMANDs separated by newlines or semicolons.
    All -e SCRIPTs and -f SCRIPT_FILE contents are combined in order as if
    separated by newlines. If no -e or -f then first argument is the SCRIPT.
    A leading #n sets -n. Named branches must have a matching label.

    COMMANDs apply to every line unless prefixed with an ADDRESS of the form:

      [ADDRESS[,ADDRESS]][!]COMMAND

    ADDRESS is a decimal line number, a /REGULAR EXPRESSION/, or $ for
    last line (-s or -i makes it last line of each file). One address matches one
    line, ADDRESS,ADDRESS matches from first to second inclusive. Two regexes can
    match multiple ranges. ADDRESS,+N ends N lines later. ! inverts the match.

    REGULAR EXPRESSIONS start and end with the same character (anything but
    backslash or newline). To use the delimiter in the regex escape it with a
    backslash. Hex escapes \xHH specify bytes. Use \x00 only as the entire
    regex to match a NUL byte.
    An empty regex repeats the previous one. ADDRESS regexes require any
    first delimiter except / to be \escaped to distinguish it from COMMANDs.

    Sed processes one line at a time. The $ address checks for more input.
    The n and N commands read another line. The h, H, g, G and x commands
    copy, append or exchange lines including their final separator status.

    Each COMMAND starts with a single character. Commands with no arguments are:

      !  Run this command when the ADDRESS _didn't_ match.
      {  Start new command block, continuing until a corresponding "}".
         Command blocks nest and can have ADDRESSes applying to the whole block.
      }  End command block (this COMMAND cannot have an address)
      d  Delete this line and move on to the next one
         (ignores remaining COMMANDs)
      D  Delete one line of input and restart command SCRIPT (same as "d"
         unless you've glued lines together with "N" or similar)
      g  Get remembered line (overwriting current line)
      G  Get remembered line (appending to current line)
      h  Remember this line (overwriting remembered line)
      H  Remember this line (appending to remembered line, if any)
      l  Print line escaping \abfrtvn, octal escape other nonprintng chars,
         wrap lines to terminal width with \, append $ to end of line.
      n  Print default output and read next line over current line (quit at EOF)
      N  Append \n and next line of input to this line. Quit at EOF without
         default output. Advances line counter for ADDRESS and "=".
      p  Print this line
      P  Print this line up to first newline (from "N")
      q  Quit after default output and pending a and r commands
      Q  Quit without default output or pending a and r commands
      x  Exchange this line with remembered line (overwrite in both directions)
      =  Print the current line number (plus newline)
      #  Comment, ignores rest of this line of SCRIPT (until newline)

    Commands that take an argument:

      : LABEL    Target for jump commands
      a TEXT     Append text to output before reading next line
      b LABEL    Branch, jumps to :LABEL (with no LABEL to end of SCRIPT)
      c TEXT     Delete matching ADDRESS range and output TEXT instead
      i TEXT     Insert text (output immediately)
      r FILE     Append contents of FILE to output before reading next line.
      s/S/R/F    Search for regex S replace match with R using flags F. Delimiter
                 is anything but \n or \, escape with \ to use in S or R. Printf
                 escapes work. Unescaped & in R becomes full matched text, \1
                 through \9 = parenthetical subexpression from S. \ at end of
                 line appends next line of SCRIPT. The flags in F are:
                 [0-9]    Replace match N (with g, also all later matches)
                 g        Global, substitute all matches
                 i/I      Ignore case when matching
                 p        Print resulting line when match found and replaced
                 w [file] Write (append) line to file when match replaced
      t LABEL    Jump if a substitution was made since the last input or test
      T LABEL    Jump if no substitution was made since the last input or test
      w FILE     Write the line to FILE. The filename ends at the newline.
      y/old/new/ Change each character in 'old' to corresponding character
                 in 'new' (with standard backslash escapes, delimiter can be
                 any repeated character except \ or \n)

    The TEXT arguments (to a c i) may end with an unescaped "\" to append
    the next line (leading whitespace is not skipped), and treat ";" as a
    literal character (use "\;" instead).
*/

#define FOR_sed
#include "toys.h"

GLOBALS(
  char *i;
  struct arg_list *f, *e;

  // processed pattern list
  struct double_list *pattern;

  char *nextline, *remember, *tarxform;
  void *restart, *lastregex;
  long nextlen, rememberlen, count;
  int fdout, noeol;
  unsigned xx, tarxlen, xflags;
  char delim, xftype, quit, hold_eol, script_started;
)

// Linked list of parsed sed commands. Offset fields indicate location where
// regex or string starts, ala offset+(char *)struct, because we remalloc()
// these to expand them for multiline inputs, and pointers would have to be
// individually adjusted.

struct sedcmd {
  struct sedcmd *next, *prev, *target;

  // Begin and end of each match
  long lmatch[2]; // line number of match
  int rmatch[2];  // offset of regex struct for prefix matches (/abc/,/def/p)
  int arg1, arg2, w; // offset of two arguments per command, plus s//w filename
  unsigned not, hit;
  // (dialectsh: GNU addresses: first~step, addr,~N and 0,/re/)
  long step, endmul;
  char stepped, zero, no_restart;
  // (dialectsh: the line length of "l N", plus one; 0 when not given)
  int lwidth;
  unsigned sflags; // s///flag bits, see SFLAG macros below
  char c; // action
};

#define SFLAG_i 1
#define SFLAG_g 2
#define SFLAG_p 4
#define SFLAG_x 8
#define SFLAG_slash 16
#define SFLAG_R 32
#define SFLAG_S 64
#define SFLAG_H 128
// (dialectsh: GNU's M flag, ^ and $ at each newline; the occurrence count
// is kept above it)
#define SFLAG_M 256
#define SFLAG_N 9

// dialectsh: the -i copy being written, removed when a write to it fails
static char *sed_tmp;

// Write out line with potential embedded NUL, handling eol/noeol
static int emit(char *line, long len, int eol)
{
  int l = len, old = line[len];

  if (FLAG(tarxform)) {
    TT.tarxform = xrealloc(TT.tarxform, TT.tarxlen+len+TT.noeol+eol);
    if (TT.noeol) TT.tarxform[TT.tarxlen++] = TT.delim;
    memcpy(TT.tarxform+TT.tarxlen, line, len);
    TT.tarxlen += len;
    if (eol) TT.tarxform[TT.tarxlen++] = TT.delim;
  } else {
    // (dialectsh: a pending newline that cannot be written is told below too)
    if (TT.noeol && 1 != writeall(TT.fdout, &TT.delim, 1)) l = -1;
    if (eol) line[len++] = TT.delim;
    if (l != -1) {
      if (!len) return 0;
      l = writeall(TT.fdout, line, len);
    }
    if (eol) line[len-1] = old;
  }
  TT.noeol = !eol;
  if (l != len) {
    // dialectsh: a failed write ends sed with status 4, as GNU sed; with -i
    // the partial copy is removed first, so the original file is kept
    perror_msg("couldn't write to %s", TT.fdout == 1 ? "stdout" : "temp file");
    if (TT.fdout != 1 && sed_tmp) {
      close(TT.fdout);
      unlink(sed_tmp);
      sed_tmp = 0;
    }
    toys.exitval = 4;
    xexit();
  }

  return 0;
}

// (dialectsh: a y string's escapes left after unescape_delimited_string, \\
// and \ before another character, stand for that character, as in GNU sed)
static char *sed_ystring(char *s)
{
  char *from = s, *to = s;

  if (!s) return 0;
  while (*from) {
    if (*from == '\\' && from[1]) from++;
    *(to++) = *(from++);
  }
  *to = 0;

  return s;
}

// A UTF-8 y command pairs characters, which can have different byte widths.
// Keep invalid input bytes and embedded NULs as individual bytes.
struct ypair {
  char from[4], to[4], in, out;
};

static int ywidth(char *s, long len)
{
  unsigned wc;
  int n = utf8towc(&wc, s, len);

  return n > 0 ? n : 1;
}

static char *sed_yutf8(struct ypair *map, char *line, long *len)
{
  long pos = 0, used = 0, cap = *len+1;
  char *out = xmalloc(cap);

  while (pos < *len) {
    char *s = line+pos;
    int n = ywidth(s, *len-pos), m = n;
    struct ypair *p;

    for (p = map; p->in; p++) {
      if (p->in == n && !memcmp(s, p->from, n)) {
        s = p->to;
        m = p->out;
        break;
      }
    }
    if (used+m >= cap) out = xrealloc(out, cap = 2*(used+m));
    memcpy(out+used, s, m);
    used += m;
    pos += n;
  }
  out[*len = used] = 0;
  free(line);

  return out;
}

// (dialectsh: \b is a word boundary in a regex and a plain b in replacement,
// y and appended text, as in GNU sed: never a backspace)
static int sed_unescape(char c)
{
  return c == 'b' ? 0 : unescape(c);
}
#undef unescape
#define unescape sed_unescape

// regcomp takes a C string. Represent the single-byte pattern \x00
// separately, including when a later empty regex reuses it.
#define NUL_PATTERN (-2)
static regex_t nul_regex;

// (dialectsh: match from offset start of line with the text before it in view,
// so \b, \B, \< and \> after a first s///g match see the character before it;
// offsets come back relative to line+start. Needs REG_STARTEND with an offset,
// which dialectsh's one regex engine has on every C library)
static int sed_regexec_at(regex_t *reg, char *line, long start, long len,
  regmatch_t *match, int mflags)
{
  if (reg == &nul_regex) {
    char *p = memchr(line+start, 0, len-start);

    if (!p) return REG_NOMATCH;
    if (match) {
      match[0].rm_so = p-(line+start);
      match[0].rm_eo = match[0].rm_so+1;
      for (int i = 1; i < 10; i++) match[i].rm_so = match[i].rm_eo = -1;
    }
    return 0;
  }
  if (!match) return regexec0(reg, line, len, 0, 0, 0);

  int i, rc;

  match[0].rm_so = start;
  match[0].rm_eo = len;
  if ((rc = regexec(reg, line, 10, match, mflags|REG_STARTEND))) return rc;
  for (i = 0; i<10; i++) if (match[i].rm_so != -1) {
    match[i].rm_so -= start;
    match[i].rm_eo -= start;
  }
  return 0;
}

// Extend allocation to include new string, with newline between if newlen<0

static char *extend_string(char **old, char *new, int oldlen, int newlen)
{
  int newline = newlen < 0;
  char *s;

  if (newline) newlen = -newlen;
  s = *old = xrealloc(*old, oldlen+newlen+newline+1);
  if (newline) s[oldlen++] = TT.delim;
  memcpy(s+oldlen, new, newlen);
  s[oldlen+newlen] = 0;

  return s+oldlen+newlen+1;
}

// An empty regex repeats the previous one
// (dialectsh: an empty address regex is -1, so the address is still there:
// 0 means no regex at all)
static void *get_regex(void *command, int offset)
{
  if (offset == NUL_PATTERN) return TT.lastregex = &nul_regex;
  if (offset <= 0) {
    if (!TT.lastregex) error_exit("no previous regex");
    return TT.lastregex;
  }

  return TT.lastregex = offset+(char *)command;
}

// Ordinary operands form one input stream. With -i or -s the caller
// supplies a single open file and no further operands.
struct sed_input {
  FILE *fp;
  char **args;
};

// A $ address needs only one byte of lookahead. Read a full record only
// when starting a cycle or executing N, so q can stop on a live stream.
static int sed_read(struct sed_input *in, int peek)
{
  size_t cap = 0;

  for (;;) {
    if (!in->fp) {
      int fd;

      if (!in->args || !*in->args) return 0;
      if ((fd = openro(*in->args++, O_RDONLY)) < 0) {
        toys.exitval = 2;
        continue;
      }
      in->fp = fd ? xfdopen(fd, "r") : stdin;
    }
    if (peek) {
      int c = getc(in->fp);

      if (c != EOF) {
        ungetc(c, in->fp);
        return 1;
      }
    }
    // Use getdelim at EOF too so a read error still cancels an edit.
    TT.nextlen = getdelim(&TT.nextline, &cap, TT.delim, in->fp);
    if (TT.nextlen > 0) return 1;
    // dialectsh: a read that fails (a directory, EIO) ends sed at once with
    // status 4, as GNU sed's "read error on FILE"
    if (TT.nextlen < 0 && (errno = vp_rderror()) && !FLAG(i)) {
      toys.exitval = 4;
      perror_exit("read error on %s", in->name ? in->name : "-");
    }
    free(TT.nextline);
    TT.nextline = 0;
    if (fileno(in->fp)) fclose(in->fp);
    in->fp = 0;
  }
}

// Apply pattern to line from input file
static void sed_line(struct sed_input *in)
{
  struct append {
    struct append *next, *prev;
    int file;
    char *str;
  } *append = 0;
  char *line = TT.nextline;
  long len = TT.nextlen;
  struct sedcmd *command;
  int eol = 0, tea = 0;

  TT.nextline = 0;
  if (line[len-1] == TT.delim) line[--len] = eol++;
  if (FLAG(tarxform) && len) {
    TT.xftype = line[--len];
    line[len] = 0;
  }
  TT.count++;

  // To prevent N as last command from restarting script, we added 1 to restart
  // so we'd use it here even when NULL. Alas, compilers that think C has
  // references instead of pointers assume ptr-1 can never be NULL (demonstrably
  // untrue) and inappropriately dead code eliminate, so use LP64 math until
  // we get a -fpointers-are-not-references compiler option.
  command = (void *)(TT.restart ? ((unsigned long)TT.restart)-1
    : (unsigned long)TT.pattern);
  TT.restart = 0;

  while (command) {
    char *str, c = command->c;
    // Without an address every line matches before negation.
    int skip = command->not;

    // Have we got a line or regex matching range for this rule?
    if (*command->lmatch || *command->rmatch || command->stepped
        || command->zero) {
      int miss = 0;
      long lm;

      // 0,/re/: active from before the first line to the first line matching
      if (command->zero) {
        if ((command->hit = !command->no_restart)) {
          void *rm = get_regex(command, command->rmatch[1]);

          if (!sed_regexec_at(rm, line, 0, len, 0, 0))
            miss = command->no_restart = 1;
        }

      // In a match that might end?
      } else if (command->hit) {
        if (command->endmul) {
          if (TT.count/command->endmul > command->hit/command->endmul) miss = 1;
        } else if (!(lm = command->lmatch[1])) {
          if (!command->rmatch[1]) command->hit = 0;
          else {
            void *rm = get_regex(command, command->rmatch[1]);

            // regex match end includes matching line, so defer deactivation
            if (!sed_regexec_at(rm, line, 0, len, 0, 0)) miss = 1;
          }
        } else if (lm > 0 && lm < TT.count) command->hit = 0;
      }

      // Start a new match? (dialectsh: also on the line after a range ended,
      // so /re/,+N and /re/,N restart on a later match, as GNU sed does)
      if (!command->zero && !command->hit && !command->no_restart) {
        if (command->stepped) {
          long f = *command->lmatch, st = command->step;

          if (TT.count>=f && (st>0 ? !((TT.count-f)%st) : TT.count==f))
            command->hit = TT.count;
        } else if (!(lm = *command->lmatch)) {
          void *rm = get_regex(command, *command->rmatch);

          if (!sed_regexec_at(rm, line, 0, len, 0, 0))
            command->hit = TT.count;
        } else if (lm > 0 && (command->lmatch[1] || command->rmatch[1]
                              || command->endmul)) {
          // A branch can skip the numeric start. Enter on the first visit
          // within the range, and never start this range a second time.
          if (TT.count >= lm) {
            long end = command->lmatch[1];

            command->no_restart = 1;
            if (TT.count == lm || end <= 0 || TT.count <= end)
              command->hit = TT.count;
          }
        } else if (lm == TT.count
                   || (lm == -1 && (FLAG(tarxform) || !sed_read(in, 1))))
          command->hit = TT.count;

        // (addr,~N ends at the next multiple of N after the start, ~0 at once)
        if (command->endmul) {
          if (command->hit && command->endmul<0) miss = 1;
        } else if (!command->lmatch[1] && !command->rmatch[1]) miss = 1;
      }

      skip = !(command->not^!!command->hit);

      // Include the end line, then close the range before c tests it.
      if (command->hit) {
        long end = command->lmatch[1];

        if (miss || (end > 0 && TT.count >= end)
            || (end == -1 && (FLAG(tarxform) || !sed_read(in, 1)))
            || (end < -1 && TT.count-command->hit >= -(end+2)))
          command->hit = 0;
      }
    }

    if (skip) {
      // Handle skipping curly bracket command group
      if (c == '{') {
        int curly = 1;

        while (curly) {
          command = command->next;
          if (command->c == '{') curly++;
          if (command->c == '}') curly--;
        }
      }
      command = command->next;
      continue;
    }

    // Process command

    if (c=='a' || c=='r') {
      struct append *a = xzalloc(sizeof(struct append));
      if (command->arg1) a->str = command->arg1+(char *)command;
      a->file = c=='r';
      dlist_add_nomalloc((void *)&append, (void *)a);
    } else if (c=='b' || c=='t' || c=='T') {
      int t = tea;

      if (c != 'b') tea = 0;
      if (c=='b' || t^(c=='T')) {
        if (!command->target) break;
        command = command->target;
      }
    } else if (c=='D' && (str = memchr(line, TT.delim, len))) {
      // The record after the delimiter can itself be empty.
      str++;
      len -= str-line;
      memmove(line, str, len+1);
      command = (void *)TT.pattern;
      continue;
    } else if (c=='c' || c=='d' || c=='D') {
      // (dialectsh: an empty c\ or i\ at the end of the script has no text,
      // arg1 0, and writes nothing, as a\ and GNU sed; it wrote what the
      // command's own record began with)
      if (c=='c' && !command->hit && command->arg1) {
        str = command->arg1+(char *)command;
        emit(str, strlen(str), 1);
      }
      free(line);
      line = 0;
      break;
    } else if (c=='g') {
      free(line);
      line = xmemdup(TT.remember, TT.rememberlen+1);
      len = TT.rememberlen;
      eol = TT.hold_eol;
    } else if (c=='G') {
      line = xrealloc(line, len+TT.rememberlen+2);
      line[len++] = TT.delim;
      memcpy(line+len, TT.remember, TT.rememberlen);
      line[len += TT.rememberlen] = 0;
      eol = TT.hold_eol;
    } else if (c=='h') {
      free(TT.remember);
      TT.remember = xmemdup(line, len+1);
      TT.rememberlen = len;
      TT.hold_eol = eol;
    } else if (c=='H') {
      TT.remember = xrealloc(TT.remember, TT.rememberlen+len+2);
      TT.remember[TT.rememberlen++] = TT.delim;
      memcpy(TT.remember+TT.rememberlen, line, len);
      TT.remember[TT.rememberlen += len] = 0;
      TT.hold_eol = eol;
    } else if (c=='i') {
      if (command->arg1) {
        str = command->arg1+(char *)command;
        emit(str, strlen(str), 1);
      }
    } else if (c=='l') {
      // dialectsh: GNU's l: lines of at most N-1 characters and a backslash,
      // an escape never split; N from "l N", else --line-length, else COLS
      // less one, else 70; 0 does not wrap
      char *buf = xmalloc(4*len+3), *cols = getenv("COLS");
      long width = 70, i, off = 0, out = 0, w;

      if (command->lwidth) width = command->lwidth-1;
      else if (FLAG(line_length)) width = TT.line_length;
      else if (cols && atol(cols) > 1) width = atol(cols)-1;
      for (i = 0; i<len; i++) {
        char esc[5];
        int x = stridx("\\\a\b\f\r\t\v\n", line[i]);

        if (x != -1) sprintf(esc, "\\%c", "\\abfrtvn"[x]);
        else if (line[i] >= ' ' && (unsigned char)line[i]<127) sprintf(esc, "%c", line[i]);
        else sprintf(esc, "\\%03o", (unsigned char)line[i]);
        w = strlen(esc);
        if (width > 0 && out+w > width-1) {
          buf[off++] = '\\';
          if (emit(buf, off, 1)) break;
          off = out = 0;
        }
        memcpy(buf+off, esc, w);
        off += w;
        out += w;
      }
      buf[off++] = '$';
      emit(buf, off, 1);
      free(buf);
    } else if (c=='n') {
      // The +1 forces restart processing even when next is null
      TT.restart = (void *)(((unsigned long)command->next)+1);

      break;
    } else if (c=='N') {
      if (!FLAG(tarxform) && sed_read(in, 0)) {
        // The +1 forces restart processing even when  next is null
        TT.restart = (void *)(((unsigned long)command->next)+1);
        extend_string(&line, TT.nextline, len, -TT.nextlen);
        free(TT.nextline);
        TT.nextline = line;
        TT.nextlen += len + 1;
        line = 0;
      }

      // Pending append goes out right after N
      goto done;
    } else if (c=='p' || c=='P') {
      char *l = (c=='P') ? memchr(line, TT.delim, len) : 0;

      if (emit(line, l ? l-line : len, l || eol)) break;
    } else if (c=='q' || c=='Q') {
      TT.quit = 1;
      if (!toys.exitval && command->arg1)
        toys.exitval = atoi(command->arg1+(char *)command);
      if (c=='Q') {
        free(line);
        line = 0;
        llist_traverse(append, free);
        append = 0;
      }

      break;
    } else if (c=='s') {
      char *rline = line, *new = command->arg2 + (char *)command, *l2 = 0;
      regmatch_t *match = (void *)toybuf;
      regex_t *reg = get_regex(command, command->arg1);
      int mflags = 0, count = 0, zmatch = 1, bonk = 0, off, cmode, cone;
      size_t l2used = 0, l2l = len, l2old = 0, mlen, newlen;

      // Skip suppressed --tarxform types
      if (TT.xftype && (command->sflags & (SFLAG_R<<stridx("rsh", TT.xftype))));

      // Loop finding match in remaining line (up to remaining len)
      else while (!sed_regexec_at(reg, line, rline-line, len, match, mflags)) {
        mlen = match[0].rm_eo-match[0].rm_so;

        // xform matches ending in / aren't allowed to match entire line
        if ((command->sflags & SFLAG_slash) && mlen==len) {
          while (len && ++bonk && line[--len]=='/');
          continue;
        }

        mflags = REG_NOTBOL;

        // Zero length matches don't count immediately after a previous match
        if (!mlen && !match[0].rm_so && !zmatch) {
          if (rline-line == len) break;
          if (l2) l2[l2used] = *rline;
          rline++;
          l2used++;
          zmatch++;
          continue;
        } else zmatch = 0;

        // If we're replacing only a specific match, skip if this isn't it
        // (dialectsh: with g, the Nth match and every later one, as GNU)
        off = command->sflags>>SFLAG_N;
        if (off && ++count < off) {
          l2used += match[0].rm_eo;
          rline += match[0].rm_eo;

          continue;
        }
        // The fact getline() can allocate unbounded amounts of memory is
        // a bigger issue, but while we're here check for integer overflow
        if (match[0].rm_eo > INT_MAX) perror_exit(0);

        // newlen = strlen(new) but with \1 and & and printf escapes
        for (off = newlen = 0; new[off]; off++) {
          int cc = -1;

          if (new[off] == '&') cc = 0;
          else if (new[off] == '\\') cc = new[++off] - '0';
          if (cc < 0 || cc > 9) {
            newlen++;
            continue;
          }
          newlen += match[cc].rm_eo-match[cc].rm_so;
        }

        // Copy changed data to new string

        // Adjust allocation size of new string, copy data we know we'll keep
        l2l += newlen-mlen;
        if ((mlen = l2l|0xfff) > l2old) {
          l2 = xrealloc(l2, ++mlen);
          if (l2used && !l2old) memcpy(l2, rline-l2used, l2used);
          l2old = mlen;
        }
        if (match[0].rm_so) {
          memcpy(l2+l2used, rline, match[0].rm_so);
          l2used += match[0].rm_so;
        }

        // copy in new replacement text
        // (dialectsh: \U \L \u \l \E change the case of what follows and
        // \xHH is a byte. Account for changes in UTF-8 width as we copy.)
        for (off = mlen = 0, cmode = cone = 0; new[off]; off++) {
          int cc = 0, ll = 1;
          char byte, *src = &byte;

          if (new[off] == '\\') {
            cc = new[++off] - '0';
            if (cc<0 || cc>9) {
              if (strchr("ULE", new[off])) {
                cmode = new[off] == 'E' ? 0 : new[off];
                cone = 0;

                continue;
              } else if (strchr("ul", new[off])) {
                cone = new[off];

                continue;
              } else if (new[off] == 'x' && isxdigit(new[off+1])) {
                int x = 0, i;

                for (i = 0; i < 2 && isxdigit(new[off+1]); i++)
                  x = 16*x+(isdigit(new[++off]) ? new[off]-'0'
                    : (new[off]|32)-'a'+10);
                byte = x;
              } else if (!(byte = unescape(new[off]))) byte = new[off];
              cc = -1;
            } else if (cc > reg->re_nsub) error_exit("no s//\\%d/", cc);
          } else if (new[off] != '&') {
            src = new+off;
            ll = strcspn(src, "\\&");
            off += ll-1;
            cc = -1;
          }

          if (cc >= 0) {
            if (match[cc].rm_so == -1) continue;
            src = rline+match[cc].rm_so;
            ll = match[cc].rm_eo-match[cc].rm_so;
          }
          while (ll && (cone || cmode)) {
            unsigned wc;
            int upper = cone ? cone == 'u' : cmode == 'U';
            int n = (*src&128) && MB_CUR_MAX > 1 ? utf8towc(&wc, src, ll) : 0;

            if (n > 0) {
              char buf[4];
              int m = wctoutf8(buf, upper ? towupper(wc) : towlower(wc));

              l2l += m-n;
              if (l2l >= l2old) l2 = xrealloc(l2, l2old = (l2l|0xfff)+1);
              memcpy(l2+l2used+mlen, buf, m);
              mlen += m;
            } else {
              n = 1;
              l2[l2used+mlen++] = upper ? toupper(*src) : tolower(*src);
            }
            cone = 0;
            src += n;
            ll -= n;
          }
          memcpy(l2+l2used+mlen, src, ll);
          mlen += ll;
        }
        l2used += mlen;
        rline += match[0].rm_eo;

        if (!(command->sflags & SFLAG_g)) break;
      }
      len += bonk;

      // If we made any changes, finish off l2 and swap it for line
      if (l2) {
        // grab trailing unmatched data and null terminator, swap with original
        mlen = len-(rline-line);
        memcpy(l2+l2used, rline, mlen+1);
        len = l2used + mlen;
        free(line);
        line = l2;

        if (command->sflags & SFLAG_p) emit(line, len, eol);

        tea = 1;
        if (command->w) goto writenow;
      }
    } else if (c=='w') {
      int fd, noeol;
      char *name;

writenow:
      if (FLAG(tarxform)) error_exit("tilt");

      // Swap out emit() context
      fd = TT.fdout;
      noeol = TT.noeol;

      // We save filehandle and newline status before filename
      name = command->w + (char *)command;
      memcpy(&TT.fdout, name, 4);
      name += 4;
      TT.noeol = *(name++);

      // write, then save/restore context
      if (emit(line, len, eol))
        perror_exit("w '%s'", name);
      *(--name) = TT.noeol;
      TT.noeol = noeol;
      TT.fdout = fd;
    } else if (c=='x') {
      long swap = TT.rememberlen;

      str = TT.remember;
      TT.remember = line;
      line = str;
      TT.rememberlen = len;
      len = swap;
      swap = TT.hold_eol;
      TT.hold_eol = eol;
      eol = swap;
    } else if (c=='y') {
      char *from, *to = (char *)command;
      int i, j;

      from = to+command->arg1;
      to += command->arg2;

      // A single offset points to a table of character pairs.
      if (!command->arg2) line = sed_yutf8((void *)from, line, &len);
      else for (i = 0; i < len; i++) {
        j = stridx(from, line[i]);
        if (j != -1) line[i] = to[j];
      }
    } else if (c=='=') {
      sprintf(toybuf, "%ld", TT.count);
      if (emit(toybuf, strlen(toybuf), 1)) break;
    }

    command = command->next;
  }

done:
  if (line && !FLAG(n)) emit(line, len, eol);

  // TODO: should "sed -z ax" use \n instead of NUL?
  if (dlist_terminate(append)) while (append) {
    struct append *a = append->next;

    if (append->file) {
      int fd = open(append->str, O_RDONLY);

      // Force newline if noeol pending
      if (fd != -1) {
        if (TT.noeol) xwrite(TT.fdout, &TT.delim, 1);
        TT.noeol = 0;
        xsendfile(fd, TT.fdout);
        close(fd);
      }
    } else if (append->str) emit(append->str, strlen(append->str), 1);
    else emit(line, 0, 0);
    free(append);
    append = a;
  }
  free(line);

  if (TT.tarxlen) {
    dprintf(TT.fdout, "%08x", --TT.tarxlen);
    writeall(TT.fdout, TT.tarxform, TT.tarxlen);
    TT.tarxlen = 0;
  }
}

static void sed_stream(FILE *fp, char **args)
{
  struct sed_input in = {fp, args};

  while (!TT.quit && (TT.nextline || sed_read(&in, 0))) sed_line(&in);
  if (in.fp) {
    // Return buffered bytes to a subsequent reader of seekable stdin.
    if (!fileno(in.fp)) fflush(in.fp);
    else fclose(in.fp);
  }
}

// dialectsh: close the files of the w commands, status 4 as GNU sed when that
// fails: some file systems tell a failed write only then
static void sed_closew(void)
{
  struct sedcmd *cmd;
  int fd;

  for (cmd = (void *)TT.pattern; cmd; cmd = cmd->next) {
    if (!cmd->w) continue;
    memcpy(&fd, cmd->w+(char *)cmd, 4);
    if (fd > 2 && close(fd)) {
      toys.exitval = 4;
      perror_exit("couldn't close %s", cmd->w+5+(char *)cmd);
    }
  }
}

// Callback called on each separate input file
static void do_sed_file(int fd, char *name)
{
  char *tmp, *s;

  // (dialectsh: a file that cannot be opened is status 2, as GNU sed; told already by loopfiles)
  if (fd < 0) {
    toys.exitval = 2;
    return;
  }
  if (FLAG(i)) {
    struct stat st;

    if (!fd) return error_msg("-i on stdin");
    if (fstat(fd, &st) || !S_ISREG(st.st_mode)) {
      toys.exitval = 4;
      error_exit("cannot edit %s: regular file required", name);
    }
    // dialectsh: the file is renamed over the backup name, so a policy is
    // asked about writing that name first, before any copy (core/vp.c)
    if (TT.i && *TT.i) {
      s = xmprintf("%s%s", name, TT.i);
      if (vp_askreplace(s)) perror_exit("%s", s);
      free(s);
    }
    TT.fdout = copy_tempfile(fd, name, &tmp);
    sed_tmp = tmp;
  }
  if (FLAG(i) || FLAG(s)) {
    struct sedcmd *command;

    TT.count = 0;
    TT.restart = 0;
    TT.rememberlen = 0;
    TT.hold_eol = 1;
    *TT.remember = 0;
    for (command = (void *)TT.pattern; command; command = command->next)
      command->hit = command->no_restart = 0;
  }
  sed_stream(fd ? xfdopen(fd, "r") : stdin, 0);
  if (FLAG(i)) {
    // dialectsh: a failed read (EIO) is not the end of the file: the
    // original stays, the partial copy goes
    if ((errno = vp_rderror())) {
      int e = errno;

      sed_tmp = 0;
      delete_tempfile(-1, TT.fdout, &tmp);
      TT.fdout = 1;
      errno = e;
      toys.exitval = 4;
      perror_exit("read error on %s", name);
    }
    if (TT.i && *TT.i) {
      xrename(name, s = xmprintf("%s%s", name, TT.i));
      free(s);
    }
    sed_tmp = 0;
    replace_tempfile(-1, TT.fdout, &tmp);
    TT.fdout = 1;
    TT.noeol = 0;
  }
  // Finish the active in-place edit before stopping the file loop.
  if (TT.quit) {
    sed_closew();
    xexit();
  }
  if (FLAG(i) || FLAG(s)) {
    TT.nextline = 0;
    TT.nextlen = 0;
  }
}

// Copy chunk of string between two delimiters, converting printf escapes.
// returns processed copy of string (0 if error), *pstr advances to next
// unused char. if delim (or *delim) is 0 uses/saves starting char as delimiter
// A regex offset also records a standalone NUL. The y strings have no offset.
static char *unescape_delimited_string(char **pstr, char *delim, int *offset)
{
  char *to, *from, mode = 0, d;

  // Grab leading delimiter (if necessary), allocate space for new string
  from = *pstr;
  if (!delim || !*delim) {
    if (!(d = *(from++))) return 0;
    if (d == '\\') d = *(from++);
    if (!d || d == '\\') return 0;
    if (delim) *delim = d;
  } else d = *delim;
  to = delim = xmalloc(strlen(*pstr)+1);

  while (mode || *from != d) {
    if (!*from) return 0;

    // delimiter in regex character range doesn't count
    // dialectsh: not in a y string (no offset), where [ is an ordinary char
    if (*from == '[' && offset) {
      if (!mode) {
        mode = ']';
        if (from[1]=='-' || from[1]==']') *(to++) = *(from++);
      } else if (mode == ']' && from[1] && strchr(".=:", from[1])) {
        *(to++) = *(from++);
        mode = *from;
      }
    } else if (*from == mode) {
      if (mode == ']') mode = 0;
      else {
        *(to++) = *(from++);
        if (!*from) return 0;
        mode = ']';
      }
    // Length 1 range (X-X with same X) is "undefined" and makes regcomp err,
    // but the perl build does it, so we need to filter it out.
    } else if (mode && *from == '-' && from[-1] == from[1]) {
      from+=2;
      continue;
    } else if (*from == '\\') {
      if (!from[1]) return 0;

      // Check escaped end delimiter before printf style escapes.
      if (from[1] == d) from++;
      else if (from[1]=='\\') *(to++) = *(from++);
      else if (from[1] == 'x' && isxdigit(from[2]) && (offset ||
          strtol((char []){from[2], isxdigit(from[3]) ? from[3] : 0, 0}, 0, 16))) {
        int x = 0, i;

        for (from += 2, i = 0; i < 2 && isxdigit(*from); i++, from++)
          x = 16*x+(isdigit(*from) ? *from-'0' : (*from|32)-'a'+10);
        if (!x) {
          if (to != delim || *from != d)
            error_exit("use \\x00 as the whole regular expression");
          *offset = NUL_PATTERN;
        }
        *(to++) = x;

        continue;
      } else {
        char c = unescape(from[1]);

        if (c) {
          *(to++) = c;
          from+=2;
          continue;
        } else if (!mode) *(to++) = *(from++);
      }
    }
    *(to++) = *(from++);
  }
  *to = 0;
  *pstr = from+1;

  return delim;
}

// Translate pattern strings into command structures. Each command structure
// is a single allocation (which requires some math and remalloc at times).
static void parse_pattern(char **pline, long len)
{
  struct sedcmd *command = (void *)TT.pattern;
  char *line, *reg, c, *errstart;
  int i;

  line = errstart = pline ? *pline : "";
  if (pline && !TT.script_started) {
    TT.script_started = 1;
    if (line[0] == '#' && line[1] == 'n') toys.optflags |= FLAG_n;
  }
  if (!FLAG(tarxform) && len && line[len-1]=='\n') line[--len] = 0;

  // Append this line to previous multiline command? (hit indicates type.)
  // During parsing "hit" stores data about line continuations, but in
  // sed_line() it means the match range attached to this command
  // is active, so processing the continuation must zero it again.
  if (command && command->prev->hit) {
    // Remove half-finished entry from list so remalloc() doesn't confuse it
    TT.pattern = TT.pattern->prev;
    command = dlist_pop(&TT.pattern);
    c = command->c;
    reg = (char *)command;
    reg += command->arg1 + strlen(reg + command->arg1);

    // The substitution delimiter fits in one byte. Larger values resume text.
    if (command->hit < 256) goto resume_s;
    else goto resume_a;
  }

  // Loop through commands in this line.

  command = 0;
  for (;;) {
    if (command) dlist_add_nomalloc(&TT.pattern, (void *)command);

    // Tar separates transforms with one semicolon and permits no padding.
    if (FLAG(tarxform)) {
      if (*line && line != *pline) {
        if (*line != ';') goto error;
        line++;
      }
    } else for (;;) {
      while (isspace(*line) || *line == ';') line++;
      if (*line == '#') while (*line && *line != '\n') line++;
      else break;
    }
    if (!*line) return;

    if (FLAG(tarxform) && strstart(&line, "flags=")) {
      command = 0;
      TT.xflags = 7;
      while (0<=(i = stridx("rRsShH", *line))) {
        if (i&1) TT.xflags |= 1<<(i>>1);
        else TT.xflags &= ~(1<<(i>>1));
        line++;
      }
      continue;
    }

    if (FLAG(tarxform) && *line!='s') goto error;
    // Start by writing data into toybuf.

    errstart = line;
    memset(toybuf, 0, sizeof(struct sedcmd));
    command = (void *)toybuf;
    reg = toybuf + sizeof(struct sedcmd);

    // Parse address range (if any)
    for (i = 0; i < 2; i++) {
      if (i) {
        if (*line != ',') break;
        line++;
      }

      if (i && *line == '+' && isdigit(line[1])) {
        line++;
        command->lmatch[i] = -2-strtol(line, &line, 10);
      } else if (i && *line == '~' && isdigit(line[1])) {
        line++;
        if (!(command->endmul = strtol(line, &line, 10))) command->endmul = -1;
      } else if (isdigit(*line)) {
        command->lmatch[i] = strtol(line, &line, 10);
        if (!i && *line == '~' && isdigit(line[1])) {
          line++;
          command->step = strtol(line, &line, 10);
          command->stepped = 1;
          if (!*command->lmatch && !command->step) goto error;
        } else if (!i && !*command->lmatch) {
          char *s = line;

          // 0 is only the start of 0,/re/
          if (*s++ != ',' || (*s != '/' && *s != '\\'))
            script_error(line-*pline+!!*line, "invalid usage of line address 0");
          command->zero = 1;
        }
      }
      else if (*line == '$') {
        command->lmatch[i] = -1;
        line++;
      } else if (*line == '/' || *line == '\\') {
        char *s = line;

        if (!(s = unescape_delimited_string(&line, 0, &command->rmatch[i])))
          script_error(len, "unterminated address regex");
        if (!*s && !command->rmatch[i]) command->rmatch[i] = -1;
        else if (*s) {
          int flags = REG_EXTENDED*FLAG(r);

          // (dialectsh: GNU's /re/I and /re/M)
          for (; !FLAG(posix) && (*line == 'I' || *line == 'M'); line++)
            flags |= *line == 'I' ? REG_ICASE : REG_NEWLINE;
          sed_regcomp((void *)reg, s, flags, line-*pline);
          command->rmatch[i] = reg-toybuf;
          reg += sizeof(regex_t);
        }
        free(s);
      } else if (i || *line == ',')
        script_error(line-*pline+(*line == ','), "unexpected `,'");
      else break;
    }

    if (command->zero && !command->rmatch[1]) goto error;
    while (isspace(*line)) line++;
    // (dialectsh: GNU sed's messages and positions for a bad command)
    if (!*line) script_error(line-*pline, "missing command");

    if (*line == '!') {
      command->not = 1;
      line++;
    }
    while (isspace(*line)) line++;
    if (!*line) script_error(line-*pline, "missing command");

    c = command->c = *(line++);
    if (c == '}' && i && !TT.nextlen) script_error(line-*pline, "unexpected `}'");
    if (c == '}' && i) script_error(line-*pline, "`}' doesn't want any addresses");
    if (c == ':' && i) script_error(line-*pline, ": doesn't want any addresses");
    // (GNU: a, i, r and = take two addresses too)
    if (strchr("qQ", c) && i>1)
      script_error(line-*pline, "command only uses one address");

    // Allocate memory and copy out of toybuf now that we know how big it is
    command = xmemdup(toybuf, reg-toybuf);
    reg = (reg-toybuf) + (char *)command;

    // Parse arguments by command type
    if (c == '{') TT.nextlen++;
    else if (c == '}') {
      if (!TT.nextlen--) script_error(line-*pline, "unexpected `}'");
    } else if (c == 's') {
      char *end, delim = 0;
      int flags;

      // s/pattern/replacement/flags

      // line continuations use arg1 (back at the start of the function),
      // so let's fill out arg2 first (since the regex part can't be multiple
      // lines) and swap them back later.

      // get pattern (just record, we parse it later)
      command->arg2 = reg - (char *)command;
      if (!(TT.remember = unescape_delimited_string(&line, &delim,
                                                    &command->arg2))) goto error;

      reg += sizeof(regex_t);
      command->arg1 = reg-(char *)command;
      command->hit = delim;
resume_s:
      // get replacement - don't replace escapes yet because \1 and \& need
      // processing later, after we replace \\ with \ we can't tell \\1 from \1
      end = line;
      while (*end != command->hit) {
        if (!*end) goto error;
        if (*end++ == '\\') {
          if (!*end || *end == '\n') {
            end[-1] = '\n';
            break;
          }
          end++;
        }
      }

      reg = extend_string((void *)&command, line, reg-(char *)command,end-line);
      line = end;
      // line continuation? (note: '\n' can't be a valid delim).
      if (*line == command->hit) command->hit = 0;
      else {
        if (!*line) continue;
        reg--;
        line++;
        goto resume_s;
      }

      // swap arg1/arg2 so they're back in order arguments occur.
      i = command->arg1;
      command->arg1 = command->arg2;
      command->arg2 = i;
      command->sflags = TT.xflags*SFLAG_R;

      // get flags
      for (line++; *line; line++) {
        long l;

        if (FLAG(tarxform) && (isspace(*line) || strchr("#pIw", *line))) goto error;
        if (isspace(*line) && *line != '\n') continue;
        if (0 <= (l = stridx("igpx", *line))) {
          if ((l == 1 || l == 2) && (command->sflags & 1<<l))
            script_error(line-*pline+1, xmprintf("multiple `%c' options to `s' command", *line));
          command->sflags |= 1<<l;
        }
        else if (*line == 'I') command->sflags |= 1<<0;
        else if (!FLAG(posix) && (*line == 'M' || *line == 'm')) command->sflags |= SFLAG_M;
        else if (FLAG(tarxform) && 0 <= (l = stridx("RSH", *line)))
          command->sflags |= SFLAG_R<<l;
        // Given that the default is rsh all enabled... why do these exist?
        else if (FLAG(tarxform) && 0 <= (l = stridx("rsh", *line)))
          command->sflags &= ~(SFLAG_R<<l);
        // (dialectsh: occurrence 0 is an error, as GNU)
        else if (!(command->sflags>>SFLAG_N) && *line == '0')
          script_error(line-*pline+1, "number option to `s' command may not be zero");
        else if ((command->sflags>>SFLAG_N) && isdigit(*line))
          script_error(line-*pline+1, "multiple number options to `s' command");
        else if (!(command->sflags>>SFLAG_N) && isdigit(*line) && 0<(l = strtol(line, &line, 10))) {
          command->sflags |= l << SFLAG_N;
          line--;
        } else break;
      }
      flags = (FLAG(r) || (command->sflags & SFLAG_x)) ? REG_EXTENDED : 0;
      if (command->sflags & SFLAG_i) flags |= REG_ICASE;
      if (command->sflags & SFLAG_M) flags |= REG_NEWLINE;

      // We deferred actually parsing the regex until we had the s///i flag
      // allocating the space was done by extend_string() above
      if (!*TT.remember && (!FLAG(tarxform) || command->arg1==NUL_PATTERN)) {
        if (command->arg1 != NUL_PATTERN) command->arg1 = 0;
      } else {
        sed_regcomp((void *)(command->arg1+(char *)command), TT.remember, flags,
          line-*pline);
        if (FLAG(tarxform) && *TT.remember && TT.remember[strlen(TT.remember)-1]=='/')
          command->sflags |= SFLAG_slash;
      }
      // Only a reused regex needs to wait for execution to check its groups.
      if (command->arg1) {
        regex_t *re = command->arg1 == NUL_PATTERN ? &nul_regex
          : (void *)((char *)command+command->arg1);
        char *p = (char *)command+command->arg2;

        for (; *p; p++) if (*p=='\\' && p[1]) {
          p++;
          if (isdigit(*p)) {
            // Tar reads the entire decimal number. The substitution engine
            // has slots for the full match and groups one through nine.
            if (FLAG(tarxform) && isdigit(p[1]))
              error_exit("use single-digit transform backreferences");
            if (*p-'0'>re->re_nsub) script_error(line-*pline,
              xmprintf("invalid reference \\%c on `s' command's RHS", *p));
          }
        }
      }
      free(TT.remember);
      TT.remember = 0;
      if (*line == 'w') {
        line++;
        goto writenow;
      }
    } else if (c == 'w') {
      int fd;
      char *cc;

      // Since s/// uses arg1 and arg2, and w needs a persistent filehandle and
      // eol status, and to retain the filename for error messages, we'd need
      // to go up to arg5 just for this. Compromise: dynamically allocate the
      // filehandle and eol status.

writenow:
      while (isspace(*line) && *line != '\n') line++;
      for (cc = line; *cc && *cc != '\n'; cc++)
        if (*cc == '\\' && cc[1] == ';') break;
      if (cc == line) script_error(line-*pline, "missing filename in r/R/w/W commands");

      command->w = reg - (char *)command;
      command = xrealloc(command, command->w+(cc-line)+6);
      reg = command->w + (char *)command;
      memcpy(reg+5, line, cc-line);
      reg[5+(cc-line)] = 0;
      // dialectsh: /dev/stdout and /dev/stderr are the existing fds 1 and 2
      // (GNU sed), not reopened and truncated
      if (!strcmp(reg+5, "/dev/stdout")) fd = 1;
      else if (!strcmp(reg+5, "/dev/stderr")) fd = 2;
      else fd = xcreate(reg+5, O_WRONLY|O_CREAT|O_TRUNC|O_APPEND, 0644);
      memcpy(reg, &fd, 4);
      reg[4] = 0;
      line = cc + (*cc == '\\' ? 2 : 0);
    } else if (c == 'y') {
      char *from, *to, delim = 0;
      size_t n, m, j, k;

      if (!(from = sed_ystring(unescape_delimited_string(&line, &delim, 0)))
          || !(to = sed_ystring(unescape_delimited_string(&line, &delim, 0))))
        script_error(len, "unterminated `y' command");
      command->arg1 = reg-(char *)command;
      n = strlen(from);
      m = strlen(to);
      // Keep the byte path for single-byte locales and ASCII tables.
      for (k = 0; k < n && k < m && !((from[k]|to[k])&128); k++);
      if (k < n && k < m && MB_CUR_MAX > 1) {
        struct ypair *p;

        command = xrealloc(command, command->arg1 + (n+1)*sizeof(*p));
        p = (void *)((char *)command + command->arg1);
        for (k = j = 0; k < n && j < m; p++) {
          p->in = ywidth(from+k, n-k);
          p->out = ywidth(to+j, m-j);
          memcpy(p->from, from+k, p->in);
          memcpy(p->to, to+j, p->out);
          k += p->in;
          j += p->out;
        }
        if (k != n || j != m) goto ylength;
        p->in = 0;
      } else {
        if (n != m) {
ylength:
          script_error(line-*pline, "strings for `y' command are different lengths");
        }
        reg = extend_string((void *)&command, from, command->arg1, n);
        command->arg2 = reg-(char *)command;
        reg = extend_string((void *)&command, to, command->arg2, m);
      }
      free(from);
      free(to);
    } else if (strchr("abcirtTqQw:", c)) {
      int end, continuation;

      // trim leading spaces
      while (isspace(*line) && *line != '\n') line++;
      // (dialectsh: in GNU's one-line form a\TEXT that backslash only starts
      // the text: a\\t is a TAB, a\  x keeps its spaces)
      if (strchr("aci", c) && *line == '\\' && line[1] && line[1] != '\n')
        line++;

resume_a:
      // btTqQ: end with space or semicolon, aicrw continue to newline.
      if (!(end = strcspn(line, strchr(":btTqQ", c) ? "}; \t\r\n\v\f" : "\n"))){
        // Argument's optional for btTqQ
        if (strchr("btTqQ", c)) continue;
        else if (!command->arg1) {
          if (strchr("aci", c))
            script_error(line-*pline, "expected \\ after `a', `c' or `i'");
          if (c == ':') script_error(line-*pline, "\":\" lacks a label");
          script_error(line-*pline, "missing filename in r/R/w/W commands");
        }
      }
      // Error checking: qQ can only have digits after them
      if (c=='q' || c=='Q') {
        for (i = 0; i<end && isdigit(line[i]); i++);
        if (i != end)
          script_error(line-*pline+i+1, "extra characters after command");
      }

      // Extend allocation to include new string. We use offsets instead of
      // pointers so realloc() moving stuff doesn't break things. Ok to write
      // \n over NUL terminator because call to extend_string() adds it back.
      if (!command->arg1) command->arg1 = reg - (char*)command;
      else if (command->hit == 257) *(reg++) = '\n';
      else if (!pline) {
        command->arg1 = command->hit = 0;
        continue;
      }
      // A lone initial backslash introduces the text (256). Later
      // continuations separate text lines (257), including empty ones.
      continuation = command->hit || end > 1 ? 257 : 256;
      command->hit = 0;
      reg = extend_string((void *)&command, line, reg - (char *)command, end);

      // Recopy data to remove escape sequences and handle line continuation.
      if (strchr("aci", c)) {
        reg -= end+1;
        for (i = end; i; i--) {
          if ((*reg++ = *line++)=='\\') {

            // escape at end of line: resume if -e escaped literal newline,
            // else request callback and resume with next line
            if (!--i) {
              *--reg = 0;
              command->hit = continuation;
              if (*line) {
                line++;
                goto resume_a;
              }
              break;
            }
            if (!(reg[-1] = unescape(*line))) reg[-1] = *line;
            line++;
          }
        }
        *reg = 0;
      } else line += end;

    // (dialectsh: GNU's v [VERSION] does nothing, unless it asks for a newer
    // sed than the 4.9 this one follows)
    } else if (c == 'v' && !FLAG(posix)) {
      char *end;
      long major, minor = 0;

      while (isspace(*line) && *line != '\n') line++;
      if (isdigit(*line)) {
        major = strtol(line, &end, 10);
        if (*end == '.') minor = strtol(end+1, &end, 10);
        if (*end == '.') strtol(end+1, &end, 10);
        line = end;
        if (major > 4 || (major == 4 && minor > 9))
          script_error(line-*pline, "expected newer version of sed");
      }
    // (dialectsh: GNU's l takes a line length, l 0 does not wrap)
    } else if (c == 'l' && !FLAG(posix)) {
      while (isspace(*line) && *line != '\n') line++;
      if (isdigit(*line)) command->lwidth = 1+strtol(line, &line, 10);

    // Commands that take no arguments
    } else if (!strchr("dDgGhHlnNpPx=", c)) break;

    // A following command needs a separator, including after s/// flags.
    // Text, label and filename arguments have their own terminators.
    if (!FLAG(tarxform) && !command->w && !strchr("{:abcirtT", c)) {
      while (isspace(*line) && *line != '\n') line++;
      if (*line && !strchr(";\n#}", *line)) goto error;
    }
  }

error:
  // the place and the character there; at the end of the text, that it ended too early (no NUL byte printed)
  if (*line) error_exit("bad pattern '%s' at char %ld ('%c')", errstart, line-errstart+1L, *line);
  error_exit("bad pattern '%s': it ends too early (an unterminated command?)", errstart);
}

// Is the pointer "find" within the string "range".
static int instr(char *find, char *range)
{
  return find>=range && range+strlen(range)>=find;
}

void sed_main(void)
{
  char **args = toys.optargs, **aa;
  struct sedcmd *cmd;

  if (FLAG(version)) {
    xputs("sed (dialectsh) " DSH_VERSION);
    return;
  }
  if (FLAG(help)) {
    xputs("Usage: sed [OPTION]... SCRIPT [FILE]...\n"
      "Edit input with SCRIPT, reading stdin when no FILE is given.\n"
      "  -n, --quiet, --silent  Print only on request (also set by a leading #n)\n"
      "  -e, --expression=SCRIPT  Add editing commands\n"
      "  -f, --file=FILE  Read editing commands from FILE\n"
      "  -i[SUFFIX], --in-place[=SUFFIX]  Replace regular files, optionally keeping backups\n"
      "  -E, -r, --regexp-extended  Use extended regular expressions\n"
      "  -s, --separate  Process each input file separately\n"
      "  -z, --null-data  Use NUL as the line separator\n"
      "  --help  Show this help\n"
      "  --version  Show the version\n"
      "Use \\x00 as the whole regular expression to match a NUL byte.");
    return;
  }
  if (FLAG(tarxform)) toys.optflags |= FLAG_z;
  if (!FLAG(z)) TT.delim = '\n';

  // Parse pattern into commands.

  // If no -e or -f, first argument is the pattern.
  if (!TT.e && !TT.f) {
    if (!*toys.optargs) error_exit("no pattern");
    (TT.e = xzalloc(sizeof(struct arg_list)))->arg = *(args++);
  }

  // -e and -f care about order, so use argv[] to recreate original order
  for (aa = toys.argv+1; *aa; aa++) {
    if (TT.e && instr(TT.e->arg, *aa)) {
      parse_pattern(&TT.e->arg, strlen(TT.e->arg));
      free(llist_pop(&TT.e));
    }
    if (TT.f && instr(TT.f->arg, *aa)) {
      do_lines(xopenro(TT.f->arg), TT.delim, parse_pattern);
      // Even an empty file consumes the first script's opportunity for #n.
      TT.script_started = 1;
      free(llist_pop(&TT.f));
    }
  }
  parse_pattern(0, 0);
  dlist_terminate(TT.pattern);
  if (TT.nextlen) error_exit("-e expression #1, char 0: unmatched `{'");

  // Resolve even unreachable branches before editing the first file.
  for (cmd = (void *)TT.pattern; cmd; cmd = cmd->next) {
    if (strchr("btT", cmd->c) && cmd->arg1) {
      char *label = (char *)cmd + cmd->arg1;
      struct sedcmd *p;

      for (p = (void *)TT.pattern; p; p = p->next)
        if (p->c == ':' && !strcmp((char *)p + p->arg1, label)) break;
      if (!p) {
        toys.exitval = 4;
        error_exit("no :%s", label);
      }
      cmd->target = p;
    }
  }

  TT.fdout = 1;
  TT.hold_eol = 1;
  TT.remember = xstrdup("");

  if (FLAG(i) || FLAG(s))
    loopfiles_rw(args, O_RDONLY|WARN_ONLY|LOOPFILES_ANYWAY, 0, do_sed_file);
  else sed_stream(*args ? 0 : stdin, args);
  sed_closew();
}
