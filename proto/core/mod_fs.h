// mod_fs.h - what the two halves of Lua module "dfs" share: core/mod_fs.c (the module, and dfs.hold, which makes a
// held path) and core/mod_fs_held.c (the methods of a held path). Private to them. SPDX-License-Identifier: MIT
#ifndef MOD_FS_H
#define MOD_FS_H
#include <dirent.h>
#include <sys/stat.h>
#include <sys/types.h>
#include "lua.h"
#define HELD "dsh.dfs.held"
// fd AT_FDCWD: the plain form, name is the whole path. ref: the entry the name led to when it was held (O_PATH, not
// followed), or -1 when there was none; what the policy was asked about is then reached through it, not by name again
typedef struct {
  int fd, ref;
  char *name, *real;
  dev_t dev;
  ino_t ino;
  mode_t mode;
} Held;
// a directory being read into Lua tables: a Lua error there (out of memory) leaves it to this guard's __gc to close
typedef struct {
  DIR *d;
  char **v;
  size_t n;
} Dguard;
int vp_ownobj(int fd); // core/vp.c
// core/mod_fs.c (each one described there)
const char *dfs_ckpath(lua_State *L, int i);
const char *dfs_tname(mode_t m);
Dguard *dfs_dguard(lua_State *L, const char *mt);
int dfs_high(int fd);
int dfs_dhigh(int fd);
int dfs_fderr(lua_State *L, int e);
Held *dfs_preheld(lua_State *L);
Held *dfs_setheld(Held *h, int fd, const char *name, const char *real);
int dfs_nomem(lua_State *L);
Held *dfs_ckheld(lua_State *L, int i);
int dfs_dirpath(int fd, char *b);
int dfs_same(const Held *h);
int dfs_pst2(lua_State *L, const struct stat *s);
int dfs_hok(lua_State *L, int r);
int dfs_pushbuf(lua_State *L);
// core/mod_fs_held.c: the metatable of a held path (its methods, __gc and __close)
void dfs_heldopen(lua_State *L);
#endif
