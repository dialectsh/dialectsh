// SPDX-License-Identifier: MIT
// compat.c - behaviour dsh and its utilities would otherwise take from the C library: with every C library, awk's
// random numbers, printf's %a, strverscmp and strerror's texts; with another C library than glibc (musl), glibc's
// strftime. MIT
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <time.h>
#include <locale.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <ctype.h>
#include <errno.h>
#include <langinfo.h>
#include <float.h>
#include "compat.h"

// random() and srandom() for awk's rand() and srand(), with one state per thread: each awk of a pipeline runs in a
// thread of its own, and a seeded awk gives its own sequence whatever runs beside it (libc's state is the process's).
// The numbers are glibc's, on every C library. Written from the published description of the generator (an additive
// lagged Fibonacci generator with 31 words of state, glibc's default), not from glibc's code:
// - x[0] is the seed (0 counts as 1), and x[1..30] follow by Park and Miller's minimal standard generator,
//   x[i] = 16807 x[i-1] mod (2^31 - 1), the seed taken as a signed 32-bit number;
// - x[31..33] repeat x[0..2], and from n = 34 on x[n] = x[n-3] + x[n-31] mod 2^32;
// - each call returns x[n] >> 1, and the first 310 of them (n = 34..343) are discarded by the seeding.
// The ring keeps the last 31 words: x[n] lands in slot n mod 31, where x[n-31] was, and x[n-3] is 28 slots on.
static _Thread_local struct {
  uint32_t x[31];
  int i, seeded;
} rnd;
void dsh_srandom(unsigned seed) {
  int32_t v = (int32_t)(seed ? seed : 1);
  rnd.x[0] = (uint32_t)v;
  for (int k = 1; k < 31; k++) {
    int64_t p = 16807 * (int64_t)v % 2147483647;
    v = (int32_t)(p < 0 ? p + 2147483647 : p);
    rnd.x[k] = (uint32_t)v;
  }
  // slots 0..2 already hold x[31..33]; x[34] goes to slot 3
  rnd.i = 3;
  rnd.seeded = 1;
  for (int k = 0; k < 310; k++)
    dsh_random();
}
long dsh_random(void) {
  if (!rnd.seeded)
    dsh_srandom(1);
  int i = rnd.i;
  uint32_t v = rnd.x[i] + rnd.x[(i + 28) % 31];
  rnd.x[i] = v;
  rnd.i = (i + 1) % 31;
  return (long)(v >> 1);
}

// strverscmp, written from its manual page: names compared as strcmp does, but runs of digits by their value. The runs
// are those around the first byte that differs, the equal digits before it included. A run with a leading zero reads as
// if a decimal point stood before it, and one with more leading zeros comes first: 000 00 01 010 09 0 1 9 10
static int isdig(char c) {
  return c >= '0' && c <= '9';
}
int dsh_strverscmp(const char *a, const char *b) {
  size_t i = 0;
  while (a[i] && a[i] == b[i])
    i++;
  int byte = (unsigned char)a[i] - (unsigned char)b[i], da = isdig(a[i]), db = isdig(b[i]);
  size_t start = i;
  while (start > 0 && isdig(a[start - 1]))
    start--;
  // no run on one side, or the runs are equal
  if ((!da && !db) || (start == i && !(da && db)))
    return byte;
  if (a[start] == '0' || b[start] == '0') {
    // one run is the beginning of the other: after nothing but zeros the longer one is first; else, and when both go
    // on, the byte decides (glibc, by observation)
    size_t k = start;
    while (k < i && a[k] == '0')
      k++;
    return (da && db) || k < i ? byte : da ? -1 : 1;
  }
  size_t ea = i, eb = i;
  while (isdig(a[ea]))
    ea++;
  while (isdig(b[eb]))
    eb++;
  return ea == eb ? byte : ea < eb ? -1 : 1;
}

// %a and %A, the printf conversion whose form C leaves to the library, written as glibc writes it on x86-64, on every C
// library. A double: the leading hex digit is 1 for a normal number and 0 for a subnormal one, whose exponent is then
// -1022 (0x0.0000000000001p-1022 where musl writes 0x1p-1074), and a carry from rounding goes into the leading digit
// (%.0a of 1.5 is 0x2p+0). A long double (x86's 64-bit significand): the leading digit holds the significand's top
// four bits (0x8p-3 for 1, where musl writes 0x1p+0; bash printf's hexfloat in lib/rt/bash_b.lua has the same rule),
// and a carry out of it makes 0x1 with the exponent 4 more. Both: without a precision the fraction has its trailing
// zeros dropped; a precision rounds the fraction to that many hex digits, a tie to an even last digit; inf and nan
// take no zero padding. spec is one conversion, %[-+ #0'][width][.precision][hlL](a|A); anything else (a *) goes to
// snprintf. The radix character is the locale's, as for printf. They return what snprintf returns: the length of the
// whole result, of which n-1 bytes are written.
typedef struct {
  char *b;
  size_t n, o;
} Ob;
static void ob(Ob *w, const char *s, size_t k) {
  for (size_t i = 0; i < k; i++, w->o++)
    if (w->o + 1 < w->n)
      w->b[w->o] = s[i];
}
static void obpad(Ob *w, char c, long k) {
  while (k-- > 0)
    ob(w, &c, 1);
}
typedef struct {
  int minus, plus, space, alt, zero, up;
  long width, prec;
} Aspec;
// the conversion's flags, width and precision; 0 when it is not one %a or %A
static int aspec(const char *spec, Aspec *a) {
  const char *p = spec + (*spec == '%');
  memset(a, 0, sizeof *a);
  a->prec = -1;
  for (;; p++) {
    if (*p == '-')
      a->minus = 1;
    else if (*p == '+')
      a->plus = 1;
    else if (*p == ' ')
      a->space = 1;
    else if (*p == '#')
      a->alt = 1;
    else if (*p == '0')
      a->zero = 1;
    else if (*p != '\'')
      break;
  }
  for (; *p >= '0' && *p <= '9'; p++)
    a->width = a->width < 100000000 ? a->width * 10 + (*p - '0') : a->width;
  if (*p == '.') {
    a->prec = 0;
    for (p++; *p >= '0' && *p <= '9'; p++)
      a->prec = a->prec < 100000000 ? a->prec * 10 + (*p - '0') : a->prec;
  }
  while (*p == 'h' || *p == 'l' || *p == 'L')
    p++;
  a->up = *p == 'A';
  return (*p == 'a' || *p == 'A') && !p[1];
}
// the number as its parts: cls 0 finite, 1 inf, 2 nan; the leading digit's value and nfd hex digits of fraction; the
// exponent of the leading digit; ld: the long double carry rule
static int hexfmt(char *b, size_t n, const Aspec *a, int neg, int cls, uint64_t lead, uint64_t frac, int nfd, int ex,
                  int ld) {
  const char *hex = a->up ? "0123456789ABCDEF" : "0123456789abcdef";
  const char *sign = neg ? "-" : a->plus ? "+" : a->space ? " " : "";
  Ob w = {b, n, 0};
  long width = a->width, prec = a->prec;
  if (cls) {
    const char *t = cls == 2 ? (a->up ? "NAN" : "nan") : (a->up ? "INF" : "inf");
    long len = (long)strlen(sign) + 3;
    if (!a->minus)
      obpad(&w, ' ', width - len);
    ob(&w, sign, strlen(sign));
    ob(&w, t, 3);
    if (a->minus)
      obpad(&w, ' ', width - len);
  } else {
    long nd = nfd, zeros = 0;
    if (prec < 0) {
      if (!frac)
        nd = 0;
      else
        while (!(frac & 15)) {
          frac >>= 4;
          nd--;
        }
    } else if (prec < nfd) {
      // the leading digit and the fraction as one number, rounded to the precision
      int sh = (int)(nfd - prec) * 4;
      uint64_t v = (lead << (4 * nfd) | frac) >> sh, rem = frac & ((1ULL << sh) - 1), half = 1ULL << (sh - 1);
      if (rem > half || (rem == half && (v & 1)))
        v++;
      lead = v >> (prec * 4);
      frac = v & ((1ULL << (prec * 4)) - 1);
      nd = prec;
      if (ld && lead > 15) {
        lead = 1;
        frac = 0;
        ex += 4;
      }
    } else
      zeros = prec - nfd;
    char digits[16];
    for (long i = nd - 1; i >= 0; i--, frac >>= 4)
      digits[i] = hex[frac & 15];
    char e[8];
    int el = 0;
    unsigned ue = (unsigned)(ex < 0 ? -ex : ex);
    do
      e[el++] = (char)('0' + ue % 10);
    while (ue /= 10);
    const char *rad = ".";
    size_t rl = 1;
    if (nd || zeros || a->alt) {
      rad = nl_langinfo(RADIXCHAR);
      if (!rad || !*rad)
        rad = ".";
      rl = strlen(rad);
    } else
      rl = 0;
    long len = (long)strlen(sign) + 3 + (long)rl + nd + zeros + 2 + el;
    if (!a->minus && !a->zero)
      obpad(&w, ' ', width - len);
    ob(&w, sign, strlen(sign));
    ob(&w, a->up ? "0X" : "0x", 2);
    if (!a->minus && a->zero)
      obpad(&w, '0', width - len);
    ob(&w, &hex[lead], 1);
    ob(&w, rad, rl);
    ob(&w, digits, (size_t)nd);
    obpad(&w, '0', zeros);
    ob(&w, a->up ? "P" : "p", 1);
    ob(&w, ex < 0 ? "-" : "+", 1);
    while (el)
      ob(&w, &e[--el], 1);
    if (a->minus)
      obpad(&w, ' ', width - len);
  }
  if (n)
    b[w.o < n ? w.o : n - 1] = 0;
  if (w.o > 2147483647) {
    errno = EOVERFLOW;
    return -1;
  }
  return (int)w.o;
}
int dsh_fmt_a(char *b, size_t n, const char *spec, double x) {
  Aspec a;
  if (!aspec(spec, &a))
    return snprintf(b, n, spec, x);
  uint64_t bits;
  memcpy(&bits, &x, sizeof bits);
  int be = (int)(bits >> 52 & 0x7ff);
  uint64_t frac = bits & ((1ULL << 52) - 1);
  return hexfmt(b, n, &a, (int)(bits >> 63), be == 0x7ff ? (frac ? 2 : 1) : 0, be != 0, frac, 13,
                be     ? be - 1023
                : frac ? -1022
                       : 0,
                0);
}
int dsh_fmt_La(char *b, size_t n, const char *spec, long double x) {
  Aspec a;
#if LDBL_MANT_DIG == 64
  if (aspec(spec, &a)) {
    // x86's 80-bit format: the 64-bit significand with its explicit leading bit, then 15 bits of exponent and the sign
    unsigned char r[sizeof x];
    memcpy(r, &x, sizeof x);
    uint64_t m;
    uint16_t se;
    memcpy(&m, r, 8);
    memcpy(&se, r + 8, 2);
    int be = se & 0x7fff;
    return hexfmt(b, n, &a, se >> 15, be == 0x7fff ? (m << 1 ? 2 : 1) : 0, m >> 60, m & ((1ULL << 60) - 1), 15,
                  m ? (be ? be - 16383 : -16382) - 3 : 0, 1);
  }
#else
  (void)a;
#endif
  return snprintf(b, n, spec, x);
}

// strerror and its variants with glibc's texts for Linux's error numbers, one table on every C library (musl words 74
// of them its own way, "I/O error" for EIO). build.sh links with -Wl,--wrap for strerror, strerror_r, __xpg_strerror_r
// and strerror_l, which sends every caller here: dialectsh, Lua's io, the modules, toybox, curl. A number outside the
// table goes to the library's own on glibc (a newer errno keeps its text); elsewhere it is "Unknown error N", as glibc
// words it. The texts are indexed by name, for architectures whose numbers differ.
static const char *const ERRTXT[] = {
    [0] = "Success",
    [EPERM] = "Operation not permitted",
    [ENOENT] = "No such file or directory",
    [ESRCH] = "No such process",
    [EINTR] = "Interrupted system call",
    [EIO] = "Input/output error",
    [ENXIO] = "No such device or address",
    [E2BIG] = "Argument list too long",
    [ENOEXEC] = "Exec format error",
    [EBADF] = "Bad file descriptor",
    [ECHILD] = "No child processes",
    [EAGAIN] = "Resource temporarily unavailable",
    [ENOMEM] = "Cannot allocate memory",
    [EACCES] = "Permission denied",
    [EFAULT] = "Bad address",
    [ENOTBLK] = "Block device required",
    [EBUSY] = "Device or resource busy",
    [EEXIST] = "File exists",
    [EXDEV] = "Invalid cross-device link",
    [ENODEV] = "No such device",
    [ENOTDIR] = "Not a directory",
    [EISDIR] = "Is a directory",
    [EINVAL] = "Invalid argument",
    [ENFILE] = "Too many open files in system",
    [EMFILE] = "Too many open files",
    [ENOTTY] = "Inappropriate ioctl for device",
    [ETXTBSY] = "Text file busy",
    [EFBIG] = "File too large",
    [ENOSPC] = "No space left on device",
    [ESPIPE] = "Illegal seek",
    [EROFS] = "Read-only file system",
    [EMLINK] = "Too many links",
    [EPIPE] = "Broken pipe",
    [EDOM] = "Numerical argument out of domain",
    [ERANGE] = "Numerical result out of range",
    [EDEADLK] = "Resource deadlock avoided",
    [ENAMETOOLONG] = "File name too long",
    [ENOLCK] = "No locks available",
    [ENOSYS] = "Function not implemented",
    [ENOTEMPTY] = "Directory not empty",
    [ELOOP] = "Too many levels of symbolic links",
    [ENOMSG] = "No message of desired type",
    [EIDRM] = "Identifier removed",
    [ECHRNG] = "Channel number out of range",
    [EL2NSYNC] = "Level 2 not synchronized",
    [EL3HLT] = "Level 3 halted",
    [EL3RST] = "Level 3 reset",
    [ELNRNG] = "Link number out of range",
    [EUNATCH] = "Protocol driver not attached",
    [ENOCSI] = "No CSI structure available",
    [EL2HLT] = "Level 2 halted",
    [EBADE] = "Invalid exchange",
    [EBADR] = "Invalid request descriptor",
    [EXFULL] = "Exchange full",
    [ENOANO] = "No anode",
    [EBADRQC] = "Invalid request code",
    [EBADSLT] = "Invalid slot",
    [EBFONT] = "Bad font file format",
    [ENOSTR] = "Device not a stream",
    [ENODATA] = "No data available",
    [ETIME] = "Timer expired",
    [ENOSR] = "Out of streams resources",
    [ENONET] = "Machine is not on the network",
    [ENOPKG] = "Package not installed",
    [EREMOTE] = "Object is remote",
    [ENOLINK] = "Link has been severed",
    [EADV] = "Advertise error",
    [ESRMNT] = "Srmount error",
    [ECOMM] = "Communication error on send",
    [EPROTO] = "Protocol error",
    [EMULTIHOP] = "Multihop attempted",
    [EDOTDOT] = "RFS specific error",
    [EBADMSG] = "Bad message",
    [EOVERFLOW] = "Value too large for defined data type",
    [ENOTUNIQ] = "Name not unique on network",
    [EBADFD] = "File descriptor in bad state",
    [EREMCHG] = "Remote address changed",
    [ELIBACC] = "Can not access a needed shared library",
    [ELIBBAD] = "Accessing a corrupted shared library",
    [ELIBSCN] = ".lib section in a.out corrupted",
    [ELIBMAX] = "Attempting to link in too many shared libraries",
    [ELIBEXEC] = "Cannot exec a shared library directly",
    [EILSEQ] = "Invalid or incomplete multibyte or wide character",
    [ERESTART] = "Interrupted system call should be restarted",
    [ESTRPIPE] = "Streams pipe error",
    [EUSERS] = "Too many users",
    [ENOTSOCK] = "Socket operation on non-socket",
    [EDESTADDRREQ] = "Destination address required",
    [EMSGSIZE] = "Message too long",
    [EPROTOTYPE] = "Protocol wrong type for socket",
    [ENOPROTOOPT] = "Protocol not available",
    [EPROTONOSUPPORT] = "Protocol not supported",
    [ESOCKTNOSUPPORT] = "Socket type not supported",
    [EOPNOTSUPP] = "Operation not supported",
    [EPFNOSUPPORT] = "Protocol family not supported",
    [EAFNOSUPPORT] = "Address family not supported by protocol",
    [EADDRINUSE] = "Address already in use",
    [EADDRNOTAVAIL] = "Cannot assign requested address",
    [ENETDOWN] = "Network is down",
    [ENETUNREACH] = "Network is unreachable",
    [ENETRESET] = "Network dropped connection on reset",
    [ECONNABORTED] = "Software caused connection abort",
    [ECONNRESET] = "Connection reset by peer",
    [ENOBUFS] = "No buffer space available",
    [EISCONN] = "Transport endpoint is already connected",
    [ENOTCONN] = "Transport endpoint is not connected",
    [ESHUTDOWN] = "Cannot send after transport endpoint shutdown",
    [ETOOMANYREFS] = "Too many references: cannot splice",
    [ETIMEDOUT] = "Connection timed out",
    [ECONNREFUSED] = "Connection refused",
    [EHOSTDOWN] = "Host is down",
    [EHOSTUNREACH] = "No route to host",
    [EALREADY] = "Operation already in progress",
    [EINPROGRESS] = "Operation now in progress",
    [ESTALE] = "Stale file handle",
    [EUCLEAN] = "Structure needs cleaning",
    [ENOTNAM] = "Not a XENIX named type file",
    [ENAVAIL] = "No XENIX semaphores available",
    [EISNAM] = "Is a named type file",
    [EREMOTEIO] = "Remote I/O error",
    [EDQUOT] = "Disk quota exceeded",
    [ENOMEDIUM] = "No medium found",
    [EMEDIUMTYPE] = "Wrong medium type",
    [ECANCELED] = "Operation canceled",
    [ENOKEY] = "Required key not available",
    [EKEYEXPIRED] = "Key has expired",
    [EKEYREVOKED] = "Key has been revoked",
    [EKEYREJECTED] = "Key was rejected by service",
    [EOWNERDEAD] = "Owner died",
    [ENOTRECOVERABLE] = "State not recoverable",
    [ERFKILL] = "Operation not possible due to RF-kill",
    [EHWPOISON] = "Memory page has hardware error",
};
static const char *errtxt(int e) {
  return e >= 0 && e < (int)(sizeof ERRTXT / sizeof *ERRTXT) ? ERRTXT[e] : 0;
}
#if defined(__GLIBC__)
char *__real_strerror(int e);
char *__real_strerror_l(int e, locale_t l);
char *__real_strerror_r(int e, char *b, size_t n);
int __real___xpg_strerror_r(int e, char *b, size_t n);
#else
static char *unknown(int e, char *b, size_t n) {
  snprintf(b, n, "Unknown error %d", e);
  return b;
}
#endif
char *__wrap_strerror(int e) {
  const char *t = errtxt(e);
  if (t)
    return (char *)t;
#if defined(__GLIBC__)
  return __real_strerror(e);
#else
  static _Thread_local char b[32];
  return unknown(e, b, sizeof b);
#endif
}
char *__wrap_strerror_l(int e, locale_t l) {
#if defined(__GLIBC__)
  const char *t = errtxt(e);
  return t ? (char *)t : __real_strerror_l(e, l);
#else
  (void)l;
  return __wrap_strerror(e);
#endif
}
// the XSI strerror_r: the text copied into b, then 0, ERANGE when it was cut, EINVAL for a number without a text
int __wrap___xpg_strerror_r(int e, char *b, size_t n) {
  const char *t = errtxt(e);
#if defined(__GLIBC__)
  if (!t)
    return __real___xpg_strerror_r(e, b, n);
#else
  char u[32];
  if (!t)
    t = unknown(e, u, sizeof u);
#endif
  size_t k = strlen(t);
  if (n) {
    size_t c = k < n ? k : n - 1;
    memcpy(b, t, c);
    b[c] = 0;
  }
  return !errtxt(e) ? EINVAL : k >= n ? ERANGE : 0;
}
#if defined(__GLIBC__)
// glibc's strerror_r is the GNU one (the XSI one is __xpg_strerror_r): it returns the text, put in b only when made
char *__wrap_strerror_r(int e, char *b, size_t n) {
  const char *t = errtxt(e);
  return t ? (char *)t : __real_strerror_r(e, b, n);
}
#else
int __wrap_strerror_r(int e, char *b, size_t n) {
  return __wrap___xpg_strerror_r(e, b, n);
}
#endif

// A strftime format with every %s (any flags, width or E/O) replaced by t as text, padded as glibc pads it: spaces up
// to the width, or zeros with the 0 flag (put before a minus sign too, "000000-21600"). The C library's %s reads the
// broken-down time back through mktime in the process's zone, wrong for a time in another zone and an hour off across
// a clock change in it; the caller knows t. Other conversions are copied whole (%_% stays one). Allocated; 0 without
// memory. A width past 65536 is left to the library. With gnu, padded as GNU date and the other coreutils pad it
// (gnulib's strftime): zeros by default, after a minus sign, spaces with _, none at all with -; + pads with zeros as 0
// does (no plus sign for %s), the last flag of _ - 0 + deciding.
static size_t epochfmt(char *g, const char *f, const char *ts, size_t tl, int gnu) {
  size_t o = 0;
  for (const char *p = f; *p; p++) {
    if (*p != '%') {
      if (g)
        g[o] = *p;
      o++;
      continue;
    }
    size_t k = 1;
    char pad = 0;
    long width = 0;
    while (p[k] && strchr(gnu ? "_-0^#+" : "_-0^#", p[k])) {
      if (strchr("_-0+", p[k]))
        pad = p[k] == '+' ? '0' : p[k];
      k++;
    }
    while (p[k] >= '0' && p[k] <= '9') {
      if (width <= 65536)
        width = width * 10 + (p[k] - '0');
      k++;
    }
    if (p[k] == 'E' || p[k] == 'O')
      k++;
    if (p[k] == 's' && width <= 65536 && gnu) {
      size_t sg = *ts == '-';
      char pc = pad == '_' ? ' ' : '0';
      if (pad == '-')
        width = 0;
      if (pc == ' ')
        for (long i = (long)tl; i < width; i++, o++)
          if (g)
            g[o] = ' ';
      if (sg) {
        if (g)
          g[o] = '-';
        o++;
      }
      if (pc == '0')
        for (long i = (long)tl; i < width; i++, o++)
          if (g)
            g[o] = '0';
      if (g)
        memcpy(g + o, ts + sg, tl - sg);
      o += tl - sg;
    } else if (p[k] == 's' && width <= 65536) {
      for (long i = (long)tl; i < width; i++, o++)
        if (g)
          g[o] = pad == '0' ? '0' : ' ';
      if (g)
        memcpy(g + o, ts, tl);
      o += tl;
    } else {
      size_t c = p[k] ? k + 1 : k;
      if (g)
        memcpy(g + o, p, c);
      o += c;
      if (!p[k])
        break;
    }
    p += k;
  }
  return o;
}
char *dsh_strftime_epoch(const char *f, long long t, int gnu) {
  char ts[24];
  size_t tl = (size_t)snprintf(ts, sizeof ts, "%lld", t);
  size_t n = epochfmt(0, f, ts, tl, gnu);
  char *g = malloc(n + 1);
  if (!g)
    return 0;
  epochfmt(g, f, ts, tl, gnu);
  g[n] = 0;
  return g;
}

#if !defined(__GLIBC__)
#undef strftime
#undef strftime_l
// strftime as glibc's in the C locale, dialectsh's own: English names, every conversion with glibc's flags (_ - 0 ^ #),
// widths and E and O modifiers, a conversion glibc does not know copied as written, years past 9999 and before 0,
// %s from the broken-down time and its offset, %Z from tm_zone (musl's prints only the names it made itself).
// The locale is not used: musl builds print the C locale's names (checked against glibc 2.44: drift D1)
typedef struct {
  char *b;
  size_t n, o;
  int full;
} Out;
static void put(Out *w, const char *s, size_t k) {
  if (w->o + k >= w->n) {
    w->full = 1;
    return;
  }
  memcpy(w->b + w->o, s, k);
  w->o += k;
}
static void putpad(Out *w, char c, long k) {
  while (k-- > 0 && !w->full)
    put(w, &c, 1);
}
static const char *const WD[] = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"};
static const char *const MO[] = {"January", "February", "March",     "April",   "May",      "June",
                                 "July",    "August",   "September", "October", "November", "December"};
static int leap(long long y) {
  return y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);
}
static long long fdiv(long long a, long long b) {
  long long q = a / b;
  return (a % b && (a < 0) != (b < 0)) ? q - 1 : q;
}
// the ISO 8601 week-based year and week: weeks run from Monday, and the Thursday of a date's week decides, its year
// being the week's year and its day of that year / 7 + 1 the week number
static void isoweek(const struct tm *tm, long long *year, int *week) {
  long long y = tm->tm_year + 1900LL;
  int thu = tm->tm_yday - (tm->tm_wday % 7 + 13) % 7 + 3;
  if (thu < 0) {
    y--;
    thu += 365 + leap(y);
  } else if (thu >= 365 + leap(y)) {
    thu -= 365 + leap(y);
    y++;
  }
  *year = y;
  *week = thu / 7 + 1;
}
static size_t fmt(Out *w, const char *f, const struct tm *tm);
// a string field: padded to the width with spaces, or zeros with the 0 flag
static void str(Out *w, const char *s, size_t k, char pad, long width, int up, int low) {
  if (width > (long)k)
    putpad(w, pad == '0' ? '0' : ' ', width - (long)k);
  for (size_t i = 0; i < k; i++) {
    char c = s[i];
    if (up && c >= 'a' && c <= 'z')
      c -= 32;
    if (low && c >= 'A' && c <= 'Z')
      c += 32;
    put(w, &c, 1);
  }
}
// a number: d digits by default (zeros; spaces for sp), at least the width; - drops the default padding
static void num(Out *w, long long v, int d, int sp, char pad, long width) {
  char t[24];
  int k = 0, neg = v < 0;
  unsigned long long u = neg ? -(unsigned long long)v : (unsigned long long)v;
  do {
    t[k++] = (char)('0' + u % 10);
    u /= 10;
  } while (u);
  long W = pad == '-' ? (width > 0 ? width : 0) : width > d ? width : d;
  char pc = pad == '0' ? '0' : pad == '_' || pad == '-' ? ' ' : sp ? ' ' : '0';
  long fill = W - k - neg;
  if (pc == ' ')
    putpad(w, ' ', fill);
  if (neg)
    put(w, "-", 1);
  if (pc == '0')
    putpad(w, '0', fill);
  while (k)
    put(w, &t[--k], 1);
}
static size_t fmt(Out *w, const char *f, const struct tm *tm) {
  for (; *f; f++) {
    if (*f != '%') {
      put(w, f, 1);
      continue;
    }
    const char *start = f;
    char pad = 0;
    int up = 0, swap = 0;
    long width = -1;
    char mod = 0;
    for (;; f++) {
      char c = f[1];
      if (c == '_' || c == '-' || c == '0')
        pad = c;
      else if (c == '^')
        up = 1;
      else if (c == '#')
        swap = 1;
      else
        break;
    }
    if (f[1] >= '0' && f[1] <= '9') {
      width = 0;
      while (f[1] >= '0' && f[1] <= '9') {
        if (width < 100000)
          width = width * 10 + (f[1] - '0');
        f++;
      }
    }
    if (f[1] == 'E' || f[1] == 'O') {
      mod = f[1];
      f++;
    }
    char c = f[1];
    if (c)
      f++;
    long long year = tm->tm_year + 1900LL;
    int hour12 = tm->tm_hour % 12 ? tm->tm_hour % 12 : 12;
    const char *sub = 0;
    long long iy;
    int iw, badup = up || (swap && c && strchr("bBh", c));
    if (mod && !strchr(mod == 'E' ? "%CPRTXYZcnprstuxyz" : "%BCGHIMPRSTUVWZbdeghjklmnprstuwyz", c))
      c = 0;
    switch (c) {
    case '%':
      str(w, "%", 1, pad, width, 0, 0);
      break;
    case 'n':
      str(w, "\n", 1, pad, width, 0, 0);
      break;
    case 't':
      str(w, "\t", 1, pad, width, 0, 0);
      break;
    case 'a':
    case 'A': {
      int i = tm->tm_wday;
      const char *s = i >= 0 && i < 7 ? WD[i] : "?";
      str(w, s, c == 'a' && *s != '?' ? 3 : strlen(s), pad, width, up || swap, 0);
      break;
    }
    case 'b':
    case 'h':
    case 'B': {
      int i = tm->tm_mon;
      const char *s = i >= 0 && i < 12 ? MO[i] : "?";
      str(w, s, c == 'B' || *s == '?' ? strlen(s) : 3, pad, width, up || swap, 0);
      break;
    }
    case 'p':
      str(w, tm->tm_hour >= 12 ? "PM" : "AM", 2, pad, width, 0, swap);
      break;
    case 'P':
      str(w, tm->tm_hour >= 12 ? "pm" : "am", 2, pad, width, 0, 0);
      break;
    case 'Z': {
      const char *z = tm->tm_zone ? tm->tm_zone : "";
      str(w, z, strlen(z), pad, width, up && !swap, swap);
      break;
    }
    case 'c':
      sub = "%a %b %e %H:%M:%S %Y";
      break;
    case 'D':
    case 'x':
      sub = "%m/%d/%y";
      break;
    case 'T':
    case 'X':
      sub = "%H:%M:%S";
      break;
    case 'R':
      sub = "%H:%M";
      break;
    case 'r':
      sub = "%I:%M:%S %p";
      break;
    case 'F': {
      char y[32];
      Out o = {y, sizeof y, 0, 0};
      num(&o, year, 1, 0, '-', -1);
      if (width - 6 > (long)o.o)
        putpad(w, pad == '0' ? '0' : ' ', width - 6 - (long)o.o);
      char m[16];
      Out p = {m, sizeof m, 0, 0};
      fmt(&p, "-%m-%d", tm);
      put(w, y, o.o);
      put(w, m, p.o);
      break;
    }
    case 'C':
      num(w, fdiv(year, 100), 1, 0, width < 0 && !pad ? '-' : pad, width);
      break;
    case 'Y':
      num(w, year, 1, 0, width < 0 && !pad ? '-' : pad, width);
      break;
    case 'G':
      isoweek(tm, &iy, &iw);
      num(w, iy, 1, 0, width < 0 && !pad ? '-' : pad, width);
      break;
    case 'g':
      isoweek(tm, &iy, &iw);
      num(w, (iy % 100 + 100) % 100, 2, 0, pad, width);
      break;
    case 'V':
      isoweek(tm, &iy, &iw);
      num(w, iw, 2, 0, pad, width);
      break;
    case 'y':
      num(w, (year % 100 + 100) % 100, 2, 0, pad, width);
      break;
    case 'm':
      num(w, tm->tm_mon + 1, 2, 0, pad, width);
      break;
    case 'd':
      num(w, tm->tm_mday, 2, 0, pad, width);
      break;
    case 'e':
      num(w, tm->tm_mday, 2, 1, pad, width);
      break;
    case 'H':
      num(w, tm->tm_hour, 2, 0, pad, width);
      break;
    case 'k':
      num(w, tm->tm_hour, 2, 1, pad, width);
      break;
    case 'I':
      num(w, hour12, 2, 0, pad, width);
      break;
    case 'l':
      num(w, hour12, 2, 1, pad, width);
      break;
    case 'M':
      num(w, tm->tm_min, 2, 0, pad, width);
      break;
    case 'S':
      num(w, tm->tm_sec, 2, 0, pad, width);
      break;
    case 'j':
      num(w, tm->tm_yday + 1, 3, 0, pad, width);
      break;
    case 'u':
      num(w, (tm->tm_wday + 6) % 7 + 1, 1, 0, pad, width);
      break;
    case 'w':
      num(w, tm->tm_wday, 1, 0, pad, width);
      break;
    case 'U':
      num(w, (tm->tm_yday - tm->tm_wday + 7) / 7, 2, 0, pad, width);
      break;
    case 'W':
      num(w, (tm->tm_yday - (tm->tm_wday - 1 + 7) % 7 + 7) / 7, 2, 0, pad, width);
      break;
    case 's': {
      // as glibc: the broken-down time read back by mktime in the process's zone, whatever zone it came from (awk's
      // strftime("%s", 0, 1) in Europe/Prague is -3600, as with gawk); dialectsh's callers that know the instant put
      // it in the format first (dsh_strftime_epoch)
      struct tm c = *tm;
      long long t = (long long)mktime(&c);
      // padded in front, as text
      char d[24];
      Out o = {d, sizeof d, 0, 0};
      num(&o, t, 1, 0, '-', -1);
      if (width > (long)o.o)
        putpad(w, pad == '0' ? '0' : ' ', width - (long)o.o);
      put(w, d, o.o);
      break;
    }
    case 'z': {
      long g = tm->tm_gmtoff;
      int neg = g < 0;
      unsigned long a = neg ? -(unsigned long)g : (unsigned long)g;
      long v = (long)(a / 3600 * 100 + a / 60 % 60);
      if (width > 0)
        putpad(w, pad == '0' ? '0' : ' ', width - 1);
      put(w, neg ? "-" : "+", 1);
      num(w, v, 4, 0, pad, width);
      break;
    }
    default:
      str(w, start, (size_t)(f - start + 1), pad, width, badup, 0);
    }
    if (sub) {
      char t[256];
      Out o = {t, sizeof t, 0, 0};
      fmt(&o, sub, tm);
      str(w, t, o.o, pad, width, up, 0);
    }
    if (w->full)
      return 0;
  }
  return w->o;
}
static size_t strftime_c(char *b, size_t n, const char *f, const struct tm *tm) {
  if (!n)
    return 0;
  Out w = {b, n, 0, 0};
  fmt(&w, f, tm);
  if (w.full)
    return 0;
  b[w.o] = 0;
  return w.o;
}

size_t dsh_strftime_l(char *b, size_t n, const char *f, const struct tm *tm, locale_t l) {
  (void)l;
  return strftime_c(b, n, f, tm);
}
size_t dsh_strftime(char *b, size_t n, const char *f, const struct tm *tm) {
  return strftime_c(b, n, f, tm);
}
#endif
#if defined(__BIONIC__)
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include <limits.h>
#include <sys/stat.h>
#undef realpath
#undef ttyname
// fd's path as this thread's table has it, in b[PATH_MAX]: 0, or -1 with errno
static int fdname(int fd, char *b) {
  char l[64];
  snprintf(l, sizeof l, "/proc/thread-self/fd/%d", fd);
  ssize_t n = readlink(l, b, PATH_MAX - 1);
  if (n < 0)
    return -1;
  if (n == PATH_MAX - 1) {
    errno = ENAMETOOLONG;
    return -1;
  }
  b[n] = 0;
  return 0;
}
// the link names the file only while that path still leads to it (a deleted file reads "... (deleted)")
static int samefile(int fd, const char *p) {
  struct stat a, b;
  return !fstat(fd, &a) && !stat(p, &b) && a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}
char *dsh_realpath(const char *p, char *out) {
  if (!p) {
    errno = EINVAL;
    return 0;
  }
  if (!*p) {
    errno = ENOENT;
    return 0;
  }
  int fd = open(p, O_PATH | O_CLOEXEC);
  if (fd < 0)
    return 0;
  char b[PATH_MAX];
  int r = fdname(fd, b), e = errno;
  if (!r && !samefile(fd, b)) {
    r = -1;
    e = ENOENT;
  }
  close(fd);
  if (r) {
    errno = e;
    return 0;
  }
  if (out)
    return strcpy(out, b);
  char *s = strdup(b);
  if (!s)
    errno = ENOMEM;
  return s;
}
char *dsh_ttyname(int fd) {
  static _Thread_local char b[PATH_MAX];
  if (!isatty(fd))
    return 0;
  if (fdname(fd, b))
    return 0;
  if (!samefile(fd, b)) {
    errno = ENOENT;
    return 0;
  }
  return b;
}
#endif
