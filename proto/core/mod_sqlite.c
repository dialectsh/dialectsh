// mod_sqlite.c - Lua module `dsql`: SQLite connections for dsh sql { } blocks. SPDX-License-Identifier: MIT
// The callbacks into Lua (SQL functions, aggregates, collations, the authorizer, progress, trace) and online backup
// are core/mod_sqlite_cb.c, the files it opens core/mod_sqlite_vfs.c, the step of a statement and how it is undone
// core/mod_sqlite_run.c; core/mod_sqlite.h is what they share.
// open(path, mode[, maxlen[, memlimit]]) -> db | nil, message (maxlen: SQLITE_LIMIT_LENGTH, memlimit: the memory
// account, both when untrusted or under a policy);  db:exec(sql, params, n) -> names, rows, changes | nil, message,
// offset;  db:close() db:iter(sql, params, n) -> names, cursor | nil, message, offset: every statement but the last
// runs; cursor:step() -> row | nil Every statement of the text runs in order; parameters are taken in order; rows are
// those of the last statement that gave any. ATTACH and DETACH are refused, also those of VACUUM INTO, which would
// write another file; the ATTACH of a plain VACUUM, a database in memory, passes. Extensions are compiled out. Files:
// the VFS "dsh" opens every file through the Lua function set by hook(fn) (the runtime's open, so a policy sees it),
// in the strand's own descriptor table, with open-file-description locks: no process-wide inode table, and two
// connections of one process exclude each other as two processes would. No shared memory: a database in WAL mode is
// opened in exclusive locking mode (walcheck). Ctrl-C: a progress handler and the busy handler stop at the strand's
// pending signal (vp_pending_sig).
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <string.h>
#include <unistd.h>
#include <stdlib.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include "lua.h"
#include "lauxlib.h"
#include "sqlite3.h"
#include "acct.h"
#include "mod_sqlite.h"
int vp_pending_sig(void), vp_restricted(void);
void vp_checkint(lua_State *L);
void vp_fdgone(int fd);

static _Thread_local char autherr[256]; // why the authorizer refused a pragma, for the message
static pthread_once_t once = PTHREAD_ONCE_INIT;
static int memok; // the allocator below is SQLite's (set before its first use)
static const sqlite3_mem_methods MEM;
static void reg(void) {
  memok = sqlite3_config(SQLITE_CONFIG_MALLOC, &MEM) == SQLITE_OK;
  dsq_vfs();
}

// memory -----------------------------------------------------------------------------------
// Untrusted or under a policy, all the memory SQLite takes (pages, sorters, transient indices, statements) is charged
// to an account of the process: 256 MiB unless the policy sets
// R.limits.sqlmemory (spec/16 §6.7). Past it a block is refused and the call fails with SQLITE_NOMEM, which the message
// names. Each block has a 16-byte header, its account and its size, so a free on any thread credits the account it was
// charged to. The account lies inside the run account (R.limits.memory, core/acct.h): a block is charged to both, and
// either may refuse it. The current account (curA) is set around the sqlite3_* calls of a restricted connection, as
// dsq_curL is; with none (trusted code, SQLite's own start) nothing is charged.
static Acct sqacct = {0, 256LL << 20, &acct_run, "R.limits.sqlmemory"};
static _Thread_local Acct *curA;
static _Thread_local Acct *memhit; // the account that refused a block since the call began (cleared as dsq_openerr is)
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
// Untrusted or under a policy, SQLite's memory stays within 256 MiB: an in-memory main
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
// VACUUM is running on db: only then, and for its own statements only, SQLite takes the defensive flag off, which open_
// sets and no statement can change (sqlite3RunVacuum)
static int vacuuming(Db *db) {
  int on = 1;
  return sqlite3_db_config(db->db, SQLITE_DBCONFIG_DEFENSIVE, -1, &on) == SQLITE_OK && !on;
}
static int auth0(Db *db, int op, const char *a, const char *b, const char *c) {
  if (op == SQLITE_PRAGMA && a && !sqlite3_stricmp(a, "busy_timeout"))
    return SQLITE_DENY; // it would replace the busy handler that sees Ctrl-C
  // VACUUM builds the new copy in a database without a name, which is in memory here (SQLITE_TEMP_STORE=3) and charged
  // to the connection's account. VACUUM INTO attaches its file by name: refused, as an ATTACH in the script is
  if (op == SQLITE_ATTACH && a && !*a && vacuuming(db))
    return SQLITE_OK;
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
  // (it makes the database of temporary tables anew, without its size)
  if (!sqlite3_stricmp(a, "temp_store"))
    return deny("temporary tables stay in memory for untrusted code or under a policy", a);
  return SQLITE_OK;
}
// the built-in checks first; the script's authorizer (db:authorizer) only after they let the action through, so it
// may refuse more but never allow what they refuse (ATTACH, the pragmas above)
static int auth(void *u, int op, const char *a, const char *b, const char *c, const char *e) {
  Db *db = u;
  if (db->own)
    return SQLITE_OK;
  // the statement is given up. VACUUM goes past the commit hook (dsq_nocommit), but prepares statements to its end
  if (db->bad)
    return SQLITE_DENY;
  int r = auth0(db, op, a, b, c);
  if (r != SQLITE_OK || !db->auth)
    return r;
  return dsq_userauth(db, op, a, b, c, e);
}
// Ctrl-C at every call; the script's progress handler (db:progress) when its period has passed
// A statement that is given up is interrupted. SQLite then undoes the whole transaction, not the statement alone, so
// one with a savepoint before it runs to its end, unless the script ends (core/mod_sqlite_run.c)
static int progress(void *u) {
  Db *d = u;
  if (d->own)
    return 0;
  if (vp_pending_sig())
    return 1;
  if (d->bad && d->sp)
    return d->ends;
  if (d->bad || d->stop)
    return 1;
  return d->prog ? dsq_userprog(d) : 0;
}
static int busywait(void *u, int n) {
  Db *d = u;
  if (vp_pending_sig() || n * 10 >= d->busyms)
    return 0;
  sqlite3_sleep(10);
  return 1;
} // d->busyms, 5 s at first

// a statement of the module itself: the script's authorizer, trace and progress handler do not see it. wait: as long as
// the script's statements do, else not at all
int dsq_ownexec(Db *d, const char *sql, int wait) {
  int ms = d->busyms;
  if (!wait)
    d->busyms = 0;
  d->own++;
  int rc = sqlite3_exec(d->db, sql, NULL, NULL, NULL) & 0xff;
  d->own--;
  d->busyms = ms;
  return rc;
}
// A database in WAL mode is locked until its connection closes, and one that a script has dropped closes only when it
// is collected. So a statement that has yet to lock the file does not wait at first (mayhold, then quick); if the lock
// is not free, everything dropped is collected and the statement runs again, waiting as long as the script says.
static int mayhold(Db *d) {
  return d->db && d->wal && sqlite3_txn_state(d->db, "main") == SQLITE_TXN_NONE && !dsq_locked(d->db);
}
// before a statement is prepared: another program, or a copy into this database, may have turned WAL mode on since, or
// the script has asked for the normal locking mode, which cannot work
static void walcheck(Db *d) {
  if (d->mem || !d->db || sqlite3_txn_state(d->db, "main") != SQLITE_TXN_NONE)
    return;
  int now = dsq_walstate(d->db);
  if (d->wal && now == WAL_NO) {
    // the database has left WAL mode: others may use it again (SQLite lets go of the lock at the next read)
    d->wal = 0;
    dsq_ownexec(d, "PRAGMA main.locking_mode = NORMAL; PRAGMA main.schema_version", 0);
  } else if (now == WAL_YES && (!d->wal || !dsq_locked(d->db)))
    d->wal = dsq_ownexec(d, "PRAGMA main.locking_mode = EXCLUSIVE", 1) == SQLITE_OK;
}
// a statement failed: true if only because the file was put in WAL mode since walcheck, so that it can be tried again
static int becamewal(Db *d) {
  if (!d->db || dsq_openerr[0] || (d->wal && !mayhold(d)))
    return 0;
  walcheck(d);
  return d->wal;
}
static int retry(lua_State *L, Db *d, int rc, int quick) {
  if ((rc & 0xff) == SQLITE_CANTOPEN)
    return becamewal(d);
  if ((rc & 0xff) != SQLITE_BUSY || !quick)
    return 0;
  lua_gc(L, LUA_GCCOLLECT);
  return 1;
}
static int prep(lua_State *L, Db *d, const char *z, int n, unsigned fl, sqlite3_stmt **st, const char **tail) {
  int ms = d->busyms, quick = mayhold(d);
  if (quick)
    d->busyms = 0;
  int rc = sqlite3_prepare_v3(d->db, z, n, fl, st, tail);
  d->busyms = ms;
  if (rc != SQLITE_OK && retry(L, d, rc, quick))
    rc = sqlite3_prepare_v3(d->db, z, n, fl, st, tail);
  return rc;
}
int dsq_step0(lua_State *L, Db *d, sqlite3_stmt *st) {
  int ms = d->busyms, quick = mayhold(d);
  if (quick)
    d->busyms = 0;
  int rc = sqlite3_step(st);
  d->busyms = ms;
  // (no row was given in these cases: the statement could not begin to read)
  if ((quick && (rc & 0xff) == SQLITE_BUSY) || ((rc & 0xff) == SQLITE_CANTOPEN && !dsq_openerr[0])) {
    sqlite3_reset(st);
    if (retry(L, d, rc, quick))
      rc = sqlite3_step(st);
  }
  return rc;
}
// restricted: the sizes of the in-memory databases, which the authorizer keeps the script from changing
static int setcaps(Db *d, int wait) {
  char q[128];
  if (d->mem)
    snprintf(q, sizeof q, "PRAGMA temp.max_page_count = %lld;PRAGMA main.max_page_count = %lld", (long long)TEMPPG,
             (long long)MAINPG);
  else
    snprintf(q, sizeof q, "PRAGMA temp.max_page_count = %lld", (long long)TEMPPG);
  int rc = dsq_ownexec(d, q, wait);
  d->capped = rc == SQLITE_OK;
  return rc;
}
// what the connection needs before a statement of the script; true, or false and db has the error
static int ready(lua_State *L, Db *d) {
  walcheck(d);
  if (!d->lim || d->capped || setcaps(d, 0) == SQLITE_OK)
    return 1;
  if ((sqlite3_errcode(d->db) & 0xff) != SQLITE_BUSY)
    return 0;
  if (d->wal)
    lua_gc(L, LUA_GCCOLLECT);
  return setcaps(d, 1) == SQLITE_OK;
}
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
// another call drives the connection: a callback's (incb), or one whose question to the policy a signal handler or a
// finalizer interrupted. SQLite must not be entered again under itself
static void idle(lua_State *L, Db *d) {
  notincb(L, d);
  if (d->driven)
    luaL_error(L, "the database is in the middle of a statement; use a second connection");
}
static Db *opened(lua_State *L, int i) {
  Db *d = luaL_checkudata(L, i, MT);
  if (!d->db || d->closing)
    luaL_error(L, "the database is closed");
  return d;
}
// the connection a call of the script is about to drive
Db *dsq_check(lua_State *L, int i) {
  Db *d = opened(L, i);
  idle(L, d);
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
  lua_State *sv = dsq_curL;
  curA = d->a;
  dsq_curL = L; // for all of it: the first statement may open the write-ahead log, which the policy is asked about
  memhit = NULL;
  int r = open_(L, d, path, fl);
  dsq_curL = sv;
  curA = sa;
  return r;
}
static int open_(lua_State *L, Db *d, const char *path, int fl) {
  dsq_openerr[0] = 0;
  int rc = sqlite3_open_v2(path, &d->db, fl, "dsh");
  if (rc != SQLITE_OK) {
    lua_pushnil(L);
    if (memhit)
      pushmem(L);
    else
      lua_pushstring(L, dsq_openerr[0] ? dsq_openerr : d->db ? sqlite3_errmsg(d->db) : sqlite3_errstr(rc));
    sqlite3_close(d->db);
    d->db = NULL;
    return 2;
  }
  const char *fn = sqlite3_db_filename(d->db, "main");
  d->mem = !fn || !*fn;
  // before the first statement, which reads the schema: it may have to know about WAL mode
  sqlite3_busy_handler(d->db, busywait, d);
  walcheck(d);
  // restricted: the caps read the schema too. A database that is locked now, or would stay locked from here on (WAL
  // mode), gets them before the script's first statement (ready), which waits as long as the script says
  if (d->lim && !d->wal) {
    int rc2 = setcaps(d, 0);
    if (rc2 != SQLITE_OK && rc2 != SQLITE_BUSY) {
      lua_pushnil(L);
      pushwhy(L, d->db);
      sqlite3_close(d->db);
      d->db = NULL;
      return 2;
    }
  }
  sqlite3_set_authorizer(d->db, auth, d);
  sqlite3_progress_handler(d->db, 1000, progress, d);
  sqlite3_db_config(d->db, SQLITE_DBCONFIG_DEFENSIVE, 1, NULL);
  sqlite3_db_config(d->db, SQLITE_DBCONFIG_TRUSTED_SCHEMA, 0, NULL);
  sqlite3_db_config(d->db, SQLITE_DBCONFIG_DQS_DML, 0, NULL);
  sqlite3_db_config(d->db, SQLITE_DBCONFIG_DQS_DDL, 0, NULL);
  sqlite3_extended_result_codes(d->db, 1);
  sqlite3_commit_hook(d->db, dsq_nocommit, d);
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

void dsq_pushwal(lua_State *L, const char *msg) {
  lua_pushfstring(L,
                  "%s (the database is in WAL mode, which dialectsh can use only while no other program or "
                  "connection has the database open)",
                  msg);
}
// pushes why the last call on db failed
static void pushwhy(lua_State *L, sqlite3 *db) {
  int rc = sqlite3_errcode(db) & 0xff;
  if (memhit) {
    pushmem(L);
    return;
  } // whatever the code: the refusal is why it failed
  int side = sqlite3_extended_errcode(db) == SQLITE_IOERR_DELETE;
  const char *m = dsq_openerr[0] && (rc == SQLITE_CANTOPEN || side) ? dsq_openerr
                  : autherr[0] && rc == SQLITE_AUTH   ? autherr
                                                      : sqlite3_errmsg(db);
  // restricted, a full database not on disk is an in-memory one at its size (MAINPG, TEMPPG)
  if (rc == SQLITE_FULL && vp_restricted())
    lua_pushfstring(
        L,
        "%s (untrusted code or code under a policy has an in-memory database of %d MiB and temporary tables of %d MiB)",
        m, (int)(MAINPG * 4096 >> 20), (int)(TEMPPG * 4096 >> 20));
  else if (rc == SQLITE_BUSY && !strcmp(m, sqlite3_errstr(rc)) && dsq_walstate(db) != WAL_NO)
    dsq_pushwal(L, m);
  else if (rc == SQLITE_CANTOPEN && !dsq_openerr[0] && dsq_walstate(db) == WAL_READONLY)
    lua_pushfstring(
        L, "%s (the database is in WAL mode, which dialectsh can use only on a connection that may write)", m);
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
int dsq_ready(lua_State *L, Db *d) {
  return ready(L, d);
}
void dsq_progress(Db *d, int period) {
  sqlite3_progress_handler(d->db, period, progress, d);
}
static void closenow(lua_State *L, Db *d) {
  sqlite3 *db = d->db;
  // (first: the files that are written now are opened through the runtime, where a finalizer may close it again)
  d->db = NULL;
  d->wal = d->closing = d->auth = d->prog = d->trace = 0;
  d->runL = NULL;
  lua_State *sv = dsq_curL;
  dsq_curL = L;
  Acct *sa = curA;
  curA = d->a;
  sqlite3_close_v2(db);
  curA = sa;
  dsq_curL = sv;
}
// Ends the cursors that were closed or collected while the connection was driven. The message of the call that failed
// stays the connection's. Lua may run here too (a commit asks the policy), and queue more.
static void enddead(Db *d) {
  if (!d->dead)
    return;
  int rc = d->db ? sqlite3_extended_errcode(d->db) : SQLITE_OK;
  char *m = rc != SQLITE_OK ? sqlite3_mprintf("%s", sqlite3_errmsg(d->db)) : NULL, why[sizeof dsq_openerr];
  memcpy(why, dsq_openerr, sizeof why);
  // (an aggregate cut short is finished here: its final function does not run Lua)
  lua_State *rl = d->runL;
  d->runL = NULL;
  // (what they wrote is committed, also when the statement of the call failed in its collation)
  int bad = d->bad;
  d->bad = 0;
  while (d->dead) {
    Cur *c = d->dead;
    d->dead = c->later;
    curA = c->a;
    dsq_droprows(c);
    dsq_unlink(c);
    sqlite3_stmt *st = c->st;
    c->st = NULL;
    sqlite3_finalize(st);
    dsq_release(d, &c->sp);
    // (queued until here: c could be collected meanwhile)
    c->queued = 0;
    if (c->dropped)
      sqlite3_free(c);
  }
  d->bad = bad;
  d->runL = rl;
  if (m && d->db)
    sqlite3_set_errmsg(d->db, rc, m);
  sqlite3_free(m);
  memcpy(dsq_openerr, why, sizeof why);
}
// A call that drove the connection has ended, and with it what waited: the cursors to end, a close, the end of the lock
// of WAL mode. The connection counts as driven until all of it is done.
static void undrive(lua_State *L, Db *d) {
  if (d->driven > 1) {
    d->driven--;
    return;
  }
  lua_State *sv = dsq_curL;
  Acct *sa = curA;
  dsq_curL = L;
  do {
    enddead(d);
    curA = d->a;
    if (d->db && d->closing)
      closenow(L, d);
    else if (d->db && d->wal && sqlite3_txn_state(d->db, "main") == SQLITE_TXN_NONE && dsq_walstate(d->db) == WAL_NO)
      walcheck(d);
  } while (d->dead);
  d->driven--;
  curA = sa;
  dsq_curL = sv;
}
// The script has closed the cursor c, or its userdata is gone (dropped): it ends now, or when the call that drives the
// connection is over
static void retire(lua_State *L, Cur *c, int dropped) {
  Db *d = c->d;
  c->closed = 1;
  c->dropped |= dropped;
  if (c->queued)
    return;
  if (!c->st && !c->rows && !c->err && !c->linked) {
    if (c->dropped)
      sqlite3_free(c);
    return;
  }
  c->queued = 1;
  c->later = d->dead;
  d->dead = c;
  if (!d->driven) {
    d->driven++;
    undrive(L, d);
  }
}
// the cursor of the userdata at i; NULL when that has been finalized (another finalizer still had it)
static Cur *cursor(lua_State *L, int i) {
  return *(Cur **)luaL_checkudata(L, i, MTC);
}
static void pushmem(lua_State *L);
// pushes a new cursor without a statement; the connection is at index i. curA is its account
static Cur *newcur(lua_State *L, Db *d, int i) {
  Cur **p = lua_newuserdatauv(L, sizeof *p, 1);
  *p = NULL;
  luaL_setmetatable(L, MTC);
  lua_pushvalue(L, i);
  lua_setiuservalue(L, -2, 1); // the cursor keeps its database alive
  Cur *c = sqlite3_malloc((int)sizeof *c);
  if (!c) {
    if (memhit)
      pushmem(L);
    else
      lua_pushliteral(L, "not enough memory");
    lua_error(L);
  }
  memset(c, 0, sizeof *c);
  c->a = d->a;
  c->d = d;
  *p = c;
  return c;
}
// a call of core/mod_sqlite_cb.c that drives the connection (backup): as exec does
void dsq_enter(lua_State *L, Db *d, DsqSave *s) {
  d->driven++;
  s->L = d->runL;
  s->curl = dsq_curL;
  s->a = curA;
  d->runL = L;
  dsq_curL = L;
  curA = d->a;
  memhit = NULL;
  dsq_openerr[0] = autherr[0] = 0;
}
void dsq_leave(Db *d, DsqSave *s) {
  d->runL = s->L;
  undrive(dsq_curL, d);
  dsq_curL = s->curl;
  curA = s->a;
}
// exec's statement now, finalized if a Lua error leaves exec (exec2); fin finalizes and forgets it
typedef struct {
  sqlite3_stmt *st;
  int sp;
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
      lua_pushnil(L);
      lua_pushfstring(L, "parameter %d: unsupported type", (int)*pi);
      lua_pushinteger(L, off);
      return 3;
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
// The row is the one the statement st is at, or, with r, one read into memory
static int coltype(sqlite3_stmt *st, const Row *r, int c) {
  return r ? sqlite3_value_type(r->v[c]) : sqlite3_column_type(st, c);
}
// a text or a blob, and its length after it is made
static const char *colbytes(sqlite3_stmt *st, const Row *r, int c, int text, size_t *n) {
  const void *p = !r     ? (text ? (const void *)sqlite3_column_text(st, c) : sqlite3_column_blob(st, c))
                  : text ? (const void *)sqlite3_value_text(r->v[c])
                         : sqlite3_value_blob(r->v[c]);
  *n = (size_t)(r ? sqlite3_value_bytes(r->v[c]) : sqlite3_column_bytes(st, c));
  return p;
}
static int pushrow(lua_State *L, sqlite3_stmt *st, const Row *r, int ncol, long long *held, int lim) {
  long long sz = *held + ROWB + (long long)COLB * ncol;
  if (lim && sz > ROWMAX)
    return 0;
  lua_createtable(L, ncol, 0);
  for (int c = 0; c < ncol; c++) {
    int type = coltype(st, r, c);
    switch (type) {
    case SQLITE_INTEGER:
      lua_pushinteger(L, r ? sqlite3_value_int64(r->v[c]) : sqlite3_column_int64(st, c));
      break;
    case SQLITE_FLOAT:
      lua_pushnumber(L, r ? sqlite3_value_double(r->v[c]) : sqlite3_column_double(st, c));
      break;
    case SQLITE_NULL:
      continue;
    // text as UTF-8 (a UTF-16 database's too)
    default: {
      size_t n;
      const char *p = colbytes(st, r, c, type == SQLITE_TEXT, &n);
      if (!p && n) {
        lua_pop(L, 1);
        return -1;
      }
      if (lim && sz + (long long)n > ROWMAX) {
        lua_pop(L, 1);
        return 0;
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
  Db *d = opened(L, 1);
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
  lua_State *sv = dsq_curL;
  dsq_curL = L;
  dsq_openerr[0] = 0;
  autherr[0] = 0;
  if (!ready(L, d)) {
    dsq_curL = sv;
    return fail(L, d->db, NULL, 0);
  }
  while (z < end) {
    sqlite3_stmt *st = NULL;
    const char *tail = NULL;
    int prc = prep(L, d, z, (int)(end - z), 0, &st, &tail);
    if (curX)
      curX->st = st;
    if (prc != SQLITE_OK) {
      int o = sqlite3_error_offset(d->db);
      dsq_curL = sv;
      return fail(L, d->db, NULL, (int)(z - sql) + (o >= 0 ? o : 0));
    }
    if (!st) {
      z = tail;
      continue;
    } // only blanks or a comment
    int r0 = bind(L, d, st, &pi, np, (int)(z - sql));
    if (r0) {
      dsq_curL = sv;
      return r0;
    }
    int ncol = sqlite3_column_count(st), got = 0, rc;
    if (stream && blank(tail, end)) { // the last statement: its rows come one at a time
      if (pi != np) {
        fin(st);
        dsq_curL = sv;
        lua_pushnil(L);
        lua_pushstring(L, "fewer parameters than values");
        lua_pushinteger(L, -1);
        return 3;
      }
      pushnames(L, st, ncol);
      Cur *c = newcur(L, d, 1);
      c->st = st;
      c->ncol = ncol;
      if (curX)
        curX->st = NULL;
      lua_pushinteger(L, (int)(z - sql));
      dsq_curL = sv;
      return 3;
    }
    lua_Integer r = 0;
    while ((rc = dsq_step(L, d, st, &curX->sp)) == SQLITE_ROW) {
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
      int pr = pushrow(L, st, NULL, ncol, &held, d->lim);
      if (pr < 0) {
        dsq_curL = sv;
        return nomem(L, st, (int)(z - sql));
      }
      if (pr)
        lua_rawseti(L, rows, ++r);
      else {
        fin(st);
        dsq_curL = sv;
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
      dsq_curL = sv;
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
  dsq_curL = sv;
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
// exec_ runs under a protected call: a Lua error out of it (a bad parameter, a signal) finalizes
// the statement and puts the Lua state and the account back before it goes on
static int execbody(lua_State *L) {
  return exec_(L, (int)lua_tointeger(L, lua_upvalueindex(1)));
}
static int exec2(lua_State *L, int stream) {
  Db *d = check(L);
  lua_State *rl = d->runL;
  Acct *sa = curA;
  lua_State *sv = dsq_curL;
  Ex x = {NULL, 0}, *sx = curX;
  int n = lua_gettop(L);
  lua_pushvalue(L, 1); // stays below the call, which takes its arguments: maybe nothing else holds the connection
  lua_insert(L, 1);
  lua_pushinteger(L, stream);
  lua_pushcclosure(L, execbody, 1);
  lua_insert(L, 2);
  curX = &x;
  curA = d->a;
  memhit = NULL;
  d->runL = dsq_curL = L;
  d->driven++;
  int r = lua_pcall(L, n, LUA_MULTRET, 0);
  d->runL = rl;
  dsq_curL = L; // finalizing may end a transaction, whose journal goes through the hook
  sqlite3_finalize(x.st);
  dsq_release(d, &x.sp);
  curX = sx;
  curA = sa;
  dsq_curL = sv;
  undrive(L, d);
  dsq_reraise(L, d);
  if (r != LUA_OK)
    return lua_error(L);
  return lua_gettop(L) - 1;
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
  Cur *c = how ? cursor(L, 1) : NULL;
  if (how && !c)
    return f(L);
  Db *d = c ? c->d : luaL_checkudata(L, 1, MT);
  idle(L, d);
  lua_State *rl = d->runL;
  Acct *sa = curA;
  lua_State *sv = dsq_curL;
  int n = lua_gettop(L);
  luaL_checkstack(L, 3, NULL);
  lua_pushvalue(L, 1); // stays below the call, as in exec2; the cursor holds its connection
  lua_insert(L, 1);
  lua_pushcfunction(L, f);
  lua_insert(L, 2);
  d->runL = dsq_curL = L;
  d->driven++;
  if (c)
    c->busy++;
  int r = lua_pcall(L, n, LUA_MULTRET, 0);
  if (c)
    c->busy--;
  d->runL = rl;
  dsq_curL = L;
  // a callback's error (a step that only returned SQLite's error) leaves the statement reset as any other error does
  if ((r != LUA_OK || d->kept || d->bad) && c && c->st) {
    curA = c->a;
    if (how == G_FIN) {
      sqlite3_stmt *st = c->st;
      c->st = NULL;
      sqlite3_finalize(st);
    } else {
      sqlite3_reset(c->st);
      sqlite3_clear_bindings(c->st);
    }
  }
  if (c && !c->st) {
    curA = c->a;
    dsq_release(d, &c->sp);
    if (!c->rows && !c->err)
      dsq_unlink(c);
  }
  curA = sa;
  dsq_curL = sv;
  undrive(L, d);
  dsq_reraise(L, d);
  if (r != LUA_OK)
    return lua_error(L);
  return lua_gettop(L) - 1;
}
// cursor:step() -> row | nil (done) | nil, message
static int stepbody(lua_State *L) {
  Cur *c = cursor(L, 1);
  if (!c || c->closed) {
    lua_pushnil(L);
    return 1;
  }
  // the rows of a statement that wrote are gone with its transaction, or it failed when its last rows were read
  if (c->gone || (!c->rows && c->err)) {
    lua_pushnil(L);
    lua_pushstring(L, c->gone ? "the transaction of the statement was rolled back" : c->err);
    if (c->st)
      sqlite3_finalize(c->st);
    c->st = NULL;
    c->gone = 0;
    dsq_droprows(c);
    return 2;
  }
  if (!c->st && !c->rows) {
    lua_pushnil(L);
    return 1;
  }
  Acct *sa = curA;
  curA = c->a;
  memhit = NULL;
  lua_State *sv = dsq_curL;
  dsq_curL = L;
  dsq_openerr[0] = autherr[0] = 0;
  Row *r = c->rows; // (these come first: the statement is behind them)
  int rc = r || c->unread ? SQLITE_ROW : dsq_step(L, c->d, c->st, &c->sp);
  dsq_curL = sv;
  if (!r)
    c->unread = 0;
  if (rc == SQLITE_ROW && !c->linked && !sqlite3_stmt_readonly(c->st)) {
    c->linked = c->tx = 1;
    c->next = c->d->half;
    c->d->half = c;
  }
  long long held = 0;
  int pr = rc == SQLITE_ROW ? pushrow(L, c->st, r, c->ncol, &held, c->a != NULL) : 0;
  // step(true): also a string with 'b' at each column that holds a blob ('.' elsewhere), for the table cursor
  if (pr > 0 && lua_toboolean(L, 2)) {
    luaL_Buffer b;
    luaL_buffinit(L, &b);
    for (int k = 0; k < c->ncol; k++)
      luaL_addchar(&b, coltype(c->st, r, k) == SQLITE_BLOB ? 'b' : '.');
    luaL_pushresult(&b);
    if (r)
      dsq_droprow(c);
    curA = sa;
    return 2;
  }
  if (r)
    dsq_droprow(c);
  if (pr > 0) {
    curA = sa;
    return 1;
  }
  if (rc == SQLITE_ROW)
    dsq_droprows(c);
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
    c->changes = sqlite3_changes(db);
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
// cursor:changes() -> the rows the statement has inserted, updated or deleted, once it has given its last row: another
// statement may have run since
static int l_changes(lua_State *L) {
  Cur *c = cursor(L, 1);
  lua_pushinteger(L, c ? c->changes : 0);
  return 1;
}
// cursor:readonly() -> the statement does not write the database (sqlite3_stmt_readonly): nu's query db opens read-only
// for it
static int l_readonly(lua_State *L) {
  Cur *c = cursor(L, 1);
  lua_pushboolean(L, c && c->st && sqlite3_stmt_readonly(c->st));
  return 1;
}
static int l_curclose(lua_State *L) {
  Cur *c = cursor(L, 1);
  if (c && c->busy)
    return luaL_error(L, "the statement is running: one of its own callbacks cannot close it");
  if (c)
    retire(L, c, 0);
  return 0;
}
// (a busy cursor is on the stack of the step that runs it, so it is never collected)
static int l_curgc(lua_State *L) {
  Cur **p = luaL_checkudata(L, 1, MTC), *c = *p;
  *p = NULL;
  if (c)
    retire(L, c, 1);
  return 0;
}

// the table sink (lib/rt/tsrc.lua, toSqlite): one statement prepared once and run once a row.
// db:prepare(sql) -> stmt | nil, message ; stmt:run(values, n, blobs) -> true | nil, message: binds values[1 .. n]
// (nil, Boolean, integer, float, text; blobs: a string with 'b' where the value is bound as a blob), steps to the end
// and resets ; stmt:close(). A stmt is a cursor that keeps its database alive
static int prepbody(lua_State *L) {
  Db *d = opened(L, 1);
  size_t len;
  const char *sql = luaL_checklstring(L, 2, &len);
  const char *tail = NULL;
  if (memchr(sql, 0, len)) {
    lua_pushnil(L);
    lua_pushstring(L, "the SQL text holds a NUL byte");
    return 2;
  }
  // the cursor first: once the statement is made it is the cursor's, and its __gc finalizes it
  curA = d->a;
  memhit = NULL;
  Cur *c = newcur(L, d, 1);
  dsq_openerr[0] = autherr[0] = 0;
  if (!ready(L, d)) {
    lua_pushnil(L);
    pushwhy(L, d->db);
    return 2;
  }
  int rc = prep(L, d, sql, (int)len, SQLITE_PREPARE_PERSISTENT, &c->st, &tail);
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
  Cur *c = cursor(L, 1);
  luaL_checktype(L, 2, LUA_TTABLE);
  lua_Integer n = luaL_checkinteger(L, 3);
  size_t nb = 0;
  const char *bl = luaL_optlstring(L, 4, "", &nb);
  if (!c || c->closed || !c->st) {
    lua_pushnil(L);
    lua_pushstring(L, "the statement is closed");
    return 2;
  }
  if (n != sqlite3_bind_parameter_count(c->st)) {
    lua_pushnil(L);
    lua_pushfstring(L, "run: %d values for %d parameters", (int)n, sqlite3_bind_parameter_count(c->st));
    return 2;
  }
  Acct *sa = curA;
  curA = c->a;
  memhit = NULL;
  lua_State *sv = dsq_curL;
  dsq_curL = L;
  dsq_openerr[0] = autherr[0] = 0;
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
      dsq_curL = sv;
      curA = sa;
      lua_pushnil(L);
      lua_pushfstring(L, "run: value %d: unsupported type", i);
      return 2;
    }
    lua_pop(L, 1);
  }
  if (rc == SQLITE_OK) {
    while ((rc = dsq_step(L, c->d, c->st, &c->sp)) == SQLITE_ROW) {
    }
  }
  dsq_curL = sv;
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
  if (!d->db)
    return 0;
  d->closing = 1;
  if (!d->driven) {
    d->driven++;
    undrive(L, d);
  }
  return 0;
}
// db:closed() -> it was closed, by close or by the collector
static int l_closed(lua_State *L) {
  Db *d = luaL_checkudata(L, 1, MT);
  lua_pushboolean(L, !d->db || d->closing);
  return 1;
}
static int l_busy(lua_State *L) {
  Db *d = opened(L, 1);
  notincb(L, d);
  lua_Integer ms = luaL_checkinteger(L, 2);
  d->busyms = ms < 0 ? 0 : ms > 3600000 ? 3600000 : (int)ms;
  return 0;
}
// hook(fn): fn(path, mode, ask, side) -> descriptor | nil, message; mode "r" or "+" (read and write, create), or "d":
// true when the file may be removed. ask: only the policy's answer; side: a journal or log, to be removed later
// true while a transaction is open on the connection (db.inTransaction, db.transaction { })
static int l_intx(lua_State *L) {
  Db *d = opened(L, 1);
  notincb(L, d);
  lua_pushboolean(L, d->lost || !sqlite3_get_autocommit(d->db));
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
                               {"close", l_close}, {"prepare", l_prepare}, {"closed", l_closed}, {NULL, NULL}};
  static const luaL_Reg mc[] = {
      {"step", l_step}, {"run", l_run}, {"close", l_curclose}, {"readonly", l_readonly},
      {"changes", l_changes}, {NULL, NULL}};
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
    lua_pushcfunction(L, l_curgc);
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
