// SPDX-License-Identifier: MIT
// vp_proc.c - processes as /proc shows them, for core/vp.c: the tree below some pids (timeout signals the whole tree;
// KILL to a strand that is a process), the record of this process's background children,
// the path this process was started by (vp.execfn), its directory (vp.getcwd) and its file mask (vp.umask).
// MIT
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/auxv.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include "vp_int.h"
typedef struct {
  pid_t pid, pp;
  char st;
} Pr;
// the processes there are, each one's parent and state from its stat: /proc read once. *out is malloc'd
static int proctab(Pr **out) {
  *out = 0;
  DIR *d = opendir("/proc");
  if (!d)
    return 0;
  Pr *t = 0;
  int n = 0, c = 0;
  struct dirent *de;
  while ((de = readdir(d))) {
    if (de->d_name[0] < '1' || de->d_name[0] > '9')
      continue;
    char fn[sizeof de->d_name + 12], b[512];
    snprintf(fn, sizeof fn, "/proc/%s/stat", de->d_name);
    int fd = open(fn, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
      continue;
    ssize_t k = read(fd, b, sizeof b - 1);
    close(fd);
    if (k <= 0)
      continue;
    b[k] = 0;
    char *e = strrchr(b, ')');
    int ppid;
    char st;
    if (!e || sscanf(e + 1, " %c %d", &st, &ppid) != 2)
      continue;
    if (n == c) {
      c = c ? 2 * c : 256;
      Pr *q = realloc(t, c * sizeof *q);
      if (!q)
        break;
      t = q;
    }
    t[n++] = (Pr){atoi(de->d_name), ppid, st};
  }
  closedir(d);
  *out = t;
  return n;
}
static int among(const pid_t *p, int n, pid_t x) {
  for (int i = 0; i < n; i++)
    if (p[i] == x)
      return 1;
  return 0;
}
// the processes descended from the nr pids of r (not those), parents before their children
int vp_descend(const pid_t *r, int nr, pid_t **out) {
  Pr *t;
  int np = proctab(&t), no = 0;
  pid_t *o = *out = malloc((np + nr + 1) * sizeof *o);
  if (!o) {
    free(t);
    return 0;
  }
  for (int i = 0; i < nr; i++)
    o[no++] = r[i];
  for (int h = 0; h < no; h++)
    for (int i = 0; i < np; i++)
      if (t[i].pp == o[h] && t[i].pid > 0 && !among(o, no, t[i].pid))
        o[no++] = t[i].pid;
  free(t);
  memmove(o, o + nr, (no - nr) * sizeof *o);
  return no - nr;
}
// whether a process runs this binary. One whose image is hidden from us (AppArmor) is taken for one
static int ours(pid_t p) {
  char fn[48];
  struct stat a, b;
  snprintf(fn, sizeof fn, "/proc/%d/exe", (int)p);
  if (stat(fn, &a))
    return errno == EACCES || errno == EPERM;
  return !stat("/proc/self/exe", &b) && a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}
// The background children of a process that another dialectsh started, for that one's KILL (vp_killtree): nothing in
// /proc tells them from the foreground ones. An anonymous file: {one is being started, how many, their pids}. Without
// it (no descriptor left, no memory) they count as foreground ones
#define JOBSNAME "dsh-jobs"
static int jobsfd = -1;
int vp_jobsneed(void) {
  static int asked, need;
  if (!asked++)
    need = ours(getppid());
  return need;
}
void vp_jobsput(const int *rec, int n) {
  if (jobsfd < 0) {
    int f = memfd_create(JOBSNAME, MFD_CLOEXEC);
    if (f < 0)
      return;
    jobsfd = vp_dupfd(f);
    close(f);
    if (jobsfd >= 0 && vp_addint(jobsfd)) {
      close(jobsfd);
      jobsfd = -1;
    }
  }
  if (jobsfd >= 0)
    vp_memput(jobsfd, rec, n * sizeof *rec);
}
int vp_jobskept(void) {
  return jobsfd >= 0;
}
// whether descriptor *fd is the record's; with move it gets another number, for the script wants this one (-1: none)
int vp_jobsmove(int *fd, int move) {
  if (jobsfd < 0 || *fd != jobsfd)
    return 0;
  int n = move ? vp_dupfd(jobsfd) : jobsfd;
  if (n >= 0)
    *fd = jobsfd = n;
  return n < 0 ? -1 : 1;
}
// the record of process p (malloc'd; 0: none)
static int *jobsof(pid_t p) {
  char d[32], fn[sizeof d + 256], l[64];
  snprintf(d, sizeof d, "/proc/%d/fd", (int)p);
  DIR *dp = opendir(d);
  struct dirent *de;
  int *rec = 0;
  while (dp && !rec && (de = readdir(dp))) {
    snprintf(fn, sizeof fn, "%s/%s", d, de->d_name);
    ssize_t k = readlink(fn, l, sizeof l - 1);
    l[k > 0 ? k : 0] = 0;
    if (strncmp(l, "/memfd:" JOBSNAME, sizeof "/memfd:" JOBSNAME - 1))
      continue;
    int fd = open(fn, O_RDONLY | O_CLOEXEC);
    struct stat st;
    if (fd >= 0 && !fstat(fd, &st) && (rec = calloc(1, st.st_size + 2 * sizeof *rec))) {
      k = pread(fd, rec, st.st_size, 0);
      int has = k < (ssize_t)(2 * sizeof *rec) ? 0 : k / (int)sizeof *rec - 2;
      if (rec[1] > has || rec[1] < 0)
        rec[1] = has;
    }
    if (fd >= 0)
      close(fd);
  }
  if (dp)
    closedir(dp);
  return rec;
}
// KILL to these nr process strands takes along what they run in the foreground, as a strand's does where it is a thread
// (cancel, core/vp.c): KILL cannot tell them to. Their background jobs stay with all below them, and so does what a
// program that is not ours has started. The strands are stopped first, for none may start something more, or go on with
// its next line because its command died; then parents before their children
void vp_killtree(const pid_t *r, int nr) {
  pid_t *o = 0, *held = 0;
  int no = 0, nh = 0;
  for (int round = 0; round < 40; round++) {
    Pr *t;
    int np = proctab(&t), again = 0;
    pid_t *o1 = realloc(o, (np + nr + 1) * sizeof *o), *h1 = realloc(held, (nh + np + nr + 1) * sizeof *held);
    o = o1 ? o1 : o;
    held = h1 ? h1 : held;
    if (!o1 || !h1) {
      free(t);
      break;
    }
    memcpy(o, r, nr * sizeof *o);
    no = nr;
    for (int h = 0; h < no; h++) {
      if (!ours(o[h]))
        continue;
      char st = 0;
      for (int i = 0; i < np; i++)
        if (t[i].pid == o[h])
          st = t[i].st;
      if (!among(held, nh, o[h])) {
        again |= !kill(o[h], SIGSTOP); // (else it is gone, or refused to us)
        held[nh++] = o[h];
      } else if (st && !strchr("TtDZXx", st) && !kill(o[h], 0))
        again = 1; // not yet (D: it waits for the exec of its child, which is stopped too)
      int *rec = jobsof(o[h]);
      if (rec && rec[0]) { // stopped as it was starting a job: on, until it is written down
        again = 1;
        kill(o[h], SIGCONT);
        for (int i = 0; i < nh; i++)
          if (held[i] == o[h])
            held[i--] = held[--nh];
        free(rec);
        continue;
      }
      for (int i = 0; i < np; i++)
        if (t[i].pp == o[h] && t[i].pid > 0 && !among(o, no, t[i].pid) && !(rec && among(rec + 2, rec[1], t[i].pid)))
          o[no++] = t[i].pid;
      free(rec);
    }
    free(t);
    if (!again)
      break;
    usleep(500);
  }
  if (!no)
    for (int i = 0; i < nr; i++)
      kill(r[i], SIGKILL);
  for (int i = 0; i < no; i++)
    kill(o[i], SIGKILL);
  for (int i = 0; i < nh; i++) // one that turned out to be a job
    if (!among(o, no, held[i]))
      kill(held[i], SIGCONT);
  free(o);
  free(held);
}
// vp.execfn() -> the path execve was given for this process (AT_EXECFN), as given (it may be relative to the starting
// directory), or nil. Only when it still names this binary (the same file as /proc/self/exe): an interpreter started
// for a script, or by fexecve through a /dev/fd path, gets nil. lib/rt/defaultpath.lua uses it for {exedir} when
// argv[0] is a bare name; a symlink keeps its own name, so the directory is the link's, not the binary's
int vpl_execfn(lua_State *L) {
  const char *p = (const char *)getauxval(AT_EXECFN);
  struct stat a, b;
  if (!p || !*p || stat(p, &a) || stat("/proc/self/exe", &b) || a.st_dev != b.st_dev || a.st_ino != b.st_ino)
    return 0;
  lua_pushstring(L, p);
  return 1;
}
int vpl_getcwd(lua_State *L) {
  char b[4096];
  if (!getcwd(b, sizeof b))
    return err(L);
  lua_pushstring(L, b);
  return 1;
}
int vpl_umask(lua_State *L) {
  mode_t o;
  if (lua_isnone(L, 1)) {
    o = umask(0);
    umask(o);
  } else
    o = umask(luaL_checkinteger(L, 1));
  lua_pushinteger(L, o);
  return 1;
}
