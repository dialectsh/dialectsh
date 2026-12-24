// SPDX-License-Identifier: MIT
// vp_result.c - the result of a strand that is a process of its own: the file its launcher makes for it (vp_resfile),
// the strand's side (vp_respass, vp_resleave) and the launcher's (vp_resread). MIT
//
// The launcher must never take a part of a result, or none at all, for the whole. The seals of the file say how far the
// strand came, and nobody can take a seal back:
//   F_SEAL_WRITE   the result is whole (an empty file: the strand has none to give)
//   F_SEAL_SHRINK  alone, on an empty file: a command took the strand's place (exec), which gives none
//   no seal        the strand never came to its end: what the file holds is no result
// A mark in the file itself could not say "none" under a file size limit of 0; a seal needs no byte
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/mman.h>
#include "acct.h"
#include "vp_int.h"
#include "vp_strand.h"
int vp_resfile(void) {
  int fd = memfd_create("dsh-result", MFD_CLOEXEC | MFD_ALLOW_SEALING);
  if (fd < 0)
    return -1;
  int h = fcntl(fd, F_GET_SEALS) < 0 ? -1 : vp_dupfd(fd), e = errno;
  close(fd);
  errno = e;
  return h;
}
const char *vp_respass(int fd, lua_State *rs) {
  Buf b = {0};
  if (rs)
    vp_bval(&b, rs, lua_gettop(rs), 0);
  const char *why = 0;
  if (b.bad)
    why = b.bad == BUF_NOMEM ? strerror(ENOMEM) : "it holds a value that cannot cross from a process";
  else if (vp_memput(fd, b.p, b.n) || vp_memseal(fd, F_SEAL_WRITE | F_SEAL_GROW | F_SEAL_SHRINK)) {
    snprintf(vp_xmsg, sizeof vp_xmsg, "%s: %s", vp_memstep, strerror(errno));
    why = vp_xmsg;
  }
  free(b.p);
  return why;
}
void vp_resleave(int fd) {
  fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK);
}
// the value of n bytes at p in a fresh state. *why: it is damaged, or there is no memory for it
static lua_State *value(const char *p, size_t n, const char **why) {
  Rd r = {p, p + n, 0};
  int lost = 0;
  vp_xmsg[0] = 0;
  lua_State *B = acct_newstate(vp_acct());
  if (B && !vp_xsafe(0, 0, &r, B)) {
    lua_close(B);
    B = 0;
  }
  if (!B) {
    r = (Rd){p, p + n, 0};
    B = vp_xlast(0, 0, &r, n, &lost);
    if (lost)
      *why = "there is not enough memory for its result";
  }
  if (!lost && (r.bad || r.p != r.e))
    *why = vp_xmsg[0] ? vp_xmsg : "its result is damaged"; // (vp_xmsg: a type of it refused the copy, and why)
  return B;
}
lua_State *vp_resread(int fd, int sig, const char **why) {
  size_t n = 0;
  char *p = 0;
  lua_State *B = 0;
  *why = 0;
  int seals = fcntl(fd, F_GET_SEALS);
  off_t size = lseek(fd, 0, SEEK_END);
  if (seals < 0 || size < 0)
    *why = "its result cannot be read";
  else if (!(seals & F_SEAL_WRITE) && !((seals & F_SEAL_SHRINK) && !size))
    *why = sig ? 0 : "it ended without passing its result on"; // a strand that a signal ended has none, as a thread
  else if (size && !(p = vp_rfile(fd, &n)))
    *why = errno == ENOMEM ? "there is not enough memory for its result" : "its result cannot be read";
  else if (n)
    B = value(p, n, why);
  free(p);
  vp_delint(fd);
  close(fd);
  if (*why) {
    if (B)
      lua_close(B);
    char m[260];
    snprintf(m, sizeof m, "the strand's result is lost: %s", *why);
    B = vp_xerrstate(m);
  }
  return B;
}
