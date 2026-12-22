/* seq.c - Count from first to last, by increment.
 *
 * Copyright 2006 Rob Landley <rob@landley.net>
 *
 * http://refspecs.linuxfoundation.org/LSB_4.1.0/LSB-Core-generic/LSB-Core-generic/seq.html

USE_SEQ(NEWTOY(seq, "<1>3?f(format):s(separator):w(equal-width)[!fw]", TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_GNUOPTS))

config SEQ
  bool "seq"
  depends on TOYBOX_FLOAT
  default y
  help
    usage: seq [-w|-f fmt_str] [-s sep_str] [first] [increment] last

    Count from first to last, by increment. Omitted arguments default
    to 1. Two arguments are used as first and last. Arguments can be
    negative or floating point.

    -f	Use fmt_str as a printf-style floating point format string
    -s	Use sep_str as separator, default is a newline character
    -w	Pad to equal width with leading zeroes
*/

#define FOR_seq
#include "toys.h"

GLOBALS(
  char *s, *f;

  int precision, buflen;
)

// dialectsh: %a and %A as glibc writes a long double on x86-64 (0x8p-3 for 1)
// on every C library (dsh_fmt_La, core/compat.c): the conversion START..CONV
// of N, allocated
static char *hexld(char *start, char *conv, long double n)
{
  char *spec = xmprintf("%.*s", (int)(conv-start+1), start), *s;
  int len = dsh_fmt_La(0, 0, spec, n);

  if (len < 0) perror_exit("seq");
  dsh_fmt_La(s = xmalloc(len+1), len+1, spec, n);
  free(spec);

  return s;
}

// dialectsh: N to the 64 significant bits of x86-64's long double, so that
// first + index * step rounds as GNU seq's there also where the type has 113
// bits (Android, arm64): seq 0.3 -0.1 0 ends in 0.0 and not in -0.0
static long double round64(long double n)
{
#if LDBL_MANT_DIG > 64
  int exp;

  if (!isfinite(n)) return n;
  n = frexpl(n, &exp);
  n = ldexpl(rintl(ldexpl(n, 64)), exp-64);
#endif

  return n;
}

static long double seq_term(long double first, long double step,
  unsigned long long i)
{
  return round64(first+round64(i*step));
}

// Keep the full precision of first + index * step through printf. Rounding
// each scaled term independently changes decimal ties in either direction.
static void formatted_seq(char **args)
{
  long double first = round64(strtold(args[0], 0)),
    step = round64(strtold(args[1], 0)), last = round64(strtold(args[2], 0)),
    n = first, prev = first;
  char *start, *spec = next_printf(TT.f, &start), *conv, *fmt;
  unsigned long long i = 0;
  int hex;

  if (!spec) error_exit("bad -f no %%f");
  conv = spec+(*spec=='L');
  if (stridx("aAeEfFgG", *conv)<0 || next_printf(conv+1, 0))
    error_exit("format '%s' has unknown %%%c directive", TT.f, *conv);
  if (step>0 ? first>last : first<last) return;
  hex = *conv=='a' || *conv=='A';
  // dialectsh: with %a, the text around the conversion takes its string
  if (hex) fmt = xmprintf("%.*s%%s%s", (int)(start-TT.f), TT.f, conv+1);
  else fmt = xmprintf("%.*sL%s", (int)(spec-TT.f), TT.f, conv);
  for (;;) {
    int past = step>0 ? n>last : n<last;

    // Include a rounded crossing only if its number reads back as the
    // endpoint and its printed value differs from the preceding one.
    if (past) {
      char *field = xmprintf("%.*sL%c", (int)(spec-start), start, *conv);
      char *a = hex ? hexld(start, conv, n) : xmprintf(field, n),
        *b = hex ? hexld(start, conv, prev) : xmprintf(field, prev), *end;
      int emit = round64(strtold(a, &end))==last && !*end && strcmp(a, b);

      free(field);
      free(a);
      free(b);
      if (!emit) break;
    }
    if (i) xprintf("%s", TT.s);
    if (hex) {
      char *h = hexld(start, conv, n);

      xprintf(fmt, h);
      free(h);
    } else xprintf(fmt, n);
    if (past) break;
    prev = n;
    i++;
    n = seq_term(first, step, i);
  }
  xprintf("\n");
  free(fmt);
}

// Parse a numeric argument setting *prec to the precision of this argument.
// This reproduces the "1.234e5" precision bug from upstream.
static double parsef(char *s)
{
  char *dp = strchr(s, '.');

  if (dp) TT.precision = maxof(TT.precision, strcspn(dp+1, "eE"));

  return xstrtod(s);
}

static char *flush_toybuf(char *ss)
{
  if (ss-toybuf<TT.buflen) return ss;
  xwrite(1, toybuf, ss-toybuf);

  return toybuf;
}

// dialectsh: compare and step decimals in the same integer units. The last
// operand affects the comparison, but only first and step set output precision.
// Leave other formats and numbers too wide to scale to the floating path.
// dialectsh: whole numbers counted up by 1 as decimal strings, so any size
// counts exactly (GNU seq does this too); returns 0 when they are not that
static int digit_seq(char **args)
{
  char *a = args[0], *z = args[2], *s, *d, *buf;
  int len, zl, n = 0;

  if (FLAG(f) || FLAG(w) || strcmp(args[1], "1")) return 0;
  for (s = a; *s; s++) if (!isdigit(*s)) return 0;
  for (s = z; *s; s++) if (!isdigit(*s)) return 0;
  while (*a == '0' && a[1]) a++;
  while (*z == '0' && z[1]) z++;
  len = strlen(a);
  zl = strlen(z);
  if (len < 19 && zl < 19) return 0;
  if (len > zl || (len == zl && strcmp(a, z) > 0)) return 1;
  // the number sits at the end of the buffer, room before it to grow to z
  buf = xzalloc(zl+1);
  s = buf+zl-len;
  strcpy(s, a);
  for (;;) {
    if (n++) xputsn(TT.s);
    xputsn(s);
    if (len == zl && !strcmp(s, z)) break;
    for (d = buf+zl-1;; d--) {
      if (d < s) {
        *--s = '1';
        len++;
        break;
      }
      if (*d == '9') *d = '0';
      else {
        ++*d;
        break;
      }
    }
  }
  xputc('\n');
  free(buf);
  return 1;
}

static int decimal_seq(char **args)
{
  long long v[3] = {0}, scale = 1, unit = 1, n, step;
  int places[3] = {0}, i, p, digits, width = 0, sep = 0;
  char *s, *buf = toybuf, *ss;
  size_t room, capacity = sizeof(toybuf);
  unsigned long long index = 0;

  for (i = 0; i<3; i++) {
    int neg = *args[i]=='-', dot = 0, whole, w;

    s = args[i]+(neg || *args[i]=='+');
    // -w counts written whole digits and the sign at either endpoint.
    whole = strspn(s, "0123456789");
    w = neg+maxof(1, whole);

    for (; *s; s++) {
      if (*s=='.' && !dot) dot = 1;
      else if (*s>='0' && *s<='9') {
        int d = *s-'0';

        // Accumulate negatively so LLONG_MIN fits.
        if (v[i]<(LLONG_MIN+d)/10) return 0;
        v[i] = v[i]*10-d;
        places[i] += dot;
      } else break;
    }
    if (*s=='e' || *s=='E') {
      long e = strtol(s+1, &s, 10);

      if (e < -18 || e > 18) return 0;
      places[i] -= e;
      if (e>0) w += e;
    }
    if (*s || places[i]>18) return 0;
    if (FLAG(w) && i!=1) width = maxof(width, w);
    if (!neg) {
      if (v[i]==LLONG_MIN) return 0;
      v[i] = -v[i];
    }
  }
  p = maxof(0, maxof(places[0], places[1]));
  digits = maxof(p, places[2]);
  for (i = 0; i<digits; i++) {
    scale *= 10;
    if (i>=p) unit *= 10;
  }
  for (i = 0; i<3; i++) {
    while (places[i]++<digits) {
      if (v[i]<LLONG_MIN/10 || v[i]>LLONG_MAX/10) return 0;
      v[i] *= 10;
    }
  }

  step = v[1];
  if (!step) return 0;
  // Allow for padding and a separator even when either exceeds toybuf.
  room = 64+width+strlen(TT.s);
  if (room>capacity) buf = xmalloc(capacity = room);
  ss = buf;
  for (n = v[0]; step>0 ? n<=v[2] : n>=v[2]; n += step, index++) {
    unsigned long long mag = n<0 ? 0ULL-n : n;
    int neg = n<0;

    // Preserve the sign of a printed zero, including an initial -0.
    if (!n) neg = index ? seq_term(round64(strtold(args[0], 0)),
      round64(strtold(args[1], 0)), index)<0 : *args[0]=='-';
    if (sep) ss = stpcpy(ss, TT.s);
    sep = 1;
    if (neg) *ss++ = '-';
    ss += sprintf(ss, "%0*llu", width ? width-neg : 1, mag/scale);
    if (p) ss += sprintf(ss, ".%0*llu", p, mag%scale/unit);
    if (ss-buf>=capacity-room) {
      xwrite(1, buf, ss-buf);
      ss = buf;
    }
    // A step past the representable range is also past the endpoint.
    if (step>0 ? n>LLONG_MAX-step : n<LLONG_MIN-step) break;
  }
  if (sep) {
    *ss++ = '\n';
    xwrite(1, buf, ss-buf);
  }
  if (buf!=toybuf) free(buf);

  return 1;
}

void seq_main(void)
{
  char fbuf[64], *ss;
  char *args[] = {toys.optc>1 ? toys.optargs[0] : "1",
                  toys.optc>2 ? toys.optargs[1] : "1", toys.optargs[toys.optc-1]};
  double first = 1, increment = 1, last, dd;
  long ii, inc = 1, len, slen;

  // (dialectsh: an option this seq lacks is GNU's invalid option, not a number)
  for (ii = 0; ii<toys.optc; ii++) {
    ss = toys.optargs[ii];
    if (*ss == '-' && isalpha(ss[1]) && strncasecmp(ss+1, "inf", 3) && strncasecmp(ss+1, "nan", 3))
      help_exit("invalid option -- '%c'", ss[1]);
  }

  // parse arguments
  if (!TT.s) TT.s = "\n";
  switch (toys.optc) {
    case 3: increment = parsef(toys.optargs[1]);
      // (dialectsh: a zero increment is an error, as in GNU seq, not an
      // empty sequence)
      if (!increment) help_exit("invalid Zero increment value: '%s'",
        toys.optargs[1]);
    case 2: first = parsef(*toys.optargs);
    default: last = parsef(toys.optargs[toys.optc-1]);
  }
  // An unordered operand defeats the stopping test in both floating paths.
  if (isnan(first) || isnan(increment) || isnan(last)) {
    toys.exitval = 1;
    return;
  }

  // measure arguments
  if (FLAG(f)) {
    formatted_seq(args);
    return;
  }
  if (digit_seq(args) || decimal_seq(args)) return;
  for (ii = len = 0; ii<3; ii++) {
    dd = (double []){first, increment, last}[ii];
    len = maxof(len, snprintf(0, 0, "%.*f", TT.precision, fabs(dd)));
    if (ii == 2) dd += increment;
    slen = dd;
    if (dd != slen) inc = 0;
  }
  // dialectsh: zeroes pad to one width only with -w (-s alone padded)
  sprintf(TT.f = fbuf, "%%0%ld.%df", len*FLAG(w), TT.precision);
  TT.buflen = sizeof(toybuf)-sizeof(fbuf)-len-TT.precision-strlen(TT.s);
  if (TT.buflen<0) error_exit("bad -s");

  // fast path: when everything fits in a long with no flags.
  if (!toys.optflags && inc) {
    ii = first;
    len = last;
    inc = increment;
    ss = toybuf;
    if (inc>0) for (; ii<=len; ii += inc)
      ss = flush_toybuf(ss+sprintf(ss, "%ld\n", ii));
    else if (inc<0) for (; ii>=len; ii += inc)
      ss = flush_toybuf(ss+sprintf(ss, "%ld\n", ii));
    if (ss != toybuf) xwrite(1, toybuf, ss-toybuf);

    return;
  }

  // Other implementations output nothing if increment is 0 and first > last,
  // but loop forever if first < last or even first == last. We output
  // nothing for all three, if you want endless output use "yes".
  if (!increment) return;

  // Slow path, floating point and fancy sprintf() patterns
  for (ii = 0, ss = toybuf;; ii++) {
    // Multiply to avoid accumulating rounding errors from increment.
    dd = first+ii*increment;
    if ((increment<0 && dd<last) || (increment>0 && dd>last)) break;
    if (ii) ss = flush_toybuf(stpcpy(ss, TT.s));
    ss += sprintf(ss, TT.f, dd);
  }
  // dialectsh: an empty sequence writes nothing, not a newline
  if (!ii) return;
  *ss++ = '\n';
  xwrite(1, toybuf, ss-toybuf);
}
