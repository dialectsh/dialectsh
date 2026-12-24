// SPDX-License-Identifier: MIT
// fz_lua.c - for the harnesses that drive a library through dialectsh's own module (core/mod_*.c), with the options
// and limits that module sets: the few runtime functions the modules call, and a Lua state that runs a small Lua
// function per input. The runtime here is a stub: never a policy, always restricted (vp_restricted, the untrusted
// limits), and a "pending signal" that comes after fz_budget polls, so the cancel paths run too. MIT
#define _GNU_SOURCE
#include <errno.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include "fz.h"
#include "acct.h"

long fz_budget = -1; // polls before the simulated signal; < 0: none
int vp_pending_sig(void) {
  if (fz_budget < 0)
    return 0;
  if (fz_budget == 0)
    return 1;
  fz_budget--;
  return 0;
}
void vp_checkint(lua_State *L) {
  if (fz_budget == 0)
    luaL_error(L, "interrupted");
}
// (core/vp_fds.c: the harness has no descriptors of the runtime's own)
int vp_ckfd(lua_State *L, int i) {
  return (int)luaL_checkinteger(L, i);
}
int vp_restricted(void) {
  return 1;
}
// restricted: the modules charge the run account (core/acct.c, 512 MiB), as they do for untrusted code
Acct *vp_acct(void) {
  return &acct_run;
}
void vp_fdgone(int fd) {
  (void)fd;
}
// core/mod_fs.c: a descriptor moved above the low ones
int dfs_high(int fd) {
  return fd;
}
// mod_gz.c's file functions (open, create, rename) are not fuzzed: no files
int vp_sopen(const char *p, int fl, int m) {
  (void)p;
  (void)fl;
  (void)m;
  errno = EACCES;
  return -1;
}
int vp_saskreplace(const char *p) {
  (void)p;
  return 1;
}
int vp_saskcreate(const char *p) {
  (void)p;
  return 1;
}

static lua_State *L;
static int runs;
// src: a chunk that gets the modules' tables (in the order of mods) and returns function(input, fd)
void fz_lua_init(const char *src, const lua_CFunction *mods) {
  L = luaL_newstate();
  if (!L)
    abort();
  luaL_openlibs(L);
  if (luaL_loadstring(L, src)) {
    fprintf(stderr, "fz: %s\n", lua_tostring(L, -1));
    abort();
  }
  int k = 0;
  for (; mods[k]; k++) {
    lua_pushcfunction(L, mods[k]);
    lua_call(L, 0, 1);
  }
  if (lua_pcall(L, k, 1, 0)) {
    fprintf(stderr, "fz: %s\n", lua_tostring(L, -1));
    abort();
  }
  lua_setfield(L, LUA_REGISTRYINDEX, "fz.run");
}
// one input: the function gets it as a string and as a descriptor that reads it (a memfd at offset 0)
void fz_lua_run(const uint8_t *d, size_t n, long budget) {
  int fd = memfd_create("fz", MFD_CLOEXEC);
  size_t o = 0;
  while (fd >= 0 && o < n) {
    ssize_t w = write(fd, d + o, n - o);
    if (w <= 0)
      break;
    o += (size_t)w;
  }
  if (fd >= 0)
    lseek(fd, 0, SEEK_SET);
  fz_budget = budget;
  lua_getfield(L, LUA_REGISTRYINDEX, "fz.run");
  lua_pushlstring(L, (const char *)d, n);
  lua_pushinteger(L, fd);
  if (lua_pcall(L, 2, 0, 0) && getenv("FZ_VERBOSE"))
    fprintf(stderr, "fz: %s\n", lua_tostring(L, -1));
  lua_settop(L, 0);
  fz_budget = -1;
  if (fd >= 0)
    close(fd);
  if (++runs % 64 == 0)
    lua_gc(L, LUA_GCCOLLECT);
  else
    lua_gc(L, LUA_GCSTEP, 0);
}
