// SPDX-License-Identifier: MIT
// vp_stdio.c - a strand's environment and standard streams for the bundled C applets (vp.h): vp_getenv/vp_setenv,
// vp_stdin/vp_stdout/vp_stderr, the streams an applet opens (vp_track), its reads and writes (vp_read, vp_getdelim)
// and the read error it reports (vp_rderror). A move out of core/vp.c. MIT
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include "vp_int.h"
#include "vp_strand.h"
extern char **environ;
// ---------- env, stdio
char **vp_environ(void) {
  return vp_cur && vp_cur->env ? vp_cur->env : environ;
}
char *vp_getenv(const char *k) {
  size_t n = strlen(k);
  for (char **e = vp_environ(); *e; e++)
    if (!strncmp(*e, k, n) && (*e)[n] == '=')
      return *e + n + 1;
  return 0;
}
// "r" streams are not dup'ed: they are a FILE on the strand's own fd number
/* a closed (or read-only) standard output or error: writes fail as write(2) would, EBADF, so a utility reports
   them (as it does when it runs as a process); not /dev/null, where they would quietly succeed */
static ssize_t sf_badw(void *c, const char *b, size_t n) {
  (void)c;
  (void)b;
  (void)n;
  errno = EBADF;
  return -1;
}
// no memory for a stream (each try below allocates): a utility ends as on a failed malloc, its message written with
// no FILE (dprintf takes no heap); other code gets sfb[i], made at start, on its own fd i. Never NULL: toybox's
// setvbuf(stdout) and error_exit's stderr do not check, so NULL would cause SIGSEGV under ulimit -v
static FILE *sfb[3];
int vp_sfnomem; // vp_sfnomem (DSH_TESTNOMEM=stream, tests only): a utility gets no stream
static ssize_t sfb_w(void *c, const char *b, size_t n) {
  ssize_t r;
  do
    r = write((int)(intptr_t)c, b, n);
  while (r < 0 && errno == EINTR);
  return r;
}
static ssize_t sfb_r(void *c, char *b, size_t n) {
  ssize_t r;
  do
    r = read((int)(intptr_t)c, b, n);
  while (r < 0 && errno == EINTR);
  return r;
}
// a stream of these calls: read (cookier) or write (cookiew; bad: writes fail, sf_badw)
#if defined(__BIONIC__)
// Bionic has no fopencookie; its funopen (BSD) takes the same calls with int counts
static int sfb_ri(void *c, char *b, int n) {
  return (int)sfb_r(c, b, (size_t)n);
}
static int sfb_wi(void *c, const char *b, int n) {
  return (int)sfb_w(c, b, (size_t)n);
}
static int sf_badwi(void *c, const char *b, int n) {
  return (int)sf_badw(c, b, (size_t)n);
}
static FILE *cookier(void *c) {
  return funopen(c, sfb_ri, 0, 0, 0);
}
static FILE *cookiew(void *c, int bad) {
  return funopen(c, 0, bad ? sf_badwi : sfb_wi, 0, 0);
}
#else
static FILE *cookier(void *c) {
  cookie_io_functions_t io = {0};
  io.read = sfb_r;
  return fopencookie(c, "r", io);
}
static FILE *cookiew(void *c, int bad) {
  cookie_io_functions_t io = {0};
  io.write = bad ? sf_badw : sfb_w;
  return fopencookie(c, "w", io);
}
#endif
void vp_sfbinit(void) {
  for (int i = 0; i < 3; i++) {
    sfb[i] = i ? cookiew((void *)(intptr_t)i, 0) : cookier((void *)(intptr_t)i);
    if (!sfb[i]) {
      static const char e[] = "dialectsh: not enough memory\n";
      ssize_t w = write(2, e, sizeof e - 1);
      (void)w;
      _exit(2);
    }
    setvbuf(sfb[i], 0, _IONBF, 0);
  }
}
// musl keeps the first 8 bytes of a stream's buffer for ungetc, and takes no buffer of fewer
#if defined(__GLIBC__) || defined(__BIONIC__)
#define UNGETROOM 0
#else
#define UNGETROOM 8
#endif
// what stdbuf asks for a utility's standard output or error (i 1 or 2): _STDBUF_O and _STDBUF_E hold L, or a size with
// 0 for no buffer, and the utilities that a shell of ours starts inherit them. -> 1: the buffering is set
int vp_stdbuf(FILE *f, int i) {
  const char *s = vp_getenv(i == 1 ? "_STDBUF_O" : "_STDBUF_E");
  if (!s || !*s)
    return 0;
  if (!strcmp(s, "L"))
    return !setvbuf(f, 0, _IOLBF, 0);
  if (strspn(s, "0123456789") != strlen(s))
    return 0;
  unsigned long n = strtoul(s, 0, 10);
  if (!n)
    return !setvbuf(f, 0, _IONBF, 0);
  // (a buffer of ours: glibc does not use the size without one. It ends with the utility, as toybox's own in main.c)
  char *b = n <= 1 << 24 ? vp_malloc(n + UNGETROOM) : 0;
  return b && !setvbuf(f, b, _IOFBF, n + UNGETROOM);
}
static FILE *sf(int i) {
  Vp *v = vp_cur;
  if (!v->f[i] && !(vp_sfnomem && v->kind == K_APPLET)) {
    v->f[i] = fdopen(i, i ? "w" : "r");
    /* (no memory is not a closed stream: that is said below. An unreadable standard input: reading must fail, not look
       empty; the output never goes there, where it would be lost without a word) */
    if (!v->f[i] && errno != ENOMEM)
      v->f[i] = i ? cookiew(0, 1) : fopen("/dev/null", "w");
    if (v->f[i] && i == 2)
      setvbuf(v->f[i], 0, _IONBF, 0);
    if (v->f[i] && i && v->kind == K_APPLET)
      vp_stdbuf(v->f[i], i);
  }
  if (!v->f[i]) {
    if (v->kind == K_APPLET && !v->closing && v->argv && v->argv[0]) {
      dprintf(2, "%s: not enough memory\n", v->argv[0]);
      vp_exit(vp_errstat(v->argv[0]));
    }
    return sfb[i];
  }
  return v->f[i];
}
FILE *vp_stdin(void) {
  return sf(0);
}
FILE *vp_stdout(void) {
  return sf(1);
}
FILE *vp_stderr(void) {
  return sf(2);
}
// fflush(NULL) must never reach other strands
int vp_fflush(FILE *f) {
  if (f)
    return fflush(f);
  int r = 0;
  for (int i = 1; i < 3; i++)
    if (vp_cur->f[i])
      r |= fflush(vp_cur->f[i]);
  return r;
}
int vp_fclose(FILE *f) {
  if (f && (f == sfb[0] || f == sfb[1] || f == sfb[2]))
    return 0;
  vp_disown(f, 0);
  for (int i = 0; i < 3; i++)
    if (vp_cur->f[i] == f)
      vp_cur->f[i] = 0;
  for (int i = 0; i < vp_cur->nfiles; i++)
    if (vp_cur->files[i] == f)
      vp_cur->files[i] = 0;
  return fclose(f);
}
// FILEs opened by an applet die with it. vp_trackroom makes a free slot first (0, ENOMEM, when it cannot), so that
// vp_track cannot fail after a stream exists: fdopen and fopencookie leave the descriptor or cookie to their caller
// when they fail, and a stream closed here would close it a second time (grep's cookie close, its close(fd)).
int vp_nomemtrack; // (DSH_TESTNOMEM=track, tests only: no slot for a utility's stream)
int vp_trackroom(void) {
  Vp *v = vp_cur;
  if (vp_nomemtrack && v->kind == K_APPLET) {
    errno = ENOMEM;
    return 0;
  }
  for (int i = 0; i < v->nfiles; i++)
    if (!v->files[i])
      return 1;
  FILE **q = realloc(v->files, (v->nfiles + 8) * sizeof *v->files);
  if (!q) {
    errno = ENOMEM;
    return 0;
  }
  v->files = q;
  memset(v->files + v->nfiles, 0, 8 * sizeof *v->files);
  v->nfiles += 8;
  return 1;
}
// (a stream the caller owns outright, fopen's, is closed when no slot can be made)
FILE *vp_track(FILE *f) {
  Vp *v = vp_cur;
  if (f) {
    if (!vp_trackroom()) {
      fclose(f);
      errno = ENOMEM;
      return 0;
    }
    for (int i = 0; i < v->nfiles; i++)
      if (!v->files[i]) {
        v->files[i] = f;
        break;
      }
  }
  return f;
}
// a utility's read stream on its own calls (tbshim.h); Bionic's funopen takes int counts, so its calls go through a
// small record the close frees
#if defined(__BIONIC__)
struct vpck {
  void *c;
  ssize_t (*rd)(void *, char *, size_t);
  int (*cl)(void *);
};
static int vpck_r(void *p, char *b, int n) {
  struct vpck *k = p;
  return (int)k->rd(k->c, b, (size_t)n);
}
static int vpck_c(void *p) {
  struct vpck *k = p;
  int r = k->cl ? k->cl(k->c) : 0;
  free(k);
  return r;
}
FILE *vp_cookie_r(void *c, ssize_t (*rd)(void *, char *, size_t), int (*cl)(void *)) {
  if (!vp_trackroom())
    return 0;
  struct vpck *k = malloc(sizeof *k);
  if (!k) {
    errno = ENOMEM;
    return 0;
  }
  k->c = c;
  k->rd = rd;
  k->cl = cl;
  FILE *f = funopen(k, vpck_r, 0, 0, vpck_c);
  if (!f) {
    int e = errno;
    free(k);
    errno = e;
    return 0;
  }
  return vp_track(f);
}
#else
FILE *vp_cookie_r(void *c, ssize_t (*rd)(void *, char *, size_t), int (*cl)(void *)) {
  cookie_io_functions_t io = {0};
  io.read = rd;
  io.close = cl;
  return vp_trackroom() ? vp_track(fopencookie(c, "r", io)) : 0;
}
#endif
FILE *vp_fdopen(int fd, const char *m) {
  if (fd == 0 && *m == 'r') {
    int fl = fcntl(0, F_GETFL);
    if (vp_cur && (fl < 0 || (fl & O_ACCMODE) == O_WRONLY))
      vp_cur->rderr = EBADF;
  }
  return vp_trackroom() ? vp_track(fdopen(fd, m)) : 0;
}
// a failed read that is not empty input: standard input, a directory read as a file, or a regular file or disk (EIO, a
// bad sector); other descriptors (sockets, terminals, /proc of an exited task) are left to the utility
static int rdfail(int f, int e) {
  struct stat st;
  return e != EAGAIN && e != ESRCH &&
         (f == 0 || e == EISDIR || (!fstat(f, &st) && (S_ISREG(st.st_mode) || S_ISBLK(st.st_mode))));
}
int vp_rderror(void) {
  return vp_cur ? vp_cur->rderr : 0;
}
// (a directory read as a file, sed '' . or sort .: a read error, not empty input)
ssize_t vp_read(int f, void *b, size_t n) {
  for (;;) {
    vp_poll();
    ssize_t r = read(f, b, n);
    if (r >= 0 || errno != EINTR) {
      if (r < 0 && vp_cur) {
        int e = errno;
        if (rdfail(f, e))
          vp_cur->rderr = e;
        errno = e;
      }
      return r;
    }
  }
}
void vp_wrnote(int fd, int e) {
  if (!vp_cur)
    return;
  if (fd == 1 && e && !vp_cur->wrerr) {
    vp_cur->wrerr = e;
    vp_cur->wrtold = 0;
  } else if (fd == 2 && !e)
    vp_cur->wrtold = 1;
}
// outfail([errno, told]) -> errno (0: every write to standard output succeeded), told (something was written to
// standard error since), message; the record becomes what is given, by default empty
int vpl_outfail(lua_State *L) {
  int e = vp_cur ? vp_cur->wrerr : 0, told = vp_cur ? vp_cur->wrtold : 0;
  if (vp_cur) {
    vp_cur->wrerr = (int)luaL_optinteger(L, 1, 0);
    vp_cur->wrtold = lua_toboolean(L, 2);
  }
  lua_pushinteger(L, e);
  lua_pushboolean(L, told);
  lua_pushstring(L, e ? strerror(e) : "");
  return 3;
}
// a builtin's write (printf, echo) is cut short only by a signal that ends the strand: a trapped one (trap : CHLD,
// USR1) runs its trap once the whole text is written, as in bash (else the output after the first pipe buffer was lost)
static int wrstop(void) {
  Vp *v = vp_cur;
  return !v->mask && (atomic_load(&v->pend) & ~atomic_load(&v->trapmask));
}
// -> 0, or -1 with errno; *left: the bytes at the end of s that were not written
static int wrall(int fd, const char *s, size_t n, size_t *left) {
  *left = n;
  while (n) {
    ssize_t r = write(fd, s, n);
    if (r < 0) {
      if (errno == EPIPE && !(atomic_load(&vp_cur->ignmask) & BIT(SIGPIPE)))
        vp_post(vp_cur, SIGPIPE); /* an ignored PIPE (inherited or trap '') is not posted, as the kernel drops it */
      if (errno == EINTR && !wrstop())
        continue;
      return -1;
    }
    s += r;
    n -= r;
    *left = n;
    if (n && wrstop()) { // it came as a part was written: nobody may be left to interrupt the write of the rest
      errno = EINTR;
      return -1;
    }
  }
  return 0;
}
int vpl_write(lua_State *L) {
  size_t n;
  int fd = vp_ckfd(L, 1);
  const char *s = luaL_checklstring(L, 2, &n);
  size_t left = 0;
  int r = wrall(fd, s, n, &left);
  if (fd == 1 || fd == 2) {
    int e = errno;
    vp_wrnote(fd, r < 0 ? e : 0);
    errno = e;
  }
  int results = ok(L, r);
  if (r < 0) { // the bytes written before the error: a caller that a signal interrupted goes on after them
    lua_pushinteger(L, (lua_Integer)(n - left));
    results++;
  }
  return results;
}
ssize_t vp_write(int f, const void *b, size_t n) {
  for (;;) {
    vp_poll();
    ssize_t r = write(f, b, n);
    if (r >= 0 || errno != EINTR)
      return r;
  }
}
ssize_t vp_writev(int f, const struct iovec *v, int n) {
  for (;;) {
    vp_poll();
    ssize_t r = writev(f, v, n);
    if (r >= 0 || errno != EINTR)
      return r;
  }
}
ssize_t vp_getdelim(char **l, size_t *z, int d, FILE *f) {
  size_t n = 0;
  if (!*l || !*z) {
    *z = 128;
    *l = vp_realloc(*l, *z);
  }
  int c;
  vp_poll();
  while ((c = getc_unlocked(f)) != EOF) {
    if (!(n & 65535) && n)
      vp_poll(); /* an endless line (/dev/zero) still ends on timeout or ^C */
    if (n + 2 > *z) {
      *z *= 2;
      *l = vp_realloc(*l, *z);
    }
    (*l)[n++] = c;
    if (c == d)
      break;
  }
  if (c == EOF && ferror(f)) {
    int e = errno ? errno : EIO;
    if (f == vp_cur->f[0] ? e != EAGAIN : rdfail(fileno(f), e))
      vp_cur->rderr = e;
    errno = e;
  }
  if (!n) {
    return -1;
  }
  (*l)[n] = 0;
  return n;
}
ssize_t vp_getline(char **l, size_t *z, FILE *f) {
  return vp_getdelim(l, z, '\n', f);
}
char *vp_strndup(const char *s, size_t n) {
  size_t k = strnlen(s, n);
  char *p = vp_malloc(k + 1);
  if (p) {
    memcpy(p, s, k);
    p[k] = 0;
  }
  return p;
}
char *vp_getcwd(char *b, size_t n) {
  char t[8192];
  if (b)
    return getcwd(b, n);
  return getcwd(t, sizeof t) ? vp_strdup(t) : 0;
}
// per-applet environment; the array may have been replaced by the applet, strings are tracked heap
int vp_unsetenv(const char *k) {
  size_t n = strlen(k);
  char **e = vp_environ(), **w = e;
  for (; *e; e++)
    if (!(!strncmp(*e, k, n) && (*e)[n] == '='))
      *w++ = *e;
  *w = 0;
  return 0;
}
int vp_setenv(const char *k, const char *v, int o) {
  if (!o && vp_getenv(k))
    return 0;
  vp_unsetenv(k);
  int c = 0;
  for (char **e = vp_environ(); *e; e++)
    c++;
  char **n = vp_malloc((c + 2) * sizeof *n);
  memcpy(n, vp_environ(), c * sizeof *n);
  char *s = vp_malloc(strlen(k) + strlen(v) + 2);
  sprintf(s, "%s=%s", k, v);
  n[c] = s;
  n[c + 1] = 0;
  vp_cur->env = n;
  return 0;
}
int vp_puts(const char *s) {
  return fputs(s, vp_stdout()) < 0 || putc(10, vp_stdout()) < 0 ? -1 : 1;
}
void vp_perror(const char *s) {
  fprintf(vp_stderr(), "%s: %s\n", s, strerror(errno));
}
char ***vp_environp(void) {
  return &vp_cur->env;
}
