// SPDX-License-Identifier: MIT
// vp_popw.c - the stream an applet writes to a command it started (popen "w", core/vp.c's vp_popen). A reader that
// has gone is a write error (EPIPE), never SIGPIPE: awk's print | "cmd" then reports it and exits 2, as gawk does, and
// only a write to the applet's standard output dies of the signal. MIT
#include <errno.h>
#include <fcntl.h>
#include "vp.h"
#include <stdint.h>
#include <stdio.h>
#include <unistd.h>
#include "vp_int.h"
static ssize_t popw_w(void *c, const char *b, size_t n) {
  ssize_t r;
  vp_pipew(1);
  do
    r = write((int)(intptr_t)c, b, n);
  while (r < 0 && errno == EINTR);
  vp_pipew(-1);
  return r;
}
static int popw_c(void *c) {
  vp_popwclosed((int)(intptr_t)c);
  return close((int)(intptr_t)c);
}
#if defined(__BIONIC__)
// Bionic has no fopencookie; its funopen (BSD) takes the same calls with int counts
static int popw_wi(void *c, const char *b, int n) {
  return (int)popw_w(c, b, (size_t)n);
}
FILE *vp_popw(int fd) {
  return funopen((void *)(intptr_t)fd, 0, popw_wi, 0, popw_c);
}
#else
FILE *vp_popw(int fd) {
  cookie_io_functions_t io = {0};
  io.write = popw_w;
  io.close = popw_c;
  return fopencookie((void *)(intptr_t)fd, "w", io);
}
#endif

// Both of the caller's ends stay internal until closed, even across subsequent commands.
// The writer's cookie removes its descriptor in popw_c. The plain reader needs it here.
int vp_coclose(FILE *stream) {
  int fd = fileno(stream);
  if (fd >= 0)
    vp_delint(fd);
  return vp_fclose(stream);
}

int vp_copipe(const char *cmd, FILE **reader, FILE **writer) {
  int in[2], out[2], id = -1;
  if (pipe2(in, O_CLOEXEC))
    return -1;
  if (pipe2(out, O_CLOEXEC)) {
    int e = errno;
    close(in[0]);
    close(in[1]);
    errno = e;
    return -1;
  }
  vp_fflush(NULL);
  FILE *r = vp_addint(in[1]) || vp_addint(out[0]) ? NULL : vp_fdopen(out[0], "r");
  FILE *w = r && vp_trackroom() ? vp_track(vp_popw(in[1])) : NULL;
  if (w)
    id = vp_shpipe(cmd, in[0], out[1]);
  int e = errno;
  close(in[0]);
  close(out[1]);
  if (id < 0) {
    if (r)
      vp_coclose(r);
    else {
      vp_delint(out[0]);
      close(out[0]);
    }
    if (w)
      vp_coclose(w);
    else {
      vp_delint(in[1]);
      close(in[1]);
    }
    errno = e;
    return -1;
  }
  *reader = r;
  *writer = w;
  return id;
}
