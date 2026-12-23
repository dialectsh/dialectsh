// SPDX-License-Identifier: MIT
// compat.h - what dialectsh would otherwise take from the C library (compat.c): awk's random numbers and printf's %a
// and strverscmp with every C library; glibc's strftime with another one. MIT
#ifndef DSH_COMPAT_H
#define DSH_COMPAT_H
// DSH_LOCALE=0: a build without locale support; date, ls and awk print the C locale's names (core/tz.c)
#ifndef DSH_LOCALE
#define DSH_LOCALE 1
#endif
long dsh_random(void);
void dsh_srandom(unsigned seed);
#include <stddef.h>
int dsh_fmt_a(char *b, size_t n, const char *spec, double x);
int dsh_fmt_La(char *b, size_t n, const char *spec, long double x);
char *dsh_strftime_epoch(const char *f, long long t, int gnu);
// strverscmp, which Bionic lacks: `ls -v` sorts the same with every C library
int dsh_strverscmp(const char *a, const char *b);
#define strverscmp dsh_strverscmp
#if !defined(__GLIBC__)
#include <time.h>
#include <locale.h>
size_t dsh_strftime(char *b, size_t n, const char *f, const struct tm *tm);
size_t dsh_strftime_l(char *b, size_t n, const char *f, const struct tm *tm, locale_t l);
#define strftime dsh_strftime
#define strftime_l dsh_strftime_l
#endif
#if defined(__BIONIC__)
// Bionic's realpath and ttyname read /proc/self/fd, the thread-group leader's table: in a strand, whose table is its
// own (unshare CLONE_FILES), they fail or name another file. These read /proc/thread-self/fd (compat.c)
char *dsh_realpath(const char *p, char *out);
char *dsh_ttyname(int fd);
#define realpath dsh_realpath
#define ttyname dsh_ttyname
#endif
#endif
