// mod_sqlite.c - Lua module `dsql`: SQLite connections for dsh sql { } blocks. SPDX-License-Identifier: MIT
// The callbacks into Lua (SQL functions, aggregates, collations, the authorizer, progress, trace) and online backup
// are core/mod_sqlite_cb.c; core/mod_sqlite.h is what the two share.
// open(path, mode[, maxlen[, memlimit]]) -> db | nil, message (maxlen: SQLITE_LIMIT_LENGTH, memlimit: the memory
// account, both when untrusted or under a policy);  db:exec(sql, params, n) -> names, rows, changes | nil, message,
// offset;  db:close() db:iter(sql, params, n) -> names, cursor | nil, message, offset: every statement but the last
// runs; cursor:step() -> row | nil Every statement of the text runs in order; parameters are taken in order; rows are
// those of the last statement that gave any. ATTACH and DETACH are refused (they open files the policy did not see);
// extensions are compiled out. Files: the VFS "dsh" opens every file through the Lua function set by hook(fn) (the
// runtime's open, so a policy sees it), in the strand's own descriptor table, with open-file-description locks: no
// process-wide inode table, and two connections of one process exclude each other as two processes would. No shared
// memory: WAL needs exclusive locking mode. Untrusted: the open hook also gives a write limit, and the bytes that make
// a file (database or journal) longer count against the library write budget (spec/16 §1, dfs_budget in core/mod_fs.c);
// past it the write fails as on a full disk (SQLITE_FULL). Pages written over in place are not counted: a rollback
// writes only those, so it never fails for the budget. Ctrl-C: a progress handler and the busy handler stop at the
// strand's pending signal (vp_pending_sig).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <sys/stat.h>
#include "lua.h"
#include "lauxlib.h"
#include "sqlite3.h"
#include "acct.h"
#include "mod_sqlite.h"
int vp_pending_sig(void), vp_restricted(void);
void vp_checkint(lua_State *L);
void vp_fdgone(int fd);
int dfs_budget(long long n, long long lim, long long *used);

#define HOOK "dsql.hook"

// the VFS ---------------------------------------------------------------------------------
static _Thread_local lua_State *curL;   // the Lua state of the strand that calls SQLite now
static _Thread_local char lasterr[256]; // why the last open failed, for the message
static _Thread_local char fullerr[256]; // why the last write was refused (the write budget), for the message
static _Thread_local char autherr[256]; // why the authorizer refused a pragma, for the message
typedef struct {
  sqlite3_file base;
  int fd, lock;
  long long lim;
} File; // lim: the write budget's limit, < 0 none
#define PENDING 0x40000000LL
#define RESERVED (PENDING + 1)
#define SHARED_FIRST (PENDING + 2)
#define SHARED_SIZE 510

static int lk(int fd, short type, off_t start, off_t len) {
  struct flock f;
  memset(&f, 0, sizeof f);
  f.l_type = type;
  f.l_whence = SEEK_SET;
  f.l_start = start;
  f.l_len = len;
  return fcntl(fd, F_OFD_SETLK, &f);
}
static int busy(int io) {
  return (errno == EAGAIN || errno == EACCES) ? SQLITE_BUSY : io;
}

static int f_close(sqlite3_file *f) {
  File *p = (File *)f;
  if (p->fd >= 0) {
    vp_fdgone(p->fd);
    close(p->fd);
    p->fd = -1;
  }
  return SQLITE_OK;
}
static int f_read(sqlite3_file *f, void *b, int n, sqlite3_int64 off) {
  File *p = (File *)f;
  char *c = b;
  int got = 0;
  while (got < n) {
    ssize_t r = pread(p->fd, c + got, n - got, off + got);
    if (r < 0) {
      if (errno == EINTR)
        continue;
      return SQLITE_IOERR_READ;
    }
    if (r == 0)
      break;
    got += r;
  }
  if (got < n) {
    memset(c + got, 0, n - got);
    return SQLITE_IOERR_SHORT_READ;
  }
  return SQLITE_OK;
}
static int f_write(sqlite3_file *f, const void *b, int n, sqlite3_int64 off) {
  File *p = (File *)f;
  const char *c = b;
  int put = 0;
  long long used;
  struct stat s;
  if (p->lim >= 0 && fstat(p->fd, &s))
    return SQLITE_IOERR_WRITE;
  if (p->lim >= 0 && off + n > s.st_size && !dfs_budget(off + n - s.st_size, p->lim, &used)) {
    snprintf(fullerr, sizeof fullerr,
             "the library write budget of %lld bytes is used up (%lld written so far; R.limits.write in the policy)",
             p->lim, used);
    return SQLITE_FULL;
  }
  while (put < n) {
    ssize_t r = pwrite(p->fd, c + put, n - put, off + put);
    if (r < 0) {
      if (errno == EINTR)
        continue;
      return errno == ENOSPC ? SQLITE_FULL : SQLITE_IOERR_WRITE;
    }
    put += r;
  }
  return SQLITE_OK;
}
static int f_truncate(sqlite3_file *f, sqlite3_int64 n) {
  return ftruncate(((File *)f)->fd, n) ? SQLITE_IOERR_TRUNCATE : SQLITE_OK;
}
static int f_sync(sqlite3_file *f, int fl) {
  int fd = ((File *)f)->fd;
  return ((fl & SQLITE_SYNC_DATAONLY) ? fdatasync(fd) : fsync(fd)) ? SQLITE_IOERR_FSYNC : SQLITE_OK;
}
static int f_size(sqlite3_file *f, sqlite3_int64 *n) {
  struct stat s;
  if (fstat(((File *)f)->fd, &s))
    return SQLITE_IOERR_FSTAT;
  *n = s.st_size;
  return SQLITE_OK;
}
static int f_lock(sqlite3_file *f, int level) {
  File *p = (File *)f;
  int fd = p->fd;
  if (p->lock >= level)
    return SQLITE_OK;
  if (level == SQLITE_LOCK_SHARED) { // read PENDING while taking the shared range: a writer waiting there wins
    if (lk(fd, F_RDLCK, PENDING, 1))
      return busy(SQLITE_IOERR_LOCK);
    int rc = lk(fd, F_RDLCK, SHARED_FIRST, SHARED_SIZE), e = errno;
    lk(fd, F_UNLCK, PENDING, 1);
    errno = e;
    if (rc)
      return busy(SQLITE_IOERR_LOCK);
    p->lock = SQLITE_LOCK_SHARED;
    return SQLITE_OK;
  }
  if (level == SQLITE_LOCK_RESERVED) {
    if (lk(fd, F_WRLCK, RESERVED, 1))
      return busy(SQLITE_IOERR_LOCK);
    p->lock = level;
    return SQLITE_OK;
  }
  if (p->lock < SQLITE_LOCK_PENDING) {
    if (lk(fd, F_WRLCK, PENDING, 1))
      return busy(SQLITE_IOERR_LOCK);
    p->lock = SQLITE_LOCK_PENDING;
  }
  if (level == SQLITE_LOCK_EXCLUSIVE) {
    if (lk(fd, F_WRLCK, SHARED_FIRST, SHARED_SIZE))
      return busy(SQLITE_IOERR_LOCK);
    p->lock = level;
  }
  return SQLITE_OK;
}
static int f_unlock(sqlite3_file *f, int level) {
  File *p = (File *)f;
  int fd = p->fd;
  if (p->lock <= level)
    return SQLITE_OK;
  if (level == SQLITE_LOCK_SHARED) {
    if (p->lock >= SQLITE_LOCK_PENDING && lk(fd, F_RDLCK, SHARED_FIRST, SHARED_SIZE))
      return SQLITE_IOERR_RDLOCK;
    if (lk(fd, F_UNLCK, PENDING, 2))
      return SQLITE_IOERR_UNLOCK;
  } else if (lk(fd, F_UNLCK, 0, 0))
    return SQLITE_IOERR_UNLOCK;
  p->lock = level;
  return SQLITE_OK;
}
static int f_reserved(sqlite3_file *f, int *out) {
  File *p = (File *)f;
  if (p->lock >= SQLITE_LOCK_RESERVED) {
    *out = 1;
    return SQLITE_OK;
  }
  struct flock l;
  memset(&l, 0, sizeof l);
  l.l_type = F_WRLCK;
  l.l_whence = SEEK_SET;
  l.l_start = RESERVED;
  l.l_len = 1;
  if (fcntl(p->fd, F_OFD_GETLK, &l))
    return SQLITE_IOERR_CHECKRESERVEDLOCK;
  *out = l.l_type != F_UNLCK;
  return SQLITE_OK;
}
static int f_control(sqlite3_file *f, int op, void *a) {
  (void)f;
  (void)op;
  (void)a;
  return SQLITE_NOTFOUND;
}
static int f_sector(sqlite3_file *f) {
  (void)f;
  return 4096;
}
static int f_caps(sqlite3_file *f) {
  (void)f;
  return SQLITE_IOCAP_POWERSAFE_OVERWRITE;
}
static const sqlite3_io_methods IO = {1,      f_close,  f_read,     f_write,   f_truncate, f_sync, f_size,
                                      f_lock, f_unlock, f_reserved, f_control, f_sector,   f_caps, 0,
                                      0,      0,        0,          0,         0};

static int v_open(sqlite3_vfs *v, sqlite3_filename name, sqlite3_file *f, int fl, int *out) {
  (void)v;
  File *p = (File *)f;
  p->base.pMethods = NULL;
  p->fd = -1;
  p->lock = 0;
  p->lim = -1;
  lua_State *L = curL;
  if (!name || !L) {
    snprintf(lasterr, sizeof lasterr, "%s", !name ? "no temporary files" : "not opened from dsh");
    return SQLITE_CANTOPEN;
  }
  const char *mode = (fl & SQLITE_OPEN_READONLY) ? "r" : "+";
  int top = lua_gettop(L), pre = 0;
  lua_getfield(L, LUA_REGISTRYINDEX, HOOK);
  if (lua_type(L, -1) != LUA_TFUNCTION) {
    lua_settop(L, top);
    snprintf(lasterr, sizeof lasterr, "no open hook");
    return SQLITE_CANTOPEN;
  }
  // a missing file (no create) or a link is not opened; the policy is still asked first (hook's 3rd argument), so a
  // denied name reads "denied by policy" whether or not it exists
  if (!(fl & (SQLITE_OPEN_CREATE | SQLITE_OPEN_READONLY)) && access(name, F_OK)) {
    snprintf(lasterr, sizeof lasterr, "%s", strerror(errno));
    pre = SQLITE_CANTOPEN;
  } else if ((fl & SQLITE_OPEN_NOFOLLOW)) {
    struct stat s;
    if (!lstat(name, &s) && S_ISLNK(s.st_mode)) {
      snprintf(lasterr, sizeof lasterr, "a symbolic link");
      pre = SQLITE_CANTOPEN_SYMLINK;
    }
  }
  if (pre) {
    lua_pushstring(L, name);
    lua_pushstring(L, mode);
    lua_pushboolean(L, 1);
    if (lua_pcall(L, 3, 2, 0) != LUA_OK || !lua_toboolean(L, -2))
      snprintf(lasterr, sizeof lasterr, "%s", lua_tostring(L, -1) ? lua_tostring(L, -1) : "open failed");
    lua_settop(L, top);
    return pre == SQLITE_CANTOPEN_SYMLINK && strcmp(lasterr, "a symbolic link") ? SQLITE_CANTOPEN : pre;
  }
  lua_pushstring(L, name);
  lua_pushstring(L, mode);
  if (lua_pcall(L, 2, 2, 0) != LUA_OK) {
    snprintf(lasterr, sizeof lasterr, "%s", lua_tostring(L, -1) ? lua_tostring(L, -1) : "open failed");
    lua_settop(L, top);
    return SQLITE_CANTOPEN;
  }
  if (!lua_isinteger(L, -2)) {
    snprintf(lasterr, sizeof lasterr, "%s", lua_tostring(L, -1) ? lua_tostring(L, -1) : "open failed");
    lua_settop(L, top);
    return SQLITE_CANTOPEN;
  }
  p->fd = (int)lua_tointeger(L, -2);
  if (lua_isinteger(L, -1))
    p->lim = (long long)lua_tointeger(L, -1);
  lua_settop(L, top);
  p->base.pMethods = &IO;
  lasterr[0] = 0;
  if (out)
    *out = fl;
  return SQLITE_OK;
}
static int endswith(const char *s, const char *t) {
  size_t a = strlen(s), b = strlen(t);
  return a >= b && !strcmp(s + a - b, t);
}
static int v_delete(sqlite3_vfs *v, const char *name, int syncdir) {
  (void)v;
  if (!endswith(name, "-journal") && !endswith(name, "-wal"))
    return SQLITE_IOERR_DELETE; // SQLite deletes only its own side files
  if (unlink(name))
    return errno == ENOENT ? SQLITE_IOERR_DELETE_NOENT : SQLITE_IOERR_DELETE;
  if (syncdir) {
    char d[4096];
    snprintf(d, sizeof d, "%s", name);
    char *s = strrchr(d, '/');
    if (s) {
      *s = 0;
      int fd = open(*d ? d : "/", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
      if (fd >= 0) {
        fsync(fd);
        close(fd);
      }
    }
  }
  return SQLITE_OK;
}
static int v_access(sqlite3_vfs *v, const char *name, int what, int *out) {
  (void)v;
  struct stat s;
  if (what == SQLITE_ACCESS_EXISTS)
    *out = !stat(name, &s) && (!S_ISREG(s.st_mode) || s.st_size > 0);
  else
    *out = !access(name, R_OK | W_OK);
  return SQLITE_OK;
}
static int v_full(sqlite3_vfs *v, const char *name, int n, char *out) {
  (void)v;
  if (name[0] == '/') {
    if ((int)strlen(name) >= n)
      return SQLITE_CANTOPEN;
    strcpy(out, name);
    return SQLITE_OK;
  }
  if (!getcwd(out, n))
    return SQLITE_CANTOPEN; // the strand's own directory (each strand has its own)
  size_t l = strlen(out);
  if (l + 1 + strlen(name) >= (size_t)n)
    return SQLITE_CANTOPEN;
  if (l > 1)
    out[l++] = '/';
  strcpy(out + l, name);
  return SQLITE_OK;
}
static sqlite3_vfs *base;
static int v_rand(sqlite3_vfs *v, int n, char *o) {
  (void)v;
  return base->xRandomness(base, n, o);
}
static int v_sleep(sqlite3_vfs *v, int us) {
  (void)v;
  return base->xSleep(base, us);
}
static int v_time(sqlite3_vfs *v, double *t) {
  (void)v;
  return base->xCurrentTime(base, t);
}
static int v_err(sqlite3_vfs *v, int n, char *o) {
  (void)v;
  return base->xGetLastError(base, n, o);
}
static int v_time64(sqlite3_vfs *v, sqlite3_int64 *t) {
  (void)v;
  return base->xCurrentTimeInt64(base, t);
}
static sqlite3_vfs VFS = {2,    sizeof(File), 4096, NULL,   "dsh",   NULL,   v_open, v_delete, v_access, v_full, NULL,
                          NULL, NULL,         NULL, v_rand, v_sleep, v_time, v_err,  v_time64, NULL,     NULL,   NULL};
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int memok; // the allocator below is SQLite's (set before its first use)
static const sqlite3_mem_methods MEM;
static void reg(void) {
  memok = sqlite3_config(SQLITE_CONFIG_MALLOC, &MEM) == SQLITE_OK;
  base = sqlite3_vfs_find(NULL);
  sqlite3_vfs_register(&VFS, 0);
}

// memory -----------------------------------------------------------------------------------
// Untrusted or under a policy, all the memory SQLite takes (pages, sorters, transient indices, statements) is charged
// to an account of the process, the scope of the write budget (dfs_budget): 256 MiB unless the policy sets
// R.limits.sqlmemory (spec/16 §6.7). Past it a block is refused and the call fails with SQLITE_NOMEM, which the message
// names. Each block has a 16-byte header, its account and its size, so a free on any thread credits the account it was
// charged to. The account lies inside the run account (R.limits.memory, core/acct.h): a block is charged to both, and
// either may refuse it. The current account (curA) is set around the sqlite3_* calls of a restricted connection, as
// curL is; with none (trusted code, SQLite's own start) nothing is charged.
static Acct sqacct = {0, 256LL << 20, &acct_run, "R.limits.sqlmemory"};
static _Thread_local Acct *curA;
static _Thread_local Acct *memhit; // the account that refused a block since the call began (cleared as fullerr is)
static void *m_malloc(int n) {
  Acct *a = curA;
  acct_hit = NULL;
  void *p = acct_malloc(a, (size_t)n);
  if (!p && acct_hit)
    memhit = acct_hit;
  return p;
}
static void m_free(void *p) {
  acct_free(p);
}
// a block keeps the account it was charged to (none stays none); a shrink never fails
static void *m_realloc(void *p, int n) {
  acct_hit = NULL;
  void *q = acct_realloc(p, (size_t)n);
  if (!q && acct_hit)
    memhit = acct_hit;
  return q;
}
static int m_size(void *p) {
  return (int)acct_size(p);
}
static int m_roundup(int n) {
  return (n + 7) & ~7;
}
static int m_init(void *u) {
  (void)u;
  return SQLITE_OK;
}
static void m_shutdown(void *u) {
  (void)u;
}
static const sqlite3_mem_methods MEM = {m_malloc, m_free, m_realloc, m_size, m_roundup, m_init, m_shutdown, NULL};

// connections ------------------------------------------------------------------------------
// Untrusted or under a policy, SQLite's memory stays within the 256 MiB a level-3 script has: an in-memory main
// database up to MAINPG pages and the temporary one (temp tables, always in memory here) up to TEMPPG, of 4096 bytes,
// so the two together hold 256 MiB; the rows one exec gathers up to ROWMAX bytes (spec/16 §6.7). The memory account
// above bounds all of it together, transient memory of a query too; the page caps stay for their clearer message.
#define MEMCAP (256LL << 20)
#define MAINPG (MEMCAP / 4 * 3 / 4096)
#define TEMPPG (MEMCAP / 4 / 4096)
#define ROWMAX MEMCAP
static int deny(const char *why, const char *a) {
  snprintf(autherr, sizeof autherr, "PRAGMA %s: %s", a, why);
  return SQLITE_DENY;
}
// b is [+-]digits without a leading zero (0 alone is one), at most 18 digits -> 1 and *n its value; else 0
static int decimal(const char *b, long long *n) {
  const char *p = b + (*b == '+' || *b == '-');
  long long v = 0;
  int k = 0;
  for (; p[k] >= '0' && p[k] <= '9'; k++) {
    if (k == 18)
      return 0;
    v = v * 10 + (p[k] - '0');
  }
  if (!k || p[k] || (p[0] == '0' && k > 1))
    return 0;
  *n = *b == '-' ? -v : v;
  return 1;
}
static int auth0(Db *db, int op, const char *a, const char *b, const char *c) {
  if (op == SQLITE_PRAGMA && a && !sqlite3_stricmp(a, "busy_timeout"))
    return SQLITE_DENY; // it would replace the busy handler that sees Ctrl-C
  if (op == SQLITE_ATTACH || op == SQLITE_DETACH)
    return SQLITE_DENY;
  if (op != SQLITE_PRAGMA || !a || !b || !db->lim)
    return SQLITE_OK;
  // restricted: a pragma that sets a value may not raise the memory SQLite holds, nor change a setting of the process
  int temp = c && !sqlite3_stricmp(c, "temp"), mem = temp || db->mem;
  // a size is read only as plain decimal (strtoll's base 0 read 01999999999 as octal 1, SQLite as decimal)
  int sized = (!sqlite3_stricmp(a, "max_page_count") && mem) || !sqlite3_stricmp(a, "cache_size");
  long long n = 0;
  if (sized && !decimal(b, &n))
    return deny("the value must be a plain decimal number for untrusted code or under a policy", a);
  if (!sqlite3_stricmp(a, "cache_spill"))
    return deny("the spill threshold is fixed for untrusted code or under a policy", a);
  if (!sqlite3_stricmp(a, "max_page_count") && mem && (n <= 0 || n > (temp ? TEMPPG : MAINPG)))
    return deny(
        "an in-memory database may not grow past its size for untrusted code or under a policy (256 MiB in all)", a);
  if (!sqlite3_stricmp(a, "page_size") && mem)
    return deny("the page size of an in-memory database is fixed for untrusted code or under a policy", a);
  if (!sqlite3_stricmp(a, "cache_size") && (n > 0 || n < -2000))
    return deny("the cache may only shrink for untrusted code or under a policy (-2000 KiB at most)", a);
  if (!sqlite3_stricmp(a, "soft_heap_limit") || !sqlite3_stricmp(a, "hard_heap_limit") ||
      !sqlite3_stricmp(a, "threads") || !sqlite3_stricmp(a, "temp_store_directory") ||
      !sqlite3_stricmp(a, "data_store_directory"))
    return deny("a setting of the whole process, refused for untrusted code or under a policy", a);
  return SQLITE_OK;
}
// the built-in checks first; the script's authorizer (db:authorizer) only after they let the action through, so it
// may refuse more but never allow what they refuse (ATTACH, the pragmas above)
static int auth(void *u, int op, const char *a, const char *b, const char *c, const char *e) {
  Db *db = u;
  int r = auth0(db, op, a, b, c);
  if (r != SQLITE_OK || !db->auth)
    return r;
  return dsq_userauth(db, op, a, b, c, e);
}
// Ctrl-C at every call; the script's progress handler (db:progress) when its period has passed
static int progress(void *u) {
  Db *d = u;
  if (vp_pending_sig())
    return 1;
  return d->prog ? dsq_userprog(d) : 0;
}
static int busywait(void *u, int n) {
  Db *d = u;
  if (vp_pending_sig() || n * 10 >= d->busyms)
    return 0;
  base->xSleep(base, 10000);
  return 1;
} // d->busyms, 5 s at first

static void pushwhy(lua_State *L, sqlite3 *db);
// the account refused a block: the limit and what to do
static void pushmem(lua_State *L) {
  if (memhit && memhit != &sqacct) {
    char m[320];
    lua_pushfstring(
        L,
        "%s; SQLite's part of it: narrow the query, add an index, or read the rows one at a time (for (row in sql { ... }))",
        acct_msg(m, sizeof m, memhit));
    return;
  }
  long long lim = atomic_load(&sqacct.lim);
  char n[64];
  if (lim % (1 << 20))
    snprintf(n, sizeof n, "%lld bytes", lim);
  else
    snprintf(n, sizeof n, "%lld MiB", lim >> 20);
  lua_pushfstring(
      L,
      "out of memory: untrusted code or code under a policy gives SQLite %s in all (R.limits.sqlmemory in the policy); "
      "narrow the query, add an index (an ORDER BY or DISTINCT over many rows sorts them all in memory), or read the rows one at a time (for (row in sql { ... }))",
      n);
}
// a callback of a connection that calls the connection again would run SQLite under itself (a statement it is in the
// middle of, a function it is replacing, a close): refused
#define INCB                                                                                                           \
  "the database is in use by one of its own callbacks (a SQL function, aggregate, collation, authorizer, progress "   \
  "handler or trace); use a second connection"
static void notincb(lua_State *L, Db *d) {
  if (d && d->incb) {
    lua_pushliteral(L, INCB);
    lua_error(L);
  }
}
Db *dsq_check(lua_State *L, int i) {
  Db *d = luaL_checkudata(L, i, MT);
  if (!d->db)
    luaL_error(L, "the database is closed");
  notincb(L, d);
  return d;
}
static Db *check(lua_State *L) {
  return dsq_check(L, 1);
}

static int open_(lua_State *L, Db *d, const char *path, int fl);
// open(path, mode, maxlen, memlimit): memlimit, the account's limit in bytes (R.limits.sqlmemory), when restricted
static int l_open(lua_State *L) {
  const char *path = luaL_checkstring(L, 1), *mode = luaL_optstring(L, 2, "rwc");
  int fl = SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_EXRESCODE;
  if (!strcmp(mode, "r"))
    fl |= SQLITE_OPEN_READONLY;
  else if (!strcmp(mode, "rw"))
    fl |= SQLITE_OPEN_READWRITE;
  else
    fl |= SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE;
  lua_Integer ml = luaL_optinteger(L, 4, -1);
  Db *d = lua_newuserdatauv(L, sizeof *d, 1);
  memset(d, 0, sizeof *d);
  d->busyms = 5000;
  d->lim = vp_restricted();
  luaL_setmetatable(L, MT);
  // the callback table: the connection's user value, and a weak entry of CBT so a callback can find it
  lua_newtable(L);
  lua_pushvalue(L, -1);
  lua_setiuservalue(L, -3, 1);
  lua_getfield(L, LUA_REGISTRYINDEX, CBT);
  lua_insert(L, -2);
  lua_rawsetp(L, -2, d);
  lua_pop(L, 1);
  if (d->lim && !memok) {
    lua_pushnil(L);
    lua_pushstring(L, "SQLite's memory cannot be bounded in this process (it was started before dsh's allocator)");
    return 2;
  }
  if (d->lim) {
    d->a = &sqacct;
    if (ml >= 0)
      atomic_store(&sqacct.lim, (long long)ml);
  }
  Acct *sa = curA;
  curA = d->a;
  memhit = NULL;
  int r = open_(L, d, path, fl);
  curA = sa;
  return r;
}
static int open_(lua_State *L, Db *d, const char *path, int fl) {
  lua_State *sv = curL;
  curL = L;
  lasterr[0] = 0;
  int rc = sqlite3_open_v2(path, &d->db, fl, "dsh");
  curL = sv;
  if (rc != SQLITE_OK) {
    lua_pushnil(L);
    if (memhit)
      pushmem(L);
    else
      lua_pushstring(L, lasterr[0] ? lasterr : d->db ? sqlite3_errmsg(d->db) : sqlite3_errstr(rc));
    sqlite3_close(d->db);
    d->db = NULL;
    return 2;
  }
  const char *fn = sqlite3_db_filename(d->db, "main");
  d->mem = !fn || !*fn;
  // restricted: the in-memory databases get their sizes before the authorizer is there to keep them
  if (d->lim) {
    char q[128];
    snprintf(q, sizeof q, "PRAGMA temp.max_page_count = %lld;%s", (long long)TEMPPG,
             d->mem ? "PRAGMA main.max_page_count = " : "");
    if (d->mem)
      snprintf(q + strlen(q), sizeof q - strlen(q), "%lld", (long long)MAINPG);
    if (sqlite3_exec(d->db, q, NULL, NULL, NULL) != SQLITE_OK) {
      lua_pushnil(L);
      pushwhy(L, d->db);
      sqlite3_close(d->db);
      d->db = NULL;
      return 2;
    }
  }
  sqlite3_set_authorizer(d->db, auth, d);
  sqlite3_progress_handler(d->db, 1000, progress, d);
  sqlite3_busy_handler(d->db, busywait, d);
  sqlite3_db_config(d->db, SQLITE_DBCONFIG_DEFENSIVE, 1, NULL);
  sqlite3_db_config(d->db, SQLITE_DBCONFIG_TRUSTED_SCHEMA, 0, NULL);
  sqlite3_db_config(d->db, SQLITE_DBCONFIG_DQS_DML, 0, NULL);
  sqlite3_db_config(d->db, SQLITE_DBCONFIG_DQS_DDL, 0, NULL);
  sqlite3_extended_result_codes(d->db, 1);
  // untrusted or under a policy: no huge strings or blobs (maxlen, dsh's longest string), and bounded statements (1 MB
  // of text, the compiled-in defaults for the rest, set here so a build option cannot raise them)
  lua_Integer max = luaL_optinteger(L, 3, 0);
  if (max > 0 && d->lim)
    sqlite3_limit(d->db, SQLITE_LIMIT_LENGTH, max < 0x7fffffff ? (int)max : 0x7fffffff);
  if (d->lim) {
    sqlite3_limit(d->db, SQLITE_LIMIT_SQL_LENGTH, 1000000);
    sqlite3_limit(d->db, SQLITE_LIMIT_EXPR_DEPTH, 1000);
    sqlite3_limit(d->db, SQLITE_LIMIT_VARIABLE_NUMBER, 32766);
    sqlite3_limit(d->db, SQLITE_LIMIT_COMPOUND_SELECT, 500);
  }
  return 1;
}

// pushes why the last call on db failed
static void pushwhy(lua_State *L, sqlite3 *db) {
  int rc = sqlite3_errcode(db) & 0xff;
  if (memhit) {
    pushmem(L);
    return;
  } // whatever the code: the refusal is why it failed
  const char *m = lasterr[0] && rc == SQLITE_CANTOPEN ? lasterr
                  : fullerr[0] && rc == SQLITE_FULL   ? fullerr
                  : autherr[0] && rc == SQLITE_AUTH   ? autherr
                                                      : sqlite3_errmsg(db);
  // restricted, a full database not on disk is an in-memory one at its size (MAINPG, TEMPPG)
  if (rc == SQLITE_FULL && !fullerr[0] && vp_restricted())
    lua_pushfstring(
        L,
        "%s (untrusted code or code under a policy has an in-memory database of %d MiB and temporary tables of %d MiB)",
        m, (int)(MAINPG * 4096 >> 20), (int)(TEMPPG * 4096 >> 20));
  else
    lua_pushstring(L, m);
}
void dsq_pushwhy(lua_State *L, sqlite3 *db) {
  pushwhy(L, db);
}
void dsq_autherr(const char *msg) {
  snprintf(autherr, sizeof autherr, "%s", msg);
}
// the authorizer set again: SQLite then prepares every statement again, so the script's authorizer sees them all
void dsq_reauth(Db *d) {
  sqlite3_set_authorizer(d->db, auth, d);
}
void dsq_progress(Db *d, int period) {
  sqlite3_progress_handler(d->db, period, progress, d);
}
// a call of core/mod_sqlite_cb.c that drives the connection (backup): as exec does
void dsq_enter(lua_State *L, Db *d, DsqSave *s) {
  s->L = d->runL;
  s->curl = curL;
  s->a = curA;
  d->runL = L;
  curL = L;
  curA = d->a;
  memhit = NULL;
  lasterr[0] = fullerr[0] = autherr[0] = 0;
}
void dsq_leave(Db *d, DsqSave *s) {
  d->runL = s->L;
  curL = s->curl;
  curA = s->a;
}
// exec's statement now, finalized if a Lua error leaves exec (exec2); fin finalizes and forgets it
typedef struct {
  sqlite3_stmt *st;
} Ex;
static _Thread_local Ex *curX;
static void fin(sqlite3_stmt *st) {
  if (curX && curX->st == st)
    curX->st = NULL;
  sqlite3_finalize(st);
}
// a failure: nil, message, offset. An interrupt by a signal raises the runtime's error instead.
static int fail(lua_State *L, sqlite3 *db, sqlite3_stmt *st, int off) {
  int rc = sqlite3_errcode(db);
  lua_pushnil(L);
  pushwhy(L, db);
  lua_pushinteger(L, off);
  if (st)
    fin(st);
  if (rc == SQLITE_INTERRUPT || vp_pending_sig())
    vp_checkint(L);
  return 3;
}

// binds the statement's parameters from params[pi+1 …]; returns 0 or a pushed failure count
static int bind(lua_State *L, Db *d, sqlite3_stmt *st, lua_Integer *pi, lua_Integer np, int off) {
  int n = sqlite3_bind_parameter_count(st);
  for (int i = 1; i <= n; i++) {
    if (*pi >= np) {
      fin(st);
      lua_pushnil(L);
      lua_pushstring(L, "more parameters than values");
      lua_pushinteger(L, off);
      return 3;
    }
    (*pi)++;
    lua_geti(L, 3, *pi);
    int rc;
    switch (lua_type(L, -1)) {
    case LUA_TNIL:
      rc = sqlite3_bind_null(st, i);
      break;
    case LUA_TBOOLEAN:
      rc = sqlite3_bind_int(st, i, lua_toboolean(L, -1));
      break;
    case LUA_TNUMBER:
      rc = lua_isinteger(L, -1) ? sqlite3_bind_int64(st, i, lua_tointeger(L, -1))
                                : sqlite3_bind_double(st, i, lua_tonumber(L, -1));
      break;
    case LUA_TSTRING: {
      size_t l;
      const char *s = lua_tolstring(L, -1, &l);
      rc = sqlite3_bind_text64(st, i, s, l, SQLITE_TRANSIENT, SQLITE_UTF8);
      break;
    }
    default:
      fin(st);
      return luaL_error(L, "parameter %d: unsupported type", (int)*pi);
    }
    lua_pop(L, 1);
    if (rc != SQLITE_OK)
      return fail(L, d->db, st, off);
  }
  return 0;
}
static void pushnames(lua_State *L, sqlite3_stmt *st, int ncol) {
  lua_createtable(L, ncol, 2);
  for (int c = 0; c < ncol; c++) {
    lua_pushstring(L, sqlite3_column_name(st, c));
    lua_rawseti(L, -2, c + 1);
  }
  lua_pushinteger(L, ncol);
  lua_setfield(L, -2, "n");
  // decl: each column's declared type ("" for an expression), as the table's CREATE gave it
  lua_createtable(L, ncol, 0);
  for (int c = 0; c < ncol; c++) {
    const char *t = sqlite3_column_decltype(st, c);
    lua_pushstring(L, t ? t : "");
    lua_rawseti(L, -2, c + 1);
  }
  lua_setfield(L, -2, "decl");
}
// pushes the row -> 1, adding to *held about the bytes it takes once the runtime has made its map (lib/rt/dsh.lua
// rowmap: four tables, 464 bytes, and three slots, 96 bytes, a column, and the text). Nothing is pushed -> 0 when lim
// and a value would take *held past ROWMAX (checked before each text is made, so one wide row never is), or -1 when
// SQLite could not make a value's text (out of memory)
#define ROWB 464
#define COLB 96
static int pushrow(lua_State *L, sqlite3_stmt *st, int ncol, long long *held, int lim) {
  long long sz = *held + ROWB + (long long)COLB * ncol;
  if (lim && sz > ROWMAX)
    return 0;
  lua_createtable(L, ncol, 0);
  for (int c = 0; c < ncol; c++) {
    switch (sqlite3_column_type(st, c)) {
    case SQLITE_INTEGER:
      lua_pushinteger(L, sqlite3_column_int64(st, c));
      break;
    case SQLITE_FLOAT:
      lua_pushnumber(L, sqlite3_column_double(st, c));
      break;
    case SQLITE_NULL:
      continue;
    // text as UTF-8 (a UTF-16 database's too), its length after it is made
    case SQLITE_TEXT: {
      const unsigned char *p = sqlite3_column_text(st, c);
      size_t n = (size_t)sqlite3_column_bytes(st, c);
      if (!p && n) {
        lua_pop(L, 1);
        return -1;
      }
      if (lim && sz + (long long)n > ROWMAX) {
        lua_pop(L, 1);
        return 0;
      }
      lua_pushlstring(L, p ? (const char *)p : "", n);
      sz += (long long)n;
      break;
    }
    default: {
      size_t n = (size_t)sqlite3_column_bytes(st, c);
      if (lim && sz + (long long)n > ROWMAX) {
        lua_pop(L, 1);
        return 0;
      }
      const void *p = sqlite3_column_blob(st, c);
      if (!p && n) {
        lua_pop(L, 1);
        return -1;
      }
      lua_pushlstring(L, p ? p : "", n);
      sz += (long long)n;
    }
    }
    lua_rawseti(L, -2, c + 1);
  }
  *held = sz;
  return 1;
}
// only blanks, ';' and comments from z to end
static int blank(const char *z, const char *end) {
  while (z < end) {
    if (*z == ' ' || *z == '\t' || *z == '\n' || *z == '\r' || *z == '\f' || *z == ';')
      z++;
    else if (z[0] == '-' && z + 1 < end && z[1] == '-') {
      while (z < end && *z != '\n')
        z++;
    } else if (z[0] == '/' && z + 1 < end && z[1] == '*') {
      z += 2;
      while (z + 1 < end && !(z[0] == '*' && z[1] == '/'))
        z++;
      z += 2;
    } else
      return 0;
  }
  return 1;
}

// a value SQLite could not make: nil, the message (the account's limit when it refused), offset
static int nomem(lua_State *L, sqlite3_stmt *st, int off) {
  fin(st);
  lua_pushnil(L);
  if (memhit)
    pushmem(L);
  else
    lua_pushstring(L, "out of memory");
  lua_pushinteger(L, off);
  return 3;
}
static int exec_(lua_State *L, int stream) {
  Db *d = check(L);
  size_t len;
  const char *sql = luaL_checklstring(L, 2, &len);
  luaL_checktype(L, 3, LUA_TTABLE);
  lua_Integer np = luaL_checkinteger(L, 4), pi = 0;
  // SQLite reads text only up to a NUL byte and then makes no progress: refused, as names with a NUL are
  const char *nul = memchr(sql, 0, len);
  if (nul) {
    lua_pushnil(L);
    lua_pushstring(L, "the SQL text holds a NUL byte");
    lua_pushinteger(L, (lua_Integer)(nul - sql));
    return 3;
  }
  const char *z = sql, *end = sql + len;
  int names = 0, rows = 0, changes = 0; // stack indices of the result of the last statement that gave rows
  long long held = 0;                   // restricted: the bytes of the rows gathered, at most ROWMAX
  lua_State *sv = curL;
  curL = L;
  lasterr[0] = 0;
  fullerr[0] = 0;
  autherr[0] = 0;
  while (z < end) {
    sqlite3_stmt *st = NULL;
    const char *tail = NULL;
    int prc = sqlite3_prepare_v3(d->db, z, (int)(end - z), 0, &st, &tail);
    if (curX)
      curX->st = st;
    if (prc != SQLITE_OK) {
      int o = sqlite3_error_offset(d->db);
      curL = sv;
      return fail(L, d->db, NULL, (int)(z - sql) + (o >= 0 ? o : 0));
    }
    if (!st) {
      z = tail;
      continue;
    } // only blanks or a comment
    int r0 = bind(L, d, st, &pi, np, (int)(z - sql));
    if (r0) {
      curL = sv;
      return r0;
    }
    int ncol = sqlite3_column_count(st), got = 0, rc;
    if (stream && blank(tail, end)) { // the last statement: its rows come one at a time
      if (pi != np) {
        fin(st);
        curL = sv;
        lua_pushnil(L);
        lua_pushstring(L, "fewer parameters than values");
        lua_pushinteger(L, -1);
        return 3;
      }
      pushnames(L, st, ncol);
      Cur *c = lua_newuserdatauv(L, sizeof *c, 1);
      c->st = st;
      c->ncol = ncol;
      c->busy = 0;
      c->a = d->a;
      c->d = d;
      if (curX)
        curX->st = NULL;
      luaL_setmetatable(L, MTC);
      lua_pushvalue(L, 1);
      lua_setiuservalue(L, -2, 1); // the cursor keeps its database alive
      lua_pushinteger(L, (int)(z - sql));
      curL = sv;
      return 3;
    }
    lua_Integer r = 0;
    while ((rc = sqlite3_step(st)) == SQLITE_ROW) {
      if (!got) { // first row: a new result replaces the older one
        got = 1;
        if (names) {
          lua_settop(L, names - 1);
          names = rows = 0;
        }
        pushnames(L, st, ncol);
        names = lua_gettop(L);
        lua_newtable(L);
        rows = lua_gettop(L);
      }
      int pr = pushrow(L, st, ncol, &held, d->lim);
      if (pr < 0) {
        curL = sv;
        return nomem(L, st, (int)(z - sql));
      }
      if (pr)
        lua_rawseti(L, rows, ++r);
      else {
        fin(st);
        curL = sv;
        lua_pushnil(L);
        lua_pushfstring(
            L,
            "the rows are more than %d MiB, the most untrusted code or code under a policy gathers at once; read them one at a time (for (row in sql { ... })), or narrow the query",
            (int)(ROWMAX >> 20));
        lua_pushinteger(L, (int)(z - sql));
        return 3;
      }
    }
    if (rc != SQLITE_DONE) {
      curL = sv;
      return fail(L, d->db, st, (int)(z - sql));
    }
    changes = sqlite3_changes(d->db);
    if (!got && ncol > 0 && !names) { // a query without rows still has its columns
      pushnames(L, st, ncol);
      names = lua_gettop(L);
      lua_newtable(L);
      rows = lua_gettop(L);
    }
    fin(st);
    z = tail;
  }
  curL = sv;
  if (pi != np) {
    lua_pushnil(L);
    lua_pushstring(L, "fewer parameters than values");
    lua_pushinteger(L, -1);
    return 3;
  }
  if (stream) {
    lua_createtable(L, 0, 1);
    lua_pushinteger(L, 0);
    lua_setfield(L, -2, "n");
    lua_pushboolean(L, 0);
    lua_pushinteger(L, 0);
    return 3;
  }
  if (!names) {
    lua_createtable(L, 0, 1);
    lua_pushinteger(L, 0);
    lua_setfield(L, -2, "n");
    lua_newtable(L);
  } else {
    lua_pushvalue(L, names);
    lua_pushvalue(L, rows);
  }
  lua_pushinteger(L, changes);
  return 3;
}
// the account is current for the whole call; a Lua error out of it leaves it set, which the next call replaces
// exec_ runs under a protected call: a Lua error out of it (a bad parameter, a signal, memory at level 3) finalizes
// the statement and puts the Lua state and the account back before it goes on
static int execbody(lua_State *L) {
  return exec_(L, (int)lua_tointeger(L, lua_upvalueindex(1)));
}
static int exec2(lua_State *L, int stream) {
  Db *d = check(L);
  lua_State *rl = d->runL;
  Acct *sa = curA;
  lua_State *sv = curL;
  Ex x = {NULL}, *sx = curX;
  int n = lua_gettop(L);
  lua_pushinteger(L, stream);
  lua_pushcclosure(L, execbody, 1);
  lua_insert(L, 1);
  curX = &x;
  curA = d->a;
  memhit = NULL;
  d->runL = L;
  int r = lua_pcall(L, n, LUA_MULTRET, 0);
  d->runL = rl;
  if (x.st)
    sqlite3_finalize(x.st);
  curX = sx;
  curA = sa;
  curL = sv;
  dsq_reraise(L, d);
  if (r != LUA_OK)
    return lua_error(L);
  return lua_gettop(L);
}
static int l_exec(lua_State *L) {
  return exec2(L, 0);
}
static int l_iter(lua_State *L) {
  return exec2(L, 1);
}

// step, run and prepare run under a protected call (sqguard): a Lua error out of them (memory, a signal, a value's
// __index) puts the account and the Lua state back first; a cursor's statement is then finalized (step) or reset (run)
enum { G_NONE, G_FIN, G_RESET };
static int sqguard(lua_State *L, lua_CFunction f, int how) {
  Cur *c = how ? luaL_checkudata(L, 1, MTC) : NULL;
  Db *d = c ? c->d : luaL_checkudata(L, 1, MT);
  notincb(L, d);
  lua_State *rl = d->runL;
  Acct *sa = curA;
  lua_State *sv = curL;
  int n = lua_gettop(L);
  luaL_checkstack(L, 2, NULL);
  lua_pushcfunction(L, f);
  lua_insert(L, 1);
  d->runL = L;
  if (c)
    c->busy++;
  int r = lua_pcall(L, n, LUA_MULTRET, 0);
  if (c)
    c->busy--;
  d->runL = rl;
  // a callback's error (a step that only returned SQLite's error) leaves the statement reset as any other error does
  if ((r != LUA_OK || dsq_haserr(L, d)) && c && c->st) {
    curA = c->a;
    if (how == G_FIN) {
      sqlite3_finalize(c->st);
      c->st = NULL;
    } else {
      sqlite3_reset(c->st);
      sqlite3_clear_bindings(c->st);
    }
  }
  curA = sa;
  curL = sv;
  dsq_reraise(L, d);
  if (r != LUA_OK)
    return lua_error(L);
  return lua_gettop(L);
}
// cursor:step() -> row | nil (done) | nil, message
static int stepbody(lua_State *L) {
  Cur *c = luaL_checkudata(L, 1, MTC);
  if (!c->st) {
    lua_pushnil(L);
    return 1;
  }
  Acct *sa = curA;
  curA = c->a;
  memhit = NULL;
  lua_State *sv = curL;
  curL = L;
  fullerr[0] = 0;
  autherr[0] = 0;
  int rc = sqlite3_step(c->st);
  curL = sv;
  long long held = 0;
  int pr = rc == SQLITE_ROW ? pushrow(L, c->st, c->ncol, &held, c->a != NULL) : 0;
  // step(true): also a string with 'b' at each column that holds a blob ('.' elsewhere), for the table cursor
  if (pr > 0 && lua_toboolean(L, 2)) {
    luaL_Buffer b;
    luaL_buffinit(L, &b);
    for (int k = 0; k < c->ncol; k++)
      luaL_addchar(&b, sqlite3_column_type(c->st, k) == SQLITE_BLOB ? 'b' : '.');
    luaL_pushresult(&b);
    curA = sa;
    return 2;
  }
  if (pr > 0) {
    curA = sa;
    return 1;
  }
  // (the cursor forgets the statement before nomem finalizes it and makes the message: a Lua error there must not
  // have sqguard finalize it a second time)
  if (rc == SQLITE_ROW && pr < 0) {
    sqlite3_stmt *st = c->st;
    c->st = NULL;
    nomem(L, st, 0);
    lua_pop(L, 1);
    curA = sa;
    return 2;
  }
  if (rc == SQLITE_ROW) {
    sqlite3_finalize(c->st);
    c->st = NULL;
    curA = sa;
    lua_pushnil(L);
    lua_pushfstring(
        L,
        "a row is more than %d MiB, the most untrusted code or code under a policy reads at once; narrow the query (fewer columns, substr())",
        (int)(ROWMAX >> 20));
    return 2;
  }
  sqlite3 *db = sqlite3_db_handle(c->st);
  if (rc == SQLITE_DONE) {
    sqlite3_finalize(c->st);
    c->st = NULL;
    curA = sa;
    lua_pushnil(L);
    return 1;
  }
  lua_pushnil(L);
  pushwhy(L, db);
  int intr = rc == SQLITE_INTERRUPT || vp_pending_sig();
  sqlite3_finalize(c->st);
  c->st = NULL;
  curA = sa;
  if (intr)
    vp_checkint(L);
  return 2;
}
static int l_step(lua_State *L) {
  return sqguard(L, stepbody, G_FIN);
}
// cursor:readonly() -> the statement does not write the database (sqlite3_stmt_readonly): nu's query db opens read-only
// for it
static int l_readonly(lua_State *L) {
  Cur *c = luaL_checkudata(L, 1, MTC);
  lua_pushboolean(L, c->st && sqlite3_stmt_readonly(c->st));
  return 1;
}
static int l_curclose(lua_State *L) {
  Cur *c = luaL_checkudata(L, 1, MTC);
  // (a busy cursor is on the stack of the step that runs it, so this is never its __gc)
  if (c->busy)
    return luaL_error(L, "the statement is running: one of its own callbacks cannot close it");
  if (c->st) {
    Acct *sa = curA;
    curA = c->a;
    // (an aggregate cut short is finished here: its final function does not run Lua, maybe in a finalizer)
    lua_State *rl = c->d ? c->d->runL : NULL;
    if (c->d)
      c->d->runL = NULL;
    sqlite3_finalize(c->st);
    if (c->d)
      c->d->runL = rl;
    c->st = NULL;
    curA = sa;
  }
  return 0;
}

// the table sink (lib/rt/tsrc.lua, toSqlite): one statement prepared once and run once a row.
// db:prepare(sql) -> stmt | nil, message ; stmt:run(values, n, blobs) -> true | nil, message: binds values[1 .. n]
// (nil, Boolean, integer, float, text; blobs: a string with 'b' where the value is bound as a blob), steps to the end
// and resets ; stmt:close(). A stmt is a cursor that keeps its database alive
static int prepbody(lua_State *L) {
  Db *d = check(L);
  size_t len;
  const char *sql = luaL_checklstring(L, 2, &len);
  const char *tail = NULL;
  if (memchr(sql, 0, len)) {
    lua_pushnil(L);
    lua_pushstring(L, "the SQL text holds a NUL byte");
    return 2;
  }
  // the cursor first: once the statement is made it is the cursor's, and its __gc finalizes it
  Cur *c = lua_newuserdatauv(L, sizeof *c, 1);
  c->st = NULL;
  c->ncol = c->busy = 0;
  c->a = d->a;
  c->d = d;
  luaL_setmetatable(L, MTC);
  lua_pushvalue(L, 1);
  lua_setiuservalue(L, -2, 1);
  curA = d->a;
  memhit = NULL;
  curL = L;
  autherr[0] = 0;
  int rc = sqlite3_prepare_v3(d->db, sql, (int)len, SQLITE_PREPARE_PERSISTENT, &c->st, &tail);
  if (rc != SQLITE_OK || !c->st || !blank(tail, sql + len)) {
    if (c->st) {
      sqlite3_finalize(c->st);
      c->st = NULL;
    }
    lua_pushnil(L);
    if (rc != SQLITE_OK)
      pushwhy(L, d->db);
    else
      lua_pushstring(L, "prepare takes one statement");
    return 2;
  }
  c->ncol = sqlite3_column_count(c->st);
  return 1;
}
static int l_prepare(lua_State *L) {
  return sqguard(L, prepbody, G_NONE);
}
static int runbody(lua_State *L) {
  Cur *c = luaL_checkudata(L, 1, MTC);
  luaL_checktype(L, 2, LUA_TTABLE);
  lua_Integer n = luaL_checkinteger(L, 3);
  size_t nb = 0;
  const char *bl = luaL_optlstring(L, 4, "", &nb);
  if (!c->st)
    return luaL_error(L, "the statement is closed");
  if (n != sqlite3_bind_parameter_count(c->st))
    return luaL_error(L, "run: %d values for %d parameters", (int)n, sqlite3_bind_parameter_count(c->st));
  Acct *sa = curA;
  curA = c->a;
  memhit = NULL;
  lua_State *sv = curL;
  curL = L;
  fullerr[0] = 0;
  autherr[0] = 0;
  sqlite3 *db = sqlite3_db_handle(c->st);
  int rc = SQLITE_OK;
  for (int i = 1; i <= n && rc == SQLITE_OK; i++) {
    lua_geti(L, 2, i);
    switch (lua_type(L, -1)) {
    case LUA_TNIL:
      rc = sqlite3_bind_null(c->st, i);
      break;
    case LUA_TBOOLEAN:
      rc = sqlite3_bind_int(c->st, i, lua_toboolean(L, -1));
      break;
    case LUA_TNUMBER:
      rc = lua_isinteger(L, -1) ? sqlite3_bind_int64(c->st, i, lua_tointeger(L, -1))
                                : sqlite3_bind_double(c->st, i, lua_tonumber(L, -1));
      break;
    case LUA_TSTRING: {
      size_t l;
      const char *s = lua_tolstring(L, -1, &l);
      rc = (size_t)i <= nb && bl[i - 1] == 'b' ? sqlite3_bind_blob64(c->st, i, s, l, SQLITE_TRANSIENT)
                                               : sqlite3_bind_text64(c->st, i, s, l, SQLITE_TRANSIENT, SQLITE_UTF8);
      break;
    }
    default:
      lua_pop(L, 1);
      sqlite3_reset(c->st);
      sqlite3_clear_bindings(c->st);
      curL = sv;
      curA = sa;
      return luaL_error(L, "run: value %d: unsupported type", i);
    }
    lua_pop(L, 1);
  }
  if (rc == SQLITE_OK) {
    while ((rc = sqlite3_step(c->st)) == SQLITE_ROW) {
    }
  }
  curL = sv;
  if (rc == SQLITE_DONE) {
    sqlite3_reset(c->st);
    sqlite3_clear_bindings(c->st);
    curA = sa;
    lua_pushboolean(L, 1);
    return 1;
  }
  lua_pushnil(L);
  pushwhy(L, db);
  int intr = (rc & 0xff) == SQLITE_INTERRUPT || vp_pending_sig();
  sqlite3_reset(c->st);
  sqlite3_clear_bindings(c->st);
  curA = sa;
  if (intr)
    vp_checkint(L);
  return 2;
}

static int l_run(lua_State *L) {
  return sqguard(L, runbody, G_RESET);
}

static int l_close(lua_State *L) {
  Db *d = luaL_checkudata(L, 1, MT);
  notincb(L, d);
  if (d->db) {
    d->runL = NULL;
    lua_State *sv = curL;
    curL = L;
    Acct *sa = curA;
    curA = d->a;
    sqlite3_close_v2(d->db);
    curA = sa;
    curL = sv;
    d->db = NULL;
    d->auth = d->prog = d->trace = 0;
  }
  return 0;
}
static int l_busy(lua_State *L) {
  Db *d = check(L);
  lua_Integer ms = luaL_checkinteger(L, 2);
  d->busyms = ms < 0 ? 0 : ms > 3600000 ? 3600000 : (int)ms;
  return 0;
}
// hook(fn): fn(path, mode) -> descriptor[, write limit] | nil, message; mode "r" or "+" (read and write, create)
// true while a transaction is open on the connection (db.inTransaction, db.transaction { })
static int l_intx(lua_State *L) {
  Db *d = check(L);
  lua_pushboolean(L, !sqlite3_get_autocommit(d->db));
  return 1;
}
static int l_hook(lua_State *L) {
  luaL_checktype(L, 1, LUA_TFUNCTION);
  lua_pushvalue(L, 1);
  lua_setfield(L, LUA_REGISTRYINDEX, HOOK);
  return 0;
}
// restricted() -> untrusted or under a policy now (the connection's caps apply)
static int l_restricted(lua_State *L) {
  lua_pushboolean(L, vp_restricted());
  return 1;
}
// memused() -> the bytes SQLite holds for the account now (charged and not yet freed)
static int l_memused(lua_State *L) {
  lua_pushinteger(L, (lua_Integer)atomic_load(&sqacct.used));
  return 1;
}
// xstrand(n) -> used before, while held, after: n bytes taken as a restricted connection takes them, freed by another
// thread with no current account, as when a strand frees what another one's query took (t/policy.sh)
static void *xfree_(void *p) {
  sqlite3_free(p);
  return NULL;
}
static int l_xstrand(lua_State *L) {
  int n = (int)luaL_checkinteger(L, 1);
  long long b = atomic_load(&sqacct.used), m;
  pthread_t t;
  Acct *sa = curA;
  curA = vp_restricted() ? &sqacct : NULL;
  void *p = sqlite3_malloc(n);
  curA = sa;
  m = atomic_load(&sqacct.used);
  if (!p)
    return luaL_error(L, "xstrand: out of memory");
  if (pthread_create(&t, NULL, xfree_, p)) {
    sqlite3_free(p);
    return luaL_error(L, "xstrand: no thread");
  }
  pthread_join(t, NULL);
  lua_pushinteger(L, b);
  lua_pushinteger(L, m);
  lua_pushinteger(L, (lua_Integer)atomic_load(&sqacct.used));
  return 3;
}

int luaopen_dsql(lua_State *L) {
  pthread_once(&once, reg);
  static const luaL_Reg m[] = {{"exec", l_exec},   {"iter", l_iter},       {"busy", l_busy}, {"intx", l_intx},
                               {"close", l_close}, {"prepare", l_prepare}, {NULL, NULL}};
  static const luaL_Reg mc[] = {
      {"step", l_step}, {"run", l_run}, {"close", l_curclose}, {"readonly", l_readonly}, {NULL, NULL}};
  if (luaL_newmetatable(L, MT)) {
    luaL_newlib(L, m);
    dsq_cbopen(L);
    lua_setfield(L, -2, "__index");
    lua_pushcfunction(L, l_close);
    lua_setfield(L, -2, "__gc");
    lua_pushcfunction(L, l_close);
    lua_setfield(L, -2, "__close");
  }
  lua_pop(L, 1);
  if (luaL_newmetatable(L, MTC)) {
    luaL_newlib(L, mc);
    lua_setfield(L, -2, "__index");
    lua_pushcfunction(L, l_curclose);
    lua_setfield(L, -2, "__gc");
    lua_pushcfunction(L, l_curclose);
    lua_setfield(L, -2, "__close");
  }
  lua_pop(L, 1);
  // CBT: connection -> its callback table, weak so a connection and its callbacks are collected together
  if (lua_getfield(L, LUA_REGISTRYINDEX, CBT) != LUA_TTABLE) {
    lua_newtable(L);
    lua_pushliteral(L, "v");
    lua_setfield(L, -2, "__mode");
    lua_pushvalue(L, -1);
    lua_setmetatable(L, -2);
    lua_setfield(L, LUA_REGISTRYINDEX, CBT);
  }
  lua_pop(L, 1);
  lua_newtable(L);
  lua_pushcfunction(L, l_open);
  lua_setfield(L, -2, "open");
  lua_pushcfunction(L, l_hook);
  lua_setfield(L, -2, "hook");
  lua_pushcfunction(L, l_memused);
  lua_setfield(L, -2, "memused");
  lua_pushcfunction(L, l_restricted);
  lua_setfield(L, -2, "restricted");
  lua_pushcfunction(L, l_xstrand);
  lua_setfield(L, -2, "xstrand");
  lua_pushstring(L, sqlite3_libversion());
  lua_setfield(L, -2, "version");
  return 1;
}
