/* patch.c - Apply a "universal" diff.
 *
 * Copyright 2007 Rob Landley <rob@landley.net>
 *
 * see http://opengroup.org/onlinepubs/9699919799/utilities/patch.html
 * (But only does -u, because who still cares about "ed"?)
 *
 * TODO:
 * -b backup
 * -N ignore already applied
 * -D define wrap #ifdef and #ifndef around changes
 * -o outfile output here instead of in place
 * -r rejectfile write rejected hunks to this file
 * -E remove empty files --remove-empty-files
 * git syntax (rename, etc)

USE_PATCH(NEWTOY(patch, ">2(no-backup-if-mismatch)(dry-run)F#g#fulp#v(verbose)@d:i:Rs(quiet)[!sv]", TOYFLAG_USR|TOYFLAG_BIN))

config PATCH
  bool "patch"
  default y
  help
    usage: patch [-Rlsuv] [-d DIR] [-i FILE] [-p DEPTH] [-F FUZZ] [--dry-run] [FILE [PATCH]]

    Apply a unified diff to one or more files.

    -d	Modify files in DIR
    -F	Fuzz factor (number of non-matching context lines allowed per hunk)
    -i	Input patch from FILE (default=stdin)
    -l	Match runs of whitespace and ignore trailing whitespace
    -p	Number of '/' to strip from start of file paths (default=all)
    -R	Reverse patch
    -s	Silent except for errors
    -v	Verbose (-vv to see decisions)
    --dry-run Don't change files, just confirm patch applies

    Only handles "unified" diff format (-u is assumed and ignored). Only
    modifies files when all hunks to that file apply. Prints failed hunks
    to stderr, and exits with nonzero status if any hunks fail.

    Files compared against /dev/null (or with a date <= the unix epoch) are
    created/deleted as appropriate. Default -F value is the number of
    leading/trailing context lines minus one (usually 2).
*/

// dialectsh: GLOBALS ends with the file being patched, held in memory as lines
// (text, length), and its buffered output
#define FOR_patch
#include "toys.h"

GLOBALS(
  char *i, *d;
  long v, p, g, F;

  void *current_hunk;
  long oldline, oldlen, newline, newlen, linenum, outnum;
  int context, state, filein, fileout, filepatch, hunknum, mismatch, gitpend,
    gitmode, newmode, bkn, oid;
  char *tempname, *gitnames;
  long *bkdev, *bkino, odev, oino;
  char *fbuf, *fname, *obuf;
  long *fls, *fll;
  long nlines, pos, offset, olen, outbytes, lineno;
  int loaded, lastnl, del, skip, recognized, anyline;
)

// TODO xgetline() instead, but replace_tempfile() wants fd...
char *get_line(int fd, int need_nl)
{
  char c, *buf = 0;
  long len = 0;

  for (;;) {
    if (1>read(fd, &c, 1)) break;
    if (!(len & 63)) buf=xrealloc(buf, len+65);
    if ((buf[len++]=c) == '\n') break;
  }
  if (buf) {
    buf[len]=0;
    if (buf[--len]=='\n') buf[len]=0;
    else if (need_nl) {
      free(buf);
      return 0;
    }
  }

  return buf;
}

// Dispose of a line of input, either by writing it out or discarding it.

// state < 2: just free
// state = 2: write whole line to stderr

static void do_line(void *data)
{
  struct double_list *dlist = data;

  TT.outnum++;
  if (TT.state==2) fprintf(stderr, "%s\n", dlist->data);

  llist_free_double(data);
}

// dialectsh: N or N,LEN (LEN: 1 when it is missing) of a hunk header
static int hunk_range(char **s, long *start, long *len)
{
  *len = 1;
  if (!isdigit(**s)) return 0;
  *start = strtol(*s, s, 10);
  if (**s != ',') return 1;
  if (!isdigit(*++*s)) return 0;
  *len = strtol(*s, s, 10);

  return 1;
}

// dialectsh: forget the file being patched: discard its output, free it
static void drop_file(void)
{
  if (TT.tempname) delete_tempfile(-1, TT.fileout, &TT.tempname);
  else if (TT.fileout != -1) close(TT.fileout);
  TT.fileout = TT.filein = -1;
  free(TT.fbuf);
  free(TT.fls);
  free(TT.fll);
  free(TT.fname);
  free(TT.obuf);
  TT.fbuf = TT.fname = TT.obuf = 0;
  TT.fls = TT.fll = 0;
  TT.loaded = TT.nlines = TT.olen = 0;
}

#define OBUFSZ 65536

// dialectsh: every write is checked; a failed one discards the whole output,
// so the original is never replaced by a prefix
static void out_flush(void)
{
  char *s = TT.obuf;
  long len = TT.olen, n;

  TT.olen = 0;
  while (len > 0) {
    if (0 >= (n = write(TT.fileout, s, len))) {
      int e = n ? errno : EIO;

      drop_file();
      toys.exitval = 2;
      errno = e;
      perror_exit("write error");
    }
    s += n;
    len -= n;
  }
}

static void out_put(char *s, long len)
{
  TT.outbytes += len;
  if (TT.fileout == -1) return;
  if (!TT.obuf) TT.obuf = xmalloc(OBUFSZ);
  while (len > 0) {
    long n = OBUFSZ-TT.olen;

    if (n > len) n = len;
    memcpy(TT.obuf+TT.olen, s, n);
    TT.olen += n;
    s += n;
    len -= n;
    if (TT.olen == OBUFSZ) out_flush();
  }
}

static void out_line(char *s, long len, int term)
{
  out_put(s, len);
  if (term) out_put("\n", 1);
}

// Does line ii of the file end in a newline? Only the last may not.
static int file_term(long ii)
{
  return ii < TT.nlines-1 || TT.lastnl;
}

static void out_fileline(long ii, int term)
{
  out_line(TT.fbuf+TT.fls[ii], TT.fll[ii], term);
}

// dialectsh: read the whole file, split into lines. Newlines become NULs so
// a line is also a C string; the length is kept for the exact copy.
static void load_file(int fd)
{
  long size = 0, cap = 4096, ii, n = 0;
  char *s, *e;

  TT.fbuf = xmalloc(cap+1);
  for (;;) {
    if (size == cap) TT.fbuf = xrealloc(TT.fbuf, (cap *= 2)+1);
    if (fd == -1 || 0 >= (n = read(fd, TT.fbuf+size, cap-size))) break;
    size += n;
  }
  if (n < 0 && fd != -1) perror_exit("read");
  TT.fbuf[size] = 0;
  TT.lastnl = !size || TT.fbuf[size-1] == '\n';

  for (n = 0, s = TT.fbuf; s < TT.fbuf+size; s = e+1, n++)
    if (!(e = memchr(s, '\n', TT.fbuf+size-s))) e = TT.fbuf+size;
  TT.fls = xmalloc((n+1)*sizeof(long));
  TT.fll = xmalloc((n+1)*sizeof(long));
  for (ii = 0, s = TT.fbuf; ii < n; ii++, s = e+1) {
    if (!(e = memchr(s, '\n', TT.fbuf+size-s))) e = TT.fbuf+size;
    TT.fls[ii] = s-TT.fbuf;
    TT.fll[ii] = e-s;
    *e = 0;
  }
  TT.nlines = n;
}

// dialectsh: a file is identified by device and inode, not by name, so two
// spellings of one file (./a, a symlinked directory) are one. The identity is
// taken when the file is opened, before it is replaced; once replaced, the
// replacement's identity is recorded in its place (TT.bkdev, TT.bkino).
static int bk_find(void)
{
  int ii;

  if (TT.oid) for (ii = 0; ii < TT.bkn; ii++)
    if (TT.bkdev[ii]==TT.odev && TT.bkino[ii]==TT.oino) return ii;

  return -1;
}

// the file just finished is now named by this identity: replace the entry
// of the file as opened (a later diff opens the replacement), or add one
static void note_backup(char *name, int at)
{
  struct stat st;

  if (stat(name, &st)) return;
  if (at < 0) {
    TT.bkdev = xrealloc(TT.bkdev, (TT.bkn+1)*sizeof(*TT.bkdev));
    TT.bkino = xrealloc(TT.bkino, (TT.bkn+1)*sizeof(*TT.bkino));
    at = TT.bkn++;
  }
  TT.bkdev[at] = (long)st.st_dev;
  TT.bkino[at] = (long)st.st_ino;
}

// dialectsh: a file whose hunks applied at an offset or with fuzz keeps its
// old contents in FILE.orig, as GNU patch (--no-backup-if-mismatch: none)
static int backup_oldfile(void)
{
  char *name = xstrndup(TT.tempname, strlen(TT.tempname)-6), *orig;
  int in, out, ret = 0;
  struct stat st, st2;

  orig = xmprintf("%s.orig", name);
  if (-1 == (in = open(name, O_RDONLY))) {
    perror_msg("%s", name);
    ret = 1;
  } else {
    if (fstat(in, &st)) st.st_mode = 0644;
    // never write through a symlink or hard link already at the name: an
    // existing non-directory is replaced, but only after a first open (which
    // a policy may deny) found it in the way
    out = open(orig, O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW, st.st_mode&0777);
    if (out == -1 && errno == EEXIST && !lstat(orig, &st2)
        && !S_ISDIR(st2.st_mode) && !unlink(orig))
      out = open(orig, O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW, st.st_mode&0777);
    if (out == -1) {
      perror_msg("backup %s", orig);
      ret = 1;
    } else {
      xsendfile(in, out);
      fchmod(out, st.st_mode&07777);
      xclose(out);
    }
    xclose(in);
  }
  free(orig);
  free(name);

  return ret;
}

// Write the rest of the file and replace it. A removal (the new header is
// /dev/null) is done only when all hunks applied and nothing is left.
static void finish_oldfile(void)
{
  if (TT.loaded) {
    long ii;

    for (ii = TT.pos; ii < TT.nlines; ii++) out_fileline(ii, file_term(ii));
    if (TT.del) {
      if (TT.outbytes) {
        error_msg("Not deleting file %s as content differs from patch",
          TT.fname);
        toys.exitval = 1;
      } else {
        // dialectsh: a policy is asked about writing the file before it
        // is removed (core/vp.c); denied, it stays and patch fails
        if (!FLAG(dry_run) && vp_askreplace(TT.fname))
          perror_exit("%s", TT.fname);
        if (!FLAG(s)) printf("removing %s\n", TT.fname);
        if (!FLAG(dry_run)) {
          int at = bk_find();

          xunlink(TT.fname);
          // a later file may get the inode this one had
          if (at >= 0) {
            TT.bkn--;
            TT.bkdev[at] = TT.bkdev[TT.bkn];
            TT.bkino[at] = TT.bkino[TT.bkn];
          }
        }
      }
      drop_file();
    } else if (TT.tempname) {
      if (TT.olen) out_flush();
      // dialectsh: a failed backup leaves the original as it was; a file is
      // backed up once per run, from its content before the run
      int at = bk_find();

      if (at < 0 && TT.mismatch && !FLAG(no_backup_if_mismatch)
          && backup_oldfile()) {
        toys.exitval = 1;
        drop_file();
        TT.mismatch = 0;
        return;
      }
      free(TT.fbuf);
      free(TT.fls);
      free(TT.fll);
      free(TT.obuf);
      TT.fbuf = TT.obuf = 0;
      TT.fls = TT.fll = 0;
      TT.loaded = TT.nlines = 0;
      replace_tempfile(-1, TT.fileout, &TT.tempname);
      note_backup(TT.fname, at);
      free(TT.fname);
      TT.fname = 0;
    } else drop_file();
  }
  TT.fileout = TT.filein = -1;
  TT.mismatch = 0;
}

// dialectsh: git metadata this patch does not apply (a rename, a copy, a mode)
// is told, status 1, not passed over
static void git_unsupported(char *what)
{
  error_msg("git %s is not supported, not applied", what);
}

static char *strip_name(char *name);
static _Thread_local int unsafe_name;
static _Thread_local char *unsafe_what;

// dialectsh: a git diff with no hunk that creates or removes an empty file
// ("new file mode", "deleted file mode" after "diff --git a/X b/X")
static void git_emptyfile(void)
{
  char *s = TT.gitnames, *name, *old = 0;
  int len = strlen(s), kind = TT.gitpend, del = (kind == 'd') ^ !!FLAG(R),
    fd;
  struct stat st;

  // The name from "a/X b/X", the old one for a removal: two equal halves
  TT.gitpend = 0;
  TT.newmode = 0;   // taken here, not left for the next plain creation
  if (*s == '"' || !(len&1) || s[len/2] != ' ') {
    git_unsupported(del ? "removal of an empty file" : "creation of an empty file");
    goto done;
  }
  name = kind == 'd' ? (old = xstrndup(s, len/2)) : s+len/2+1;
  s = name;
  unsafe_name = 0;
  unsafe_what = 0;
  if (!(name = strip_name(name))) {
    if (unsafe_name) {
      error_msg("Ignoring potentially dangerous file name %s", unsafe_what?:s);
      toys.exitval = 1;
    }
    goto done;
  }
  if (del) {
    if (lstat(name, &st)) perror_msg("%s", name);
    else if (!S_ISREG(st.st_mode) || st.st_size)
      error_msg("%s: not an empty file, not removed", name);
    else {
      if (!FLAG(s)) printf("removing %s\n", name);
      if (!FLAG(dry_run) && (vp_askreplace(name) || unlink(name)))
        perror_msg("%s", name);
    }
  } else if (!access(name, F_OK)) error_msg("%s: exists, not created", name);
  else {
    if (!FLAG(s)) printf("creating %s\n", name);
    if (!FLAG(dry_run)) {
      if (mkpath(name)) perror_msg("mkpath %s", name);
      else if (-1 == (fd = open(name, O_CREAT|O_EXCL|O_WRONLY,
          TT.gitmode&0777 ? TT.gitmode&0777 : 0666))) perror_msg("%s", name);
      else {
        // GNU patch gives the git header mode exactly, not under the umask
        if (TT.gitmode&0777) fchmod(fd, TT.gitmode&0777);
        close(fd);
      }
    }
  }
done:
  free(old);
}

static void fail_hunk(void)
{
  fprintf(stderr, "Hunk %d FAILED %ld/%ld.\n",
      TT.hunknum, TT.oldline, TT.newline);
  toys.exitval = 1;

  // Discard changes to this file and advance to next file.

  TT.state = 2;
  llist_traverse(TT.current_hunk, do_line);
  TT.current_hunk = 0;
  drop_file();
  TT.state = 0;
}

// Whitespace runs must correspond, except at the end of a line.
static int loosecmp(char *aa, char *bb)
{
  int a = 0, b = 0;

  for (;;) {
    if (aa[a] && bb[b] && !!isspace(aa[a]) != !!isspace(bb[b])) return 1;
    while (isspace(aa[a])) a++;
    while (isspace(bb[b])) b++;
    if (aa[a] != bb[b]) return 1;
    if (!aa[a]) return 0;
    a++, b++;
  }
}

// The old side of a hunk, as lines to find in the file.
struct hunkview {
  long n, oldcount, lead, trail, *len, *old;
  char **text, *kind, *nonl;
  int matcheof;
};

// Does the old side of the hunk match the file from line "at" on? Up to
// "fuzz" context lines at each end are not compared.
static int match_at(struct hunkview *hv, long at, int fuzz)
{
  long kk, lead = hv->lead < fuzz ? hv->lead : fuzz,
    trail = hv->trail < fuzz ? hv->trail : fuzz;

  if (at < 0 || at+hv->oldcount > TT.nlines) return 0;
  if (hv->matcheof && at+hv->oldcount != TT.nlines) return 0;
  for (kk = 0; kk < hv->oldcount; kk++) {
    long ii = hv->old[kk], ff = at+kk;
    char *line = TT.fbuf+TT.fls[ff];

    if (kk < lead || kk >= hv->oldcount-trail) continue;
    if (FLAG(l)) {
      if (loosecmp(line, hv->text[ii])) return 0;
    } else if (TT.fll[ff] != hv->len[ii] || memcmp(line, hv->text[ii],
      hv->len[ii]) || file_term(ff) != !(kk == hv->oldcount-1 && hv->nonl[ii]))
        return 0;
  }

  return 1;
}

// Given a hunk of a unified diff, make the appropriate change to the file.
// The hunk is a sort of regex: it is tried where its header says it is
// (moved by the offset of the previous hunk), then at the nearest places
// before and after, first exactly and then with fuzz. Copies data from input
// to output up to the change, then outputs the changed data and returns.
// Hunks must occur in order in the file.

static int apply_one_hunk(void)
{
  struct double_list *plist;
  struct hunkview hv;
  long nn = 0, ii, kk, at = 0, base, want, lo, hi, dd, fc = -1, lc = -1,
    nlast = -1;
  char rem = "-+"[FLAG(R)];
  int fuzz = 0, allfuzz = 0, ff, found = 0, bof;

  dlist_terminate(TT.current_hunk);
  for (plist = TT.current_hunk; plist; plist = plist->next) nn++;
  memset(&hv, 0, sizeof(hv));
  hv.len = xmalloc(nn*sizeof(long));
  hv.old = xmalloc(nn*sizeof(long));
  hv.text = xmalloc(nn*sizeof(char *));
  hv.kind = xzalloc(nn);
  hv.nonl = xzalloc(nn);

  // A "\ No newline" line belongs to the line before it
  nn = 0;
  for (plist = TT.current_hunk; plist; plist = plist->next) {
    char *s = plist->data, c = *s;

    if (c == '\\') {
      if (nn) hv.nonl[nn-1] = 1;
      continue;
    }
    hv.kind[nn] = c;
    hv.text[nn] = s+1;
    hv.len[nn++] = strlen(s+1);

    // Only allow fuzz if 2 context lines have multiple nonwhitespace chars.
    // avoids the "all context was blank or } lines" issue. Removed lines
    // count as context since they're matched.
    if (c==' ' || c==rem) {
      while (isspace(*++s));
      if (*s && s[1] && !isspace(s[1])) fuzz++;
    }
  }
  hv.n = nn;
  for (ii = 0; ii < nn; ii++) {
    if (hv.kind[ii]==' ' || hv.kind[ii]==rem) hv.old[hv.oldcount++] = ii;
    if (hv.kind[ii]!=' ') {
      if (fc<0) fc = ii;
      lc = ii;
    }
    if (hv.kind[ii]!=rem) nlast = ii;
  }
  hv.lead = fc<0 ? nn : fc;
  hv.trail = fc<0 ? nn : nn-1-lc;

  // A hunk with less context after the change than before ends the file, one
  // with less before than after starts it. No context at all goes by number.
  hv.matcheof = fc>=0 && hv.trail < hv.lead;
  bof = fc>=0 && hv.lead < hv.trail;
  if (FLAG(F) && !TT.F) fuzz = 0;
  if (fuzz>1) allfuzz = TT.F ? : hv.lead ? hv.lead-1 : 0;

  // The last line of the new side without a newline must end the file
  if (nlast>=0 && hv.nonl[nlast]) hv.matcheof = 1;

  // Where the header says the hunk starts (0 based, the lines before it)
  base = FLAG(R) ? TT.newline : TT.oldline;
  want = (hv.oldcount ? base-1 : base)+TT.offset;
  lo = TT.pos;
  hi = TT.nlines-hv.oldcount;
  if (want < lo) want = lo;
  if (want > hi) want = hi;

  for (ff = 0; ff <= allfuzz && !found && lo <= hi; ff++) {
    if (bof || hv.matcheof) {
      at = bof ? 0 : hi;
      if (at >= lo && at <= hi && match_at(&hv, at, ff)) found++;
    } else for (dd = 0; want+dd <= hi || want-dd >= lo; dd++) {
      at = want+dd;
      if (at <= hi && match_at(&hv, at, ff)) {
        found++;
        break;
      }
      at = want-dd;
      if (dd && at >= lo && match_at(&hv, at, ff)) {
        found++;
        break;
      }
    }
    if (found) break;
  }

  if (!found) {
    free(hv.len);
    free(hv.old);
    free(hv.text);
    free(hv.kind);
    free(hv.nonl);
    fail_hunk();

    return TT.state;
  }

  if (TT.v) xprintf("Hunk #%d succeeded at %ld.\n", TT.hunknum, at+1);
  base = (hv.oldcount ? base-1 : base);
  if (ff || at != base) TT.mismatch = 1;
  TT.offset = at-base;

  // We have a match.  Emit changed data.
  for (ii = TT.pos; ii < at; ii++) out_fileline(ii, file_term(ii));
  for (kk = ii = 0; ii < nn; ii++) {
    int term = !(ii == nlast && hv.nonl[ii]);

    if (hv.kind[ii] == rem) kk++;
    else if (hv.kind[ii] == ' ') out_fileline(at+kk++, term);
    else out_line(hv.text[ii], hv.len[ii], term);
  }
  TT.pos = at+hv.oldcount;

  llist_traverse(TT.current_hunk, do_line);
  TT.current_hunk = 0;
  free(hv.len);
  free(hv.old);
  free(hv.text);
  free(hv.kind);
  free(hv.nonl);
  TT.state = 1;

  return TT.state;
}

// read a filename that has been quoted or escaped
static char *unquote_file(char *filename)
{
  char *s = filename, *t, *newfile;

  // Return copy of file that wasn't quoted
  if (*s++ != '"' || !*s) return xstrdup(filename);

  // quoted and escaped filenames are larger than the original
  for (t = newfile = xmalloc(strlen(s) + 1); *s != '"'; s++) {
    // an escaped last character leaves no closing quote: not a quoted name
    if (!*s) {
      free(newfile);

      return xstrdup(filename);
    }
    if (!s[1]) error_exit("bad %s", filename);

    // don't accept escape sequences unless the filename is quoted
    if (*s != '\\') *t++ = *s;
    else if (*++s >= '0' && *s < '8') {
      *t++ = strtoul(s, &s, 8);
      s--;
    } else {
      if (!(*t = unescape(*s))) *t = *s;;
      t++;
    }
  }
  *t = 0;

  return newfile;
}

// -p path truncation. Returns the name without its leading components, or 0
// if it has fewer than -p asks for, or nothing is left of it.
static char *strip_name(char *name)
{
  char *s = name;
  int ii = 0;

  while (*s) {
    if (FLAG(p) && TT.p == ii) break;
    if (*s++ != '/') continue;
    while (*s == '/') s++;
    name = s;
    ii++;
  }
  if (FLAG(p) && ii < TT.p) return 0;
  if (!*name) return 0;

  // An absolute name or one with a ".." component leaves the directory
  for (s = name; *s; s++)
    if ((s == name || s[-1] == '/') && s[0] == '.' && s[1] == '.'
      && (!s[2] || s[2] == '/')) break;
  if (*s || *name == '/') {
    unsafe_name = 1;
    if (!unsafe_what) unsafe_what = name;

    return 0;
  }

  // dialectsh: nor may a directory on the way be a symlink that leads out of
  // the working directory (one that stays inside it is followed, as GNU patch
  // does); the last component is judged by the caller
  for (s = name; (s = strchr(s, '/')); s++) {
    struct stat st;
    char *dir = xstrndup(name, s-name), real[PATH_MAX], cwd[PATH_MAX];
    int bad = 0;

    if (!lstat(dir, &st) && S_ISLNK(st.st_mode)) {
      size_t len;

      // (fixed buffers: the library's malloc is not the runtime's)
      if (!realpath(dir, real) || !realpath(".", cwd)) bad = 1;
      else {
        len = strlen(cwd);
        bad = strncmp(real, cwd, len)
          || (real[len] && real[len] != '/' && len != 1);
      }
    }
    free(dir);
    if (bad) {
      unsafe_name = 1;
      if (!unsafe_what) unsafe_what = name;

      return 0;
    }
    while (s[1] == '/') s++;
  }

  return name;
}

// Open the file the hunk that was just read is for, and load it. The file
// is not changed until all its hunks applied. TT.skip stays set (the hunks
// of this file are read and dropped) if there is no file to patch.
static void open_target(char *oldname, char *newname, long oldsum,
  long newsum)
{
  char *src = FLAG(R) ? newname : oldname, *dst = FLAG(R) ? oldname : newname,
    *name = 0, *cand[2] = {oldname, newname};
  int del = !strcmp(dst, "/dev/null"), short_p = 0, create, ii, newmode = TT.newmode;
  long srcsum = FLAG(R) ? newsum : oldsum;
  struct stat st;

  TT.newmode = 0;
  TT.skip = 1;
  TT.del = del;
  unsafe_name = 0;
  unsafe_what = 0;

  // A file is created if the patch says it did not exist before (/dev/null,
  // or an empty old range: svn does not use /dev/null) and there is none.
  create = !strcmp(src, "/dev/null") || !srcsum;

  // The operand overrides *all* files mentioned in the patch, as it is: the
  // headers only say if the file is created or removed. Among existing files
  // prefer fewer components, then shorter basename, then shorter full name.
  if (toys.optc) name = toys.optargs[0];
  else if (del) {
    if (strcmp(src, "/dev/null") && !(name = strip_name(src))) short_p = 1;
  } else {
    size_t depth = SIZE_MAX, base = SIZE_MAX;

    for (ii = 0; ii < 2; ii++) {
      char *s;

      if (!strcmp(cand[ii], "/dev/null")) continue;
      if (!(s = strip_name(cand[ii]))) short_p = 1;
      else if (!lstat(s, &st)) {
        size_t dirs = 0, len = strlen(getbasename(s));
        char *p;

        if (!S_ISREG(st.st_mode)) {
          if (!name) name = s;
          continue;
        }
        for (p = s; *p; p++) if (*p=='/' && p[1]!='/') dirs++;
        if (dirs < depth || (dirs == depth && (len < base
            || (len == base && strlen(s) < strlen(name))))) {
          name = s;
          depth = dirs;
          base = len;
        }
      }
    }
    if (!name && create) name = strip_name(dst);
  }

  if (name && lstat(name, &st)) {
    if (del || !create) name = 0;
    else st.st_mode = 0;
  } else if (name) {
    // An empty range can insert at the start of an existing file.
    if (st.st_size && !strcmp(src, "/dev/null")) {
      error_msg("the patch would create the file %s, which already exists", name);
      toys.exitval = 1;

      return;
    }
    create = 0;
  }

  if (!name && unsafe_name) {
    error_msg("Ignoring potentially dangerous file name %s", unsafe_what);
    toys.exitval = 1;

    return;
  }
  if (!name) {
    error_msg("can't find file to patch at input line %ld", TT.lineno);
    if (short_p) fprintf(stderr, "Perhaps you used the wrong -p or --strip option?\n");
    fprintf(stderr, "No file to patch.  Skipping patch.\n");
    toys.exitval = 1;

    return;
  }
  if (!create && !S_ISREG(st.st_mode)) {
    error_msg("File %s is not a regular file -- refusing to patch", name);
    toys.exitval = 1;

    return;
  }

  TT.fname = xstrdup(name);
  if (create) {
    if (!FLAG(s)) printf("creating %s\n", name);
    if (!FLAG(dry_run)) {
      if (mkpath(name)) perror_exit("mkpath %s", name);
      TT.filein = xcreate(name, O_CREAT|O_EXCL|O_RDWR,
        newmode ? newmode : 0666);
      // GNU patch gives the git header mode exactly, not under the umask
      if (newmode) fchmod(TT.filein, newmode);
    }
  } else {
    if (!FLAG(s)) printf("patching %s\n", name);
    if (0 > (TT.filein = open(name, O_RDONLY|O_NOFOLLOW)) || fstat(TT.filein,
      &st) || !S_ISREG(st.st_mode)) {
      if (TT.filein != -1) error_msg("File %s is not a regular file -- refusing to patch", name);
      else perror_msg("%s", name);
      toys.exitval = 1;
      if (TT.filein != -1) close(TT.filein);
      TT.filein = -1;
      free(TT.fname);
      TT.fname = 0;

      return;
    }
  }
  TT.oid = 0;
  if (TT.filein != -1 && !fstat(TT.filein, &st)) {
    TT.oid = 1;
    TT.odev = (long)st.st_dev;
    TT.oino = (long)st.st_ino;
  }
  if (!FLAG(dry_run) && !del)
    TT.fileout = copy_tempfile(TT.filein, name, &TT.tempname);
  load_file(TT.filein);
  if (TT.filein != -1) xclose(TT.filein);
  TT.filein = -1;
  TT.skip = 0;
  TT.loaded = 1;
  TT.pos = TT.offset = TT.outbytes = TT.hunknum = 0;
}

// The hunk read is complete (its no-newline markers too): apply it, or drop
// it if its file is not being patched.
static int hunk_done(void)
{
  if (TT.skip || !TT.loaded) {
    dlist_terminate(TT.current_hunk);
    TT.state = 0;
    llist_traverse(TT.current_hunk, do_line);
    TT.current_hunk = 0;

    return 1;
  }

  return apply_one_hunk();
}

// Read a patch file and find hunks, opening/creating/deleting files.
// Call apply_one_hunk() on each hunk.

// state 0: Not in a hunk, look for +++.
// state 1: Found +++ file indicator, look for @@
// state 2: In hunk: counting initial context lines
// state 3: In hunk: getting body
// state 4: Hunk complete: a "\ No newline" line may still follow

void patch_main(void)
{
  int state = 0, patchlinenum = 0, strip = 0;
  char *oldname = 0, *newname = 0;

  // dialectsh: -d first, so -i and the operands name files in DIR, as GNU
  if (TT.d) xchdir(TT.d);
  if (toys.optc == 2) TT.i = toys.optargs[1];
  if (TT.i) TT.filepatch = xopenro(TT.i);
  TT.filein = TT.fileout = -1;

  // Loop through the lines in the patch file (-i or stdin) collecting hunks
  for (;;) {
    char *patchline = get_line(TT.filepatch, state == 2 || state == 3);

    if (patchline) {
      TT.lineno++;
      TT.anyline = 1;
    }

    // A complete hunk waits for a possible "\ No newline at end of file"
    if (state == 4) {
      if (patchline && *patchline == '\\') {
        dlist_add((void *)&TT.current_hunk, patchline);
        continue;
      }
      state = hunk_done();
    }
    if (!patchline) break;

    // dialectsh: git extended headers, outside a hunk
    if (state < 2) {
      char *g[] = {"rename from ", "copy from ", "old mode ",
        "GIT binary patch", 0}, *w[] = {"rename", "copy", "mode change",
        "binary patch"};
      int i;

      if (!strncmp(patchline, "diff --git ", 11)) {
        TT.recognized = 1;
        finish_oldfile();
        if (TT.gitpend) git_emptyfile();
        free(TT.gitnames);
        TT.gitnames = xstrdup(patchline+11);
        TT.newmode = 0;
      } else if (TT.gitnames && (!strncmp(patchline, "deleted file mode ", 18)
          || !strncmp(patchline, "new file mode ", 14))) {
        TT.gitpend = *patchline;
        TT.gitmode = strtol(patchline+(*patchline=='d' ? 18 : 14), 0, 8);
        TT.newmode = (*patchline=='d') == !!FLAG(R) ? TT.gitmode&0777 : 0;
      } else for (i = 0; g[i]; i++) if (!strncmp(patchline, g[i], strlen(g[i])))
        git_unsupported(w[i]);
    }

    // Other versions of patch accept damaged patches, so we need to also.
    if (strip || !patchlinenum++) {
      int len = strlen(patchline);
      if (len && patchline[len-1] == '\r') {
        if (!strip && !FLAG(s)) fprintf(stderr, "Removing DOS newlines\n");
        strip = 1;
        patchline[len-1] = 0;
      }
    }
    if (!*patchline) {
      free(patchline);
      patchline = xstrdup(" ");
    }

    // Are we assembling a hunk?
    if (state >= 2) {
      if (*patchline == '\\') dlist_add((void *)&TT.current_hunk, patchline);
      else if (*patchline==' ' || *patchline=='+' || *patchline=='-') {
        dlist_add((void *)&TT.current_hunk, patchline);

        if (*patchline != '+') TT.oldlen--;
        if (*patchline != '-') TT.newlen--;

        // Context line?
        if (*patchline==' ' && state==2) TT.context++;
        else state=3;

        // If we've consumed all expected hunk lines, apply the hunk.
        if (!TT.oldlen && !TT.newlen) state = 4;
      } else {
        free(patchline);
        dlist_terminate(TT.current_hunk);
        fail_hunk();
        state = 0;
      }
      continue;
    }

    // Open a new file?
    if (!strncmp("--- ", patchline, 4) || !strncmp("+++ ", patchline, 4)) {
      char *s, **name = &oldname;
      int i;

      if (*patchline == '+') {
        name = &newname;
        state = 1;
      }

      free(*name);
      finish_oldfile();
      TT.skip = 0;

      // Trim date from end of filename (if any). Date<=epoch means delete.
      for (s = patchline+4; *s && *s!='\t'; s++);
      i = atoi(s);
      if (i>1900 && i<=1970) *name = xstrdup("/dev/null");
      else {
        *s = 0;
        *name = unquote_file(patchline+4);
      }

      // We defer actually opening the file because svn produces broken
      // patches that don't signal they want to create a new file the
      // way the patch man page says, so you have to read the first hunk
      // and _guess_.

    // Start a new hunk?  Usually @@ -oldline,oldlen +newline,newlen @@
    // but a missing ,value means the value is 1.
    } else if (state == 1 && !strncmp("@@ -", patchline, 4)) {
      char *s = patchline+4;

      TT.gitpend = 0;
      TT.recognized = 1;

      // Read oldline[,oldlen] +newline[,newlen]

      // dialectsh: a header without all of that is an error, as in GNU patch,
      // and nothing behind the end of the line is read
      if (!hunk_range(&s, &TT.oldline, &TT.oldlen) || !strstart(&s, " +")
          || !hunk_range(&s, &TT.newline, &TT.newlen) || !strstart(&s, " @@"))
      {
        drop_file();
        toys.exitval = 2;
        error_msg("**** malformed patch at line %ld: %s", TT.lineno, patchline);
        free(patchline);
        break;
      }

      TT.context = 0;
      state = 2;

      // If this is the first hunk, open the file.
      if (!TT.loaded && !TT.skip) {
        if (oldname && newname)
          open_target(oldname, newname, TT.oldline+TT.oldlen,
            TT.newline+TT.newlen);
        else TT.skip = 1;
      }

      TT.hunknum++;

      continue;
    }

    // If we didn't continue above, discard this line.
    free(patchline);
  }

  // A patch that ends inside a hunk changes nothing of its file
  if (state == 2 || state == 3) {
    dlist_terminate(TT.current_hunk);
    TT.state = 0;
    llist_traverse(TT.current_hunk, do_line);
    TT.current_hunk = 0;
    drop_file();
    toys.exitval = 2;
    error_msg("**** unexpected end of file in patch");
  }
  finish_oldfile();
  if (TT.gitpend) git_emptyfile();
  free(TT.gitnames);
  if (TT.anyline && !TT.recognized) {
    toys.exitval = 2;
    error_msg("**** Only garbage was found in the patch input.");
  }

  free(TT.bkdev);
  free(TT.bkino);
  if (CFG_TOYBOX_FREE) {
    close(TT.filepatch);
    free(oldname);
    free(newname);
  }
}
