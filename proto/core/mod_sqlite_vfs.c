// mod_sqlite_vfs.c - Lua module `dsql`: the files. SPDX-License-Identifier: MIT
// The VFS "dsh" opens every file through the Lua function set by hook(fn) (the runtime's open, so a policy sees it), in
// the strand's own descriptor table, with open-file-description locks: no process-wide inode table, and two connections
// of one process exclude each other as two processes would. It has no shared memory, which a database in WAL mode
// normally needs (dsq_walstate). Before SQLite removes a journal or a log, the same function is asked.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <stdio.h>
#include <pthread.h>
#include <sys/stat.h>
#include "lua.h"
#include "lauxlib.h"
#include "sqlite3.h"
#include "mod_sqlite.h"
int vp_restricted(void);
void vp_fdgone(int fd);
int dfs_high(int fd);

_Thread_local lua_State *dsq_curL;
_Thread_local char dsq_openerr[256];
// name, dir: of a database file, the name SQLite opened it by and the directory it was found in, held open
typedef struct File {
  sqlite3_file base;
  int fd, lock, dir;
  const char *name;
  struct File *next;
} File;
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

// The database files open now. SQLite passes only a name for a journal or a log, but always the same pointer, which
// tells whose it is (sqlite3_filename_journal). Such a name is then looked up in the directory held since the database
// was opened, so a link to a directory that leads elsewhere now cannot turn a removal to another file.
static File *files;
static pthread_mutex_t filesmu = PTHREAD_MUTEX_INITIALIZER;
static void enlist(File *p) {
  pthread_mutex_lock(&filesmu);
  p->next = files;
  files = p;
  pthread_mutex_unlock(&filesmu);
}
static void delist(File *p) {
  pthread_mutex_lock(&filesmu);
  File **q = &files;
  while (*q && *q != p)
    q = &(*q)->next;
  if (*q)
    *q = p->next;
  pthread_mutex_unlock(&filesmu);
}
// name is the journal or the log of an open database: the descriptor of its directory, else -1
static int sidedir(const char *name) {
  int dir = -1;
  pthread_mutex_lock(&filesmu);
  for (File *p = files; p && dir < 0; p = p->next)
    if (name == sqlite3_filename_journal(p->name) || name == sqlite3_filename_wal(p->name))
      dir = p->dir;
  pthread_mutex_unlock(&filesmu);
  return dir;
}
static const char *leaf(const char *name) {
  const char *s = strrchr(name, '/');
  return s ? s + 1 : name;
}
// the directory of name, opened; -1 and errno
static int parent(const char *name) {
  char d[4096];
  size_t n = (size_t)(leaf(name) - name);
  if (n >= sizeof d) {
    errno = ENAMETOOLONG;
    return -1;
  }
  memcpy(d, name, n);
  d[n] = 0;
  return dfs_high(open(n ? d : ".", O_PATH | O_DIRECTORY | O_CLOEXEC));
}
// the file open as fd is the one with name's last part in the directory dir
static int isat(int dir, const char *name, int fd) {
  struct stat a, b;
  return !fstat(fd, &a) && !fstatat(dir, leaf(name), &b, AT_SYMLINK_NOFOLLOW) && a.st_dev == b.st_dev &&
         a.st_ino == b.st_ino;
}

static int f_close(sqlite3_file *f) {
  File *p = (File *)f;
  if (p->name) {
    delist(p);
    p->name = NULL;
    close(p->dir);
  }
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

// One question to the hook (lib/rt/sqlitefile.lua). SQLite's frames are below: everything that can fail in Lua, a push
// too, is inside the protected call
typedef struct {
  const char *path, *mode;
  int ask, side, yes, fd;
} Ask;
static int askbody(lua_State *L) {
  Ask *a = lua_touserdata(L, 1);
  if (lua_getfield(L, LUA_REGISTRYINDEX, HOOK) != LUA_TFUNCTION)
    return luaL_error(L, "no open hook");
  lua_pushstring(L, a->path);
  lua_pushstring(L, a->mode);
  lua_pushboolean(L, a->ask);
  lua_pushboolean(L, a->side);
  lua_call(L, 4, 2);
  a->yes = lua_toboolean(L, -2);
  if (a->yes && lua_isinteger(L, -2))
    a->fd = (int)lua_tointeger(L, -2);
  if (!a->yes && lua_type(L, -1) == LUA_TSTRING)
    snprintf(dsq_openerr, sizeof dsq_openerr, "%s", lua_tostring(L, -1));
  return 0;
}
// -> the hook's answer (a->yes, a->fd); a refusal's reason is in dsq_openerr, or why when it gave none
static int ask(lua_State *L, Ask *a, const char *why) {
  a->yes = 0;
  a->fd = -1;
  snprintf(dsq_openerr, sizeof dsq_openerr, "%s", why);
  if (!lua_checkstack(L, LUA_MINSTACK))
    return 0;
  int top = lua_gettop(L);
  lua_pushcfunction(L, askbody);
  lua_pushlightuserdata(L, a);
  if (lua_pcall(L, 1, 0, 0) != LUA_OK) {
    a->yes = 0;
    if (lua_type(L, -1) == LUA_TSTRING)
      snprintf(dsq_openerr, sizeof dsq_openerr, "%s", lua_tostring(L, -1));
  }
  lua_settop(L, top);
  return a->yes;
}
// the file is not opened after all
static int refuse(int fd, int dir, const char *why) {
  if (dir >= 0)
    close(dir);
  vp_fdgone(fd);
  close(fd);
  snprintf(dsq_openerr, sizeof dsq_openerr, "%s", why);
  return SQLITE_CANTOPEN;
}
static int v_open(sqlite3_vfs *v, sqlite3_filename name, sqlite3_file *f, int fl, int *out) {
  (void)v;
  File *p = (File *)f;
  memset(p, 0, sizeof *p);
  p->fd = p->dir = -1;
  lua_State *L = dsq_curL;
  if (!name || !L) {
    snprintf(dsq_openerr, sizeof dsq_openerr, "%s", !name ? "no temporary files" : "not opened from dsh");
    return SQLITE_CANTOPEN;
  }
  // a journal or a log that may be written is also removed later: the policy is asked about that now, when a refusal
  // still stops the transaction before it begins
  int own = fl & (SQLITE_OPEN_MAIN_JOURNAL | SQLITE_OPEN_WAL), pre = 0;
  Ask a = {.path = name, .mode = (fl & SQLITE_OPEN_READONLY) ? "r" : "+", .side = own && !(fl & SQLITE_OPEN_READONLY)};
  // a missing file (no create) or a link is not opened; the policy is still asked first (hook's 3rd argument), so a
  // denied name reads "denied by policy" whether or not it exists
  char why[128];
  if (!(fl & (SQLITE_OPEN_CREATE | SQLITE_OPEN_READONLY)) && access(name, F_OK)) {
    snprintf(why, sizeof why, "%s", strerror(errno));
    pre = SQLITE_CANTOPEN;
  } else if ((fl & SQLITE_OPEN_NOFOLLOW)) {
    struct stat s;
    if (!lstat(name, &s) && S_ISLNK(s.st_mode)) {
      snprintf(why, sizeof why, "a symbolic link");
      pre = SQLITE_CANTOPEN_SYMLINK;
    }
  }
  if (pre) {
    a.ask = 1;
    if (!ask(L, &a, "open failed"))
      return SQLITE_CANTOPEN;
    snprintf(dsq_openerr, sizeof dsq_openerr, "%s", why);
    return pre;
  }
  if (!ask(L, &a, "open failed") || a.fd < 0)
    return SQLITE_CANTOPEN;
  if (fl & SQLITE_OPEN_MAIN_DB) {
    int dir = parent(name);
    if (dir < 0)
      return refuse(a.fd, -1, strerror(errno));
    if (!isat(dir, name, a.fd))
      return refuse(a.fd, dir, "its directory changed while it was opened");
    p->dir = dir;
    p->name = name;
    enlist(p);
  } else if (own) {
    int dir = sidedir(name);
    if (dir >= 0 && !isat(dir, name, a.fd))
      return refuse(a.fd, -1, "the directory of the database is another one now");
  }
  p->fd = a.fd;
  p->base.pMethods = &IO;
  dsq_openerr[0] = 0;
  if (out)
    *out = fl;
  return SQLITE_OK;
}
// name ends as SQLite names the super-journal of a transaction over several databases: -mj and nine hexadecimal
// digits, the seventh a 9 (pagerIsSuperJrnlName). dialectsh makes none, but finishes the recovery of a transaction that
// another program left behind
static int issuper(const char *name) {
  size_t n = strlen(name);
  if (n < 13)
    return 0;
  const char *p = name + n - 12;
  return !memcmp(p, "-mj", 3) && p[9] == '9' && strspn(p + 3, "0123456789ABCDEFabcdef") == 9;
}
static int v_delete(sqlite3_vfs *v, const char *name, int syncdir) {
  (void)v;
  // SQLite removes only the journal and the log of a database it has open, and a super-journal; the name of that one
  // comes out of a file, so it could be any
  int held = sidedir(name), dir = held;
  if (held < 0 && (!issuper(name) || (dir = parent(name)) < 0))
    return SQLITE_IOERR_DELETE;
  struct stat st, now;
  int rc = SQLITE_IOERR_DELETE;
  if (fstatat(dir, leaf(name), &st, AT_SYMLINK_NOFOLLOW)) {
    rc = errno == ENOENT ? SQLITE_IOERR_DELETE_NOENT : rc;
    goto end;
  }
  // may it be removed: the hook answers, at once for one it opened for this strand
  Ask a = {.path = name, .mode = "d"};
  if (dsq_curL ? !ask(dsq_curL, &a, "not removed") : vp_restricted())
    goto end;
  dsq_openerr[0] = 0;
  // the answer was about the path: for a directory that was not held until now, it must still lead to the same file
  if (held < 0 && (lstat(name, &now) || now.st_dev != st.st_dev || now.st_ino != st.st_ino || !S_ISREG(st.st_mode)))
    goto end;
  if (unlinkat(dir, leaf(name), 0)) {
    rc = errno == ENOENT ? SQLITE_IOERR_DELETE_NOENT : rc;
    goto end;
  }
  rc = SQLITE_OK;
  if (syncdir) {
    int fd = openat(dir, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd >= 0) {
      fsync(fd);
      close(fd);
    }
  }
end:
  if (held < 0)
    close(dir);
  return rc;
}
static int v_access(sqlite3_vfs *v, const char *name, int what, int *out) {
  (void)v;
  struct stat s;
  int dir = sidedir(name);
  const char *p = dir < 0 ? name : leaf(name);
  if (dir < 0)
    dir = AT_FDCWD;
  if (what == SQLITE_ACCESS_EXISTS)
    *out = !fstatat(dir, p, &s, 0) && (!S_ISREG(s.st_mode) || s.st_size > 0);
  else
    *out = !faccessat(dir, p, R_OK | W_OK, 0);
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

// WAL mode (write-ahead log) is a property of the file: byte 19 of its header is 2. It normally needs memory shared by
// all the programs that have the database open, which this VFS does not offer. In exclusive locking mode SQLite keeps
// that index in its own memory and first takes the exclusive lock on the database file, for as long as the connection
// lives. Every other connection to a database in WAL mode holds the shared lock while it is open, so a database in use
// elsewhere is never touched: "database is locked". The lock needs a descriptor that may write.
static File *mainfile(sqlite3 *db) {
  sqlite3_file *f = NULL;
  int rc = db ? sqlite3_file_control(db, "main", SQLITE_FCNTL_FILE_POINTER, &f) : SQLITE_ERROR;
  return rc == SQLITE_OK && f && f->pMethods == &IO ? (File *)f : NULL;
}
int dsq_walstate(sqlite3 *db) {
  File *f = mainfile(db);
  unsigned char v = 0;
  if (!f || pread(f->fd, &v, 1, 19) != 1 || v != 2)
    return WAL_NO;
  return (fcntl(f->fd, F_GETFL) & O_ACCMODE) == O_RDWR ? WAL_YES : WAL_READONLY;
}
// the database file is locked for this connection alone
int dsq_locked(sqlite3 *db) {
  File *f = mainfile(db);
  return f && f->lock >= SQLITE_LOCK_EXCLUSIVE;
}
void dsq_vfs(void) {
  base = sqlite3_vfs_find(NULL);
  sqlite3_vfs_register(&VFS, 0);
}
