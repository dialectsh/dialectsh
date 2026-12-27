// SPDX-License-Identifier: MIT
// tb_glue.c - runs toybox commands as applet threads. Compiled with the toybox shim. MIT
#include "toys.h"
void vp_ctype(void);
void vp_startdone(void);
extern int vp_spawnv(char **argv, int infd, int outfd);
extern int vp_spawnv_keep(char **argv, int infd, int outfd, int k1, int k2);
extern int vp_waitid(int id);
int toybox_run(int argc, char **argv) {
  sigjmp_buf jb;
  struct toy_list *tl = toy_find(basename(*argv));
  (void)argc;
  if (!tl)
    return 127;
  vp_ctype();
  toys.rebound = &jb;
  // toys.stacktop is toybox's "not a nommu re-entry" mark (its main sets it): without it tar skips -f and -C, and cpio
  // -p takes the child's path; set after toy_init, which clears the context up to rebound
  if (!sigsetjmp(jb, 0)) {
    toy_init(tl, argv);
    vp_startdone();
    toys.stacktop = &argc;
    if (toys.which)
      toys.which->toy_main();
    xexit();
  }
  return toys.exitval & 255;
}
const char *toybox_opts(const char *name) {
  struct toy_list *tl = toy_find((char *)name);
  return tl ? (tl->options ? tl->options : "") : 0;
}
// the names of the compiled-in commands, as toy_list holds them (main.c), for the applet registry check (vp.applets)
#undef NEWTOY
#undef OLDTOY
#define NEWTOY(name, opts, flags) #name,
#define OLDTOY(name, oldname, flags) #name,
static const char *const tbnames[] = {
#include "generated/newtoys.h"
};
const char *toybox_name(int i) {
  return i >= 0 && i < (int)(sizeof tbnames / sizeof *tbnames) ? tbnames[i] : 0;
}
// children started by a utility (find -exec, ...) go through the shell's resolver, as strands
pid_t xpopen_setup(char **argv, int *pipes, void (*callback)(char **argv)) {
  int in = 0, out = 1, p[2], id, ci = -1, co = -1, k1 = -1, k2 = -1; // k1, k2: our ends, which the child must not hold
  if (callback || !argv)
    error_exit("unsupported child setup in a threaded utility");
  if (pipes) {
    in = pipes[0];
    out = pipes[1];
    if (in == -1) {
      if (pipe2(p, O_CLOEXEC))
        perror_exit("pipe");
      in = ci = p[0];
      pipes[0] = k1 = p[1];
    }
    if (out == -1) {
      if (pipe2(p, O_CLOEXEC))
        perror_exit("pipe");
      out = co = p[1];
      pipes[1] = k2 = p[0];
    }
  }
  fflush(0);
  id = vp_spawnv_keep(argv, in, out, k1, k2);
  if (ci != -1)
    close(ci);
  if (co != -1)
    close(co);
  if (id < 0)
    error_exit("cannot start %s", *argv);
  return id;
}
// a pending signal ends the command at the next directory entry (the directory itself is the strand's, closed when
// it ends): the status a signal gives
int vp_pending_sig(void);
struct dirent *vp_tbreaddir(DIR *d) {
  int s = vp_pending_sig();
  if (s) {
    toys.exitval = 128 + s;
    xexit();
  }
#undef readdir
  return readdir(d); /* the C library's (tbshim.h renames readdir to this function) */
}
#define readdir vp_tbreaddir
int xwaitpid(pid_t id) {
  return vp_waitid(id);
}
void xexec(char **argv) {
  int id;
  fflush(0);
  id = vp_spawnv(argv, 0, 1);
  toys.exitval = id < 0 ? 126 : vp_waitid(id);
  _xexit();
}
void xsignal_flags(int signal, void *handler, int flags) {
  (void)signal;
  (void)handler;
  (void)flags;
} // dispositions belong to the shell
// sigatexit for tar and cpio: fn(0) runs at their end, also when a write to a closed pipe ends them, which leaves the utility
// past xexit: what the strand owns (core/vp_own.c) is released after that, while its descriptors and memory are there. fn
// must not read or exit: there is nothing to go back to. (Not for a signal from outside: they are processes of their
// own, and it ends them at once.)
extern int vp_own(void *p, void (*fn)(void *, int), int x);
static void atend(void *fn, int x) {
  (void)x;
  // (xexit has taken it off the list when it ran it)
  for (struct arg_list **a = &toys.xexit; *a; a = &(*a)->next)
    if ((*a)->arg == fn) {
      *a = (*a)->next;
      ((void (*)(int))fn)(0);
      return;
    }
}
void vp_atend(void (*fn)(int)) {
  sigatexit(fn);
  if (vp_own(fn, atend, 0))
    error_exit("not enough memory");
}
#if !defined(__GLIBC__)
// POSIX basename where toybox takes it from libgen.h (musl): the shim renames it to this; it writes only into s
char *basename(char *s) {
  size_t i;
  if (!s || !*s)
    return ".";
  for (i = strlen(s) - 1; i && s[i] == '/'; i--)
    s[i] = 0;
  while (i && s[i - 1] != '/')
    i--;
  return s + i;
}
#endif
