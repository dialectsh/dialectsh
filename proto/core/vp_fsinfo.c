// SPDX-License-Identifier: MIT
// vp_fsinfo.c - the file queries of core/vp.c's Lua module: vp.realpath, vp.stat, vp.access, vp.readdir (a path as
// the calling strand sees it, vp_vproc), vp.isatty and vp.isnetconn (registered in core/vp.c, table F). MIT
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include "vp.h"
// realpath through this thread's fd table on Bionic
#include "compat.h"
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
int vpl_realpath(lua_State *L) {
  char b[PATH_MAX], vb[PATH_MAX];
  if (!realpath(vp_vproc(ckstr(L, 1), vb, 0), b))
    return err(L);
  lua_pushstring(L, b);
  return 1;
}
int vpl_stat(lua_State *L) {
  char vb[PATH_MAX];
  const char *p = vp_vproc(ckstr(L, 1), vb, 0);
  struct stat s;
  if (lua_toboolean(L, 2) ? lstat(p, &s) : stat(p, &s))
    return err(L);
  lua_createtable(L, 0, 12);
  const char *t = S_ISREG(s.st_mode)    ? "f"
                  : S_ISDIR(s.st_mode)  ? "d"
                  : S_ISLNK(s.st_mode)  ? "l"
                  : S_ISFIFO(s.st_mode) ? "p"
                  : S_ISCHR(s.st_mode)  ? "c"
                  : S_ISBLK(s.st_mode)  ? "b"
                                        : "s";
  lua_pushstring(L, t);
  lua_setfield(L, -2, "type");
  lua_pushinteger(L, s.st_size);
  lua_setfield(L, -2, "size");
  lua_pushinteger(L, s.st_mode & 07777);
  lua_setfield(L, -2, "mode");
  lua_pushnumber(L, s.st_mtim.tv_sec + s.st_mtim.tv_nsec / 1e9);
  lua_setfield(L, -2, "mtime");
  lua_pushinteger(L, (lua_Integer)s.st_mtim.tv_sec * 1000000000 + s.st_mtim.tv_nsec);
  lua_setfield(L, -2, "mtns");
  lua_pushnumber(L, s.st_atim.tv_sec + s.st_atim.tv_nsec / 1e9);
  lua_setfield(L, -2, "atime");
  lua_pushnumber(L, s.st_ctim.tv_sec + s.st_ctim.tv_nsec / 1e9);
  lua_setfield(L, -2, "ctime");
  lua_pushinteger(L, s.st_blocks);
  lua_setfield(L, -2, "blocks");
  lua_pushboolean(L, s.st_uid == geteuid());
  lua_setfield(L, -2, "own");
  lua_pushboolean(L, s.st_gid == getegid());
  lua_setfield(L, -2, "grp");
  lua_pushinteger(L, s.st_ino);
  lua_setfield(L, -2, "ino");
  lua_pushinteger(L, s.st_dev);
  lua_setfield(L, -2, "dev");
  return 1;
}
int vpl_access(lua_State *L) {
  const char *m = ckstr(L, 2);
  char vb[PATH_MAX];
  lua_pushboolean(L, !access(vp_vproc(ckstr(L, 1), vb, 0), *m == 'r'   ? R_OK
                                                           : *m == 'w' ? W_OK
                                                           : *m == 'x' ? X_OK
                                                                       : F_OK));
  return 1;
}
int vpl_isatty(lua_State *L) {
  lua_pushboolean(L, isatty(luaL_checkinteger(L, 1)));
  return 1;
}
// bash's isnetconn: is the descriptor a connected socket (sshd, rshd)? getpeername's not-a-socket errors say no
int vpl_isnetconn(lua_State *L) {
  struct sockaddr_storage sa;
  socklen_t l = sizeof sa;
  int rv = getpeername(luaL_checkinteger(L, 1), (struct sockaddr *)&sa, &l);
  lua_pushboolean(L, !(rv < 0 && (errno == ENOTSOCK || errno == ENOTCONN || errno == EINVAL || errno == EBADF)));
  return 1;
}
// a directory being read into a table: a Lua error there (out of memory) leaves it to this guard's __gc to close
static int dirgc(lua_State *L) {
  DIR **g = lua_touserdata(L, 1);
  if (*g)
    closedir(*g);
  *g = 0;
  return 0;
}
int vpl_readdir(lua_State *L) {
  char vb[PATH_MAX];
  const char *p = vp_vproc(ckstr(L, 1), vb, 0);
  DIR **g = lua_newuserdatauv(L, sizeof *g, 0);
  *g = 0;
  if (luaL_newmetatable(L, "vp.dirguard")) {
    lua_pushcfunction(L, dirgc);
    lua_setfield(L, -2, "__gc");
  }
  lua_setmetatable(L, -2);
  DIR *d = opendir(p);
  if (!d) {
    lua_pushnil(L);
    lua_pushstring(L, strerror(errno));
    return 2;
  }
  *g = d;
  lua_newtable(L);
  struct dirent *e;
  int i = 0;
  while ((e = readdir(d))) {
    lua_pushstring(L, e->d_name);
    lua_rawseti(L, -2, ++i);
  }
  closedir(d);
  *g = 0;
  return 1;
}
