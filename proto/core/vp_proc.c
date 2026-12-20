// SPDX-License-Identifier: MIT
// vp_proc.c - processes as /proc shows them, for core/vp.c: the tree below some pids (timeout signals the whole tree).
// MIT
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "vp_int.h"
// the processes descended from the nr pids of r (not those): /proc read once, each one's parent from its stat
int vp_descend(const pid_t *r, int nr, pid_t **out) {
  *out = 0;
  DIR *d = opendir("/proc");
  if (!d)
    return 0;
  pid_t *pp = 0, *pa = 0;
  int np = 0, cp = 0;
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
    char *c = strrchr(b, ')');
    int ppid;
    char st;
    if (!c || sscanf(c + 1, " %c %d", &st, &ppid) != 2)
      continue;
    if (np == cp) {
      cp = cp ? 2 * cp : 256;
      pid_t *q1 = realloc(pp, cp * sizeof *q1);
      if (!q1)
        break;
      pp = q1;
      pid_t *q2 = realloc(pa, cp * sizeof *q2);
      if (!q2)
        break;
      pa = q2;
    }
    pp[np] = atoi(de->d_name);
    pa[np] = ppid;
    np++;
  }
  closedir(d);
  pid_t *o = malloc((np + nr + 1) * sizeof *o);
  int no = 0;
  if (!o) {
    free(pp);
    free(pa);
    return 0;
  }
  for (int i = 0; i < nr; i++)
    o[no++] = r[i];
  for (int h = 0; h < no; h++)
    for (int i = 0; i < np; i++)
      if (pa[i] == o[h] && pp[i] > 0) {
        int dup = 0;
        for (int j = 0; j < no; j++)
          if (o[j] == pp[i]) {
            dup = 1;
            break;
          }
        if (!dup)
          o[no++] = pp[i];
      }
  free(pp);
  free(pa);
  memmove(o, o + nr, (no - nr) * sizeof *o);
  *out = o;
  return no - nr;
}
