// SPDX-License-Identifier: MIT
// For t/wctab.sh: every class and case mapping of core/wctab.c over all of Unicode, one line each: how many characters
// are in the class (or change) and a hash (FNV-1a) over which ones (and to what). Compiled with -DLIBC the same from the
// C library's own functions, which is how t/wctab.golden was recorded on Debian 13 (glibc 2.41, Unicode 16 as PCRE2's
// tables). Then what the C locale's one-byte characters give above ASCII: nothing. MIT
#include <locale.h>
#include <stdint.h>
#include <stdio.h>
#include <wchar.h>
#include <wctype.h>
#ifdef LIBC
#define F(name) name
#else
#define F(name) __wrap_##name
wint_t __wrap_towupper(wint_t), __wrap_towlower(wint_t);
wctype_t __wrap_wctype(const char *);
int __wrap_iswctype(wint_t, wctype_t);
#endif
static const char *const NAME[] = {"alnum", "alpha", "blank", "cntrl", "digit", "graph",
                                   "lower", "print", "punct", "space", "upper", "xdigit"};

static void line(const char *name, wint_t (*value)(wint_t, wctype_t), wctype_t t, wint_t from) {
  uint64_t h = 0xcbf29ce484222325;
  long n = 0;
  for (wint_t c = from; c < 0x110000; c++) {
    wint_t v = value(c, t);
    if (v == c)
      continue;
    n++;
    for (uint64_t x = (uint64_t)c << 32 | v, i = 0; i < 8; i++, x >>= 8)
      h = (h ^ (x & 255)) * 0x100000001b3;
  }
  printf("%s %ld %016llx\n", name, n, (unsigned long long)h);
}
// a member of class t is told by a value that is no character
static wint_t member(wint_t c, wctype_t t) {
  return F(iswctype)(c, t) ? 0x7fffffff : c;
}
static wint_t upper(wint_t c, wctype_t t) {
  (void)t;
  return F(towupper)(c);
}
static wint_t lower(wint_t c, wctype_t t) {
  (void)t;
  return F(towlower)(c);
}
static void all(wint_t from) {
  for (size_t i = 0; i < sizeof NAME / sizeof *NAME; i++)
    line(NAME[i], member, F(wctype)(NAME[i]), from);
  line("towupper", upper, 0, from);
  line("towlower", lower, 0, from);
}
int main(void) {
  if (!setlocale(LC_ALL, "C.UTF-8")) {
    puts("no C.UTF-8 locale");
    return 3;
  }
  all(0);
  printf("no class: %d\n", F(wctype)("letter") != 0);
  setlocale(LC_ALL, "C");
  puts("C locale, above ASCII:");
  all(0x80);
  return 0;
}
