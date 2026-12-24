// Applets: ordinary C main()s. SPDX-License-Identifier: MIT
#include "vp.h"
#include <errno.h>
#include <zlib.h>
#include <time.h>
#include <signal.h>
int awk_main(int, char **);
static int rd(int f, char *b, int n) {
  int r;
  while ((r = read(f, b, n)) < 0 && errno == EINTR)
    vp_poll();
  return r;
}
static int wr(const char *b, int n) {
  while (n) {
    int r = write(1, b, n);
    if (r < 0) {
      if (errno == EINTR) {
        vp_poll();
        continue;
      }
      return -1;
    }
    b += r;
    n -= r;
    if (n)
      vp_poll(); // (a signal that came as a part was written)
  }
  return 0;
}
static int cat_main(int c, char **v) {
  char *b = vp_malloc(65536);
  int st = 0;
  for (int i = 1; i < c || c == 1; i++) {
    int f = 0;
    if (c > 1 && strcmp(v[i], "-")) {
      f = vp_open(v[i], O_RDONLY);
      if (f < 0) {
        fprintf(vp_stderr(), "cat: %s: %s\n", v[i], strerror(errno));
        st = 1;
        continue;
      }
    }
    int r;
    while ((r = rd(f, b, 65536)) > 0)
      if (wr(b, r)) {
        fprintf(vp_stderr(), "cat: write error: %s\n", strerror(errno));
        return 1;
      }
    if (r < 0) {
      fprintf(vp_stderr(), "cat: %s: %s\n", c > 1 ? v[i] : "-", strerror(errno));
      st = 1;
    }
    if (f)
      close(f);
    if (c == 1)
      break;
  }
  return st;
}
// reads byte-wise from non-seekable input so nothing after the last line is consumed
static int head_main(int c, char **v) {
  long n = 10;
  int i = 1, bytes = 0;
  while (i < c && v[i][0] == '-' && v[i][1]) {
    char *a = v[i] + 1;
    if (*a == 'n' || *a == 'c') {
      bytes = *a == 'c';
      a = a[1] ? a + 1 : (++i < c ? v[i] : 0);
      if (!a) {
        fprintf(vp_stderr(), "head: option requires an argument\n");
        return 1;
      }
    }
    n = atol(a);
    i++;
  }
  int f = 0;
  if (i < c && strcmp(v[i], "-") && (f = vp_open(v[i], O_RDONLY)) < 0) {
    fprintf(vp_stderr(), "head: %s: %s\n", v[i], strerror(errno));
    return 1;
  }
  char b[4096];
  int seek = lseek(f, 0, SEEK_CUR) >= 0;
  while (n > 0) {
    int r = rd(f, b, seek ? (long)sizeof b : bytes ? (n < (long)sizeof b ? n : (long)sizeof b) : 1);
    if (r <= 0)
      break;
    int k = 0;
    if (bytes) {
      k = r < n ? r : n;
      n -= k;
    } else
      while (k < r && n > 0)
        if (b[k++] == '\n')
          n--;
    if (k < r)
      lseek(f, k - r, SEEK_CUR);
    if (wr(b, k))
      return 1;
  }
  return 0;
}
static int wc_main(int c, char **v) {
  char *b = vp_malloc(65536);
  int a = 1, fl = 0, st = 0;
  while (a < c && v[a][0] == '-' && v[a][1]) {
    for (char *o = v[a] + 1; *o; o++) {
      if (*o == 'l')
        fl |= 1;
      else if (*o == 'w')
        fl |= 2;
      else if (*o == 'c')
        fl |= 4;
      else {
        fprintf(vp_stderr(), "wc: unsupported option -%c\n", *o);
        return 2;
      }
    }
    a++;
  }
  if (!fl)
    fl = 7;
  int one = !(fl & (fl - 1));
  long T[3] = {0};
  int nf = c - a;
  int k = a;
  do {
    int f = 0;
    if (k < c && (f = vp_open(v[k], O_RDONLY)) < 0) {
      fprintf(vp_stderr(), "wc: %s: %s\n", v[k], strerror(errno));
      st = 1;
      continue;
    }
    long x[3] = {0};
    int in = 0, r;
    while ((r = rd(f, b, 65536)) > 0) {
      x[2] += r;
      for (int i = 0; i < r; i++) {
        x[0] += b[i] == '\n';
        int s = b[i] == ' ' || (b[i] >= 9 && b[i] <= 13);
        if (s)
          in = 0;
        else if (!in) {
          in = 1;
          x[1]++;
        }
      }
    }
    int w = one && nf < 2 ? 1 : nf ? 1 : 7;
    const char *sp = "";
    for (int i = 0; i < 3; i++)
      if (fl >> i & 1) {
        fprintf(vp_stdout(), "%s%*ld", sp, w, x[i]);
        sp = " ";
        T[i] += x[i];
      }
    if (k < c)
      fprintf(vp_stdout(), " %s", v[k]);
    fputc('\n', vp_stdout());
    if (f)
      close(f);
  } while (++k < c);
  if (nf > 1) {
    const char *sp = "";
    for (int i = 0; i < 3; i++)
      if (fl >> i & 1) {
        fprintf(vp_stdout(), "%s%ld", sp, T[i]);
        sp = " ";
      }
    fprintf(vp_stdout(), " total\n");
  }
  return st;
}
static int seq_main(int c, char **v) {
  long a = c > 2 ? atol(v[1]) : 1, z = atol(v[c - 1]);
  for (; a <= z; a++) {
    if (fprintf(vp_stdout(), "%ld\n", a) < 0)
      return 1;
    if (!(a & 1023))
      vp_poll();
  }
  return 0;
}
static int yes_main(int c, char **v) {
  char b[4096];
  int n = 0;
  const char *s = c > 1 ? v[1] : "y";
  while (n < 3000)
    n += sprintf(b + n, "%.900s\n", s);
  while (!wr(b, n))
    vp_poll();
  return 1;
}
static int sleep_main(int c, char **v) {
  if (c < 2) {
    fprintf(vp_stderr(), "sleep: missing operand\n");
    return 1;
  }
  double d = atof(v[1]);
  struct timespec t = {(time_t)d, (long)((d - (long)d) * 1e9)};
  while (nanosleep(&t, &t) && errno == EINTR)
    vp_poll();
  return 0;
}
static int sort_cmp(const void *a, const void *b) {
  return strcmp(*(char **)a, *(char **)b);
}
static int sort_main(int c, char **v) {
  (void)c;
  (void)v;
  char *l = 0;
  size_t z = 0;
  ssize_t r;
  char **a = 0;
  size_t n = 0, k = 0;
  while ((r = getline(&l, &z, vp_stdin())) > 0) {
    if (l[r - 1] == '\n')
      l[r - 1] = 0;
    if (n == k) {
      k = k ? k * 2 : 256;
      a = vp_realloc(a, k * sizeof *a);
    }
    a[n++] = vp_strdup(l);
  }
  free(l);
  qsort(a, n, sizeof *a, sort_cmp);
  for (size_t i = 0; i < n; i++)
    fprintf(vp_stdout(), "%s\n", a[i]);
  return 0;
}
static int gzip_main(int c, char **v) {
  int d = !strcmp(v[0], "gunzip") || !strcmp(v[0], "zcat");
  for (int i = 1; i < c; i++)
    if (!strcmp(v[i], "-d") || !strcmp(v[i], "-dc"))
      d = 1;
  z_stream s = {0};
  unsigned char *in = vp_malloc(65536), *out = vp_malloc(65536);
  if (d ? inflateInit2(&s, 31) : deflateInit2(&s, 6, Z_DEFLATED, 31, 8, 0))
    return 1;
  int r = 0, fl = 0, rc = Z_OK;
  do {
    r = rd(0, (char *)in, 65536);
    if (r < 0)
      break;
    s.next_in = in;
    s.avail_in = r;
    fl = r ? Z_NO_FLUSH : Z_FINISH;
    do {
      s.next_out = out;
      s.avail_out = 65536;
      rc = d ? inflate(&s, Z_NO_FLUSH) : deflate(&s, fl);
      if (wr((char *)out, 65536 - s.avail_out)) {
        rc = -99;
        goto e;
      }
    } while (s.avail_out == 0);
  } while (r && rc != Z_STREAM_END);
e:
  if (d)
    inflateEnd(&s);
  else
    deflateEnd(&s);
  return r < 0 || rc != Z_STREAM_END;
}
#if DSH_TESTAPPLETS /* applets for the runtime's own tests: not in normal builds */
static int leak_main(int c, char **v) {
  (void)c;
  vp_malloc(1 << 20);
  vp_open("/dev/null", O_RDONLY);
  if (chdir("/"))
    return 9;
  setvbuf(vp_stdout(), 0, _IOFBF, 0);
  fprintf(vp_stdout(), "leaky\n");
  vp_exit(atoi(v[1] ? v[1] : "0"));
}
// xcrash (a child) and xcrasht (a thread of the shell) [segv|abort|bus|fpe|ill|stack|altguard]: the crash report's
// tests (t/crash.sh). bus, fpe and ill are raised (an integer division by zero does not trap on every CPU); altguard
// writes the byte below this thread's signal stack, where a handler that outgrew it would write next
static int deep(volatile char *p) {
  volatile char b[4096];
  b[0] = *p;
  return b[0] == 'x' ? 0 : deep(b) + b[1];
}
static int crash_main(int c, char **v) {
  const char *m = c > 1 ? v[1] : "segv";
  if (!strcmp(m, "abort"))
    abort();
  if (!strcmp(m, "stack"))
    return deep("");
  if (!strcmp(m, "altguard")) {
    stack_t ss;
    if (sigaltstack(0, &ss) || (ss.ss_flags & SS_DISABLE))
      return 3;
    ((volatile char *)ss.ss_sp)[-1] = 1;
    return 0;
  }
  if (!strcmp(m, "bus") || !strcmp(m, "fpe") || !strcmp(m, "ill"))
    raise(*m == 'b' ? SIGBUS : *m == 'f' ? SIGFPE : SIGILL);
  *(volatile int *)0 = 1;
  return 0;
}
static int env0_main(int c, char **v) {
  if (c < 2)
    return 2;
  char *e = vp_getenv(v[1]);
  fprintf(vp_stdout(), "%s\n", e ? e : "(unset)");
  return 0;
}
// clang-format off: core/appcheck.lua reads the TESTAPPLETS define and vp_applets[]={...} in this shape
#define TESTAPPLETS {"xleak",leak_main},{"xcrash",crash_main},{"xcrasht",crash_main},{"xgetenv",env0_main},
#else
#define TESTAPPLETS
#endif
const Applet vp_applets[]={{"cat",cat_main},{"head",head_main},{"wc",wc_main},{"seq",seq_main},{"yes",yes_main},{"sleep",sleep_main},{"sort",sort_main},{"gzip",gzip_main},{"gunzip",gzip_main},{"zcat",gzip_main},{"awk",awk_main},TESTAPPLETS {0,0}};
// clang-format on
