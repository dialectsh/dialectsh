// SPDX-License-Identifier: MIT
// vp_popw.c - the stream an applet writes to a command it started (popen "w", core/vp.c's vp_popen). A reader that
// has gone is a write error (EPIPE), never SIGPIPE: awk's print | "cmd" then reports it and exits 2, as gawk does, and
// only a write to the applet's standard output dies of the signal. MIT
#include <errno.h>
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
