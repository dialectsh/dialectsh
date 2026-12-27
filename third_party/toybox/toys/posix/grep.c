/* grep.c - show lines matching regular expressions
 *
 * Copyright 2013 CE Strake <strake888 at gmail.com>
 *
 * See http://pubs.opengroup.org/onlinepubs/9699919799/utilities/grep.html
 *
 * Posix doesn't even specify -r: too many deviations to document.

USE_GREP(NEWTOY(grep, "(label):(line-buffered)(color):;(exclude-dir)*S(exclude)*M(include)*ZzEFHIab(byte-offset)h(no-filename)ino(only-matching)rRsvwc(count)L(files-without-match)l(files-with-matches)q(quiet)(silent)e(regexp)*f(file)*C#B#A#m#x[!EF][-Ll][-Hh]", TOYFLAG_BIN|TOYFLAG_ARGFAIL(2)|TOYFLAG_LINEBUF|TOYFLAG_AUTOCONF))
USE_EGREP(OLDTOY(egrep, grep, TOYFLAG_BIN|TOYFLAG_ARGFAIL(2)|TOYFLAG_LINEBUF|TOYFLAG_AUTOCONF))
USE_FGREP(OLDTOY(fgrep, grep, TOYFLAG_BIN|TOYFLAG_ARGFAIL(2)|TOYFLAG_LINEBUF|TOYFLAG_AUTOCONF))

config GREP
  bool "grep"
  default y
  help
    usage: grep [-abcEFHhIiLlnoqrsvwxZz] [-ABC NUM] [-m MAX] [-e REGEX]... [-MS PATTERN]... [-f REGFILE]... [FILE]...

    Show lines matching regular expressions. If no -e, first argument is
    regular expression to match. With no files (or "-" filename) read stdin.
    Returns 0 if matched, 1 if no match found, 2 for command errors.

    -e  Regex(es) to match.       -f  File(s) of regexes to match (1 per line).

    file search:
    -r  Recurse into subdirs     -R  Recurse following symlinks
    -M  Match files (--include)  -S  Skip files (--exclude)
    -I  Ignore binary files      --exclude-dir=PATTERN  Skip directories

    match type:
    -A  Show NUM lines after     -B  Show NUM lines before match
    -C  NUM lines context (A+B)  -E  extended regex syntax
    -F  fixed (literal match)    -a  always text (not binary)
    -i  case insensitive         -m  match MAX many lines
    -v  invert match             -w  whole word (implies -E)
    -x  whole line               -z  input NUL terminated

    display modes: (default: matched line)
    -L  filenames with no match  -Z  output is NUL terminated
    -c  count of matching lines  -l  filenames with a match
    -o  only matching part       -q  quiet (errors only)
    -s  silent (no error msg)

    output prefix (default: filename if checking more than 1 file)
    -H  force filename           -b  byte offset of match
    -h  hide filename            -n  line number of match
    --label=NAME  NAME for standard input in the output

config EGREP
  bool
  default y
  depends on GREP

config FGREP
  bool
  default y
  depends on GREP
*/

#define FOR_grep
#include "toys.h"

GLOBALS(
  long m, A, B, C;
  struct arg_list *f, *e, *M, *S, *exclude_dir;
  char *color, *label;

  char *purple, *cyan, *red, *green, *grey;
  struct double_list *reg;
  int found, tried, delim;
  struct arg_list **fixed;
  struct grep_rule *rules;
)

struct reg {
  struct reg *next, *prev;
  int rc;
  regex_t r;
  regmatch_t m;
};

struct dlb {
  struct double_list dl;
  unsigned bcount, trim;
};

static void numdash(long num, char dash)
{
  printf("%s%ld%s%c", TT.green, num, TT.cyan, dash);
}

// Emit line with various potential prefixes and delimiter
static void outline(char *line, char dash, char *name, long lcount, long bcount,
  unsigned trim)
{
  if (!trim && FLAG(o)) return;
  if (name && FLAG(H)) printf("%s%s%s%c", TT.purple, name, TT.cyan, FLAG(Z) ? 0 : dash);
  // (dialectsh: a count ends with a newline under -z too, as in GNU grep)
  if (FLAG(c)) xprintf("%s%ld%c", TT.grey, lcount, '\n');
  else if (lcount && FLAG(n)) numdash(lcount, dash);
  if (bcount && FLAG(b)) numdash(bcount-1, dash);
  if (line) {
    if (FLAG(color)) xputsn(FLAG(o) ? TT.red : TT.grey);
    // support embedded NUL bytes in output
    // Keep each -o match and its newline together. xputc checks the stream.
    if (FLAG(o) && !FLAG(z)) fwrite(line, 1, trim, stdout);
    else xputsl(line, trim);
    xputc(TT.delim);
  }
}

// (dialectsh: a word character is a letter, digit or underscore, decoded as a
// multibyte character in a UTF-8 locale, as GNU grep's -w)
static int grep_wordc(char *s, long len)
{
  unsigned wc;

  if (len<1) return 0;
  if (*s=='_') return 1;
  if (!(*s&128) || MB_CUR_MAX<2) return isalnum(*(unsigned char *)s);
  if (utf8towc(&wc, s, len)<1) return 0;

  return iswalnum(wc);
}

// Is the character that ends just before line[pos] a word character?
static int grep_wordb(char *line, long pos)
{
  long i = pos-1;

  if (pos<1) return 0;
  if (MB_CUR_MAX>1) while (i>0 && pos-i<4 && (line[i]&0xc0)==0x80) i--;

  return grep_wordc(line+i, pos-i);
}

// Length of the character at s, at least 1
static int grep_clen(char *s, long len)
{
  unsigned wc;
  int n;

  if (MB_CUR_MAX<2 || !(*s&128)) return 1;
  n = utf8towc(&wc, s, len);

  return n<1 ? 1 : n;
}

// For -Fi, compare characters but report offsets in the original bytes.
// Both strings are NUL terminated. Preserve invalid bytes as distinct values.
static unsigned fixed_upper(char **p)
{
  unsigned wc;
  int n;

  if (!(**p&128)) return toupper(*(*p)++);
  n = utf8towc(&wc, *p, 4);
  if (n<1) return 0x110000 + *(*p)++;
  *p += n;

  return towupper(wc);
}

// Use the same first character for pattern and input, reserving bucket 0
// for empty patterns.
static int fixed_key(char *s)
{
  unsigned wc;

  if (!FLAG(i)) return *s;
  if (!FLAG(F) || MB_CUR_MAX<2 || !(*s&128)) return toupper(*s);
  wc = fixed_upper(&s);

  return wc<128 ? wc : 128+(wc&127);
}

// -w whole word match (ulen: length of the whole line)
static int matchw(char *line, char *start, long so, long eo, long ulen)
{
  if (FLAG(w)) {
    so += start-line;
    eo += start-line;
    if (grep_wordb(line, so)) return 0;
    if (eo<ulen && grep_wordc(line+eo, ulen-eo)) return 0;
  }

  return 1;
}

// (dialectsh: search from start in the original record. With -w, when
// the leftmost longest match is not a whole word, a shorter match at
// the same start is tried, then the search goes on one character later.
// Only a start after a non-word character and an end before one can
// give a whole word, so others are not tried: once per character, a
// long run of word characters was cubic.)
static int regw(regex_t *r, char *line, char *start, long ulen, regmatch_t *m)
{
  long pos = start-line, so, eo, e;
  regmatch_t mm;

  while (pos<=ulen) {
    mm.rm_so = pos;
    mm.rm_eo = ulen;
    if (regexec(r, line, 1, &mm, REG_STARTEND)) return 1;
    so = mm.rm_so;
    eo = mm.rm_eo;
    for (;;) {
      if (matchw(line, line, so, eo, ulen)) {
        m->rm_so = so-(start-line);
        m->rm_eo = eo-(start-line);

        return 0;
      }
      if (eo<=so || grep_wordb(line, so)) break;
      for (e = eo-1; e>so; e--)
        if (!(MB_CUR_MAX>1 && (line[e]&0xc0)==0x80) && !grep_wordc(line+e, ulen-e))
          break;
      mm.rm_so = so;
      mm.rm_eo = e;
      if (regexec(r, line, 1, &mm, REG_STARTEND|REG_NOTEOL) || mm.rm_so!=so)
        break;
      eo = mm.rm_eo;
    }
    if (so>=ulen) break;
    pos = so+grep_clen(line+so, ulen-so);
    while (pos<ulen && grep_wordb(line, pos)) pos += grep_clen(line+pos, ulen-pos);
  }

  return 1;
}

// Show matches in one file
// dialectsh: a file could not be read through
static int grep_rderr;

// dialectsh: a line with bytes that are not UTF-8, in a UTF-8 locale (not -a)
static int grep_badenc(char *s, long len)
{
  unsigned wc;
  int n;

  if (FLAG(a) || MB_CUR_MAX<2) return 0;
  while (len>0) {
    if (!(*s&128)) n = 1;
    else if (1>(n = utf8towc(&wc, s, len))) return 1;
    s += n;
    len -= n;
  }

  return 0;
}

// dialectsh: input that cannot seek is read through the first buffer taken
// from it (to look for binary data before any line is shown), then the rest
struct grep_peek {
  int fd;
  char *buf;
  size_t len, at;
  int eof;
};

static ssize_t grep_peekread(void *cookie, char *out, size_t n)
{
  struct grep_peek *pk = cookie;

  // (an end of input met by the first read is kept: a terminal's ^D is not
  // read a second time, grep ended only at another one)
  if (pk->at == pk->len) return pk->eof ? 0 : read(pk->fd, out, n);
  if (n > pk->len-pk->at) n = pk->len-pk->at;
  memcpy(out, pk->buf+pk->at, n);
  pk->at += n;

  return n;
}

static int grep_peekclose(void *cookie)
{
  struct grep_peek *pk = cookie;
  int fd = pk->fd;

  free(pk->buf);
  free(pk);

  // as fclose of fdopen's stream (never standard input itself, see below)
  return fd>0 ? close(fd) : 0;
}

static void do_grep(int fd, char *name)
{
  long lcount = 0, mcount = 0, offset = 0, after = 0, before = 0, new = 1;
  struct dlb *dlb = 0;
  char *bars = 0;
  FILE *file;
  int bin = 0, badenc = 0, left = 0, sfd, found = TT.found;
  off_t pos, stop = -1;
  struct grep_peek *pk = 0;

  if (!FLAG(r)) TT.tried++;
  // (dialectsh: --label names standard input, as GNU grep)
  if (!fd) name = TT.label ? TT.label : "(standard input)";

  // (dialectsh: -m 0 reads nothing and selects nothing; -L still names the file)
  if (FLAG(m) && !TT.m) {
    if (FLAG(L)) xprintf("%s%c", name, '\n'*!FLAG(Z));
    if (fd>0) close(fd);
    return;
  }

  // Only repeated record output can feed further matches back into the input.
  if (!FLAG(q) && !FLAG(c) && !FLAG(l) && !FLAG(L) && TT.m != 1) {
    struct stat in, out;

    if (!fstat(1, &out) && S_ISREG(out.st_mode) && !fstat(fd, &in)
        && same_file(&in, &out)) {
      grep_rderr = 1;
      if (fd>0) close(fd);
      return error_msg("%s: input file is also the output", name);
    }
  }

  // Only run binary file check on lseekable files.
  // (dialectsh: from where the input stands, not only at offset 0, and over
  // the first 96 KiB, as GNU grep's first buffer; it was 256 bytes. Input
  // that cannot seek, a pipe, is checked over the first read from it)
  pos = fd<0 ? -1 : lseek(fd, 0, SEEK_CUR);
  if (!FLAG(a) && !FLAG(z) && fd>=0) {
    char *buf = xmalloc(98304);
    ssize_t len;

    // (dialectsh: a NUL makes it binary, but not with -z where it ends a
    // line; bytes that are not UTF-8 in a UTF-8 locale only make a line
    // that matches binary, below, as in GNU grep)
    if (pos>=0) len = pread(fd, buf, 98304, pos);
    else len = read(fd, buf, 98304);
    if (len>0) bin = !!memchr(buf, 0, len);
    if (pos<0 && !(bin && FLAG(I))) {
      pk = xzalloc(sizeof(*pk));
      pk->fd = fd;
      pk->buf = buf;
      pk->len = len>0 ? len : 0;
      pk->eof = !len;
    } else free(buf);
    if (bin && FLAG(I)) {
      if (!FLAG(q)) {
        if (FLAG(L)) xprintf("%s%c", name, '\n'*!FLAG(Z));
        else if (FLAG(c) && !FLAG(l)) outline(0, ':', name, 0, 0, 1);
      }
      // (dialectsh: the input is closed here too, grep -rI ran out of fds)
      if (fd>0) close(fd);
      return;
    }
  }

  // (dialectsh: standard input is read through a copy of fd 0, which the
  // stream's fclose closes: grep hit - - reads it twice, as GNU grep; when
  // no copy can be made, the stream on fd 0 itself, as before)
  sfd = fd;
  if (!fd && (sfd = fcntl(0, F_DUPFD_CLOEXEC, 0))<0) sfd = 0;
  if (pk) {
    pk->fd = sfd;
    if (!(file = vp_cookie_r(pk, grep_peekread, grep_peekclose))) {
      int saved = errno;

      grep_peekclose(pk);
      errno = saved;
      grep_rderr = 1;
      return perror_msg_raw(name);
    }
  } else if (!(file = fdopen(sfd, "r"))) {
    int saved = errno, access = fcntl(sfd, F_GETFL);
    // fdopen reports EINVAL for a write-only input; reading it reports EBADF.
    errno = access>=0 && (access&O_ACCMODE)==O_WRONLY ? EBADF : saved;
    grep_rderr = 1;
    // (dialectsh: and is closed, grep -r ran out of fds)
    if (sfd>0) close(sfd);
    return perror_msg_raw(name);
  }

  // Loop through lines of input
  for (;;) {
    char *line = 0, *start, *ss, *pp;
    struct reg *shoe;
    size_t ulen;
    long len;
    int matched = 0, rc = 1, move = 0, ii, empty = 0;

    // get next line, check and trim delimiter
    lcount++;
    errno = 0;
    ulen = len = getdelim(&line, &ulen, TT.delim, file);
    // dialectsh: a read error (a directory) makes the status 2, as GNU grep
    // (errno alone says nothing: Bionic's stdio leaves ENOTTY at a clean end)
    if (len == -1 && ferror(file)) {
      if (!errno) errno = EIO;
      perror_msg_raw(name);
      grep_rderr = 1;
    }
    if (len<1) break;
    if (line[ulen-1] == TT.delim) line[--ulen] = 0;

    // (dialectsh: a NUL in a line read from a pipe makes the input binary
    // from there on, which the check above could not see)
    if (!bin && !FLAG(a) && memchr(line, 0, ulen)) {
      bin = 1;
      if (FLAG(I)) {
        // (dialectsh: and its lines selected so far do not count, as in GNU
        // grep: the status is 1 when no other file has a match)
        mcount = 0;
        TT.found = found;
        free(line);
        break;
      }
    }

    // Prepare for next line
    start = line;
    for (shoe = (void *)TT.reg; shoe; shoe = shoe->next) shoe->rc = 0;

    // Loop to handle multiple matches in same line
    left = 0;
    if (new) do {
      regmatch_t *mm = (void *)toybuf;
      struct arg_list *seek;

      mm->rm_so = mm->rm_eo = 0;
      rc = 1;

      // Handle "fixed" (literal) matches (if any)
      if (TT.e) for (ss = start; ss-line<=ulen; ss++) {
        ii = fixed_key(ss);
        for (seek = TT.fixed[ii]; seek; seek = seek->next) {
          if (*(pp = seek->arg)=='^' && !FLAG(F)) {
            if (ss!=line) continue;
            pp++;
          }
          if (FLAG(F) && FLAG(i) && MB_CUR_MAX>1) {
            char *p = ss;

            while (*pp && (FLAG(a) ? p<line+ulen : *p)) {
              char *next = pp;

              if (fixed_upper(&next)!=fixed_upper(&p)) break;
              pp = next;
            }
            if (*pp) continue;
            ii = p-ss;
          } else {
            // (dialectsh: with -a the record ends at its length, a NUL in it
            // is a byte like any other; without, a NUL ends it here, as in
            // GNU grep's binary files: foo$ matches foo\0bar, foo.bar not)
            for (ii = 0; pp[ii] && (FLAG(a) ? ss+ii<line+ulen : ss[ii]); ii++) {
              if (!FLAG(F)) {
                if (pp[ii]=='.') continue;
                if (pp[ii]=='\\' && pp[ii+1]) pp++;
                else if (pp[ii]=='$' && !pp[ii+1]) break;
              }
              if (FLAG(i)) {
                if (toupper(pp[ii])!=toupper(ss[ii])) break;
              } else if (pp[ii]!=ss[ii]) break;
            }
            if (pp[ii] && (FLAG(F) || pp[ii]!='$' || pp[ii+1]
                || (FLAG(a) ? ss+ii<line+ulen : ss[ii])))
              continue;
          }
          mm->rm_eo = (mm->rm_so = ss-start)+ii;
          if (!matchw(line, start, mm->rm_so, mm->rm_eo, ulen)) continue;
          rc = 0;

          goto got;
        }
        if (FLAG(x)) break;
      }

got:
      // Handle regex matches (if any)
      for (shoe = (void *)TT.reg; shoe; shoe = shoe->next) {
        // Do we need to re-check this regex?
        if (!shoe->rc) {
          shoe->m.rm_so -= move;
          shoe->m.rm_eo -= move;
          // REG_STARTEND keeps the character preceding a repeated match.
          if (!matched || shoe->m.rm_so<0)
            shoe->rc = regw(&shoe->r, line, start, ulen, &shoe->m);
        }

        // If we got a match, is it a _better_ match?
        if (!shoe->rc && (rc || shoe->m.rm_so < mm->rm_so ||
            (shoe->m.rm_so == mm->rm_so && shoe->m.rm_eo >= mm->rm_eo)))
        {
          mm = &shoe->m;
          rc = 0;
        }
      }

      if (!rc && FLAG(x) && (start!=line || mm->rm_so || ulen!=mm->rm_eo)) rc = 1;

      // (dialectsh: an empty match is not printed, but its line is selected;
      // the search goes on a byte after it, the regex engine on to the next
      // character, so the empty match need not be where the search started)
      if (!rc && FLAG(o) && !FLAG(v) && mm->rm_so==mm->rm_eo
          && ulen>start-line+mm->rm_eo) {
        empty = 1;
        move = mm->rm_eo+1;
        continue;
      }

      // (dialectsh: -v selects lines without a match; with -o it prints
      // nothing of them, as in GNU grep)
      if (FLAG(v)) {
        if (!rc) break;
        mm->rm_eo = ulen-(start-line);
        mm->rm_so = 0;
      } else if (rc) break;

      // At least one line we didn't print since match while -ABC active
      if (bars) {
        xputs(bars);
        bars = 0;
      }
      matched++;
      TT.found = 1;

      // Are we NOT showing the matching text?
      if (FLAG(q)) {
        toys.exitval = 0;
        xexit();
      }
      if (FLAG(L) || FLAG(l)) {
        if (FLAG(l)) xprintf("%s%c", name, '\n'*!FLAG(Z));
        free(line);
        fclose(file);
        return;
      }

      if (!FLAG(c)) {
        long bcount = 1 + offset + (start-line) + (FLAG(o) ? mm->rm_so : 0);

        // (dialectsh: GNU grep's notice on standard error, then the file ends;
        // a line that is not UTF-8 is left out, the notice comes at the end)
        if (bin) {
          fflush(stdout);
          fprintf(stderr, "grep: %s: binary file matches\n", name);
          free(line);
          fclose(file);
          llist_traverse(dlb, llist_free_double);
          return;
        // (with -o only what is shown counts: the match, not its line)
        } else if (FLAG(o) ? !FLAG(v)
            && grep_badenc(start+mm->rm_so, mm->rm_eo-mm->rm_so)
            : matched==1 && grep_badenc(line, ulen)) {
          badenc = left = 1;
          break;
        } else if (FLAG(o)) {
          if (!FLAG(v)) outline(start+mm->rm_so, ':', name, lcount, bcount,
                  mm->rm_eo-mm->rm_so);
        }
        else {
          while (dlb) {
            struct dlb *b = dlist_pop(&dlb);

            outline(b->dl.data, '-', name, lcount-before, b->bcount, b->trim);
            free(b->dl.data);
            free(b);
            before--;
          }

          if (matched==1)
            outline(FLAG(color) ? 0 : line, ':', name, lcount, bcount, ulen);
          if (FLAG(color)) {
            xputsn(TT.grey);
            if (mm->rm_so) xputsl(start, mm->rm_so);
            xputsn(TT.red);
            xputsl(start+mm->rm_so, mm->rm_eo-mm->rm_so);
          }

          if (TT.A) after = TT.A+1;
        }
      }

      if (mm->rm_so == (move = mm->rm_eo)) break;
    // (dialectsh: to the end of the line, past a NUL in it: grep -ao)
    } while ((start += move) < line+ulen);
    offset += len;

    if (!matched && empty) {
      TT.found = matched = 1;
      if (FLAG(q)) {
        toys.exitval = 0;
        xexit();
      }
      if (FLAG(L) || FLAG(l)) {
        if (FLAG(l)) xprintf("%s%c", name, '\n'*!FLAG(Z));
        free(line);
        fclose(file);
        return;
      }
    }

    if (matched) {
      // Finish off pending line color fragment.
      if (FLAG(color) && !FLAG(o) && !left) {
        xputsn(TT.grey);
        if (ulen > start-line) xputsl(start, ulen-(start-line));
        xputc(TT.delim);
      }
      mcount++;
    } else {
      int discard = (after || TT.B);

      if (after && --after) {
        outline(line, '-', name, lcount, 0, ulen);
        discard = 0;
      }
      if (discard && TT.B) {
        struct dlb *b = xmalloc(sizeof(struct dlb));

        b->bcount = offset-len+1;
        b->trim = ulen;
        b->dl.data = line;
        line = 0;
        dlist_add_nomalloc((void *)&dlb, (void *)b);
        if (++before>TT.B) {
          llist_free_double(dlist_pop(&dlb));
          before--;
        } else discard = 0;
      }
      // If we discarded a line while displaying context, show bars before next
      // line (but don't show them now in case that was last match in file)
      if (discard && mcount) bars = "--";
    }
    free(line);

    if (FLAG(m) && mcount >= TT.m) {
      // (dialectsh: seekable input is left just after the last selected
      // line, not after the context that follows it, as GNU grep does)
      if (stop<0) stop = offset;
      if (after<=1) break;
      new = 0;
    }
  }

  if (badenc) {
    fflush(stdout);
    fprintf(stderr, "grep: %s: binary file matches\n", name);
  }
  // (dialectsh: -L names end in a newline under -z, -l wins over -c)
  if (FLAG(L)) xprintf("%s%c", name, '\n'*!FLAG(Z));
  else if (FLAG(c) && !FLAG(l)) outline(0, ':', name, mcount, 0, 1);

  // (dialectsh: the descriptor is moved too; glibc before 2.43 moves only
  // the stream when the target lies in its buffer, and fclose does not sync
  // the offset of a stream on a copy of fd 0, so grep -m1 left stdin at EOF)
  if (stop>=0 && pos>=0) {
    fseeko(file, pos+stop, SEEK_SET);
    lseek(sfd, pos+stop, SEEK_SET);
  }

  // loopfiles will also close the fd, but this frees an (opaque) struct.
  fclose(file);
  llist_traverse(dlb, llist_free_double);
}

static int lensort(struct arg_list **a, struct arg_list **b)
{
  long la = strlen((*a)->arg), lb = strlen((*b)->arg);

  if (la<lb) return -1;
  if (la>lb) return 1;

  return 0;
}

// dialectsh: GNU grep's checks of the backslashes in an expression. In a
// basic regex a \) that closes no \( is an error (the regex engine would take
// it as a plain parenthesis). Debian's grep warns about a backslash before a
// character that has no meaning with one, only when the environment variable
// DEB_GREP_ENABLE_STRAY_BACKSLASH_WARN is set.
static void grep_escapes(char *s)
{
  char *warn = getenv("DEB_GREP_ENABLE_STRAY_BACKSLASH_WARN");
  int depth = 0;

  for (; *s; s++) {
    if (*s == '[') {
      s += 1+(s[1] == '^');
      if (*s == ']') s++;
      while (*s && *s != ']') {
        if (*s == '[' && s[1] && strchr(":.=", s[1])) {
          char *end = strchr(s+2, ']');

          if (end) s = end;
        }
        s++;
      }
      if (!*s) return;
    } else if (*s == '\\' && s[1]) {
      unsigned char c = *++s;

      if (!FLAG(E) && c == '(') depth++;
      else if (!FLAG(E) && c == ')' && !depth--)
        error_exit("Unmatched ) or \\)");
      if (!warn || !*warn || strchr("123456789(){}|+?.*[]^$\\<>bBwWsS`'", c)) continue;
      if (isspace(c)) fprintf(stderr, "grep: warning: stray \\ before white space\n");
      else if (c < 32 || c > 126)
        fprintf(stderr, "grep: warning: stray \\ before unprintable character\n");
      else fprintf(stderr, "grep: warning: stray \\ before %c\n", c);
    }
  }
}

static void parse_regex(void)
{
  struct arg_list *al, *new, *list = NULL, **last;
  char *s, *ss, *special = "\\.^$[()|*+?{";
  int len, ii, key;

  // Add all -f lines to -e list. (Yes, this is leaking allocation context for
  // exit to free. Not supporting nofork for this command any time soon.)
  al = TT.f ? TT.f : TT.e;
  while (al) {
    if (TT.f) {
      off_t flen = 0;

      // -f -: the patterns come from stdin (GNU)
      if (!strcmp(al->arg, "-")) {
        if (!(s = readfd(0, 0, &flen))) perror_exit("(standard input)");
      // dialectsh: a file of patterns that cannot be read is named as GNU's
      } else if (!(s = readfile(al->arg, 0, 0))) perror_exit("%s", al->arg);
      if (!*s) {
        free(s);
        s = 0;
      } else if (*(ss = s+strlen(s)-1)=='\n') *ss = 0;
    } else s = al->arg;

    // Advance, when we run out of -f switch to -e.
    al = al->next;
    if (!al && TT.f) {
      TT.f = 0;
      al = TT.e;
    }
    if (!s) continue;

    // NOTE: even with -z, -f is still \n delimited. Blank line = match all
    // Split lines at \n, add individual lines to new list.
    do {
      if ((ss = strchr(s, '\n'))) *(ss++) = 0;
      new = xmalloc(sizeof(struct arg_list));
      new->next = list;
      new->arg = s;
      list = new;
      s = ss;
    } while (s);
  }
  TT.e = list;

  // Convert to regex where appropriate
  for (last = &TT.e; *last;) {
    // Can we use the fast path?
    s = (*last)->arg;
    if (!FLAG(F)) grep_escapes(s);
    if ('.'!=s[*s=='^'] && !FLAG(F) && strcmp(s, "^$")) for (; *s; s++) {
      if (*s=='\\') {
        if (!s[1] || !strchr(special, *++s)) break;
        if (!FLAG(E) && *s=='(') break;
        // dialectsh: \| \+ \? in a basic regex are GNU's operators, not literals
        if (!FLAG(E) && strchr("|+?{", *s)) break;
      } else if (*s>127 || strchr(special+4, *s)) break;
      // dialectsh: in a multibyte locale . is one character, not one byte
      else if (*s=='.' && MB_CUR_MAX>1) break;
    }

    // Leave entry in fast path (literal-ish match) or move to slow path (regex)
    if (!*s || FLAG(F)) last = &((*last)->next);
    else {
      struct reg *shoe;

      dlist_add_nomalloc(&TT.reg, (void *)(shoe = xmalloc(sizeof(struct reg))));
      // dialectsh: GNU grep reports a bad expression by the regerror text alone
      if ((ii = regcomp(&shoe->r, (*last)->arg, REG_EXTENDED*FLAG(E)
          |REG_ICASE*FLAG(i)|REG_NONUL*!FLAG(a)))) {
        regerror(ii, &shoe->r, libbuf, sizeof(libbuf));
        error_exit("%s", libbuf);
      }
      al = *last;
      *last = (*last)->next;
      free(al);
    }
  }
  dlist_terminate(TT.reg);

  // Sort fast path patterns into buckets by first character
  for (al = TT.e; al; al = new) {
    new = al->next;
    if (FLAG(F)) key = 0;
    else {
      key = '^'==*al->arg;
      if ('\\'==al->arg[key]) key++;
      else if ('$'==al->arg[key] && !al->arg[key+1]) key++;
    }
    key = fixed_key(al->arg+key);
    al->next = TT.fixed[key];
    TT.fixed[key] = al;
  }

  // Sort each fast path pattern set by length so first hit is longest match
  // Zero length matches aren't sorted, instead appended to every list.
  if (TT.e) for (key = 1; key<256; key++) {
    if (!TT.fixed[key]) {
      TT.fixed[key] = *TT.fixed;
      continue;
    }
    for (len = 0, al = TT.fixed[key]; al; al = al->next) len++;
    last = xmalloc(len*sizeof(void *));
    for (len = 0, al = TT.fixed[key]; al; al = al->next) last[len++] = al;
    qsort(last, len, sizeof(void *), (void *)lensort);
    for (ii = 0; ii<len; ii++) last[ii]->next = ii ? last[ii-1] : *TT.fixed;
    TT.fixed[key] = last[len-1];
    free(last);
  }
}

// Merge the two option lists in argv order, including attached arguments.
// Search in reverse so the last matching rule wins.
struct grep_rule {
  struct grep_rule *next;
  char *pattern;
  int exclude;
};

static void grep_rules(void)
{
  struct arg_list *inc = TT.M, *exc = TT.S;
  char **word;

  for (word = toys.argv+1; *word && (inc || exc); word++) {
    struct grep_rule *rule;
    struct arg_list **list;

    if (inc && (uintptr_t)inc->arg-(uintptr_t)*word <= strlen(*word)) list = &inc;
    else if (exc && (uintptr_t)exc->arg-(uintptr_t)*word <= strlen(*word)) list = &exc;
    else continue;
    rule = xmalloc(sizeof(*rule));
    rule->pattern = (*list)->arg;
    rule->exclude = list == &exc;
    rule->next = TT.rules;
    TT.rules = rule;
    *list = (*list)->next;
  }
}

static int grep_skip(char *name)
{
  struct grep_rule *rule;
  int skip = 0;

  for (rule = TT.rules; rule; rule = rule->next) {
    char *suffix = name;

    for (;;) {
      if (!fnmatch(rule->pattern, suffix, 0)) return rule->exclude;
      if (!(suffix = strchr(suffix, '/'))) break;
      suffix++;
    }
    // Without a match, only a leading include restricts the file set.
    skip = !rule->exclude;
  }
  return skip;
}

static int do_grep_r(struct dirtree *new)
{
  struct arg_list *al;
  char *name;

  if (!new->parent) TT.tried++;
  if (!dirtree_notdotdot(new)) return 0;
  // (dialectsh: -r skips the symlinks it meets below its arguments, -R
  // follows them, as GNU grep does)
  if (new->parent && !FLAG(R) && S_ISLNK(new->st.st_mode)) return 0;
  if (S_ISDIR(new->st.st_mode)) {
    struct dirtree *parent;

    for (al = TT.exclude_dir; al; al = al->next)
      if (!fnmatch(al->arg, new->name, 0)) return 0;
    if (FLAG(R)) for (parent = new->parent; parent; parent = parent->parent)
      if (same_file(&new->st, &parent->st)) {
        name = dirtree_path(new, 0);
        fprintf(stderr, "grep: %s: warning: recursive directory loop\n", name);
        free(name);
        return 0;
      }
    return DIRTREE_RECURSE|DIRTREE_SYMFOLLOW*FLAG(R);
  }
  if (grep_skip(new->name)) return 0;

  // "grep -r onefile" doesn't show filenames, but "grep -r onedir" should.
  if (new->parent && !FLAG(h)) toys.optflags |= FLAG_H;

  name = dirtree_path(new, 0);
  // dialectsh: -r with no FILE searches "." and names the files without
  // the "./" in front, as GNU grep (toys.optc counts the FILE operands)
  if (!toys.optc && !strncmp(name, "./", 2)) memmove(name, name+2, strlen(name)-1);
  do_grep(openat(dirtree_parentfd(new), new->name, O_NONBLOCK|O_NOCTTY), name);
  free(name);

  return 0;
}

void grep_main(void)
{
  char **ss = toys.optargs;

  // (dialectsh: not over what stdbuf asks for)
  if (FLAG(o) && !FLAG(line_buffered) && !getenv("_STDBUF_O")) {
    struct stat st;

    if (!fstat(1, &st) && S_ISREG(st.st_mode)) setvbuf(stdout, 0, _IOFBF, BUFSIZ);
  }

  TT.fixed = xzalloc(256*sizeof(*TT.fixed));

  if (FLAG(color) && (!TT.color || !strcmp(TT.color, "auto")) && !isatty(1))
    toys.optflags &= ~FLAG_color;
  // (local: --color=never, no or none turns colour off, as GNU grep does)
  if (FLAG(color) && TT.color && (!strcmp(TT.color, "never") || !strcmp(TT.color, "no") || !strcmp(TT.color, "none")))
    toys.optflags &= ~FLAG_color;

  if (FLAG(color)) {
    TT.purple = "\e[35m";
    TT.cyan = "\e[36m";
    TT.red = "\e[1;31m";
    TT.green = "\e[32m";
    TT.grey = "\e[m";
  } else TT.purple = TT.cyan = TT.red = TT.green = TT.grey = "";

  if (FLAG(R)) toys.optflags |= FLAG_r;
  // dialectsh: -x with -w is whole-line matching, as GNU grep (-w has no effect then)
  if (FLAG(x)) toys.optflags &= ~FLAG_w;

  // Grep exits with 2 for errors
  grep_rderr = 0;
  toys.exitval = 2;

  // dialectsh: a negative context is an error, as GNU grep
  if (TT.A<0 || TT.B<0 || TT.C<0) error_exit("invalid context length argument");
  if (!TT.A) TT.A = TT.C;
  if (!TT.B) TT.B = TT.C;
  if (FLAG(c)) TT.A = TT.B = 0;

  TT.delim = '\n' * !FLAG(z);

  // Handle egrep and fgrep
  if (*toys.which->name == 'e') toys.optflags |= FLAG_E;
  if (*toys.which->name == 'f') toys.optflags |= FLAG_F;

  if (!TT.e && !TT.f) {
    if (!*ss) error_exit("no REGEX");
    TT.e = xzalloc(sizeof(struct arg_list));
    TT.e->arg = *(ss++);
    toys.optc--;
  }

  grep_rules();
  parse_regex();

  if (!FLAG(h) && toys.optc>1) toys.optflags |= FLAG_H;

  if (FLAG(s)) {
    close(2);
    xopen_stdio("/dev/null", O_RDWR);
  }

  if (FLAG(r)) {
    // Iterate through -r arguments. Use "." as default if none provided.
    // (dialectsh: a file or directory that cannot be read makes the status 2
    // also when something matched, as GNU)
    toys.exitval = 0;
    for (ss = *ss ? ss : (char *[]){".", 0}; *ss; ss++) {
      // (dialectsh: "-" counts as tried, so a match there exits 0)
      if (!strcmp(*ss, "-")) {
        TT.tried++;
        do_grep(0, *ss);
      }
      // (dialectsh: a symlink named as an argument is followed, also by -r)
      else dirtree_flagread(*ss, DIRTREE_SYMFOLLOW, do_grep_r);
    }
    if (toys.exitval) grep_rderr = 1;
    toys.exitval = 2;
  } else {
    if (*ss && (TT.S || TT.M)) {
      char **src = ss, **dst = ss;

      for (; *src; src++) {
        if (strcmp(*src, "-") && grep_skip(*src)) TT.tried++;
        else *dst++ = *src;
      }
      *dst = 0;
      // An empty operand list here must not fall through to stdin.
      if (!*ss) {
        toys.exitval = 1;
        return;
      }
    }
    loopfiles_rw(ss, O_RDONLY|WARN_ONLY, 0, do_grep);
  }
  if ((TT.tried >= toys.optc && !grep_rderr) || (FLAG(q)&&TT.found))
    toys.exitval = !TT.found;
}
