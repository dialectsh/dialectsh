// SPDX-License-Identifier: MIT
// vp_int.h - what core/vp.c shares with the files split out of it (core/vp_locale.c, core/vp_xcopy.c, core/vp_lib.c,
// core/vp_match.c, core/vp_time.c, core/vp_ccache.c, core/vp_fsinfo.c, core/vp_path.c, core/vp_popw.c,
// core/vp_hook.c). Private to them: the interface the bundled C applets see is vp.h. MIT
#ifndef VP_INT_H
#define VP_INT_H
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <glob.h>
#include "lua.h"
#include "lauxlib.h"
// Lua helpers of the vp module (core/vp.c)
static inline const char *ckstr(lua_State *L, int i) {
  size_t n;
  const char *s = luaL_checklstring(L, i, &n);
  if (strlen(s) != n)
    luaL_error(L, "a name holds a NUL byte");
  return s;
}
static inline int err(lua_State *L) {
  int e = errno;
  lua_pushnil(L);
  lua_pushstring(L, strerror(e));
  lua_pushinteger(L, e);
  return 3;
}
// TZ='' is UTC (core/vp_time.c); the clocks of the vp module, registered by l_open in core/vp.c (table F)
struct tm *vp_localtm(const time_t *t, struct tm *tm);
int vpl_wall(lua_State *L), vpl_localoff(lua_State *L), vpl_now(lua_State *L);
int vpl_rusage(lua_State *L);
// the locale functions of the vp module (core/vp_locale.c), registered by l_open in core/vp.c (table F)
int vpl_strftime(lua_State *L), vpl_cfmt(lua_State *L), vpl_ldfmt(lua_State *L), vpl_radix(lua_State *L);
int vpl_wprint(lua_State *L), vpl_coll(lua_State *L), vpl_ctype(lua_State *L), vpl_codeset(lua_State *L);
int vpl_wcase(lua_State *L);
// the deep copy between states (core/vp_xcopy.c): vp_xbad is set when something cannot cross, vp_xmsg says why
// (empty: no reason given); vp_xtof and vp_xtset read and set a registered type (vp.xtype, vp_l_xtype)
extern _Thread_local int vp_xbad;
extern _Thread_local char vp_xmsg[200];
extern char vp_missing;
int vp_xtof(lua_State *A, int i), vp_xtset(lua_State *B, const char *n), vp_l_xtype(lua_State *L);
void vp_xcopy(lua_State *A, int i, lua_State *B, int d);
// the library (core/vp_lib.c): a release build reads only its embedded copy, under LIBROOT, a path no file can have;
// vp_libdir is the library root (core/vp.c); vp_libget gives a file's bytes (*own: what to free), vp_libhas whether it
// is there; vp_slurp reads a whole regular file
#ifndef DSH_RELEASE
#define DSH_RELEASE 0
#endif
#define LIBROOT "/dev/null/dialectsh/lib"
const char *vp_libdir(void);
const char *vp_libget(const char *p, size_t *n, char **own);
int vp_libhas(const char *p);
char *vp_slurp(const char *p, size_t *n);
int vpl_libread(lua_State *L), vpl_libload(lua_State *L), vpl_liblist(lua_State *L), vpl_libhas(lua_State *L);
int vpl_libembedded(lua_State *L);
// a path as the calling strand sees it: /dev/fd, /dev/std*, /proc/self/... and /proc/ID through its thread's /proc
// entry (core/vp.c); keep: how much of the result stands for the original prefix
const char *vp_vproc(const char *p, char *b, size_t *keep);
// the patterns of the vp module (core/vp_match.c), registered by l_open in core/vp.c (table F)
int vpl_fnmatch(lua_State *L), vpl_regex(lua_State *L), vpl_glob(lua_State *L);
// Bionic's glob (FreeBSD's) has no GLOB_PERIOD: a wildcard never matches a leading dot there, so dotglob patterns go
// to the shell's own walk (vp.GLOBDOT false; needwalk in lib/rt/bash.lua)
#ifdef GLOB_PERIOD
#define GLOBDOT 1
#else
#define GLOBDOT 0
#define GLOB_PERIOD 0
#endif
// a close-on-exec duplicate of fd where runtime descriptors live, above a script's (core/vp.c)
int vp_dupfd(int fd);
// the digests and the compile cache of the vp module (core/vp_ccache.c), registered by l_open in core/vp.c (table F)
int vpl_sha256(lua_State *L), vpl_xxh64(lua_State *L), vpl_ccmem(lua_State *L), vpl_ccdir(lua_State *L);
int vpl_ccread(lua_State *L), vpl_ccwrite(lua_State *L);
// the file queries of the vp module (core/vp_fsinfo.c), registered by l_open in core/vp.c (table F)
int vpl_realpath(lua_State *L), vpl_stat(lua_State *L), vpl_access(lua_State *L), vpl_readdir(lua_State *L);
int vpl_isatty(lua_State *L), vpl_isnetconn(lua_State *L);
// where a path leads (core/vp_path.c): vp_fdpath, the path descriptor fd names (b: PATH_MAX); vp_orec, the open
// record of p from directory at (base, real: PATH_MAX); vp_lexreal, where a path that does not resolve would lead
int vp_fdpath(int fd, char *b);
int vp_orec(int at, const char *p, int nofollow, char *base, char *real);
int vp_lexreal(int at, const char *p, char *out);
// the write end of a popen "w" stream (core/vp_popw.c) on descriptor fd, which it closes; vp_pipew marks its write
// (core/vp.c's onpipe leaves the EPIPE to it), vp_popwclosed drops fd from the strand's internal ones
FILE *vp_popw(int fd);
void vp_pipew(int d), vp_popwclosed(int fd);
// the strand code scopes that Lua's signal poll sees (core/vp_hook.c, core/vp_poll.h): hk_enter when a state starts
// running strand code on this thread, hk_leave before it is reset or closed; hk_mine: L is the current scope's (or a
// coroutine of it); hk_done ends a run of the hook h on L: cleared when nothing it may take is pending
void hk_enter(lua_State *L, _Atomic unsigned long long *pend, const int *mask, lua_Hook h);
void hk_leave(lua_State *L);
int hk_mine(lua_State *L);
void hk_done(lua_State *L, lua_Hook h, int took);
#endif
