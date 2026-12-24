// SPDX-License-Identifier: MIT
// Force-included (-include) when compiling third-party applets.
#include <locale.h>
#include <signal.h>
#include "vp.h"
#undef stdin
#undef stdout
#undef stderr
#define stdin vp_stdin()
#define stdout vp_stdout()
#define stderr vp_stderr()
#define malloc vp_malloc
#define calloc vp_calloc
#define realloc vp_realloc
#define free vp_free
#define strdup vp_strdup
#define getenv vp_getenv
#define fopen vp_fopen
// a descriptor by number: never one of the runtime's own (core/vp_fds.c)
int vp_dup(int fd), vp_dup2(int fd, int to), vp_closefd(int fd);
#define dup vp_dup
#define dup2 vp_dup2
#define close vp_closefd
#define popen vp_popen
#define pclose vp_pclose
#define system vp_system
#define fflush vp_fflush
#define exit vp_exit
#define setlocale(a,b) ((char*)"C")
#define signal(a,b) SIG_DFL
#define fclose vp_fclose
// functions that use the process-wide streams without naming them
#define printf(...) fprintf(vp_stdout(),__VA_ARGS__)
#define vprintf(f,a) vfprintf(vp_stdout(),f,a)
#undef putchar
#define putchar(c) putc(c,vp_stdout())
#define puts(s) vp_puts(s)
#undef getchar
#define getchar() getc(vp_stdin())
#define perror(s) vp_perror(s)
#define setenv vp_setenv
#define unsetenv vp_unsetenv
#define sigaction(a,b,c) (0)
#define abort() vp_exit(134)
// rand() and srand() (dsh_random), printf's %a (dsh_fmt_a) and, with another C library than glibc, strftime:
// dialectsh's own, with glibc's results (core/compat.c)
#include "compat.h"
// awk's strftime: the applet's LC_TIME (core/tz.c), 0 for the C locale
locale_t vp_timelocale(void);
