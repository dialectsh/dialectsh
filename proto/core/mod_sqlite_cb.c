// mod_sqlite_cb.c - Lua module `dsql`, its second half: SQLite calls back into Lua, and online backup.
// SPDX-License-Identifier: MIT
// db:func(name, nargs, fn[, deterministic[, types]]) -> true | nil, message: a SQL function; fn(...) -> value[, "b"]
// db:aggregate(name, nargs, step, final[, value, inverse[, deterministic[, types]]]): an aggregate, a window function
//   when value and inverse are given. step(state, ...) -> state (nil the first time in each group), inverse alike;
//   final(state), value(state) -> value[, "b"]
// db:collation(name, fn): fn(a, b) -> integer below, at or above 0
// db:authorizer(fn): fn(action, a, b, c, d) -> 0 (SQLITE_OK), 1 (SQLITE_DENY) or 2 (SQLITE_IGNORE); it runs after the
//   built-in checks (core/mod_sqlite.c auth), so it may refuse more, never less
// db:progress(n, fn): fn() about every n virtual machine steps; a true value interrupts the statement
// db:trace(fn): fn(sql, expanded) as each statement starts (sqlite3_trace_v2, SQLITE_TRACE_STMT)
// db:backup(target[, pages[, fn[, name[, sleepms]]]]) -> true | nil, message: copies database name (main) of db over
//   target's main database, pages at a time (all of it when pages < 1), fn(status, remaining, pagecount) after each step
// A nil fn removes what the name had. With types true a function's (or step's, inverse's) first argument is a string
// with a letter for each SQL argument: i integer, f float, t text, b blob, n null (text and blob are both Lua strings).
// A result's second value "b" makes a string a blob.
// The design (spec/16 §6.7 "Callbacks"):
// - A callback runs Lua only inside a call of this module that drives its connection (exec, a cursor's step or run,
//   prepare: Db.runL), on that state, the strand that owns the connection; elsewhere (an aggregate cut short when its
//   statement is finalized, maybe by the collector) it runs nothing.
// - Every Lua call is protected, the pushes too (memory), so no Lua error crosses SQLite's frames. A function's error
//   that is a string becomes the statement's SQLite error (sqlite3_result_error), message kept. Any other error value
//   (a thrown value of the script, a signal, an interrupt), and every error of the other callbacks, is kept in the
//   callback table (field err) while SQLite fails the statement (an error result, SQLITE_DENY, an interrupt), and the
//   call that drove the connection raises it as it was once SQLite has returned and the statement is cleaned up
//   (dsq_reraise): a signal or a cancellation inside a callback ends the strand as it would anywhere else. Until then
//   no other callback of the connection runs Lua (Db.kept). A collation cannot fail in SQLite: once one has, the
//   statement compares bytes, may be interrupted, and what it did is undone (Db.bad, core/mod_sqlite_run.c).
// - The Lua values live in the connection's callback table (its user value; CBT maps the connection to it weakly), so
//   they live as long as the connection and are collected with it, also when a function refers to its own connection.
//   SQLite keeps only a Cb, the table's key, freed by SQLite itself (xDestroy) when the name is replaced or the
//   connection closes. close() forgets the authorizer, progress handler and trace.
// - While a callback runs, its connection refuses every call (Db.incb, core/mod_sqlite.c): a callback may use another
//   connection, not its own.
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include "lua.h"
#include "lauxlib.h"
#include "sqlite3.h"
#include "mod_sqlite.h"
int vp_pending_sig(void);
void vp_checkint(lua_State *L);

// SQLite's pApp: the connection and the entry's key in the callback table ("f<nargs>:<name>", "c:<name>")
typedef struct {
  Db *d;
  char key[];
} Cb;
static void cbfree(void *p) {
  free(p);
}
enum { K_FUNC, K_STEP, K_FINAL, K_VALUE, K_INVERSE, K_COLL, K_AUTH, K_PROG, K_TRACE };
// the slot of each kind's function in its entry: step, final, value, inverse (a function's own is 1)
static const int SLOT[] = {1, 1, 2, 3, 4, 1, 1, 1, 1};
// one callback: what SQLite gave, and what goes back (ret)
typedef struct {
  Db *d;
  const char *key;
  int kind, argc, op, ret, failed, fresh;
  sqlite3_context *ctx;
  sqlite3_value **argv;
  int *agg; // the group's aggregate context (step, inverse: made; final, value: NULL when no row came)
  const char *s[4];
  int n[2];
} Call;

// the connection's callback table, pushed -> its index, or 0 (nothing pushed) once the connection is gone
static int pusht(lua_State *L, Db *d) {
  lua_getfield(L, LUA_REGISTRYINDEX, CBT);
  if (lua_rawgetp(L, -1, d) != LUA_TTABLE) {
    lua_pop(L, 2);
    return 0;
  }
  lua_remove(L, -2);
  return lua_gettop(L);
}
// raises the error a callback kept (after SQLite returned and the statement was cleaned up); 0 when there is none
int dsq_reraise(lua_State *L, Db *d) {
  luaL_checkstack(L, 3, NULL);
  int bad = d->bad, kept = d->kept;
  // (a statement of a closed connection cannot be undone: nothing of it is ever committed)
  d->kept = d->stop = d->ends = 0;
  if (d->db)
    d->bad = 0;
  // a collation that could not run: no memory or stack, or the connection is closed
  if (bad && !kept)
    return luaL_error(L, d->db ? "not enough memory" : "the database is closed");
  int t = kept ? pusht(L, d) : 0;
  if (!t)
    return 0;
  if (lua_getfield(L, t, "err") == LUA_TNIL) {
    lua_pop(L, 2);
    return 0;
  }
  lua_pushnil(L);
  lua_setfield(L, t, "err");
  return lua_error(L);
}

static void pushvalue(lua_State *L, sqlite3_value *v) {
  switch (sqlite3_value_type(v)) {
  case SQLITE_INTEGER:
    lua_pushinteger(L, sqlite3_value_int64(v));
    return;
  case SQLITE_FLOAT:
    lua_pushnumber(L, sqlite3_value_double(v));
    return;
  case SQLITE_NULL:
    lua_pushnil(L);
    return;
  case SQLITE_TEXT: {
    const unsigned char *p = sqlite3_value_text(v);
    int n = sqlite3_value_bytes(v);
    if (!p && n)
      luaL_error(L, "out of memory");
    lua_pushlstring(L, p ? (const char *)p : "", (size_t)n);
    return;
  }
  default: {
    const void *p = sqlite3_value_blob(v);
    int n = sqlite3_value_bytes(v);
    if (!p && n)
      luaL_error(L, "out of memory");
    lua_pushlstring(L, p ? p : "", (size_t)n);
  }
  }
}
static void pushtypes(lua_State *L, Call *c) {
  static const char k[] = "?iftbn";
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  for (int i = 0; i < c->argc; i++)
    luaL_addchar(&b, k[sqlite3_value_type(c->argv[i])]);
  luaL_pushresult(&b);
}
// the value at i (and its kind at i + 1) as the function's result
static void result(lua_State *L, sqlite3_context *ctx, int i) {
  switch (lua_type(L, i)) {
  case LUA_TNIL:
    sqlite3_result_null(ctx);
    return;
  case LUA_TBOOLEAN:
    sqlite3_result_int(ctx, lua_toboolean(L, i));
    return;
  case LUA_TNUMBER:
    if (lua_isinteger(L, i))
      sqlite3_result_int64(ctx, lua_tointeger(L, i));
    else
      sqlite3_result_double(ctx, lua_tonumber(L, i));
    return;
  case LUA_TSTRING: {
    size_t n;
    const char *s = lua_tolstring(L, i, &n);
    const char *k = lua_tostring(L, i + 1);
    if (k && !strcmp(k, "b"))
      sqlite3_result_blob64(ctx, s, n, SQLITE_TRANSIENT);
    else
      sqlite3_result_text64(ctx, s, n, SQLITE_TRANSIENT, SQLITE_UTF8);
    return;
  }
  default: {
    char m[160];
    snprintf(m, sizeof m, "a SQL function returned a %s; it may return nil, a Boolean, a number or a string",
             luaL_typename(L, i));
    sqlite3_result_error(ctx, m, -1);
  }
  }
}
static int isfunc(int kind) {
  return kind <= K_INVERSE;
}
// the callback failed with the error on top: a function's string error is its SQLite error; anything else is kept
// (the first one) for dsq_reraise
static void failed(lua_State *L, Call *c, int t) {
  c->failed = 1;
  if (isfunc(c->kind)) {
    size_t n;
    const char *s = lua_type(L, -1) == LUA_TSTRING ? lua_tolstring(L, -1, &n) : NULL;
    sqlite3_result_error(c->ctx, s ? s : "a SQL function raised an error", s ? (int)n : -1);
    if (s)
      return;
  }
  if (lua_getfield(L, t, "err") == LUA_TNIL) {
    lua_pop(L, 1);
    // exit, a signal's default, a cancelled task: the runtime's own errors, which a script does not catch
    if (lua_type(L, -1) == LUA_TTABLE) {
      lua_pushliteral(L, "k");
      lua_rawget(L, -2);
      const char *k = lua_type(L, -1) == LUA_TSTRING ? lua_tostring(L, -1) : "";
      c->d->ends = !strcmp(k, "exit") || !strcmp(k, "sig") || !strcmp(k, "cancel");
      lua_pop(L, 1);
    }
    lua_setfield(L, t, "err");
    c->d->kept = 1;
    return;
  }
  lua_pop(L, 1);
}
// the arguments of the call; -> how many
static int pushargs(lua_State *L, Call *c, int types, int t) {
  int n = 0;
  if (c->kind >= K_STEP && c->kind <= K_INVERSE) {
    if (c->agg && !c->fresh)
      lua_rawgetp(L, t, c->agg);
    else
      lua_pushnil(L);
    n++;
    // a final takes the group's state: the table forgets it
    if (c->kind == K_FINAL && c->agg) {
      lua_pushnil(L);
      lua_rawsetp(L, t, c->agg);
    }
  }
  if (c->kind == K_FUNC || c->kind == K_STEP || c->kind == K_INVERSE) {
    luaL_checkstack(L, c->argc + 2, "too many arguments");
    if (types) {
      pushtypes(L, c);
      n++;
    }
    for (int i = 0; i < c->argc; i++)
      pushvalue(L, c->argv[i]);
    return n + c->argc;
  }
  if (c->kind == K_COLL) {
    lua_pushlstring(L, c->s[0], (size_t)c->n[0]);
    lua_pushlstring(L, c->s[1], (size_t)c->n[1]);
    return 2;
  }
  if (c->kind == K_AUTH) {
    lua_pushinteger(L, c->op);
    for (int i = 0; i < 4; i++)
      if (c->s[i])
        lua_pushstring(L, c->s[i]);
      else
        lua_pushnil(L);
    return 5;
  }
  if (c->kind == K_TRACE) {
    lua_pushstring(L, c->s[0]);
    if (c->s[1])
      lua_pushstring(L, c->s[1]);
    else
      lua_pushnil(L);
    return 2;
  }
  return n;
}
// what the function gave back, at the top (two values)
static void took(lua_State *L, Call *c, int t) {
  switch (c->kind) {
  case K_FUNC:
  case K_FINAL:
  case K_VALUE:
    result(L, c->ctx, -2);
    return;
  case K_STEP:
  case K_INVERSE:
    lua_pushvalue(L, -2);
    lua_rawsetp(L, t, c->agg);
    return;
  case K_COLL: {
    int ok;
    lua_Number v = lua_tonumberx(L, -2, &ok);
    c->ret = !ok || v == 0 ? 0 : v < 0 ? -1 : 1;
    return;
  }
  case K_AUTH: {
    int ok;
    lua_Integer v = lua_tointegerx(L, -2, &ok);
    // a refusal keeps SQLite's own message ("access to t.c is prohibited" for a column, else "not authorized")
    c->ret = ok && (v == SQLITE_OK || v == SQLITE_IGNORE) ? (int)v : SQLITE_DENY;
    return;
  }
  case K_PROG:
    c->ret = lua_toboolean(L, -2);
    return;
  }
}
// the protected part of a callback: arg 1 the Call
static int body(lua_State *L) {
  Call *c = lua_touserdata(L, 1);
  int t = pusht(L, c->d);
  if (!t)
    return luaL_error(L, "the database is closed");
  if (lua_getfield(L, t, c->key) != LUA_TTABLE)
    return luaL_error(L, "the callback was removed");
  int types = lua_getfield(L, -1, "t") == LUA_TBOOLEAN && lua_toboolean(L, -1);
  lua_pop(L, 1);
  lua_rawgeti(L, -1, SLOT[c->kind]);
  if (lua_type(L, -1) != LUA_TFUNCTION)
    return luaL_error(L, "the callback was removed");
  int n = pushargs(L, c, types, t);
  if (lua_pcall(L, n, 2, 0) != LUA_OK) {
    failed(L, c, t);
    return 0;
  }
  took(L, c, t);
  return 0;
}
// runs the callback on the state that drives its connection -> 0, or -1 when no Lua runs now (no such call), -2 when
// the protected call itself failed (memory, an error in an error handler), -3 when the statement has failed: the
// connection is closed, or another callback's error waits
static int run(Call *c) {
  Db *d = c->d;
  lua_State *L = d->runL;
  if (!L)
    return -1;
  if (!d->db || d->kept || d->bad) {
    if (isfunc(c->kind))
      sqlite3_result_error(c->ctx, d->db ? "a callback of the statement failed" : "the database is closed", -1);
    return -3;
  }
  if (!lua_checkstack(L, LUA_MINSTACK + 8))
    return -2;
  int top = lua_gettop(L);
  d->incb++;
  lua_pushcfunction(L, body);
  lua_pushlightuserdata(L, c);
  int e = lua_pcall(L, 1, 0, 0);
  d->incb--;
  if (e != LUA_OK && isfunc(c->kind)) {
    const char *m = lua_tostring(L, -1);
    sqlite3_result_error(c->ctx, m ? m : "a SQL function failed", -1);
  }
  lua_settop(L, top);
  return e == LUA_OK ? 0 : -2;
}

// SQLite's side --------------------------------------------------------------------------------
static void nolua(sqlite3_context *ctx) {
  sqlite3_result_error(ctx, "a SQL function of dialectsh was called outside a call that can run it", -1);
}
static void xfunc(sqlite3_context *ctx, int argc, sqlite3_value **argv) {
  Cb *cb = sqlite3_user_data(ctx);
  Call c = {.d = cb->d, .key = cb->key, .kind = K_FUNC, .argc = argc, .ctx = ctx, .argv = argv};
  if (run(&c) == -1)
    nolua(ctx);
}
// step and inverse: the group's context is made at its first step (zeroed by SQLite: fresh, so a state left by a
// group that was cut short at the same address is not taken over)
static void xagg(sqlite3_context *ctx, int argc, sqlite3_value **argv, int kind) {
  Cb *cb = sqlite3_user_data(ctx);
  int *a = sqlite3_aggregate_context(ctx, (int)sizeof(int));
  if (!a) {
    sqlite3_result_error_nomem(ctx);
    return;
  }
  Call c = {.d = cb->d, .key = cb->key, .kind = kind, .argc = argc, .ctx = ctx, .argv = argv, .agg = a, .fresh = !*a};
  *a = 1;
  if (run(&c) == -1)
    nolua(ctx);
}
static void xstep(sqlite3_context *ctx, int argc, sqlite3_value **argv) {
  xagg(ctx, argc, argv, K_STEP);
}
static void xinverse(sqlite3_context *ctx, int argc, sqlite3_value **argv) {
  xagg(ctx, argc, argv, K_INVERSE);
}
// final and value: no context when no row came (the state is then nil)
static void xend(sqlite3_context *ctx, int kind) {
  Cb *cb = sqlite3_user_data(ctx);
  Call c = {.d = cb->d, .key = cb->key, .kind = kind, .ctx = ctx, .agg = sqlite3_aggregate_context(ctx, 0)};
  if (run(&c) == -1 && kind == K_VALUE)
    nolua(ctx);
}
static void xfinal(sqlite3_context *ctx) {
  xend(ctx, K_FINAL);
}
static void xvalue(sqlite3_context *ctx) {
  xend(ctx, K_VALUE);
}
// A collation that has failed answers by the bytes from then on: an order as good as any for a statement that is given
// up, and never "equal" for two values that differ
static int xcoll(void *u, int n1, const void *s1, int n2, const void *s2) {
  Cb *cb = u;
  if (!cb->d->bad) {
    Call c = {.d = cb->d, .key = cb->key, .kind = K_COLL, .s = {s1, s2}, .n = {n1, n2}};
    if (!run(&c) && !c.failed)
      return c.ret;
    cb->d->bad = 1;
  }
  int n = n1 < n2 ? n1 : n2, r = n ? memcmp(s1, s2, (size_t)n) : 0;
  return r ? r : (n1 > n2) - (n1 < n2);
}
// no Lua now, or a failure: refused
int dsq_userauth(Db *d, int op, const char *a, const char *b, const char *c, const char *e) {
  Call k = {.d = d, .key = "auth", .kind = K_AUTH, .op = op, .s = {a, b, c, e}};
  if (run(&k) || k.failed) {
    dsq_autherr("not authorized: the authorizer failed");
    return SQLITE_DENY;
  }
  return k.ret;
}
// called each 1000 steps, or each prog when that is fewer (dsq_progress)
int dsq_userprog(Db *d) {
  if (d->prog > 1000) {
    d->progat += 1000;
    if (d->progat < d->prog)
      return 0;
    d->progat = 0;
  }
  Call k = {.d = d, .key = "prog", .kind = K_PROG};
  int r = run(&k);
  if (r == -1 || r == -3)
    return 0;
  return r || k.failed || k.ret;
}
static int xtrace(unsigned type, void *u, void *p, void *x) {
  Db *d = u;
  if (type != SQLITE_TRACE_STMT || d->own)
    return 0;
  char *ex = sqlite3_expanded_sql(p);
  Call k = {.d = d, .key = "trace", .kind = K_TRACE, .s = {x, ex}};
  run(&k);
  sqlite3_free(ex);
  // SQLite cannot be told: a statement that writes takes effect all the same, one that only reads is interrupted
  if (k.failed && sqlite3_stmt_readonly(p))
    d->stop = 1;
  return 0;
}

// the Lua side --------------------------------------------------------------------------------
// the key of name: prefix, then the name in lower case (SQLite folds ASCII letters only)
static const char *mkkey(lua_State *L, int i, char *buf, size_t sz, const char *pre) {
  size_t n;
  const char *name = luaL_checklstring(L, i, &n);
  if (!n || n > 255 || memchr(name, 0, n))
    luaL_error(L, "a SQL name is 1 to 255 bytes, without a NUL byte");
  int k = snprintf(buf, sz, "%s", pre);
  for (size_t j = 0; j < n && (size_t)k + 1 < sz; j++)
    buf[k++] = name[j] >= 'A' && name[j] <= 'Z' ? (char)(name[j] + 32) : name[j];
  buf[k] = 0;
  return name;
}
static Cb *mkcb(lua_State *L, Db *d, const char *key) {
  Cb *cb = malloc(sizeof *cb + strlen(key) + 1);
  if (!cb)
    luaL_error(L, "out of memory");
  cb->d = d;
  strcpy(cb->key, key);
  return cb;
}
// the entry of key: a table of the functions at idx[0 .. n-1] (idx[0] nil: none), t = types. The old one stays
// pushed, to be put back when SQLite refuses the new one -> the callback table's index
static int setentry(lua_State *L, Db *d, const char *key, const int *idx, int n, int types) {
  int t = pusht(L, d);
  if (!t)
    luaL_error(L, "the database is closed");
  lua_getfield(L, t, key);
  if (lua_isnoneornil(L, idx[0]))
    lua_pushnil(L);
  else {
    lua_createtable(L, n, 1);
    for (int i = 0; i < n; i++) {
      lua_pushvalue(L, idx[i]);
      lua_rawseti(L, -2, i + 1);
    }
    lua_pushboolean(L, types);
    lua_setfield(L, -2, "t");
  }
  lua_setfield(L, t, key);
  return t;
}
// SQLite's answer rc: true, or the old entry put back and nil, message
static int answer(lua_State *L, Db *d, int rc, int t, const char *key) {
  if (rc == SQLITE_OK) {
    lua_pushboolean(L, 1);
    return 1;
  }
  lua_pushvalue(L, t + 1);
  lua_setfield(L, t, key);
  lua_pushnil(L);
  if (d->db)
    dsq_pushwhy(L, d->db);
  else
    lua_pushstring(L, "the database is closed");
  return 2;
}
// A finalizer may have closed the connection since dsq_check, if Lua has allocated memory: checked again, right before
// SQLite is called
static void alive(lua_State *L, Db *d, Cb *cb) {
  if (d->db)
    return;
  free(cb);
  luaL_error(L, "the database is closed");
}
static void optfn(lua_State *L, int i) {
  if (!lua_isnoneornil(L, i))
    luaL_checktype(L, i, LUA_TFUNCTION);
}
static int nargs(lua_State *L, int i) {
  lua_Integer n = luaL_checkinteger(L, i);
  luaL_argcheck(L, n >= -1 && n <= 127, i, "the number of arguments is -1 (any) to 127");
  return (int)n;
}
// db:func(name, nargs, fn[, deterministic[, types]])
static int l_func(lua_State *L) {
  Db *d = dsq_check(L, 1);
  lua_settop(L, 6);
  char key[300];
  int na = nargs(L, 3);
  char pre[16];
  snprintf(pre, sizeof pre, "f%d:", na);
  const char *name = mkkey(L, 2, key, sizeof key, pre);
  optfn(L, 4);
  int fl = SQLITE_UTF8 | (lua_toboolean(L, 5) ? SQLITE_DETERMINISTIC : 0), idx[1] = {4};
  Cb *cb = lua_isnoneornil(L, 4) ? NULL : mkcb(L, d, key);
  int t = setentry(L, d, key, idx, 1, lua_toboolean(L, 6));
  alive(L, d, cb);
  DsqSave s;
  dsq_enter(L, d, &s);
  int rc = sqlite3_create_function_v2(d->db, name, na, fl, cb, cb ? xfunc : NULL, NULL, NULL, cb ? cbfree : NULL);
  dsq_leave(d, &s);
  return answer(L, d, rc, t, key);
}
// db:aggregate(name, nargs, step, final[, value, inverse[, deterministic[, types]]])
static int l_aggregate(lua_State *L) {
  Db *d = dsq_check(L, 1);
  lua_settop(L, 9);
  char key[300], pre[16];
  int na = nargs(L, 3);
  snprintf(pre, sizeof pre, "f%d:", na);
  const char *name = mkkey(L, 2, key, sizeof key, pre);
  for (int i = 3; i <= 6; i++)
    optfn(L, i + 1);
  int on = !lua_isnoneornil(L, 4), win = !lua_isnoneornil(L, 6) && !lua_isnoneornil(L, 7);
  if (on && lua_isnoneornil(L, 5))
    return luaL_error(L, "an aggregate needs a final function");
  if (!lua_isnoneornil(L, 6) != !lua_isnoneornil(L, 7))
    return luaL_error(L, "a window function needs both value and inverse");
  // (SQLite would call step with no Cb: a window function is removed by a nil step alone)
  if (win && !on)
    return luaL_error(L, "a window function needs step and final");
  int fl = SQLITE_UTF8 | (lua_toboolean(L, 8) ? SQLITE_DETERMINISTIC : 0), idx[4] = {4, 5, 6, 7};
  Cb *cb = on ? mkcb(L, d, key) : NULL;
  int t = setentry(L, d, key, idx, win ? 4 : 2, lua_toboolean(L, 9));
  alive(L, d, cb);
  DsqSave s;
  dsq_enter(L, d, &s);
  int rc;
  if (win)
    rc = sqlite3_create_window_function(d->db, name, na, fl, cb, xstep, xfinal, xvalue, xinverse, cbfree);
  else if (on)
    rc = sqlite3_create_function_v2(d->db, name, na, fl, cb, NULL, xstep, xfinal, cbfree);
  else
    rc = sqlite3_create_function_v2(d->db, name, na, fl, NULL, NULL, NULL, NULL, NULL);
  dsq_leave(d, &s);
  return answer(L, d, rc, t, key);
}
// db:collation(name, fn)
static int l_collation(lua_State *L) {
  Db *d = dsq_check(L, 1);
  lua_settop(L, 3);
  char key[300];
  const char *name = mkkey(L, 2, key, sizeof key, "c:");
  optfn(L, 3);
  int idx[1] = {3};
  Cb *cb = lua_isnoneornil(L, 3) ? NULL : mkcb(L, d, key);
  int t = setentry(L, d, key, idx, 1, 0);
  alive(L, d, cb);
  d->colls |= cb != NULL;
  DsqSave s;
  dsq_enter(L, d, &s);
  int rc = sqlite3_create_collation_v2(d->db, name, SQLITE_UTF8, cb, cb ? xcoll : NULL, cb ? cbfree : NULL);
  dsq_leave(d, &s);
  return answer(L, d, rc, t, key);
}
// db:authorizer(fn): every statement is prepared again, so the new authorizer sees them all
static int l_authorizer(lua_State *L) {
  Db *d = dsq_check(L, 1);
  lua_settop(L, 2);
  optfn(L, 2);
  int idx[1] = {2};
  setentry(L, d, "auth", idx, 1, 0);
  alive(L, d, NULL);
  d->auth = !lua_isnoneornil(L, 2);
  DsqSave s;
  dsq_enter(L, d, &s);
  dsq_reauth(d);
  dsq_leave(d, &s);
  lua_pushboolean(L, 1);
  return 1;
}
// db:progress(n, fn): the handler keeps stopping at Ctrl-C; its period is n when that is under 1000
static int l_progress(lua_State *L) {
  Db *d = dsq_check(L, 1);
  lua_settop(L, 3);
  lua_Integer n = luaL_checkinteger(L, 2);
  optfn(L, 3);
  int on = n > 0 && !lua_isnoneornil(L, 3), idx[1] = {3};
  if (!on) {
    lua_pushnil(L);
    lua_replace(L, 3);
  }
  setentry(L, d, "prog", idx, 1, 0);
  alive(L, d, NULL);
  d->prog = on ? (n > 0x7fffffff ? 0x7fffffff : (int)n) : 0;
  d->progat = 0;
  dsq_progress(d, on && n < 1000 ? (int)n : 1000);
  lua_pushboolean(L, 1);
  return 1;
}
// db:trace(fn)
static int l_trace(lua_State *L) {
  Db *d = dsq_check(L, 1);
  lua_settop(L, 2);
  optfn(L, 2);
  int idx[1] = {2};
  setentry(L, d, "trace", idx, 1, 0);
  alive(L, d, NULL);
  d->trace = !lua_isnoneornil(L, 2);
  sqlite3_trace_v2(d->db, d->trace ? SQLITE_TRACE_STMT : 0, d->trace ? xtrace : NULL, d);
  lua_pushboolean(L, 1);
  return 1;
}

// backup's progress function, protected; both connections refuse calls meanwhile (the target must not be used while
// the copy runs, and the source must not be closed)
static int progbody(lua_State *L) {
  lua_call(L, 3, 0);
  return 0;
}
static int backprog(lua_State *L, Db *src, Db *dst, int rc, sqlite3_backup *b) {
  lua_pushcfunction(L, progbody);
  lua_pushvalue(L, 4);
  lua_pushinteger(L, rc);
  lua_pushinteger(L, sqlite3_backup_remaining(b));
  lua_pushinteger(L, sqlite3_backup_pagecount(b));
  src->incb++;
  dst->incb++;
  int e = lua_pcall(L, 4, 0, 0);
  src->incb--;
  dst->incb--;
  return e;
}
// db:backup(target[, pages[, fn[, name[, sleepms]]]]) -> true | nil, message; a Lua error of fn or a signal ends the
// copy (finished, the target as SQLite leaves it) and goes on. A database that another connection has locked is tried
// again until it is free, as in CPython: a transaction ends some time. What does not end by itself is an error: a
// transaction of the source connection, which can do nothing else meanwhile, and the lock of WAL mode, which lasts as
// long as its connection.
static int l_backup(lua_State *L) {
  Db *src = dsq_check(L, 1), *dst = dsq_check(L, 2);
  lua_settop(L, 6);
  lua_Integer pages = luaL_optinteger(L, 3, -1), ms = luaL_optinteger(L, 6, 250);
  optfn(L, 4);
  const char *name = luaL_optstring(L, 5, "main");
  if (src == dst)
    return luaL_error(L, "a database cannot be copied onto itself");
  alive(L, src, NULL);
  alive(L, dst, NULL);
  // a transaction that has read or written the target would make every step busy (a deferred BEGIN alone is fine)
  int used = dst->lost || sqlite3_txn_state(dst->db, "main") != SQLITE_TXN_NONE;
  if (used || sqlite3_txn_state(src->db, name) == SQLITE_TXN_WRITE) {
    lua_pushnil(L);
    lua_pushstring(L, used ? "target is in transaction" : "source is in transaction");
    return 2;
  }
  int step = pages < 1 || pages > 0x7fffffff ? -1 : (int)pages, sleep = ms < 0 ? 0 : ms > 60000 ? 60000 : (int)ms;
  DsqSave s, s2;
  dsq_enter(L, src, &s2);
  dsq_enter(L, dst, &s);
  dsq_ready(L, src); // a refusal shows again in the steps below
  dsq_ready(L, dst);
  sqlite3_backup *b = sqlite3_backup_init(dst->db, "main", src->db, name);
  int rc = b ? SQLITE_OK : sqlite3_errcode(dst->db), e = LUA_OK, sig = 0, tried = 0, wal = 0;
  int ms1 = src->busyms, ms2 = dst->busyms;
  while (b && (rc == SQLITE_OK || rc == SQLITE_BUSY || rc == SQLITE_LOCKED)) {
    // the first time without waiting: a connection the script has dropped may hold the lock until it is collected
    if (!tried)
      src->busyms = dst->busyms = 0;
    rc = sqlite3_backup_step(b, step);
    src->busyms = ms1;
    dst->busyms = ms2;
    if (rc == SQLITE_BUSY && !tried) {
      tried = 1;
      lua_gc(L, LUA_GCCOLLECT);
      continue;
    }
    if (!lua_isnil(L, 4) && (e = backprog(L, src, dst, rc, b)) != LUA_OK)
      break;
    if ((sig = vp_pending_sig()))
      break;
    if (rc == SQLITE_BUSY && (wal = dsq_walstate(src->db) != WAL_NO || dsq_walstate(dst->db) != WAL_NO))
      break;
    if (rc == SQLITE_BUSY || rc == SQLITE_LOCKED)
      sqlite3_sleep(sleep);
  }
  int fin = b ? sqlite3_backup_finish(b) : rc;
  dsq_leave(dst, &s);
  dsq_leave(src, &s2);
  if (e != LUA_OK)
    return lua_error(L);
  if (sig)
    vp_checkint(L);
  if (rc == SQLITE_DONE && fin == SQLITE_OK) {
    lua_pushboolean(L, 1);
    return 1;
  }
  lua_pushnil(L);
  if (wal)
    dsq_pushwal(L, sqlite3_errstr(SQLITE_BUSY));
  else
    dsq_pushwhy(L, dst->db);
  return 2;
}

void dsq_cbopen(lua_State *L) {
  static const luaL_Reg m[] = {{"func", l_func},         {"aggregate", l_aggregate}, {"collation", l_collation},
                               {"authorizer", l_authorizer}, {"progress", l_progress},   {"trace", l_trace},
                               {"backup", l_backup},     {NULL, NULL}};
  luaL_setfuncs(L, m, 0);
}
