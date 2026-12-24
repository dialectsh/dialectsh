// modio.h - blocking I/O for the C Lua modules running inside strands. SPDX-License-Identifier: MIT
// A strand is cancelled through a pending virtual signal, not by longjmp (that is for applets): a module must never call vp_poll/vp_read/
// vp_write. mio_* return -1/EINTR when the strand has a pending signal; the caller frees its buffers and then calls vp_checkint(L), which
// raises the runtime's exit error as the count hook does.
#ifndef MODIO_H
#define MODIO_H
#include <errno.h>
#include <unistd.h>
#include "lua.h"
int vp_ckfd(lua_State *L, int i); // a descriptor argument: -1 for one of the runtime's own (core/vp_fds.c)
int vp_pending_sig(void); void vp_checkint(lua_State *L);
static inline ssize_t mio_read(int fd, void *b, size_t n) {
  for (;;) { if (vp_pending_sig()) { errno = EINTR; return -1; } ssize_t r = read(fd, b, n); if (r >= 0 || errno != EINTR) return r; } }
static inline ssize_t mio_write(int fd, const void *b, size_t n) {
  for (;;) { if (vp_pending_sig()) { errno = EINTR; return -1; } ssize_t r = write(fd, b, n); if (r >= 0 || errno != EINTR) return r; } }
#endif
