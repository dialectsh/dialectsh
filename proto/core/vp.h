// vp.h - "virtual process" shim for C applets. SPDX-License-Identifier: MIT
#ifndef VP_H
#define VP_H
#include <stdio.h>
#include <sys/types.h>
#include <stdlib.h>
#include <stdarg.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
typedef struct Vp Vp;
extern _Thread_local Vp *vp_cur;
void *vp_malloc(size_t), *vp_calloc(size_t,size_t), *vp_realloc(void*,size_t); void vp_free(void*);
char *vp_strdup(const char*);
char *vp_getenv(const char*); char **vp_environ(void);
FILE *vp_stdin(void),*vp_stdout(void),*vp_stderr(void); int vp_stdbuf(FILE*,int);
FILE *vp_fopen(const char*,const char*); FILE *vp_popen(const char*,const char*);
int vp_copipe(const char *cmd, FILE **reader, FILE **writer);
int vp_coclose(FILE *stream), vp_waitid(int id);
int vp_identity(int *parent);
int vp_fclose(FILE*); int vp_pclose(FILE*), vp_system(const char*), vp_fflush(FILE*);
FILE *vp_fdopen(int,const char*); ssize_t vp_read(int,void*,size_t), vp_write(int,const void*,size_t), vp_getdelim(char**,size_t*,int,FILE*), vp_getline(char**,size_t*,FILE*);
char *vp_strndup(const char*,size_t), *vp_getcwd(char*,size_t); char ***vp_environp(void);
int vp_open(const char*,int,...), vp_openat(int,const char*,int,...), vp_openask(const char*,int);
int vp_renamenew(int,const char*,int,const char*);
int vp_renameat(int,const char*,int,const char*), vp_unlinkat(int,const char*,int);
int vp_saskreplace(const char*), vp_saskcreate(const char*);
_Noreturn void vp_exit(int);
int vp_setenv(const char*,const char*,int), vp_unsetenv(const char*); int vp_puts(const char*); void vp_perror(const char*); void vp_poll(void);                     // cancellation point; does not return when cancelled
// a policy or untrusted code is in force: utilities refuse what no open event can see (a hard link, a device node)
int vp_restricted(void);
// what an open of a path gave: closed, -1 and EACCES when it is a runtime-owned object (the strand count page, the strand
// table), which no script gets by a path (/proc/PID/task/TID/fd/N); else fd itself (core/vp.c)
int vp_ownobj(int fd), vp_isown(int fd);
// bytes of stack left to this strand (a lot when unknown): deep recursion in a utility stops before the guard page
size_t vp_stackleft(void);
// regcomp with a bound on group nesting: glibc compiles nested groups by recursion, 60000 of them overrun a stack
struct re_pattern_buffer; int vp_regcomp(struct re_pattern_buffer *re, const char *p, int fl);
// a utility's compiled expressions and iconv descriptors are released when it ends, if it has not (core/vp_own.c)
void vp_regfree(struct re_pattern_buffer *re);
void *vp_iconv_open(const char *to, const char *from); int vp_iconv_close(void *cd);
// iconv on them: the C library's conversion, //TRANSLIT done the same on every C library (core/iconv.c, which also
// opens and closes them for vp_iconv_open and vp_iconv_close)
size_t vp_iconv_unit(const char *from); // the bytes of one unit of an encoding: 4 (UTF-32), 2 (UTF-16) or 1
size_t vp_iconv(void *cd, char **in, size_t *inl, char **out, size_t *outl);
void *dsh_ic_open(const char *to, const char *from); int dsh_ic_close(void *cd);
typedef int (*AppletFn)(int, char **);
typedef struct { const char *name; AppletFn fn; } Applet;
extern const Applet vp_applets[];
#endif
