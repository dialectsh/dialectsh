// SPDX-License-Identifier: MIT
// crmath-wc.c FN WC OUT: checks dialectsh's results (OUT, one line per input of CORE-MATH's worst-case file WC: 16 hex
// digits of the double, or "nan") against MPFR, correctly rounded to nearest with subnormals. Run by t/crmath-wc.sh,
// which links it to the host's libmpfr at run time (dlopen), so no MPFR header or source is needed. Prints the count
// of inputs and of wrong results; the status is 1 when one is wrong. MIT
#include <dlfcn.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// mpfr_t as MPFR lays it out (mpfr.h: __mpfr_struct), rounding MPFR_RNDN = 0
typedef struct { long prec; int sign; long exp; void *d; } mpfr_s;
typedef int (*f1_t)(mpfr_s *, const mpfr_s *, int);
typedef int (*f2_t)(mpfr_s *, const mpfr_s *, const mpfr_s *, int);
static void (*init2)(mpfr_s *, long);
static int (*set_d)(mpfr_s *, double, int);
static double (*get_d)(const mpfr_s *, int);
static int (*set_emin)(long), (*set_emax)(long);
static int (*subnormalize)(mpfr_s *, int, int);

static void *sym(void *h, const char *n) { void *p = dlsym(h, n); if (!p) { fprintf(stderr, "crmath-wc: no %s in libmpfr\n", n); exit(2); } return p; }

// one input: a C99 number, or [+-]snan/nan/inf
static double num(const char *s) {
  const char *t = s + (*s == '+' || *s == '-');
  double v = !strncmp(t, "snan", 4) || !strncmp(t, "nan", 3) ? NAN : !strncmp(t, "inf", 3) ? INFINITY : strtod(s, 0);
  return *s == '-' && (isnan(v) || isinf(v)) ? -v : v;
}

int main(int argc, char **argv) {
  if (argc != 4 && argc != 2) { fprintf(stderr, "usage: crmath-wc FN WC OUT, or crmath-wc probe\n"); return 2; }
  void *h = dlopen(getenv("CRMATH_MPFR") ? getenv("CRMATH_MPFR") : "libmpfr.so.6", RTLD_NOW);
  if (!h) { fprintf(stderr, "crmath-wc: %s\n", dlerror()); return 2; }
  if (argc == 2) return 0;
  init2 = sym(h, "mpfr_init2"); set_d = sym(h, "mpfr_set_d"); get_d = sym(h, "mpfr_get_d");
  set_emin = sym(h, "mpfr_set_emin"); set_emax = sym(h, "mpfr_set_emax"); subnormalize = sym(h, "mpfr_subnormalize");
  const char *fn = argv[1]; int two = !strcmp(fn, "pow") || !strcmp(fn, "atan2");
  char name[32]; snprintf(name, sizeof name, "mpfr_%s", fn);
  void *f = sym(h, name);
  FILE *wc = fopen(argv[2], "r"), *out = fopen(argv[3], "r");
  if (!wc || !out) { fprintf(stderr, "crmath-wc: cannot open %s or %s\n", argv[2], argv[3]); return 2; }
  // binary64 in MPFR's exponent convention (a mantissa in [1/2, 1)): 2^-1074 is 0.5 * 2^-1073
  set_emin(-1073); set_emax(1024);
  mpfr_s x, y, r; init2(&x, 53); init2(&y, 53); init2(&r, 53);
  char line[512], got[64]; long n = 0, bad = 0;
  while (fgets(line, sizeof line, wc)) {
    char *c = strchr(line, '#'); if (c) *c = 0;
    char a[256] = "", b[256] = "";
    if (sscanf(line, " %255[^, \t\n] , %255[^, \t\n]", a, b) < 1 || !*a) continue;
    if (two && !*b) { fprintf(stderr, "crmath-wc: %s: one argument in '%s'\n", fn, a); return 2; }
    if (!fgets(got, sizeof got, out)) { fprintf(stderr, "crmath-wc: %s: fewer results than inputs\n", fn); return 2; }
    n++;
    set_d(&x, num(a), 0);
    int inex;
    if (two) { set_d(&y, num(b), 0); inex = ((f2_t)f)(&r, &x, &y, 0); } else inex = ((f1_t)f)(&r, &x, 0);
    inex = subnormalize(&r, inex, 0);
    double want = get_d(&r, 0); char w[32];
    if (isnan(want)) strcpy(w, "nan"); else { uint64_t u; memcpy(&u, &want, 8); snprintf(w, sizeof w, "%016llx", (unsigned long long)u); }
    got[strcspn(got, "\n")] = 0;
    if (strcmp(w, got)) { if (bad++ < 10) printf("WRONG %s(%s%s%s): got %s, correctly rounded %s\n", fn, a, two ? ", " : "", b, got, w); }
  }
  if (fgets(got, sizeof got, out)) { fprintf(stderr, "crmath-wc: %s: more results than inputs\n", fn); return 2; }
  printf("%s: %ld inputs, %ld wrong\n", fn, n, bad);
  return bad != 0;
}
