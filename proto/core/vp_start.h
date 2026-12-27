// SPDX-License-Identifier: MIT
// vp_start.h - part of core/vp.c (included there): the start channels of jobs that are processes
// the start channel: a job's child keeps its end until its code runs (vp.started); the launcher keeps the other end
// of each job it started from the main strand (startfds), and an exiting shell waits for those to be closed: a job
// that has not started yet is not left to whatever ends the shell's process group (bash's child is a copy: running)
static int startchan = -1;
static int *startfds, nstart, cstart; // startfds: mu
static void startprune(int ms) {
  struct pollfd *p = calloc(nstart + 1, sizeof *p);
  if (!p)
    return;
  for (int i = 0; i < nstart; i++) {
    p[i].fd = startfds[i];
    p[i].events = POLLIN;
  }
  struct timespec t0;
  clock_gettime(CLOCK_MONOTONIC, &t0);
  for (;;) {
    int n = 0;
    for (int i = 0; i < nstart; i++)
      if (p[i].fd >= 0)
        n++;
    if (!n)
      break;
    int r = poll(p, nstart, ms > 0 ? 20 : 0);
    (void)r;
    for (int i = 0; i < nstart; i++)
      if (p[i].fd >= 0 && (p[i].revents & (POLLHUP | POLLERR | POLLIN | POLLNVAL))) {
        close(p[i].fd);
        p[i].fd = -1;
      }
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    if (ms <= 0 || (t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000 >= ms)
      break;
  }
  int z = 0;
  for (int i = 0; i < nstart; i++)
    if (p[i].fd >= 0)
      startfds[z++] = p[i].fd;
  nstart = z;
  free(p);
}
// the launcher's end of a job just started from the main strand is kept (a copy of fd; without one, nothing waits)
static void startkeep(int fd) {
  int kept = vp_dupfd(fd);
  if (kept < 0)
    return;
  pthread_mutex_lock(&mu);
  startprune(0);
  if (nstart == cstart) {
    int c = cstart ? 2 * cstart : 8, *q = realloc(startfds, c * sizeof *q);
    if (q) {
      startfds = q;
      cstart = c;
    }
  }
  if (nstart < cstart)
    startfds[nstart++] = kept;
  else
    close(kept);
  pthread_mutex_unlock(&mu);
}
// is fd one of the kept ends? Under a low descriptor limit they have numbers that a script may name: moved to another one
// with `move`, when the script takes the number (as vp_keptmove: 1, 0 not one of them, -1 no number is free). It was left
// in the list, and the end of the job's start closed what the script had put there
static int startmove(int fd, int move) {
  if (vp_cur != mainvp || fd < 0)
    return 0;
  pthread_mutex_lock(&mu);
  int i = 0, n = fd;
  while (i < nstart && startfds[i] != fd)
    i++;
  int is = i < nstart;
  if (is && move && (n = vp_dupfd(fd)) >= 0)
    startfds[i] = n;
  pthread_mutex_unlock(&mu);
  return is && n < 0 ? -1 : is;
}
static int l_started(lua_State *L) {
  (void)L;
  if (startchan >= 0) {
    close(startchan);
    startchan = -1;
  }
  return 0;
}
