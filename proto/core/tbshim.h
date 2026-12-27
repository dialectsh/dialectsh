// SPDX-License-Identifier: MIT
// force-included for toybox. MIT
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
// every toybox global X is compiled as tb_X, so it cannot clash with dsh or the libc (no ld -r or objcopy needed)
#include "tbsyms.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <fcntl.h>
#include <dirent.h>
#include <sys/stat.h>
// the renames below are object-like (#define access vp_access) wherever the name is not also a struct tag, so a
// header read after them that uses the name with another number of arguments (fortify-headers 3, Alpine 3.25, puts
// __attribute__((access(read_only, 2, 3))) in its wrappers) still compiles; stat and lstat, struct tags too, are
// variadic for the same reason. Wrappers that change the arguments are static inline functions named tbs_X. The
// headers that declare these functions come first, so their own declarations and attributes keep the real names
#include <sys/socket.h>
#include <errno.h>
#include <signal.h>
#include <locale.h>
#include "vpshim.h"
// the vendored regex (third_party/freebsd-regex/include/regex.h, first on the include path): the same matches on every
// C library, REG_STARTEND included. A utility's compiled expressions are owned by its strand (core/vp.c)
#include <regex.h>
#define regcomp vp_regcomp
#define regfree vp_regfree
// regexec, but a match the engine gave up (REG_ESPACE: a back-reference past its budget) ends the utility, status 2
int vp_regexec(const regex_t *re, const char *s, size_t n, regmatch_t *m, int fl);
#define regexec vp_regexec
#include <iconv.h>
static inline iconv_t tbs_iconv_open(const char *t, const char *f) {
  return (iconv_t)vp_iconv_open(t, f);
}
static inline int tbs_iconv_close(iconv_t c) {
  return vp_iconv_close(c);
}
static inline size_t tbs_iconv(iconv_t c, char **i, size_t *il, char **o, size_t *ol) {
  return vp_iconv(c, i, il, o, ol);
}
#define iconv_open tbs_iconv_open
#define iconv_close tbs_iconv_close
#define iconv tbs_iconv
static inline char *tbs_setlocale(int c, const char *l) {
  (void)c, (void)l;
  return (char *)"C.UTF-8";
}
#undef setlocale
#define setlocale tbs_setlocale
// toy_init's only use: it would force UTF-8 over the ctype vp_ctype chose from the command's locale
#include <langinfo.h>
static inline char *tbs_nl_langinfo(nl_item x) {
  (void)x;
  return (char *)"UTF-8";
}
#undef nl_langinfo
#define nl_langinfo tbs_nl_langinfo
locale_t vp_applet_locale(int mask, const char *name);
// vp_pipew(1): this applet takes EPIPE as an error of its own (tee -p), a write to a closed pipe no longer ends it
void vp_pipew(int d);
static inline void (*tbs_signal(int s, void (*h)(int)))(int) {
  (void)s, (void)h;
  return SIG_DFL;
}
#undef signal
#define signal tbs_signal
#define getline vp_getline
#define getdelim vp_getdelim
#define strndup vp_strndup
#define getcwd vp_getcwd
#define fdopen vp_fdopen
// a read stream on a utility's own calls (grep's look at a pipe's first buffer), closed with the utility as fdopen's;
// a failure leaves the cookie to the caller, never closed here as well. fopencookie, or funopen on Bionic (core/vp.c)
FILE *vp_cookie_r(void *c, ssize_t (*rd)(void *, char *, size_t), int (*cl)(void *));
DIR *vp_opendir(const char*), *vp_fdopendir(int); int vp_closedir(DIR*);
#define opendir vp_opendir
#define fdopendir vp_fdopendir
#define closedir vp_closedir
// each entry a directory walk reads is a cancellation point (find, du, ls -R may read and write nothing else)
struct dirent *vp_tbreaddir(DIR*);
#define readdir vp_tbreaddir
#define open vp_open
#define openat vp_openat
// paths under /proc/ID of a strand (its virtual pid) lead to its thread's entry (vproc in vp.c)
int vp_stat(const char*, struct stat*), vp_lstat(const char*, struct stat*), vp_fstatat(int, const char*, struct stat*, int), vp_access(const char*, int), vp_faccessat(int, const char*, int, int), vp_chdir(const char*);
ssize_t vp_readlink(const char*, char*, size_t), vp_readlinkat(int, const char*, char*, size_t);
#define stat(...) vp_stat(__VA_ARGS__)
#define lstat(...) vp_lstat(__VA_ARGS__)
struct statx;
int vp_statx(int, const char*, int, unsigned, struct statx*);
#define statx(...) vp_statx(__VA_ARGS__)
#define fstatat vp_fstatat
#define access vp_access
#define faccessat vp_faccessat
#define readlink vp_readlink
#define readlinkat vp_readlinkat
#define chdir vp_chdir
static inline int tbs_rename(const char *p, const char *t) {
  return vp_renameat(AT_FDCWD, p, AT_FDCWD, t);
}
static inline int tbs_unlink(const char *p) {
  return vp_unlinkat(AT_FDCWD, p, 0);
}
#define rename tbs_rename
#define renameat vp_renameat
// the same when nothing is at the new name, else EEXIST
int vp_renamenew(int, const char*, int, const char*);
#define renameat_new vp_renamenew
#define unlink tbs_unlink
#define unlinkat vp_unlinkat
int vp_mkdirat(int, const char*, mode_t), vp_symlinkat(const char*, int, const char*);
int vp_fchmodat(int, const char*, mode_t, int), vp_utimensat(int, const char*, const struct timespec[2], int);
#define mkdirat vp_mkdirat
static inline int tbs_symlink(const char *t, const char *p) {
  return vp_symlinkat(t, AT_FDCWD, p);
}
#define symlink tbs_symlink
#define symlinkat vp_symlinkat
#define fchmodat vp_fchmodat
#define utimensat vp_utimensat
// hard links and device nodes: refused under a policy or untrusted code (vp.c)
int vp_link(const char*, const char*), vp_linkat(int, const char*, int, const char*, int), vp_mknod(const char*, mode_t, dev_t), vp_mknodat(int, const char*, mode_t, dev_t), vp_mkfifo(const char*, mode_t);
#define link vp_link
#define linkat vp_linkat
#define mknod vp_mknod
#define mknodat vp_mknodat
#define mkfifo vp_mkfifo
int vp_mkfifoat(int, const char*, mode_t);
#define mkfifoat vp_mkfifoat
// temporary files through vp_open, so a policy sees them; a name a utility removes or replaces is asked about first (vp_askreplace)
int vp_mkstemp(char*), vp_askreplace(const char*), vp_askreplaceat(int, const char*);
// fn(0) runs when the utility ends, by a write to a closed pipe too (core/tb_glue.c)
void vp_atend(void (*fn)(int));
int vp_askcreate(const char*), vp_askchange(const char*), vp_askrenewat(int, const char*, int);
// errno of a failed read of input by this utility so far (0: none), see vp_read
int vp_rderror(void);
#define mkstemp vp_mkstemp
#define read vp_read
#define write vp_write
struct iovec; ssize_t vp_writev(int, const struct iovec*, int);
#include <sys/uio.h>
#define writev vp_writev
#define _exit vp_exit
#define environ (*vp_environp())
// a utility never replaces the shell's process or makes another (it is a thread)
static inline int tbs_execv(const char *f, char *const a[]) {
  (void)f, (void)a;
  errno = ENOSYS;
  return -1;
}
static inline int tbs_execve(const char *f, char *const a[], char *const e[]) {
  (void)e;
  return tbs_execv(f, a);
}
static inline pid_t tbs_fork(void) {
  errno = ENOSYS;
  return -1;
}
#define execvp tbs_execv
#define execve tbs_execve
#define execv tbs_execv
// Bionic has pwritev2 from API level 33 (dd's append to an inherited output); built for an older level, that write fails
#if defined(__ANDROID__) && __ANDROID_API__ < 33
#define pwritev2(...) (errno = ENOSYS, (ssize_t)-1)
#endif
#define fork tbs_fork
#define vfork tbs_fork
#define basename tb_basename
// Bionic's libgen.h maps basename to its own name (__posix_basename): it is read first, so the shim's name wins
#if defined(__BIONIC__)
#include <libgen.h>
#undef basename
#define basename tb_basename
char *basename(char *);
#endif
// strftime with glibc's ^ flag where the C library lacks it (date +%^b)
#include "compat.h"
// local time in the applet's own zone (its TZ, core/tz.c): setenv("TZ") and tzset change only this applet's
#include <time.h>
#include "tz.h"
#define localtime_r vp_localtime_r
#define localtime vp_localtime
#define mktime vp_mktime
#define tzset vp_tzset
#undef strftime
#define strftime vp_tbstrftime
