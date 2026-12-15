// SPDX-License-Identifier: MIT
// compat.h - glibc behaviour for another C library (compat.c); with glibc, nothing. MIT
#if !defined(__GLIBC__)
#include <time.h>
#include <locale.h>
size_t dsh_strftime(char *b, size_t n, const char *f, const struct tm *tm);
size_t dsh_strftime_l(char *b, size_t n, const char *f, const struct tm *tm, locale_t l);
#define strftime dsh_strftime
#define strftime_l dsh_strftime_l
#endif
