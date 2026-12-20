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
// before the access() macro below: fortify-headers 3 (Alpine 3.25) puts __attribute__((access(...))) in it
#include <sys/socket.h>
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
#define iconv_open(t,f) ((iconv_t)vp_iconv_open(t,f))
#define iconv_close(c) vp_iconv_close(c)
#define iconv(c,i,il,o,ol) vp_iconv(c,i,il,o,ol)
#undef setlocale
#define setlocale(a,b) ((char*)"C.UTF-8")
// toy_init's only use: it would force UTF-8 over the ctype vp_ctype chose from the command's locale
#include <langinfo.h>
#undef nl_langinfo
#define nl_langinfo(x) ((char*)"UTF-8")
locale_t vp_applet_locale(int mask, const char *name);
#undef signal
#define signal(a,b) SIG_DFL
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
#define readdir(d) vp_tbreaddir(d)
#define open vp_open
#define openat vp_openat
// paths under /proc/ID of a strand (its virtual pid) lead to its thread's entry (vproc in vp.c)
int vp_stat(const char*, struct stat*), vp_lstat(const char*, struct stat*), vp_fstatat(int, const char*, struct stat*, int), vp_access(const char*, int), vp_faccessat(int, const char*, int, int), vp_chdir(const char*);
ssize_t vp_readlink(const char*, char*, size_t), vp_readlinkat(int, const char*, char*, size_t);
#define stat(p,b) vp_stat(p,b)
#define lstat(p,b) vp_lstat(p,b)
#define fstatat(a,p,b,f) vp_fstatat(a,p,b,f)
#define access(p,m) vp_access(p,m)
#define faccessat(a,p,m,f) vp_faccessat(a,p,m,f)
#define readlink(p,b,n) vp_readlink(p,b,n)
#define readlinkat(a,p,b,n) vp_readlinkat(a,p,b,n)
#define chdir(p) vp_chdir(p)
#define rename(p,t) vp_renameat(AT_FDCWD,p,AT_FDCWD,t)
#define renameat vp_renameat
#define unlink(p) vp_unlinkat(AT_FDCWD,p,0)
#define unlinkat vp_unlinkat
int vp_mkdirat(int, const char*, mode_t), vp_symlinkat(const char*, int, const char*);
int vp_fchmodat(int, const char*, mode_t, int), vp_utimensat(int, const char*, const struct timespec[2], int);
#define mkdirat vp_mkdirat
#define symlink(t,p) vp_symlinkat(t,AT_FDCWD,p)
#define symlinkat vp_symlinkat
#define fchmodat vp_fchmodat
#define utimensat vp_utimensat
// hard links and device nodes: refused under a policy or untrusted code (vp.c)
int vp_link(const char*, const char*), vp_linkat(int, const char*, int, const char*, int), vp_mknod(const char*, mode_t, dev_t), vp_mknodat(int, const char*, mode_t, dev_t), vp_mkfifo(const char*, mode_t);
#define link(a,b) vp_link(a,b)
#define linkat(a,b,c,d,e) vp_linkat(a,b,c,d,e)
#define mknod(p,m,d) vp_mknod(p,m,d)
#define mknodat(f,p,m,d) vp_mknodat(f,p,m,d)
#define mkfifo(p,m) vp_mkfifo(p,m)
int vp_mkfifoat(int, const char*, mode_t);
#define mkfifoat(f,p,m) vp_mkfifoat(f,p,m)
// temporary files through vp_open, so a policy sees them; a name a utility removes or replaces is asked about first (vp_askreplace)
int vp_mkstemp(char*), vp_askreplace(const char*), vp_askreplaceat(int, const char*);
// errno of a failed read of input by this utility so far (0: none), see vp_read
int vp_rderror(void);
#define mkstemp(t) vp_mkstemp(t)
#define read vp_read
#define write vp_write
struct iovec; ssize_t vp_writev(int, const struct iovec*, int);
#include <sys/uio.h>
#define writev vp_writev
#define _exit vp_exit
#define environ (*vp_environp())
#define execvp(a,b) (errno=ENOSYS,-1)
#define execve(a,b,c) (errno=ENOSYS,-1)
#define execv(a,b) (errno=ENOSYS,-1)
// Bionic has pwritev2 from API level 33 (dd's append to an inherited output); built for an older level, that write fails
#if defined(__ANDROID__) && __ANDROID_API__ < 33
#define pwritev2(f,v,n,o,fl) (errno=ENOSYS,(ssize_t)-1)
#endif
#define fork() (errno=ENOSYS,-1)
#define vfork() (errno=ENOSYS,-1)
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
