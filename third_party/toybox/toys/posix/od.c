/* od.c - Provide octal/hex dumps of data
 *
 * Copyright 2012 Andre Renaud <andre@bluewatersys.com>
 * Copyright 2012 Rob Landley <rob@landley.net>
 *
 * See http://opengroup.org/onlinepubs/9699919799/utilities/od.html

USE_OD(NEWTOY(od, "aBDeFfHOXS:\376(strings):;\377(endian):ilj(skip-bytes)#v(output-duplicates)w(width)#<1=16N(read-bytes)#xsodcbA(address-radix):t(format)*", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config OD
  bool "od"
  default y
  help
    usage: od [-bcdosxv] [-j #] [-N #] [-w #] [-A doxn] [-t acdfoux[#]]

    Dump data in octal/hex.

    -A	Address base (decimal, octal, hexadecimal, none)
    -j	Skip this many bytes of input
    -N	Stop dumping after this many bytes
    -t	Output type a(scii) c(har) d(ecimal) f(loat) o(ctal) u(nsigned) (he)x
    	plus optional size in bytes
    	aliases: -b=-t o1, -c=-t c, -d=-t u2, -o=-t o2, -s=-t d2, -x=-t x2
    -v	Don't collapse repeated lines together
    -w	Total line width in bytes (default 16)
*/

#define FOR_od
#include "toys.h"

GLOBALS(
  struct arg_list *t;
  char *A;
  long N, w, j;
  char *endian, *strings, *S;

  int address_idx, big, opened;
  unsigned types, leftover, star;
  char *buf; // Points to buffers[0] or buffers[1].
  char *bufs[2]; // Used to detect duplicate lines.
  off_t pos;
)

static char *ascii = "nulsohstxetxeotenqackbel bs ht nl vt ff cr so si"
  "dledc1dc2dc3dc4naksynetbcan emsubesc fs gs rs us sp";

struct odtype {
  int type;
  int size;
  int z; // dialectsh: the z suffix, the bytes as text after the line
};

// dialectsh: the fewest digits that read back as the same value, as GNU od
static void od_float(char *buf, long double ld, int size)
{
  int p;

  for (p = 1; p < 40; p++) {
    sprintf(buf, "%.*Lg", p, ld);
    if (size == sizeof(float) ? strtof(buf, 0) == (float)ld
        : size == sizeof(double) ? strtod(buf, 0) == (double)ld
        : strtold(buf, 0) == ld) break;
  }
}

static int od_out_t(struct odtype *t, char *buf, int *offset)
{
  unsigned k;
  int throw = 0, pad = 0;

  // Handle ascii
  if (t->type < 2) {
    char c = TT.buf[(*offset)++];

    pad += 4;
    if (!t->type) {
      c &= 127;
      if (c<=32) sprintf(buf, "%.3s", ascii+(3*c));
      else if (c==127) strcpy(buf, "del");
      else sprintf(buf, "%c", c);
    } else {
      char *bfnrtav = "\b\f\n\r\t\a\v", *s = strchr(bfnrtav, c);
      if (s) sprintf(buf, "\\%c", "bfnrtav0"[s-bfnrtav]);
      else if (c < 32 || c >= 127) sprintf(buf, "%03o", c);
      else {
        // TODO: this should be UTF8 aware.
        sprintf(buf, "%c", c);
      }
    }
  } else if (CFG_TOYBOX_FLOAT && t->type == 6) {
    long double ld;
    union {float f; double d; long double ld;} fdl;

    memcpy(&fdl, TT.buf+*offset, t->size);
    *offset += t->size;
    // (dialectsh: --endian=big turns the bytes around first)
    if (TT.big != IS_BIG_ENDIAN) {
      char *b = (char *)&fdl, c;
      int k;

      for (k = 0; k < t->size/2; k++)
        c = b[k], b[k] = b[t->size-1-k], b[t->size-1-k] = c;
    }
    if (sizeof(float) == t->size) {
      ld = fdl.f;
      pad += 16;
    } else if (sizeof(double) == t->size) {
      ld = fdl.d;
      pad += 25;
    } else if (sizeof(long double) == t->size) {
      ld = fdl.ld;
      pad += 30;
    } else error_exit("bad -tf '%d'", t->size);

    od_float(buf, ld, t->size);
  // Integer types
  } else {
    unsigned long long ll = 0, or;
    char *c[] = {"%*lld", "%*llu", "%0*llo", "%0*llx"}, *class = c[t->type-2];

    // Work out width of field
    if (t->size == 8) {
      or = -1LL;
      if (t->type == 2) or >>= 1;
    } else or = (1LL<<(8*t->size))-1;
    throw = sprintf(buf, class, 0, or);

    // Accumulate integer based on size argument
    for (k=0; k < t->size; k++) {
      or = TT.buf[(*offset)++];
      ll |= or << (8*(TT.big ? t->size-k-1 : k));
    }

    // Handle negative values
    if (t->type == 2) {
      or = sizeof(or) - t->size;
      throw++;
      if (or && (ll & (1l<<((8*t->size)-1))))
        ll |= ((or<<(8*or))-1) << (8*t->size);
    }

    sprintf(buf, class, throw, ll);
    pad += throw+1;
  }

  return pad;
}

static long od_gcd(long a, long b)
{
  while (b) {
    long t = a%b;

    a = b;
    b = t;
  }

  return a;
}

static void od_outline(void)
{
  char buf[128], *abases[] = {"", "%07lld", "%07llo", "%06llx"};
  struct odtype *types = (struct odtype *)toybuf;
  int i, j, len, pad, lcm;

  if (TT.leftover<TT.w) memset(TT.buf+TT.leftover, 0, TT.w-TT.leftover);

  // Handle duplciate lines as *
  if (!FLAG(v) && TT.j != TT.pos && TT.leftover
    && !smemcmp(TT.bufs[0], TT.bufs[1], TT.w))
  {
    if (!TT.star) {
      xputs("*");
      TT.star++;
    }

  // Print line position
  } else {
    TT.star = 0;

    // off_t varies so expand it to largest possible size
    xprintf(abases[TT.address_idx], (long long)TT.pos);
    if (!TT.leftover) {
      if (TT.address_idx) xputc('\n');
      return;
    }
  }

  TT.pos += len = TT.leftover;
  TT.leftover = 0;
  if (TT.star) return;

  // (dialectsh: columns as GNU od lays them out: each type's fields keep
  // their own width, and when several types are shown every type spans the
  // same width for the least common multiple of their sizes, the narrower
  // ones spreading the difference over their fields; lines after the first
  // are indented by the width of the address)
  for (i = 0, lcm = 1; i<TT.types; i++) {
    int bytes = 0;

    od_out_t(types+i, buf, &bytes);
    lcm = lcm/od_gcd(lcm, bytes)*bytes;
  }
  for (i = pad = 0; i<TT.types; i++) {
    int bytes = 0;

    j = od_out_t(types+i, buf, &bytes);
    if ((lcm/bytes)*j > pad) pad = (lcm/bytes)*j;
  }

  // For each output type, print one line
  for (i=0; i<TT.types; i++) {
    int size = 0, w = od_out_t(types+i, buf, &size), n = lcm/size,
      extra = pad-n*w;

    int printed = 0, full = 0;

    for (j = 0; j<len;) {
      int bytes = j, k = (j%lcm)/size;

      od_out_t(types+i, buf, &bytes);
      k = w + extra*(k+1)/n - extra*k/n + (i && !j ? "\0\7\7\6"[TT.address_idx] : 0);
      xprintf("%*s", k, buf);
      printed += maxof(k, (int)strlen(buf));
      j = bytes;
    }
    // (dialectsh: the z suffix: the line padded to its full width, then its
    // bytes between > and < with a . for what is not printable)
    if (types[i].z) {
      for (j = 0; j<TT.w; j += size) {
        int k = (j%lcm)/size;

        full += w + extra*(k+1)/n - extra*k/n + (i && !j ? "\0\7\7\6"[TT.address_idx] : 0);
      }
      xprintf("%*s  >", full-printed, "");
      for (j = 0; j<len; j++) xputc(isprint(TT.buf[j]) ? TT.buf[j] : '.');
      xputc('<');
    }
    xputc('\n');
  }

  // Toggle buffer for "same as last time" check.
  TT.buf = (TT.buf == TT.bufs[0]) ? TT.bufs[1] : TT.bufs[0];
}

// Loop through input files
static void do_od(int fd, char *name)
{
  TT.opened = 1;
  // Skip input, possibly more than one entire file.
  if (TT.j > TT.pos) {
    off_t pos = TT.j-TT.pos, off;
    struct stat st;

    // dialectsh: a seek goes past the end of a file, so a regular file's
    // size is all it can skip; one of size 0 (/proc) is read through
    if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_size < pos) {
      if (st.st_size) {
        TT.pos += st.st_size;
        return;
      }
      while (pos > 0) {
        char sk[4096];
        int len = read(fd, sk, pos < sizeof(sk) ? pos : sizeof(sk));

        if (len < 1) break;
        pos -= len;
        TT.pos += len;
      }
      if (TT.j > TT.pos) return;
      pos = 0;
    }
    off = lskip(fd, pos);

    if (off >= 0) TT.pos += pos-off;
    if (TT.j > TT.pos) return;
  }

  for(;;) {
    char *buf = TT.buf + TT.leftover;
    int len = TT.w - TT.leftover;

    if (FLAG(N)) {
      if (!TT.N) break;
      if (TT.N < len) len = TT.N;
    }

    len = readall(fd, buf, len);
    if (len < 0) {
      perror_msg_raw(name);
      break;
    }
    if (TT.N) TT.N -= len;
    TT.leftover += len;
    if (TT.leftover < TT.w) break;

    od_outline();
  }
}

// Handle one -t argument (including implicit ones)
static void append_base(char *base)
{
  char *s = base;
  struct odtype *types = (struct odtype *)toybuf;
  int type;

  for (;;) {
    int size = 1;

    if (!*s) return;
    if (TT.types >= sizeof(toybuf)/sizeof(struct odtype)) break;
    if (-1 == (type = stridx("acduox"USE_TOYBOX_FLOAT("f"), *(s++))))
      error_exit("invalid character '%c' in type string '%s'", s[-1], base);

    if (isdigit(*s)) {
      size = strtol(s, &s, 10);
      if (type < 2 && size != 1) break;
      if (CFG_TOYBOX_FLOAT && type == 6 && size == sizeof(long double));
      else if (size < 1 || size > 8) break;
    } else if (CFG_TOYBOX_FLOAT && type == 6) {
      int sizes[] = {sizeof(float), sizeof(double), sizeof(long double)};
      if (-1 == (size = stridx("FDL", *s))) size = sizeof(double);
      else {
        s++;
        size = sizes[size];
      }
    } else if (type > 1) {
      if (-1 == (size = stridx("CSIL", *s))) size = 4;
      else {
        s++;
        size = 1 << size;
      }
    }

    types[TT.types].type = type;
    types[TT.types].size = size;
    types[TT.types].z = *s == 'z';
    if (*s == 'z') s++;
    TT.types++;
  }

  error_exit("invalid type string '%s'", base);
}

static void od_order(void)
{
  char **a, *s, *v;
  int i;

  for (a = toys.argv+1; *a; a++) {
    if (!strcmp(s = *a, "--")) break;
    // (--format=TYPE or --format TYPE, or a start of the name: GNU's -t)
    if (s[0] == '-' && s[1] == '-' && s[2]) {
      int n = strcspn(s+2, "=");

      if (!strncmp(s+2, "format", n) && n <= 6) {
        if (s[2+n]) append_base(s+3+n);
        else if (a[1]) append_base(*++a);
      }
      continue;
    }
    if (*s != '-' || !s[1] || s[1] == '-') continue;
    for (s++; *s; s++) {
      if (strchr("jwNAtS", *s)) {
        if (!*(v = s+1) && !(v = *++a)) return;
        if (*s == 't') append_base(v);
        break;
      }
      // (and GNU's traditional letters: -a -B -D -e -F -f -H -O -X)
      if (0 <= (i = stridx("bcdosxilaBDeFfHOX", *s)))
        append_base((char *[]){"o1", "c", "u2", "o2", "d2", "x2", "d4", "d8", "a",
          "o2", "u4", "fD", "fD", "fF", "x4", "o4", "x4"}[i]);
    }
  }
}

// dialectsh: GNU's -S N, --strings[=N]: each run of at least N printable
// bytes that ends in a NUL, after its offset
static void do_strings(int fd, char *name)
{
  char *abases[] = {"", "%07lld ", "%07llo ", "%06llx "}, *run = TT.bufs[0];
  long min = TT.S ? atolx(TT.S) : TT.strings ? atolx(TT.strings) : 3;
  int len, i;

  if (min < 1) min = 1;
  while (0 < (len = read(fd, toybuf, sizeof(toybuf)))) {
    for (i = 0; i < len; i++, TT.pos++) {
      unsigned char c = toybuf[i];

      if (c >= 32 && c < 127) {
        if (TT.leftover == TT.w) run = TT.bufs[0] = xrealloc(run, TT.w *= 2);
        run[TT.leftover++] = c;
        continue;
      }
      if (!c && TT.leftover >= min) {
        xprintf(abases[TT.address_idx], (long long)(TT.pos-TT.leftover));
        xprintf("%.*s\n", (int)TT.leftover, run);
      }
      TT.leftover = 0;
    }
  }
  if (len < 0) perror_msg_raw(name);
}

void od_main(void)
{

  TT.bufs[0] = xzalloc(TT.w);
  TT.bufs[1] = xzalloc(TT.w);
  TT.buf = TT.bufs[0];

  // (dialectsh: --endian, as GNU od)
  TT.big = IS_BIG_ENDIAN;
  if (TT.endian) {
    if (!strcmp(TT.endian, "big")) TT.big = 1;
    else if (!strcmp(TT.endian, "little")) TT.big = 0;
    else error_exit("invalid argument '%s' for '--endian'", TT.endian);
  }
  if (!TT.A) TT.address_idx = 2;
  else if (0>(TT.address_idx = stridx("ndox", *TT.A)))
    error_exit("bad -A '%c'", *TT.A);

  // Collect -t entries

  // dialectsh: in the order given on the command line, as coreutils (od -c -t x1 shows the characters first); the
  // command line is walked again, as lib/args.c does not keep the order of different options
  od_order();
  if (FLAG(S) || FLAG(X7E)) {
    if (TT.types) error_exit("no type may be specified when dumping strings");
    loopfiles(toys.optargs, do_strings);
    return;
  }
  if (!TT.types) append_base("o2");

  loopfiles(toys.optargs, do_od);

  // dialectsh: -j beyond all the input is an error, as coreutils
  if (TT.j > TT.pos) error_exit("cannot skip past end of combined input");
  // (dialectsh: nothing at all when no input could be read, as GNU)
  if (TT.leftover) od_outline();
  if (TT.opened || !toys.optc) od_outline();

  if (CFG_TOYBOX_FREE) {
    free(TT.bufs[0]);
    free(TT.bufs[1]);
  }
}
