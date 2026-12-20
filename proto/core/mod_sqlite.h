// mod_sqlite.h - what the two halves of Lua module "dsql" share: core/mod_sqlite.c (connections, statements, the VFS
// and the memory account) and core/mod_sqlite_cb.c (callbacks into Lua: SQL functions, aggregates, window functions,
// collations, the authorizer, the progress handler, the trace callback; and online backup). Private to them.
// SPDX-License-Identifier: MIT
#ifndef MOD_SQLITE_H
#define MOD_SQLITE_H
#include "lua.h"
#include "sqlite3.h"
#include "acct.h"
#define MT "dsql.db"
#define MTC "dsql.cursor"
#define CBT "dsql.cbt"
// lim: untrusted or under a policy; mem: the main database is in memory (:memory:); a: the memory account (lim) or
// NULL. The callbacks (core/mod_sqlite_cb.c): runL is the Lua state that drives the connection now (exec, a cursor's
// step or run, prepare, backup), set by dsq_enter for that call only; with no runL a callback does not run Lua. The
// connection's callback table is its user value, found from a callback through the registry's weak table CBT. incb:
// callbacks of this connection running now; while it is not 0 the connection refuses every call (it would re-enter
// SQLite under itself).
// prog: the progress handler's period asked for (0: none), progat the steps counted towards it; auth, trace: a Lua
// authorizer or trace callback is set
typedef struct {
  sqlite3 *db;
  int busyms, lim, mem;
  struct Acct *a;
  lua_State *runL;
  int incb, prog, progat, auth, trace;
} Db;
// d: the connection, kept alive by the cursor's user value; busy: a step or run of it is under way (sqguard), so one
// of its callbacks may not close it (SQLite would go on in a finalized statement)
typedef struct {
  sqlite3_stmt *st;
  int ncol, busy;
  struct Acct *a;
  Db *d;
} Cur;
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
void dsq_autherr(const char *msg);
void dsq_reauth(Db *d);
void dsq_progress(Db *d, int period);
// core/mod_sqlite_cb.c
int dsq_userauth(Db *d, int op, const char *a, const char *b, const char *c, const char *e);
int dsq_userprog(Db *d);
int dsq_haserr(lua_State *L, Db *d);
int dsq_reraise(lua_State *L, Db *d);
void dsq_cbopen(lua_State *L); // adds the methods to the table on top
#endif
