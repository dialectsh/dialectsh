// SPDX-License-Identifier: MIT
// fuzz_applet.c - the C utilities that read archives and compressed data, and onetrue-awk, as dialectsh runs them:
// compiled and linked as in dialectsh (build.sh's objects of a V=-fuzz build) and started the way
// `dialectsh --applet-c NAME ARGS` starts one (core/vp.c's main, compiled here as dsh_main). APPLET picks the target:
//   tar    toybox tar -t (-v), -x into a scratch directory, -r or -u, from a file or a pipe; cpio  toybox cpio -t, -id or -idu from standard input;
//   bzcat, xzcat  toybox's decoders, standard input to /dev/null;  awk  onetrue-awk -f PROGRAM INPUT
// Each input runs in a process of its own (fuzz_fork: the utility ends the process; a program may loop on purpose,
// so a timeout is not a finding). The process cannot execute programs (seccomp: execve fails), so awk's system() and
// pipes run nothing; run.sh also puts the whole run in bwrap with a read-only root. Input: one flag byte, then the
// archive (awk: the program, a NUL, the input). MIT
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <ftw.h>
#include <linux/filter.h>
#include <linux/seccomp.h>
#include <stddef.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>
#include "fz.h"
#ifndef APPLET
#error "APPLET must name the target: tar, cpio, bzcat, xzcat or awk"
#endif
int dsh_main(int argc, char **argv);
void __sanitizer_set_report_fd(void *fd);
int fuzz_fork = 1, fuzz_timeouts_ok = 1;

static void noexec(void) {
  struct sock_filter f[] = {
      BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr)),
      BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_execve, 2, 0), BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, __NR_execveat, 1, 0),
      BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW), BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ERRNO | EPERM)};
  struct sock_fprog p = {sizeof f / sizeof *f, f};
  if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) || prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &p))
    _exit(3);
}
static int opendirs(const char *p, const struct stat *s, int t, struct FTW *f) {
  (void)s;
  (void)f;
  if (t == FTW_D || t == FTW_DNR)
    chmod(p, 0700);
  return 0;
}
static int rmone(const char *p, const struct stat *s, int t, struct FTW *f) {
  (void)s;
  (void)t;
  if (f->level)
    remove(p);
  return 0;
}
static void wfile(const char *p, const uint8_t *d, size_t n) {
  int fd = open(p, O_WRONLY | O_CREAT | O_TRUNC, 0600);
  if (fd < 0)
    _exit(3);
  while (n) {
    ssize_t w = write(fd, d, n);
    if (w <= 0)
      _exit(3);
    d += w;
    n -= (size_t)w;
  }
  close(fd);
}
// the input behind a pipe, written by a process of its own
static int feed(const uint8_t *d, size_t n) {
  int p[2];
  if (pipe(p))
    _exit(3);
  pid_t pid = fork();
  if (pid < 0)
    _exit(3);
  if (!pid) {
    signal(SIGPIPE, SIG_DFL);
    close(p[0]);
    while (n) {
      ssize_t w = write(p[1], d, n);
      if (w <= 0)
        break;
      d += w;
      n -= (size_t)w;
    }
    _exit(0);
  }
  close(p[1]);
  return p[0];
}
static void child(const uint8_t *d, size_t n) {
  // a clean scratch directory w/ under the run's directory (what the last input extracted is removed first)
  nftw("w", opendirs, 16, FTW_PHYS);
  nftw("w", rmone, 16, FTW_PHYS | FTW_DEPTH);
  mkdir("w", 0700);
  uint8_t fl = n ? d[0] : 0;
  if (n) {
    d++;
    n--;
  }
  char *v[16] = {"dialectsh", "--applet-c", APPLET};
  int c = 3, in = -1;
  if (!strcmp(APPLET, "awk")) {
    const uint8_t *z = memchr(d, 0, n);
    size_t pl = z ? (size_t)(z - d) : n;
    wfile("w/prog", d, pl);
    wfile("w/in", z ? z + 1 : d + n, z ? n - pl - 1 : 0);
    v[c++] = "-f";
    v[c++] = "w/prog";
    v[c++] = "w/in";
  } else {
    wfile("in", d, n);
    if (!strcmp(APPLET, "tar")) {
      // (8: from standard input, a pipe's reader for all but the seeks; 16: append; 32: names change on the way)
      if (fl & 16) {
        v[c++] = fl & 1 ? "-uf" : "-rf";
        v[c++] = "in";
        v[c++] = "w";
      } else {
        v[c++] = fl & 1 ? "-xf" : fl & 2 ? "-tvf" : "-tf";
        v[c++] = fl & 8 ? "-" : "in";
        if (fl & 1) {
          v[c++] = "-C";
          v[c++] = "w";
        }
        if (fl & 32) {
          v[c++] = "--strip-components=1";
          v[c++] = "--xform=s,a,../b,";
          v[c++] = "--show-transformed-names";
        }
        if (fl & 8)
          in = feed(d, n);
      }
    } else if (!strcmp(APPLET, "cpio")) {
      v[c++] = fl & 1 ? (fl & 8 ? "-idu" : "-id") : "-it";
      if (fl & 2)
        v[c++] = "-v";
      in = open("in", O_RDONLY);
      if (chdir("w"))
        _exit(3);
    } else
      in = open("in", O_RDONLY);
  }
  if (in >= 0) {
    dup2(in, 0);
    close(in);
  }
  // the utility's output goes to /dev/null, the sanitizers' reports to the run's standard error
  if (!getenv("FZ_VERBOSE")) {
    __sanitizer_set_report_fd((void *)(intptr_t)dup(2));
    int z = open("/dev/null", O_WRONLY);
    dup2(z, 1);
    dup2(z, 2);
    close(z);
  }
  // utilities in an untrusted session run with its restrictions (hard links, device nodes)
  if (fl & 4)
    setenv("DSH_UNTRUSTED", "3", 1);
  else
    unsetenv("DSH_UNTRUSTED");
  setenv("DSH_LIB", "/nonexistent", 1);
  unsetenv("DSH_POLICY");
  if (!getenv("FZ_ALLOWEXEC"))
    noexec();
  _exit(dsh_main(c, v));
}

int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n) {
#ifdef FZ_LIBFUZZER
  // libFuzzer runs every input in its own process: here a fork (its coverage of the child is lost; t/fuzz/driver.c
  // shares the edge map with its children). A crash of the child is reported as one of this process
  pid_t p = fork();
  if (p < 0)
    return 0;
  if (!p) {
    alarm(5);
    child(d, n);
  } // a program that loops ends here by SIGALRM: not a finding
  int st;
  while (waitpid(p, &st, 0) < 0 && errno == EINTR) {
  }
  if ((WIFSIGNALED(st) && WTERMSIG(st) != SIGKILL && WTERMSIG(st) != SIGALRM) ||
      (WIFEXITED(st) && WEXITSTATUS(st) == 86))
    abort();
  return 0;
#else
  child(d, n);
  return 0;
#endif
}
