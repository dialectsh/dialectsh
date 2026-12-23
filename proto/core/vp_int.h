// SPDX-License-Identifier: MIT
// vp_int.h - what core/vp.c shares with the files split out of it (core/vp_*.c; the strand record is in
// core/vp_strand.h). Private to them: the interface the bundled C applets see is vp.h. MIT
#ifndef VP_INT_H
#define VP_INT_H
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <glob.h>
#include <limits.h>
#include <signal.h>
#include <stdatomic.h>
#include <sys/types.h>
#include <sys/socket.h>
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
// an int argument: a value beyond an int is refused, never cut to its low bits (4294967296 would be 0, our own group)
static inline int ckint(lua_State *L, int i) {
  lua_Integer v = luaL_checkinteger(L, i);
  luaL_argcheck(L, v >= INT_MIN && v <= INT_MAX, i, "number out of range");
  return (int)v;
}
static inline int optint(lua_State *L, int i, int d) {
  return lua_isnoneornil(L, i) ? d : ckint(L, i);
}
static inline int ok(lua_State *L, int r) {
  if (r < 0)
    return err(L);
  lua_pushinteger(L, r);
  return 1;
}
// one bit of a signal set (64 is bit 0)
#define BIT(s) (1ull << ((s) & 63))
// TZ='' is UTC (core/vp_time.c); the clocks of the vp module, registered by l_open in core/vp.c (table F)
struct tm *vp_localtm(const time_t *t, struct tm *tm);
int vpl_wall(lua_State *L), vpl_localoff(lua_State *L), vpl_now(lua_State *L);
int vpl_rusage(lua_State *L);
int vpl_peakrss(lua_State *L);
pid_t vp_waitusage(pid_t pid, int *st, long *rss);
void vp_waitrss(long rss);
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
void vp_xtkey(lua_State *B);
int vp_xnull(lua_State *A, int i);
// the library (core/vp_lib.c): a release build reads only its embedded copy, under LIBROOT, a path no file can have;
// vp_libdir is the library root (core/vp.c); vp_libget gives a file's bytes (*own: what to free), vp_libhas whether it
// is there; vp_slurp reads a whole regular file
#ifndef DSH_RELEASE
#define DSH_RELEASE 0
#endif
#define LIBROOT "/dev/null/dialectsh/lib"
const char *vp_libdir(void);
const char *vp_libget(const char *p, size_t *n, char **own);
const char *vp_libgetbc(const char *p, size_t *n, char **own);
int vp_libcompile(lua_State *L, const char *p, const char *cn);
char *vp_libbootbc(const char *p, const char *cn, size_t *n);
int vp_libhas(const char *p);
char *vp_slurp(const char *p, size_t *n);
int vpl_libread(lua_State *L), vpl_libload(lua_State *L), vpl_liblist(lua_State *L), vpl_libhas(lua_State *L);
int vpl_libdigest(lua_State *L);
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
// vp_dupfd's duplicate of fd, which it closes, held by the calling strand as one of its runtime descriptors (closed
// when the strand ends, or by vp.close) (core/vp.c)
int vp_hi(int fd);
// the server sockets of the vp module (core/vp_sock.c), added to it by l_open in core/vp.c
extern const luaL_Reg vp_sockfns[];
// the datagram calls (core/vp_dgram.c: vp.sendto, vp.recvfrom, vp.send, vp.recv), added beside vp_sockfns, and what
// the two files share: vp.connect's inet branch, a Unix-domain address, an address pushed as Lua values
extern const luaL_Reg vp_dgramfns[];
struct sockaddr_un;
int vp_sockconnect_inet(lua_State *L, int fd, int d);
int vp_sockunaddr(const char *p, struct sockaddr_un *u, socklen_t *n);
int vp_sockpushaddr(lua_State *L, const struct sockaddr_storage *s, socklen_t n);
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
// close lo..hi in this thread's descriptor table; this thread's id as /proc names it (core/vp_path.c)
void vp_closefds(unsigned lo, unsigned hi);
pid_t vp_proctid(void);
// the write end of a popen "w" stream (core/vp_popw.c) on descriptor fd, which it closes; vp_pipew marks its write
// (core/vp.c's onpipe leaves the EPIPE to it), vp_popwclosed drops fd from the strand's internal ones
FILE *vp_popw(int fd);
void vp_pipew(int d), vp_popwclosed(int fd);
int vp_shpipe(const char *cmd, int in, int out);
// the strand code scopes that Lua's signal poll sees (core/vp_hook.c, core/vp_poll.h): hk_enter when a state starts
// running strand code on this thread, hk_leave before it is reset or closed; hk_mine: L is the current scope's (or a
// coroutine of it); hk_done ends a run of the hook h on L: cleared when nothing it may take is pending
void hk_enter(lua_State *L, _Atomic unsigned long long *pend, const int *mask, lua_Hook h);
void hk_leave(lua_State *L);
int hk_mine(lua_State *L);
void hk_done(lua_State *L, lua_Hook h, int took);
int vpl_ccalls(lua_State *L);
// the text of the error value on top of L's stack, for a report (core/vp_hook.c): a string or number as it is, a
// table's string field msg, else its __tostring (run protected), else "a TYPE error value"; never NULL. It replaces
// the value with that text
const char *vp_errtext(lua_State *L);
// the crash report (core/vp_crash.c): vp_crashinit at start installs the handlers; each strand thread has a handler
// stack between vp_crashstk_on and vp_crashstk_off; vp_crashtag names what the thread runs ('a' applet, 'b' builtin,
// 'u' Lua utility; 0 none); vp_crashsig: s is one of its signals, whose script disposition vp_crashtrap records (m:
// 'i', 'd', or 'h' with handler h); vp_crashwho (core/vp.c): this thread's strand id, 0 the main strand, -1 none
void vp_crashinit(void);
void *vp_crashstk_on(stack_t *old);
void vp_crashstk_off(void *p, const stack_t *old);
void vp_crashtag(char kind, const char *name);
int vp_crashsig(int s);
void vp_crashtrap(int s, char m, void (*h)(int, siginfo_t *, void *));
int vp_crashwho(void);
int vpl_crashtag(lua_State *L), vpl_xcrash(lua_State *L);
// vp.homedir([name]) and vp.environ() (core/vp_env.c)
int vpl_homedir(lua_State *L), vpl_environ(lua_State *L);
// the processes descended from the nr pids of r, not those (core/vp_proc.c); *out is malloc'd, the count returned
int vp_descend(const pid_t *r, int nr, pid_t **out);
// vp.execfn: the path execve was given, when it names this binary (core/vp_proc.c, table F in core/vp.c)
int vpl_execfn(lua_State *L);
// the byte form of plain Lua data between a strand and its process when unshare is refused (core/vp_wire.c): a Buf
// grows as vp_bput and vp_bstr write (bad: out of memory), vp_bval writes a value at depth d; an Rd is read by vp_rget,
// vp_rlen, vp_rint and vp_rval (bad: short or malformed). vp_bfile puts a Buf in an anonymous file (a pipe past the
// file size limit), vp_rfile reads one back (*n: its length; malloc'd)
typedef struct {
  char *p;
  size_t n, c;
  int bad;
} Buf;
typedef struct {
  const char *p, *e;
  int bad;
} Rd;
// a copy of A's value i, or of what r holds, pushed on B in a protected call: 0 when there is no memory for it
int vp_xsafe(lua_State *A, int i, Rd *r, lua_State *B);
lua_State *vp_xerrstate(const char *m);
lua_State *vp_xlast(lua_State *A, int i, Rd *r, size_t n);
void vp_bput(Buf *b, const void *s, size_t n), vp_bstr(Buf *b, const char *s, size_t n);
void vp_bval(Buf *b, lua_State *L, int i, int d);
const void *vp_rget(Rd *r, size_t n);
size_t vp_rlen(Rd *r);
int vp_rint(Rd *r), vp_rval(Rd *r, lua_State *L);
int vp_bfile(const Buf *b);
char *vp_rfile(int fd, size_t *n);
// our own writes to our memfds, not under the script's file size limit (core/vp_wire.c): between vp_fszon and
// vp_fszoff SIGXFSZ is ignored and the soft limit raised; strands share one window
typedef struct {
  int on;
} Fsz;
void vp_fszon(Fsz *g), vp_fszoff(Fsz *g);
// the memory functions of the vp module (core/vp_mem.c), registered by l_open in core/vp.c (table F)
int vpl_memforce(lua_State *L), vpl_memwhy(lua_State *L), vpl_membudget(lua_State *L), vpl_memheld(lua_State *L);
int vpl_memlimit(lua_State *L);
// the run account's limit (core/vp_mem.c): vp_memfixed, it is fixed; vp_memchild, a child that took DSH_MEMLIM (the
// limit only goes down)
extern atomic_int vp_memfixed, vp_memchild;
// a strand's environment and standard streams (core/vp_stdio.c): vp_sfbinit at start makes the streams of last resort;
// vp_sfnomem and vp_nomemtrack (DSH_TESTNOMEM=stream, =track; tests only) refuse a utility its stream or its slot
void vp_sfbinit(void);
extern int vp_sfnomem, vp_nomemtrack;
// a stream the current utility opened, closed when it ends (NULL, ENOMEM: no slot, f closed); vp_trackroom makes a
// slot first (0: none)
FILE *vp_track(FILE *f);
int vp_trackroom(void);
// the exit status of utility n on a failed allocation (core/vp_heap.c)
int vp_errstat(const char *n);
// what the current strand owns besides memory and descriptors (core/vp_own.c): vp_own registers p, released by
// fn(p, x) when the strand ends (-1: no memory); vp_disown drops p without releasing it (*x: its number)
int vp_own(void *p, void (*fn)(void *, int), int x);
int vp_disown(void *p, int *x);
// a path mapped for the strand's private descriptor table (core/vp_pathmap.c; b: PATH_MAX, NULL on an error):
// vp_openpath for an open with flags fl, vp_entrypath for an entry created, renamed or removed (its parent mapped),
// vp_metapath for a stat-like call (flags: AT_SYMLINK_NOFOLLOW); vp_endpoint: the descriptor of a pipe or socket p
// names (-1: none); vp_strandpart: t (after /proc/self/) names a part of the strand's own (fd, cwd)
const char *vp_openpath(int at, const char *p, char *b, int fl);
const char *vp_entrypath(int at, const char *p, char *b);
const char *vp_metapath(int a, const char *p, char *b, int flags);
int vp_endpoint(const char *p), vp_strandpart(const char *t);
// the session's policy (core/vp.c): its text (NULL: none) and where it came from; vp_askopen asks its hook about an
// open of path (real: where it leads; mode "<", ">", ">>", "<>"; excl: a new file), nonzero: refused; vp_vcmdline
// makes a strand's /proc/ID/cmdline (-1: not such a path)
extern const char *vp_policy, *vp_policypath;
extern size_t vp_policylen;
int vp_askopen(const char *path, const char *real, const char *mode, int excl);
int vp_vcmdline(const char *p, int fl);
// a runtime descriptor of the current strand: vp_addint records fd, vp_delint forgets it (core/vp.c)
void vp_addint(int fd), vp_delint(int fd);
// the descriptors of the vp module (core/vp_fds.c), registered by l_open in core/vp.c (table F); vp_chdir: chdir
// through the strand's own table
int vpl_outputlock(lua_State *L);
int vpl_pipe(lua_State *L), vpl_save(lua_State *L), vpl_dup2(lua_State *L), vpl_hide(lua_State *L);
int vpl_close(lua_State *L), vpl_adopt(lua_State *L), vpl_openf(lua_State *L), vpl_openrec(lua_State *L);
int vpl_lexreal(lua_State *L), vpl_openheld(lua_State *L), vpl_inet(lua_State *L), vpl_openat(lua_State *L);
int vpl_tmpopen(lua_State *L), vpl_execrec(lua_State *L), vpl_reopen(lua_State *L);
int vp_chdir(const char *p);
// the argument and variable lists of a child (core/vp_env.c): vp_strlist makes the list at i ready (what can raise,
// raises there; its length), vp_tolist copies its c strings (malloc'd; 0: no memory), freelist frees them
int vp_strlist(lua_State *L, int i);
char **vp_tolist(lua_State *L, int i, int c);
static inline void freelist(char **v) {
  for (char **p = v; *p; p++)
    free(*p);
  free(v);
}
// what a child gets in its environment (core/vp_env.c): UNTENV, untrusted whatever the script set; vp_childenv,
// the environment ev of a child launched from path (arguments as vp.spawn's), with the session's policy and trust for
// our own binary; vp_policyfd, the session's sealed policy copy (core/vp.c; -1: none)
#define UNTENV "DSH_UNTRUSTED=1"
char **vp_childenv(lua_State *L, const char **pathp, char **ev, char *fp, int *passpfdp, int *samep);
int vpl_startonly(lua_State *L), vpl_childenv(lua_State *L);
extern int vp_policyfd;
#endif
