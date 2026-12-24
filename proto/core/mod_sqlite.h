// mod_sqlite.h - what the parts of Lua module "dsql" share: core/mod_sqlite.c (connections, statements and the memory
// account), core/mod_sqlite_run.c (the step of a statement), core/mod_sqlite_vfs.c (its files) and core/mod_sqlite_cb.c
// (callbacks into Lua: SQL functions, aggregates, window functions, collations, the authorizer, the progress handler,
// the trace callback; and online backup). Private to them.
// SPDX-License-Identifier: MIT
#ifndef MOD_SQLITE_H
#define MOD_SQLITE_H
#include "lua.h"
#include "sqlite3.h"
#include "acct.h"
#define MT "dsql.db"
#define MTC "dsql.cursor"
#define CBT "dsql.cbt"
#define HOOK "dsql.hook"
// lim: untrusted or under a policy; mem: the main database is in memory (:memory:); a: the memory account (lim) or
// NULL. The callbacks (core/mod_sqlite_cb.c): runL is the Lua state that drives the connection now (exec, a cursor's
// step or run, prepare, backup), set by dsq_enter for that call only; with no runL a callback does not run Lua. The
// connection's callback table is its user value, found from a callback through the registry's weak table CBT. incb:
// callbacks of this connection running now; while it is not 0 the connection refuses every call (it would re-enter
// SQLite under itself).
// prog: the progress handler's period asked for (0: none), progat the steps counted towards it; auth, trace: a Lua
// authorizer or trace callback is set. wal: the connection is in exclusive locking mode for a database in WAL mode;
// own: a statement of the module itself runs, which the script's callbacks do not see; capped: the caps of a restricted
// connection are set
// driven: a call drives the connection now. Whenever Lua runs in it (a callback, the VFS's question, an allocation), a
// finalizer may close the connection or its cursors, or the collector take a cursor away. None of that enters SQLite
// then: closing and dead (the cursors to end) wait until the call is over (core/mod_sqlite.c undrive), so what SQLite and
// the C code here work on stays. And the connection refuses every other call meanwhile (core/mod_sqlite.c dsq_check).
// colls: a collation of the script was set.
// What a failed callback leaves until the statement has ended (core/mod_sqlite_cb.c): kept: its error waits in the
// callback table; bad: a collation gave no answer, so what the statement did is undone; stop: the statement may be
// interrupted at once; ends: that error ends the script; sp: a savepoint of the module holds what was before the
// statement. nsp: the number of the last such savepoint. half: the cursors of statements that write and have rows left;
// lost: the script's transaction was rolled back and the script has not ended it (core/mod_sqlite_run.c)
typedef struct Cur Cur;
typedef struct {
  sqlite3 *db;
  int busyms, lim, mem;
  struct Acct *a;
  lua_State *runL;
  int incb, prog, progat, auth, trace, wal, own, capped;
  int driven, closing, colls, kept, bad, stop, ends, sp, nsp, lost;
  Cur *half, *dead;
} Db;
// A cursor: the script has a userdata with a pointer to it. d: the connection, kept alive by the userdata's user value;
// sp: the savepoint set before the statement, or 0; busy: a step or run of it is under way (sqguard), so one of its
// callbacks may not close it. closed: by the script; dropped: the userdata is gone, so the cursor is freed when it has
// ended; queued, later: in Db.dead. rows .. last: rows read into memory; unread: the row the statement is at comes after them;
// err: what failed after them; changes: the rows changed, when it has ended; next, linked: in Db.half; tx: what
// it changed is not committed yet; gone: its transaction was lost
typedef struct Row {
  struct Row *next;
  sqlite3_value *v[];
} Row;
struct Cur {
  sqlite3_stmt *st;
  int ncol, busy, sp, unread, changes, linked, tx, gone, closed, dropped, queued;
  struct Acct *a;
  Db *d;
  Row *rows, *last;
  char *err;
  Cur *next, *later;
};
// the state of a call that drives a connection (runL, the VFS's Lua state, the memory account), saved by dsq_enter
// and put back by dsq_leave
typedef struct {
  lua_State *L, *curl;
  Acct *a;
} DsqSave;
// core/mod_sqlite.c
Db *dsq_check(lua_State *L, int i);
void dsq_enter(lua_State *L, Db *d, DsqSave *s);
void dsq_leave(Db *d, DsqSave *s);
void dsq_pushwhy(lua_State *L, sqlite3 *db);
void dsq_pushwal(lua_State *L, const char *msg);
void dsq_autherr(const char *msg);
void dsq_reauth(Db *d);
void dsq_progress(Db *d, int period);
int dsq_ready(lua_State *L, Db *d);
int dsq_ownexec(Db *d, const char *sql, int wait);
int dsq_step0(lua_State *L, Db *d, sqlite3_stmt *st);
// core/mod_sqlite_run.c
int dsq_nocommit(void *d);
int dsq_step(lua_State *L, Db *d, sqlite3_stmt *st, int *sp);
void dsq_release(Db *d, int *sp);
void dsq_unlink(Cur *c);
void dsq_droprow(Cur *c);
void dsq_droprows(Cur *c);
// core/mod_sqlite_vfs.c
extern _Thread_local lua_State *dsq_curL;   // the Lua state of the strand that calls SQLite now
extern _Thread_local char dsq_openerr[256]; // why the last open or removal failed, for the message
enum { WAL_NO, WAL_YES, WAL_READONLY };
int dsq_walstate(sqlite3 *db);
int dsq_locked(sqlite3 *db);
void dsq_vfs(void);
// core/mod_sqlite_cb.c
int dsq_userauth(Db *d, int op, const char *a, const char *b, const char *c, const char *e);
int dsq_userprog(Db *d);
int dsq_reraise(lua_State *L, Db *d);
void dsq_cbopen(lua_State *L); // adds the methods to the table on top
#endif
