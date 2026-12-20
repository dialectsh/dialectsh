// SPDX-License-Identifier: MIT
// untrusted Lua: a second lua_State with its own libraries, memory cap and one bridge to the runtime. MIT
// Nothing is shared: values cross by copy, runtime objects stay behind as handles. See spec/04 "Two levels of Lua"
// Functions the state marks (mark(f)) cross as callables: the runtime may call them while the state waits in the
// bridge, and they run in the state (dsh level 3: task bodies, spec/10-dsh.md). The bridge is re-entrant for that. Two
// states, one C stack: a state may raise only while its own innermost protected call is newer, on the C stack, than
// every protected call of the other state; otherwise its longjmp would cross frames of the other state. So the side
// that works while the other one waits only reads the waiting one: U -> T (in) runs in T and reads U; T -> U is split
// in two passes, ids (in T: handle ids for the objects that go out) and out (in U, under a protected call of U: reads T
// only). t/usand.sh runs this file against a stub runtime, its error and out-of-memory paths included.
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <time.h>
#include <stdio.h>
#include "acct.h"
#include "lstate.h" // U's collector debt (gcoff, gcon)
void vp_checkint(lua_State *L);
int vp_pending_sig(void);
extern char vp_missing; // vp.MISSING (core/vp_xcopy.c): a table cell the row does not have; crosses both ways as itself
// the script's frames for a call trace (trace()): of a deep stack, TRIN levels at the inner end and TROUT at the outer
// end; of each further stack (the tasks an error came through, then the awaiting code) TSIN and TSOUT. At most TRMAX
// rows
enum { TRIN = 100, TROUT = 40, TSIN = 20, TSOUT = 10, TRMAX = 240 };
typedef struct Us {
  lua_State *T, *U, *cur;
  const void *reg;
  const char *chunk;
  size_t mem, cap, bytes;
  int nodes, base, stop, closing;
  double dead, grace;
  lua_Alloc ta;
  void *tu;
  size_t tn, tcap;
  int nocap;
  AcctL *la;
  int att;
  const void *arg;
  struct Us *up;
  lua_Integer gen;
  int trn, tr[TRMAX][5];
  char trp[TRMAX][32];
} Us;
static _Thread_local Us *us;
static _Thread_local lua_Integer gens;
static char H, EM, FN, HID, TRS; // registry keys in U: metatable of handles, of command errors; marked functions (f ->
                                 // id, id -> f); live handles (id -> handle, weak)
// fixed slots of T's frame: l_run's, and each callback's (ucall puts copies at the bottom of its own). The registry of
// T holds them at u
enum { A_DISP = 1, A_OBJS, A_CLASS, A_ERR, A_OBJMT, A_STOP };
static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}
static void *alloc(void *ud, void *p, size_t o, size_t n) {
  Us *u = ud;
  if (!p)
    o = 0;
  if (!n) {
    u->mem -= o;
    free(p);
    return 0;
  }
  if (n > o && u->mem + (n - o) > u->cap)
    return 0;
  void *q = realloc(p, n);
  if (q)
    u->mem += n - o;
  return q;
}
// the trusted state works for the script: what it may grow by meanwhile is bounded, and an allocation that fails is an
// ordinary error of that call. In dialectsh T's allocator charges the run account (core/acct.h, R.limits.memory), taken
// on for the run (la): nocap makes a charge that is never refused. Elsewhere (t/usand.sh's host) T may grow by twice
// the script's cap (tn, tcap)
static void *talloc(void *ud, void *p, size_t o, size_t n) {
  Us *u = ud;
  if (u->la) {
    int f = u->la->force;
    if (u->nocap)
      u->la->force = 1;
    void *q = u->ta(u->tu, p, o, n);
    u->la->force = f;
    return q;
  }
  size_t old = p ? o : 0;
  if (n > old && !u->nocap && u->tn + (n - old) > u->tcap)
    return 0;
  void *q = u->ta(u->tu, p, o, n);
  if (q || !n) {
    if (n >= old)
      u->tn += n - old;
    else
      u->tn = u->tn > old - n ? u->tn - (old - n) : 0;
  }
  return q;
}
static int ischeck(lua_State *T) {
  vp_checkint(T);
  return 0;
}
static int ended(Us *u) {
  return u->stop == 2 || (u->stop && u->dead > 0 && now() > u->dead);
}
static void pushstop(Us *u) {
  lua_State *T = u->T;
  lua_rawgetp(T, LUA_REGISTRYINDEX, u);
  lua_rawgeti(T, -1, A_STOP);
  lua_remove(T, -2);
}
// the kind of T's error at i: 's' a signal (9 for SIGKILL), 'e' exit, 0 another error. Raw reads, and only where T may
// raise: the key strings may allocate, so T is not capped meanwhile (a control error must not turn into a memory error)
static int kindof(Us *u, int i) {
  lua_State *T = u->T;
  int k = 0, nc = u->nocap;
  if (lua_type(T, i) != LUA_TTABLE)
    return 0;
  i = lua_absindex(T, i);
  u->nocap = 1;
  lua_pushliteral(T, "k");
  if (lua_rawget(T, i) == LUA_TSTRING) {
    const char *s = lua_tostring(T, -1);
    if (!strcmp(s, "sig") || !strcmp(s, "exit"))
      k = *s;
  }
  lua_pop(T, 1);
  if (k == 's') {
    lua_pushliteral(T, "n");
    lua_rawget(T, i);
    if (lua_tointeger(T, -1) == 9)
      k = 9;
    lua_pop(T, 1);
  }
  u->nocap = nc;
  return k;
}
// T's error of kind k (kindof) on top: control is kept on T's side and the script is unwound; nothing it does can stop
// that. It runs where T may not raise (the script's frame is the newer one): it only stores, into slots that exist
static void control(Us *u, int k) {
  lua_State *T = u->T;
  u->stop = k == 9 ? 2 : u->stop == 2 ? 2 : 1;
  if (k != 'e' && u->dead == 0)
    u->dead = now() + u->grace;
  lua_rawgetp(T, LUA_REGISTRYINDEX, u);
  lua_pushvalue(T, -2);
  lua_rawseti(T, -2, A_STOP);
  lua_pop(T, 1);
  lua_replace(T, A_STOP);
}
static int stopped(lua_State *L) {
  lua_pushlightuserdata(L, &H);
  return lua_error(L);
}
// poll's, protected: a pending signal, raised in T -> its error and kind, or nothing
static int sigin(lua_State *T) {
  lua_pushcfunction(T, ischeck);
  if (!lua_pcall(T, 0, 0, 0))
    return 0;
  lua_pushinteger(T, kindof(us, -1));
  return 2;
}
// a signal is taken without the cap: delivering it must not fail because the script made T grow
static void poll(Us *u, lua_State *L) {
  if (ended(u))
    stopped(L);
  if (!vp_pending_sig())
    return;
  lua_State *T = u->T;
  if (!lua_checkstack(T, 10))
    return;
  int nc = u->nocap, k = 0;
  u->nocap = 1;
  lua_pushcfunction(T, sigin);
  if (lua_pcall(T, 0, 2, 0))
    lua_pop(T, 1);
  else {
    k = (int)lua_tointeger(T, -1);
    lua_pop(T, 1);
    if (k)
      control(u, k);
    else
      lua_pop(T, 1);
  }
  u->nocap = nc;
  if (k)
    stopped(L);
}
static void uhook(lua_State *L, lua_Debug *a) {
  (void)a;
  if (us)
    poll(us, L);
}
// from lstrlib: a pattern that backtracks is stopped too, in both kinds of state
static _Thread_local lua_State *fl;
static _Thread_local size_t fw;
void dsh_step(lua_State *L);
void dsh_findL(lua_State *L) {
  fl = L;
}
void dsh_weight(size_t n) {
  fw += n + 16;
  if (fw > (1 << 26)) {
    fw = 0;
    for (int i = 0; i < 0x4000; i++)
      dsh_step(fl);
  }
}
void dsh_step(lua_State *L) {
  static _Thread_local unsigned n;
  if (++n & 0x3fff)
    return;
  if (us && lua_topointer(L, LUA_REGISTRYINDEX) == us->reg)
    poll(us, L);
  else if (vp_pending_sig())
    vp_checkint(L);
}
static int nofn(lua_State *T) {
  return luaL_error(T, "a function of the script cannot run here");
}
static const char *big = "a value is too large or too deep for a command";
static int ucall(lua_State *T);
// U -> T, in T (U is only read). ob, om: where the objects table and the objects' metatable are in T's frame
static const char *in(Us *u, lua_State *L, int i, int d, int ob, int om) {
  lua_State *T = u->T;
  i = lua_absindex(L, i);
  if (d > 50 || ++u->nodes > 1000000 || !lua_checkstack(T, 8) || !lua_checkstack(L, 8))
    return big;
  switch (lua_type(L, i)) {
  case LUA_TNIL:
    lua_pushnil(T);
    break;
  case LUA_TBOOLEAN:
    lua_pushboolean(T, lua_toboolean(L, i));
    break;
  case LUA_TNUMBER:
    if (lua_isinteger(L, i))
      lua_pushinteger(T, lua_tointeger(L, i));
    else
      lua_pushnumber(T, lua_tonumber(L, i));
    break;
  case LUA_TSTRING: {
    size_t n;
    const char *s = lua_tolstring(L, i, &n);
    if ((u->bytes += n) > u->cap)
      return big;
    lua_pushlstring(T, s, n);
    break;
  }
  case LUA_TTABLE: {
    int obj = 0;
    if (lua_getmetatable(L, i)) {
      obj = 1;
      lua_rawgetp(L, LUA_REGISTRYINDEX, &H);
      int h = lua_rawequal(L, -1, -2);
      lua_pop(L, 2);
      if (h) {
        lua_rawgeti(L, i, 1);
        lua_rawgeti(T, ob, lua_tointeger(L, -1));
        lua_pop(L, 1);
        return 0;
      }
    }
    lua_newtable(T);
    int arg = lua_topointer(L, i) == u->arg;
    lua_pushnil(L);
    while (lua_next(L, i)) {
      if (arg && lua_isinteger(L, -2) && lua_tointeger(L, -2) == 0) {
        lua_pop(L, 1);
        continue;
      }
      const char *e = in(u, L, -2, d + 1, ob, om);
      if (!e)
        e = in(u, L, -1, d + 1, ob, om);
      if (e)
        return e;
      lua_pop(L, 1);
      if (lua_isnil(T, -2) ||
          (lua_isnumber(T, -2) && !lua_isinteger(T, -2) && lua_tonumber(T, -2) != lua_tonumber(T, -2)))
        lua_pop(T, 2);
      else
        lua_rawset(T, -3);
    }
    if (obj) {
      lua_pushvalue(T, om);
      lua_setmetatable(T, -2);
    }
    break;
  }
  case LUA_TLIGHTUSERDATA:
    if (lua_touserdata(L, i) == &vp_missing)
      lua_pushlightuserdata(T, &vp_missing);
    else
      lua_pushcfunction(T, nofn);
    break;
  case LUA_TFUNCTION: {
    lua_rawgetp(L, LUA_REGISTRYINDEX, &FN);
    lua_pushvalue(L, i);
    lua_rawget(L, -2);
    lua_Integer id = lua_tointeger(L, -1);
    lua_pop(L, 2); // marked: a callable
    if (id > 0) {
      lua_pushinteger(T, u->gen);
      lua_pushinteger(T, id);
      lua_pushcclosure(T, ucall, 2);
    } else
      lua_pushcfunction(T, nofn);
    break;
  }
  default:
    lua_pushcfunction(T, nofn);
  }
  return 0;
}
// the class of a value of T that stays behind (a function, or a table whose metatable has one in the classes table cl);
// em: its metatable is the error one
static const char *classof(lua_State *T, int i, int cl, int *em) {
  const char *c = 0;
  *em = 0;
  if (lua_type(T, i) == LUA_TFUNCTION)
    return "fn";
  if (lua_type(T, i) != LUA_TTABLE || !lua_getmetatable(T, i))
    return 0;
  *em = lua_rawequal(T, -1, A_ERR);
  lua_rawget(T, cl);
  if (lua_type(T, -1) == LUA_TSTRING)
    c = lua_tostring(T, -1);
  lua_pop(T, 1);
  return c;
}
// T -> U, pass 1, in T where T may raise: every object that will go out gets an id. objects: [0] = last id, [id] =
// object, [object] = its id ([object] last: a failure before it costs an id, never a wrong one). The limits are out's
// to report
static void ids(lua_State *T, int i, int d, int ob, int cl, int *nodes) {
  i = lua_absindex(T, i);
  if (d > 50 || ++*nodes > 5000000 || !lua_checkstack(T, 8))
    return;
  int em;
  const char *c = classof(T, i, cl, &em);
  if (!c) {
    if (lua_type(T, i) != LUA_TTABLE)
      return;
    lua_pushnil(T);
    while (lua_next(T, i)) {
      int t = lua_type(T, -2);
      if (t == LUA_TSTRING || t == LUA_TNUMBER)
        ids(T, -1, d + 1, ob, cl, nodes);
      lua_pop(T, 1);
    }
    return;
  }
  lua_pushvalue(T, i);
  int had = lua_rawget(T, ob) != LUA_TNIL;
  lua_pop(T, 1);
  if (had)
    return;
  lua_rawgeti(T, ob, 0);
  lua_Integer id = lua_tointeger(T, -1) + 1;
  lua_pop(T, 1);
  lua_pushvalue(T, i);
  lua_rawseti(T, ob, id);
  lua_pushinteger(T, id);
  lua_rawseti(T, ob, 0);
  lua_pushvalue(T, i);
  lua_pushinteger(T, id);
  lua_rawset(T, ob);
}
// pass 2 did not finish: the ids given after id `from` that no live handle took are dropped (ids are never reused; a
// handle collected meanwhile has nothing left to release). It may run where T may not raise: it only clears keys that
// exist
static void unids(Us *u, lua_State *L, int ob, lua_Integer from) {
  lua_State *T = u->T;
  if (!lua_checkstack(T, 4) || !lua_checkstack(L, 4))
    return;
  lua_rawgeti(T, ob, 0);
  lua_Integer to = lua_tointeger(T, -1);
  lua_pop(T, 1);
  if (to <= from)
    return;
  lua_rawgetp(L, LUA_REGISTRYINDEX, &HID);
  for (lua_Integer id = from + 1; id <= to; id++) {
    int live = lua_rawgeti(L, -1, id) != LUA_TNIL;
    lua_pop(L, 1);
    if (live)
      continue;
    if (lua_rawgeti(T, ob, id) == LUA_TNIL) {
      lua_pop(T, 1);
      continue;
    }
    lua_pushvalue(T, -1);
    int same = lua_rawget(T, ob) == LUA_TNUMBER && lua_tointeger(T, -1) == id;
    lua_pop(T, 1);
    if (same) {
      lua_pushnil(T);
      lua_rawset(T, ob);
    } else
      lua_pop(T, 1);
    lua_pushnil(T);
    lua_rawseti(T, ob, id);
  }
  lua_pop(L, 1);
}
// T -> U, pass 2, in U under a protected call of U (T is only read): copies, and handles {id, class} for objects, one
// per object while it lives (identity holds). An object without an id (pass 1 did not reach it) is refused
static int out(Us *u, lua_State *L, int i, int d) {
  lua_State *T = u->T;
  i = lua_absindex(T, i);
  if (d > 50 || ++u->nodes > 5000000 || !lua_checkstack(T, 8))
    return -1;
  luaL_checkstack(L, 8, 0);
  int em;
  const char *cls;
  switch (lua_type(T, i)) {
  case LUA_TBOOLEAN:
    lua_pushboolean(L, lua_toboolean(T, i));
    return 0;
  case LUA_TNUMBER:
    if (lua_isinteger(T, i))
      lua_pushinteger(L, lua_tointeger(T, i));
    else
      lua_pushnumber(L, lua_tonumber(T, i));
    return 0;
  case LUA_TSTRING: {
    size_t n;
    const char *s = lua_tolstring(T, i, &n);
    lua_pushlstring(L, s, n);
    return 0;
  }
  case LUA_TLIGHTUSERDATA:
    if (lua_touserdata(T, i) == &vp_missing)
      lua_pushlightuserdata(L, &vp_missing);
    else
      lua_pushnil(L);
    return 0;
  case LUA_TFUNCTION:
  case LUA_TTABLE:
    cls = classof(T, i, A_CLASS, &em);
    if (cls)
      break;
    lua_newtable(L);
    if (em) {
      lua_rawgetp(L, LUA_REGISTRYINDEX, &EM);
      lua_setmetatable(L, -2);
    }
    lua_pushnil(T);
    while (lua_next(T, i)) {
      int t = lua_type(T, -2);
      if (t == LUA_TSTRING || t == LUA_TNUMBER) {
        if (out(u, L, -2, d + 1) || out(u, L, -1, d + 1))
          return -1;
        lua_rawset(L, -3);
      }
      lua_pop(T, 1);
    }
    return 0;
  default:
    lua_pushnil(L);
    return 0;
  }
  lua_pushvalue(T, i);
  lua_Integer id = lua_rawget(T, A_OBJS) == LUA_TNUMBER ? lua_tointeger(T, -1) : 0;
  lua_pop(T, 1);
  if (id <= 0)
    return -1;
  lua_rawgetp(L, LUA_REGISTRYINDEX, &HID);
  if (lua_rawgeti(L, -1, id) == LUA_TTABLE) {
    lua_remove(L, -2);
    return 0;
  }
  lua_pop(L, 1);
  // no live handle (gone, or being collected): a new one with the same id; release() of the old one then leaves the id
  // alone
  lua_createtable(L, 2, 0);
  lua_pushinteger(L, id);
  lua_rawseti(L, -2, 1);
  lua_pushstring(L, cls);
  lua_rawseti(L, -2, 2);
  lua_rawgetp(L, LUA_REGISTRYINDEX, &H);
  lua_setmetatable(L, -2);
  lua_pushvalue(L, -1);
  lua_rawseti(L, -3, id);
  lua_remove(L, -2);
  return 0;
}
// pass 2 runs with U's collector stopped: no finalizer may release an id between the passes. Restarted, it keeps its
// pace: the debt it had, plus what U allocated meanwhile. LUA_GCRESTART alone sets the debt to 0, so every crossing
// would start a step at once, and a new cycle after a finished one (no pause): a script that keeps a large heap and
// crosses often (readJsonLinesTable at level 3: a crossing for each block) would mark it all again and again
typedef struct {
  int on;
  l_mem debt;
  lu_mem total;
} Gcp;
static void gcoff(lua_State *L, Gcp *p) {
  global_State *g = G(L);
  p->on = lua_gc(L, LUA_GCISRUNNING);
  if (!p->on)
    return;
  p->debt = g->GCdebt;
  p->total = gettotalbytes(g);
  lua_gc(L, LUA_GCSTOP);
}
static void gcon(lua_State *L, Gcp *p) {
  if (!p->on)
    return;
  p->on = 0;
  global_State *g = G(L);
  lu_mem now = gettotalbytes(g);
  lua_gc(L, LUA_GCRESTART);
  luaE_setdebt(g, p->debt + (l_mem)(now - p->total));
}
struct Out {
  Us *u;
  int from, to, ok, bad, tm;
  Gcp gc;
};
// T's own "not enough memory" as the script sees it: the limit it is over is not the script's (dprelude.lua says that
// one)
static void pushtmem(Us *u, lua_State *L) {
  char m[400];
  if (u->la && u->la->a) {
    char a[320];
    const char *t = acct_msg(a, sizeof a, u->la->a);
    if (!strncmp(t, "out of memory: ", 15))
      t += 15;
    snprintf(m, sizeof m, "not enough memory on the runtime's side of the script: %s", t);
  } else
    snprintf(
        m, sizeof m,
        "not enough memory on the runtime's side of the script: it may grow by %zu MiB (twice the script's own limit)",
        u->tcap >> 20);
  lua_pushstring(L, m);
}
// bridge's pass 2: (ctx) -> ok, the values from..to of T; a value out refuses sets bad
static int outs(lua_State *L) {
  struct Out *o = lua_touserdata(L, 1);
  lua_settop(L, 0);
  luaL_checkstack(L, o->to - o->from + 10, 0);
  lua_pushboolean(L, o->ok);
  for (int i = o->from; i <= o->to; i++)
    if (out(o->u, L, i, 0)) {
      o->bad = 1;
      return 0;
    }
  if (o->tm) {
    lua_pop(L, 1);
    pushtmem(o->u, L);
  }
  return lua_gettop(L);
}
// ucall's: (ctx, f) -> f(the values from..to of T): pass 2, the collector back on, then the call
static int ucallin(lua_State *L) {
  struct Out *o = lua_touserdata(L, 1);
  lua_remove(L, 1);
  luaL_checkstack(L, o->to - o->from + 10, 0);
  for (int i = o->from; i <= o->to; i++)
    if (out(o->u, L, i, 0)) {
      o->bad = 1;
      return 0;
    }
  gcon(L, &o->gc);
  lua_call(L, o->to - o->from + 1, LUA_MULTRET);
  return lua_gettop(L);
}
struct Call {
  Us *u;
  lua_State *L;
  int n, k;
  const char *e;
};
// bridge's T side, under its lua_pcall(T): (ctx, dispatch, objects, objmeta, classes) -> results. The arguments in (U
// is only read), the call, then pass 1 for what goes out: the results, or the error, raised again with its kind
// (kindof) in k
static int crossing(lua_State *T) {
  struct Call *c = lua_touserdata(T, 1);
  lua_settop(T, 5);
  luaL_checkstack(T, c->n + 20, 0);
  lua_pushvalue(T, 2);
  for (int i = 1; i <= c->n; i++)
    if ((c->e = in(c->u, c->L, i, 0, 3, 4)))
      return 0;
  int bad = lua_pcall(T, c->n, LUA_MULTRET, 0), nodes = 0;
  for (int i = 6; i <= lua_gettop(T); i++)
    ids(T, i, 0, 3, 5, &nodes);
  if (bad) {
    c->k = kindof(c->u, -1);
    return lua_error(T);
  }
  return lua_gettop(T) - 5;
}
// bridge(op, …) -> true, results… | false, error. T's frame is l_run's, or a callback's with the same slots.
// One way out: T's stack, u->cur and u->nocap are restored first, and only then may U raise
// a released handle whose object has __release (a table stream: lib/rt/dsh3.lua TSH, spec/16 §15.9) is closed: the
// function runs on T with the cap off (nocap: a close must not fail for memory) and its error dropped. Inside a bridge
// call T is busy (u->cur), so the pair waits in T's registry (key &u->gen) for the outermost call's end
static void relrun(Us *u) {
  lua_State *T = u->T;
  int nc = u->nocap;
  u->nocap = 1;
  if (lua_pcall(T, 1, 0, 0) != LUA_OK)
    lua_pop(T, 1);
  u->nocap = nc;
}
// The pending table is made by l_run, before T is capped, and lives for the run: draining it only clears its slots
static void relpend(Us *u) {
  lua_State *T = u->T;
  if (!lua_checkstack(T, 6))
    return;
  if (lua_rawgetp(T, LUA_REGISTRYINDEX, &u->gen) != LUA_TTABLE) {
    lua_pop(T, 1);
    return;
  }
  int n = (int)lua_rawlen(T, -1);
  for (int i = 1; i + 1 <= n; i += 2) {
    lua_rawgeti(T, -1, i);
    lua_rawgeti(T, -2, i + 1);
    lua_pushnil(T);
    lua_rawseti(T, -4, i);
    lua_pushnil(T);
    lua_rawseti(T, -4, i + 1);
    relrun(u);
  }
  lua_pop(T, 1);
}
static int bridge(lua_State *L) {
  Us *u = us;
  lua_State *T = u->T, *cur = u->cur;
  int n = lua_gettop(L), me = lua_gettop(T), nocap = u->nocap;
  if (ended(u))
    return stopped(L);
  if (!lua_checkstack(L, 10) || !lua_checkstack(T, n + 10))
    return luaL_error(L, "%s", big);
  lua_rawgeti(T, A_OBJS, 0);
  lua_Integer from = lua_tointeger(T, -1);
  lua_pop(T, 1);
  u->nodes = 0;
  u->bytes = 0;
  u->cur = L;
  u->nocap = 0;
  struct Call c = {u, L, n, 0, 0};
  lua_pushcfunction(T, crossing);
  lua_pushlightuserdata(T, &c);
  lua_pushvalue(T, A_DISP);
  lua_pushvalue(T, A_OBJS);
  lua_pushvalue(T, A_OBJMT);
  lua_pushvalue(T, A_CLASS);
  int bad = lua_pcall(T, 5, LUA_MULTRET, 0), st = 0;
  u->nodes = 0;
  u->nocap = nocap;
  lua_settop(L, n);
  struct Out o = {u, me + 1, lua_gettop(T), !bad, 0, 0, {0}};
  if (bad && !c.k && !c.e && lua_type(T, -1) == LUA_TSTRING && !strcmp(lua_tostring(T, -1), "not enough memory"))
    o.tm = 1;
  if (c.e)
    st = 1;
  else if (bad && c.k) {
    control(u, c.k);
    st = 2;
  } else {
    if (bad && !lua_isstring(T, -1) && !lua_istable(T, -1))
      o.bad = 1;
    else {
      gcoff(L, &o.gc);
      lua_pushcfunction(L, outs);
      lua_pushlightuserdata(L, &o);
      st = lua_pcall(L, 1, LUA_MULTRET, 0) ? 3 : 0;
      gcon(L, &o.gc);
    }
  }
  if (bad || st || o.bad)
    unids(u, L, A_OBJS, from);
  lua_settop(T, me);
  u->cur = cur;
  u->nocap = nocap;
  if (!cur)
    relpend(u);
  switch (st) {
  case 1:
    return luaL_error(L, "%s", c.e);
  case 2:
    return stopped(L);
  case 3:
    return lua_error(L);
  }
  if (o.bad) {
    lua_settop(L, n);
    if (bad) {
      lua_pushboolean(L, 0);
      lua_pushliteral(L, "error");
      return 2;
    }
    return luaL_error(L, "%s", big);
  }
  return lua_gettop(L) - n;
}
struct Res {
  Us *u;
  lua_State *L;
  int r, lt, k;
  const char *e;
};
// ucall's, under a protected call of T: (ctx, objects, objmeta) -> ok, the results (or the error) of the call in U
static int resin(lua_State *T) {
  struct Res *s = lua_touserdata(T, 1);
  lua_settop(T, 3);
  if (!lua_checkstack(T, s->k + 8)) {
    s->e = big;
    return 0;
  }
  lua_pushboolean(T, !s->r);
  for (int i = 1; i <= s->k; i++)
    if ((s->e = in(s->u, s->L, s->r ? -1 : s->lt + i, 0, 2, 3)))
      return 0;
  return s->k + 1;
}
// a marked function of the script, called by the runtime while the script waits in the bridge -> true, results… |
// false, error. It runs in the script's state, under its hook; arguments cross as for bridge results, results as bridge
// arguments. Control raises.
static int ucall(lua_State *T) {
  Us *u = us;
  int n = lua_gettop(T);
  if (!u || !u->cur || u->T != T || u->gen != lua_tointeger(T, lua_upvalueindex(1)))
    return luaL_error(T, "a function of the script cannot run now");
  if (ended(u)) {
    pushstop(u);
    return lua_error(T);
  }
  lua_State *L = u->cur;
  if (!lua_checkstack(T, n + 20) || !lua_checkstack(L, n + 20))
    return luaL_error(T, "%s", big);
  lua_rawgetp(T, LUA_REGISTRYINDEX, u);
  for (int k = 1; k <= 6; k++)
    lua_rawgeti(T, n + 1, k);
  lua_remove(T, n + 1);
  lua_rotate(T, 1, 6); // the slots at 1..6, the arguments after
  int lt = lua_gettop(L), nodes = u->nodes, nocap = u->nocap, nn = 0;
  size_t bytes = u->bytes;
  lua_rawgeti(T, A_OBJS, 0);
  lua_Integer from = lua_tointeger(T, -1);
  lua_pop(T, 1);
  for (int i = 7; i <= n + 6; i++)
    ids(T, i, 0, A_OBJS, A_CLASS, &nn);
  struct Out o = {u, 7, n + 6, 1, 0, 0, {0}};
  lua_pushcfunction(L, ucallin);
  lua_pushlightuserdata(L, &o);
  lua_rawgetp(L, LUA_REGISTRYINDEX, &FN);
  lua_rawgeti(L, -1, lua_tointeger(T, lua_upvalueindex(2)));
  lua_remove(L, -2);
  if (lua_type(L, -1) != LUA_TFUNCTION) {
    unids(u, L, A_OBJS, from);
    lua_settop(L, lt);
    return luaL_error(T, "a function of the script cannot run now");
  }
  u->nodes = 0;
  gcoff(L, &o.gc);
  int r = lua_pcall(L, 2, LUA_MULTRET, 0);
  gcon(L, &o.gc);
  u->nodes = 0;
  u->bytes = 0;
  if (r || o.bad)
    unids(u, L, A_OBJS, from);
  if (o.bad || (r && (u->stop || (lua_islightuserdata(L, -1) && lua_touserdata(L, -1) == &H)))) {
    lua_settop(L, lt);
    u->nodes = nodes;
    u->bytes = bytes;
    u->nocap = nocap;
    if (o.bad)
      return luaL_error(T, "%s", big);
    pushstop(u);
    return lua_error(T);
  }
  // the results cross under a protected call of T, so the state above is restored whether in() fails, returns or raises
  struct Res s = {u, L, r, lt, r ? 1 : lua_gettop(L) - lt, 0};
  int t0 = lua_gettop(T);
  lua_pushcfunction(T, resin);
  lua_pushlightuserdata(T, &s);
  lua_pushvalue(T, A_OBJS);
  lua_pushvalue(T, A_OBJMT);
  int rb = lua_pcall(T, 3, LUA_MULTRET, 0);
  lua_settop(L, lt);
  u->nodes = nodes;
  u->bytes = bytes;
  u->nocap = nocap;
  const char *e = s.e;
  if (rb)
    return lua_error(T);
  if (e) {
    lua_settop(T, t0);
    if (r) {
      lua_pushboolean(T, 0);
      lua_pushstring(T, e);
      return 2;
    }
    return luaL_error(T, "%s", e);
  }
  return lua_gettop(T) - t0;
}
static int u_stopping(lua_State *L) {
  lua_pushboolean(L, us->stop);
  return 1;
}
// release's T side, under a protected call of T with the cap off: (objects, id, u). U's finalizer calls release while
// U's frames are newer than T's, so T may raise only inside this call: nothing on T is allocated unprotected
static int relt(lua_State *T) {
  Us *u = lua_touserdata(T, 3);
  lua_Integer id = lua_tointeger(T, 2);
  lua_settop(T, 2);
  if (lua_rawgeti(T, 1, id) != LUA_TNIL) {
    if (luaL_getmetafield(T, 3, "__release") != LUA_TNIL) {
      if (u->cur) {
        if (lua_rawgetp(T, LUA_REGISTRYINDEX, &u->gen) == LUA_TTABLE) {
          lua_Integer k = (lua_Integer)lua_rawlen(T, 5);
          lua_pushvalue(T, 4);
          lua_rawseti(T, 5, k + 1);
          lua_pushvalue(T, 3);
          lua_rawseti(T, 5, k + 2);
        }
      } else {
        lua_pushvalue(T, 4);
        lua_pushvalue(T, 3);
        relrun(u);
      }
    }
    lua_settop(T, 3);
    lua_pushvalue(T, 3);
    lua_rawget(T, 1);
    if (lua_tointeger(T, -1) == id) {
      lua_pushvalue(T, 3);
      lua_pushnil(T);
      lua_rawset(T, 1);
    }
  }
  lua_pushnil(T);
  lua_rawseti(T, 1, id);
  return 0;
}
// release(id): the handle with that id was collected. A newer handle with the same id (out) keeps it. The cap is off
// from before T's stack grows (otherwise a release at the cap could be dropped), put back on every way out
static int u_release(lua_State *L) {
  Us *u = us;
  lua_State *T = u->T;
  if (u->closing)
    return 0;
  lua_Integer id = luaL_checkinteger(L, 1);
  int nc = u->nocap;
  u->nocap = 1;
  if (!lua_checkstack(T, 12) || !lua_checkstack(L, 4)) {
    u->nocap = nc;
    return 0;
  }
  lua_rawgetp(L, LUA_REGISTRYINDEX, &HID);
  int live = lua_rawgeti(L, -1, id) != LUA_TNIL;
  lua_pop(L, 2);
  if (live) {
    u->nocap = nc;
    return 0;
  }
  lua_pushcfunction(T, relt);
  lua_pushvalue(T, A_OBJS);
  lua_pushinteger(T, id);
  lua_pushlightuserdata(T, u);
  if (lua_pcall(T, 3, 0, 0) != LUA_OK)
    lua_pop(T, 1);
  u->nocap = nc;
  return 0;
}
// mark(f) -> f: f may cross to the runtime as a callable
static int u_mark(lua_State *L) {
  luaL_checktype(L, 1, LUA_TFUNCTION);
  lua_settop(L, 1);
  lua_rawgetp(L, LUA_REGISTRYINDEX, &FN);
  lua_pushvalue(L, 1);
  lua_rawget(L, 2);
  if (lua_isnil(L, -1)) {
    lua_rawgeti(L, 2, 0);
    lua_Integer id = lua_tointeger(L, -1) + 1;
    lua_pushinteger(L, id);
    lua_rawseti(L, 2, 0);
    lua_pushvalue(L, 1);
    lua_pushinteger(L, id);
    lua_rawset(L, 2);
    lua_pushvalue(L, 1);
    lua_rawseti(L, 2, id);
  }
  lua_settop(L, 1);
  return 1;
}
// here() -> source, line of the script now (the first frame of its chunk), as Lua's messages name them; left() -> bytes
// the state may still take
static int u_here(lua_State *L) {
  Us *u = us;
  if (!u)
    return 0;
  lua_Debug d;
  for (int l = 0; l < 60 && lua_getstack(L, l, &d); l++) {
    lua_getinfo(L, "Sl", &d);
    if (d.currentline > 0 && !strcmp(d.source, u->chunk)) {
      lua_pushstring(L, d.source + 1);
      lua_pushinteger(L, d.currentline);
      return 2;
    }
  }
  return 0;
}
// trace(flags, [thread, line]...): the frames of the script's chunk, innermost first, kept here on the trusted side
// (l_run gives them to the runtime with the script's error). First the stacks of the tasks the error came through (a
// thread that failed in its own code, or false), each followed by a row for its start (id 0: the line where it started,
// never awaited), then this stack: without its top level when flags has 1, not at all when it has 2 (the last task was
// never awaited). A frame's row: line, line defined, parameters (-1: a vararg function without), function id, top
// level, the first parameter's name (a key only, never shown: the names and the file come from the trusted side). A row
// with id -1 is a gap in a deep stack. The levels are found as luaL_traceback does, so a deep stack costs little
static int lastlevel(lua_State *L) {
  lua_Debug d;
  int li = 1, le = 1;
  while (lua_getstack(L, le, &d)) {
    li = le;
    le *= 2;
  }
  while (li < le) {
    int m = (li + le) / 2;
    if (lua_getstack(L, m, &d))
      li = m + 1;
    else
      le = m;
  }
  return le - 1;
}
static void trat(Us *u, lua_State *L, int l, const void **fp, int notop) {
  lua_Debug d;
  int f = lua_checkstack(L, 2);
  if (u->trn >= TRMAX || !lua_getstack(L, l, &d) || !lua_getinfo(L, f ? "Slfu" : "Slu", &d))
    return;
  const void *fn = f ? lua_topointer(L, -1) : 0;
  if (f)
    lua_pop(L, 1);
  if (d.currentline <= 0 || strcmp(d.source, u->chunk))
    return;
  int top = d.linedefined == 1 && d.nparams == 1 && d.isvararg;
  if (top && notop)
    return;
  int id = 0, n = u->trn;
  for (int i = 0; i < n && fn; i++)
    if (fp[i] == fn) {
      id = u->tr[i][3];
      break;
    }
  if (!id)
    id = n + 1;
  fp[n] = fn;
  int *t = u->tr[n];
  t[0] = d.currentline;
  t[1] = d.linedefined;
  t[2] = d.isvararg && !d.nparams ? -1 : d.nparams;
  t[3] = id;
  t[4] = top;
  u->trp[n][0] = 0;
  if (f && d.nparams > 0) {
    const char *p = lua_getlocal(L, &d, 1);
    if (p) {
      size_t k = strlen(p);
      if (k > 31)
        k = 31;
      memcpy(u->trp[n], p, k);
      u->trp[n][k] = 0;
      lua_pop(L, 1);
    }
  }
  u->trn = n + 1;
}
static void trrow(Us *u, int id, int line, int never, const void **fp) {
  if (u->trn >= TRMAX)
    return;
  int *t = u->tr[u->trn];
  t[0] = line;
  t[1] = t[2] = 0;
  t[3] = id;
  t[4] = never;
  u->trp[u->trn][0] = 0;
  fp[u->trn++] = 0;
}
// the levels l0 to the last of L: all of them, or the inner in and the outer out with a gap between
static void trstack(Us *u, lua_State *L, int l0, int in, int out, const void **fp, int notop) {
  int n = lastlevel(L);
  if (n - l0 + 1 <= in + out) {
    for (int l = l0; l <= n; l++)
      trat(u, L, l, fp, notop);
    return;
  }
  for (int l = l0; l < l0 + in; l++)
    trat(u, L, l, fp, notop);
  trrow(u, -1, 0, 0, fp);
  for (int l = n - out + 1; l <= n; l++)
    trat(u, L, l, fp, notop);
}
// a task's part of a trace (flag 4): a copy of its rows in a userdata the script can neither read nor make (TRS is its
// metatable), given back to trace() in place of a thread
typedef struct {
  int n;
  struct {
    int t[5];
    char p[32];
  } r[];
} Trs;
static Trs *trsof(lua_State *L, int i) {
  if (lua_type(L, i) != LUA_TUSERDATA || !lua_getmetatable(L, i))
    return 0;
  lua_rawgetp(L, LUA_REGISTRYINDEX, &TRS);
  int ok = lua_rawequal(L, -1, -2);
  lua_pop(L, 2);
  return ok ? (Trs *)lua_touserdata(L, i) : 0;
}
static void trcopy(Us *u, const Trs *s, const void **fp) {
  int b = u->trn;
  for (int j = 0; j < s->n && u->trn < TRMAX; j++) {
    int *t = u->tr[u->trn];
    memcpy(t, s->r[j].t, sizeof s->r[j].t);
    if (t[3] > 0)
      t[3] += b;
    memcpy(u->trp[u->trn], s->r[j].p, 32);
    fp[u->trn++] = 0;
  }
}
static int u_trace(lua_State *L) {
  Us *u = us;
  if (!u || lua_topointer(L, LUA_REGISTRYINDEX) != u->reg)
    return 0;
  const void *fp[TRMAX];
  u->trn = 0;
  int fl = (int)luaL_optinteger(L, 1, 0), top = lua_gettop(L), k = 0;
  for (int i = 2; i + 1 <= top; i += 2, k++) {
    lua_State *co = lua_tothread(L, i);
    Trs *s;
    if (co && co != L)
      trstack(u, co, 0, k ? TSIN : TRIN, k ? TSOUT : TROUT, fp, 0);
    else if ((s = trsof(L, i)))
      trcopy(u, s, fp);
    lua_Integer ln = lua_tointeger(L, i + 1);
    int lost = ln < 0 && ln > -INT_MAX;
    if (lost)
      ln = -ln;
    trrow(u, 0, ln > 0 && ln < INT_MAX ? (int)ln : 0, lost || ((fl & 2) && i + 3 > top), fp);
  }
  if (!(fl & 2))
    trstack(u, L, 1, k ? TSIN : TRIN, k ? TSOUT : TROUT, fp, fl & 1);
  if (!(fl & 4))
    return 0;
  Trs *s = lua_newuserdatauv(L, sizeof(Trs) + (size_t)u->trn * sizeof s->r[0], 0);
  s->n = u->trn;
  for (int j = 0; j < u->trn; j++) {
    memcpy(s->r[j].t, u->tr[j], sizeof s->r[j].t);
    memcpy(s->r[j].p, u->trp[j], 32);
  }
  lua_rawgetp(L, LUA_REGISTRYINDEX, &TRS);
  lua_setmetatable(L, -2);
  return 1;
}
// the frames trace() kept, as the runtime reads them (lib/rt/sh.lua M.settrace): {gap = true}, {sep = line, never =
// bool} or a frame's row; T may raise here
static void pushtrace(lua_State *T, Us *u) {
  lua_createtable(T, u->trn, 0);
  for (int i = 0; i < u->trn; i++) {
    int *t = u->tr[i];
    if (t[3] < 0) {
      lua_createtable(T, 0, 1);
      lua_pushboolean(T, 1);
      lua_setfield(T, -2, "gap");
      lua_rawseti(T, -2, i + 1);
      continue;
    }
    if (t[3] == 0) {
      lua_createtable(T, 0, 2);
      lua_pushinteger(T, t[0]);
      lua_setfield(T, -2, "sep");
      lua_pushboolean(T, t[4]);
      lua_setfield(T, -2, "never");
      lua_rawseti(T, -2, i + 1);
      continue;
    }
    lua_createtable(T, 6, 0);
    lua_pushinteger(T, t[0]);
    lua_rawseti(T, -2, 1);
    lua_pushinteger(T, t[1]);
    lua_rawseti(T, -2, 2);
    if (t[2] < 0)
      lua_pushliteral(T, "v");
    else
      lua_pushinteger(T, t[2]);
    lua_rawseti(T, -2, 3);
    lua_pushinteger(T, t[3]);
    lua_rawseti(T, -2, 4);
    lua_pushboolean(T, t[4]);
    lua_rawseti(T, -2, 5);
    if (u->trp[i][0]) {
      lua_pushstring(T, u->trp[i]);
      lua_rawseti(T, -2, 6);
    }
    lua_rawseti(T, -2, i + 1);
  }
}
// isstop(e): e is the runtime's stop (a signal, the run's end) that unwinds the script; nothing else is, vp.MISSING
// included
static int u_isstop(lua_State *L) {
  lua_pushboolean(L, lua_islightuserdata(L, 1) && lua_touserdata(L, 1) == &H);
  return 1;
}
// arity(f): a Lua function's fixed parameters, less the compiler's hidden ones (__tr...); nil for C or vararg ones
static int u_arity(lua_State *L) {
  lua_Debug d;
  if (!lua_isfunction(L, 1) || lua_iscfunction(L, 1))
    return 0;
  lua_pushvalue(L, 1);
  lua_getinfo(L, ">u", &d);
  if (d.isvararg)
    return 0;
  int n = 0;
  for (int i = 1; i <= d.nparams; i++) {
    lua_pushvalue(L, 1);
    const char *s = lua_getlocal(L, NULL, i);
    lua_pop(L, 1);
    if (s && strncmp(s, "__tr", 4))
      n++;
  }
  lua_pushinteger(L, n);
  return 1;
}
static int u_left(lua_State *L) {
  Us *u = us;
  lua_pushinteger(L, u && u->cap > u->mem ? (lua_Integer)(u->cap - u->mem) : 0);
  return 1;
}
// where the script is now (called by the runtime while it works for the script); where(true): the short name, as in
// Lua's messages
static int l_where(lua_State *T) {
  Us *u = us;
  if (!u || !u->cur)
    return 0;
  int sh = lua_toboolean(T, 1);
  lua_Debug d;
  for (int l = 0; l < 60 && lua_getstack(u->cur, l, &d); l++) {
    lua_getinfo(u->cur, "Sl", &d);
    if (!strcmp(d.source, u->chunk) && d.currentline > 0) {
      lua_pushfstring(T, "%s:%d", sh ? d.short_src : d.source + 1, d.currentline);
      return 1;
    }
  }
  return 0;
}
static int setup(lua_State *U) { // (prelude, code): protected
  static const luaL_Reg libs[] = {{"_G", luaopen_base},
                                  {"table", luaopen_table},
                                  {"string", luaopen_string},
                                  {"math", luaopen_math},
                                  {"utf8", luaopen_utf8},
                                  {"coroutine", luaopen_coroutine},
                                  {0, 0}};
  for (const luaL_Reg *l = libs; l->name; l++) {
    luaL_requiref(U, l->name, l->func, 1);
    lua_pop(U, 1);
  }
  lua_newtable(U);
  lua_rawsetp(U, LUA_REGISTRYINDEX, &H);
  lua_newtable(U);
  lua_rawsetp(U, LUA_REGISTRYINDEX, &EM);
  lua_newtable(U);
  lua_rawsetp(U, LUA_REGISTRYINDEX, &FN);
  lua_createtable(U, 0, 1);
  lua_pushboolean(U, 0);
  lua_setfield(U, -2, "__metatable");
  lua_rawsetp(U, LUA_REGISTRYINDEX, &TRS);
  lua_newtable(U);
  lua_createtable(U, 0, 1);
  lua_pushliteral(U, "v");
  lua_setfield(U, -2, "__mode");
  lua_setmetatable(U, -2);
  lua_rawsetp(U, LUA_REGISTRYINDEX, &HID);
  Us *u = us;
  size_t n;
  const char *s = lua_tolstring(u->T, 7, &n);
  if (luaL_loadbufferx(U, s, n, "=sh", "t"))
    return lua_error(U);
  lua_pushcfunction(U, bridge);
  lua_pushcfunction(U, u_stopping);
  lua_pushcfunction(U, u_release);
  lua_rawgetp(U, LUA_REGISTRYINDEX, &H);
  lua_rawgetp(U, LUA_REGISTRYINDEX, &EM);
  if (out(u, U, 9, 0))
    return luaL_error(U, "arguments");
  u->arg = lua_topointer(U, -1);
  lua_pushvalue(U, -1);
  lua_rawsetp(U, LUA_REGISTRYINDEX, (void *)&u->arg);
  lua_pushcfunction(U, u_here);
  lua_pushcfunction(U, u_mark);
  lua_pushcfunction(U, u_left);
  lua_pushcfunction(U, u_trace);
  lua_pushcfunction(U, u_isstop);
  lua_pushlightuserdata(U, &vp_missing);
  lua_pushcfunction(U, u_arity);
  lua_call(U, 13, 1); // -> environment
  u->nodes = 0;
  s = lua_tolstring(u->T, 8, &n);
  if (luaL_loadbufferx(U, s, n, u->chunk, "t"))
    return lua_error(U);
  lua_insert(U, -2);
  if (!lua_setupvalue(U, -2, 1))
    lua_pop(U, 1);
  lua_rawgetp(U, LUA_REGISTRYINDEX, (void *)&u->arg);
  int a = lua_gettop(U), k = (int)lua_rawlen(U, a);
  luaL_checkstack(U, k + 5, 0);
  for (int i = 1; i <= k; i++)
    lua_rawgeti(U, a, i);
  lua_remove(U, a);
  lua_sethook(U, uhook, LUA_MASKCOUNT, 1000);
  lua_call(U, k, 0);
  return 0;
}
struct Err {
  Us *u;
  lua_State *U;
  int em, h;
};
// l_run's: the script's error (U's top) into T, under a protected call of T: (ctx, objects, objmeta) -> value
static int errin(lua_State *T) {
  struct Err *e = lua_touserdata(T, 1);
  lua_State *U = e->U;
  if (lua_type(U, -1) == LUA_TSTRING || e->em || e->h) {
    if (in(e->u, U, -1, 0, 2, 3))
      lua_pushliteral(T, "error");
  } else
    lua_pushfstring(T, "(error object is a %s value)", luaL_typename(U, -1));
  return 1;
}
// run(dispatch, objects, classes, errmeta, objmeta, prelude, code, args, chunk, memory, grace) -> true | false, error,
// control, cmd, trace The prelude is called with (bridge, stopping, release, handle metatable, error metatable, args,
// here, mark, left, trace, isstop, missing) and returns the chunk's environment.
static int l_run(lua_State *T) {
  if (lua_gettop(T) != 11)
    return luaL_error(T, "run");
  Us u = {0};
  u.T = T;
  u.chunk = luaL_checkstring(T, 9);
  u.cap = (size_t)luaL_checkinteger(T, 10);
  u.grace = luaL_checknumber(T, 11);
  luaL_checkstring(T, 6);
  luaL_checkstring(T, 7);
  if (!lua_checkstack(T, 60))
    return luaL_error(T, "stack");
  // slots 1..6, then prelude, code (strings already: setup reads them where T may not raise), args, chunk, memory,
  // grace
  lua_pushboolean(T, 0);
  lua_insert(T, A_STOP);
  u.base = 12;
  u.gen = ++gens;
  int nn = 0;
  ids(T, 9, 0, A_OBJS, A_CLASS, &nn); // objects in the arguments get their ids while T may still raise
  lua_createtable(T, 6, 0);
  for (int k = 1; k <= 6; k++) {
    lua_pushvalue(T, k);
    lua_rawseti(T, -2, k);
  }
  lua_rawsetp(T, LUA_REGISTRYINDEX, &u);
  // the pending releases (relpend), made while T may still raise
  lua_newtable(T);
  lua_rawsetp(T, LUA_REGISTRYINDEX, &u.gen);
  lua_State *U = u.U = lua_newstate(alloc, &u);
  if (!U) {
    lua_pushnil(T);
    lua_rawsetp(T, LUA_REGISTRYINDEX, &u);
    lua_pushnil(T);
    lua_rawsetp(T, LUA_REGISTRYINDEX, &u.gen);
    return luaL_error(T, "cannot create a state");
  }
  u.ta = lua_getallocf(T, &u.tu);
  u.tcap = u.cap * 2;
  u.nocap = 1;
  {
    Acct *a = vp_acct();
    if (a && u.ta == acct_lalloc) {
      u.la = u.tu;
      if (!u.la->a) {
        acct_lattach(u.la, a, 1);
        u.la->force = 0;
        u.att = 1;
      }
    }
  }
  lua_setallocf(T, talloc, &u);
  u.up = us;
  us = &u;
  u.reg = lua_topointer(U, LUA_REGISTRYINDEX);
  lua_pushcfunction(U, setup);
  int r = lua_pcall(U, 0, 0, 0);
  u.nocap = 1;
  lua_settop(T, u.base);
  u.nodes = 0;
  u.bytes = 0;
  u.cur = 0;
  int nres;
  if (u.stop) {
    lua_pushboolean(T, 0);
    pushstop(&u);
    lua_pushboolean(T, 1);
    nres = 3;
  } else if (!r) {
    lua_pushboolean(T, 1);
    nres = 1;
  } else {
    lua_pushboolean(T, 0);
    struct Err e = {&u, U, 0, 0};
    if (lua_istable(U, -1) && lua_getmetatable(U, -1)) {
      lua_rawgetp(U, LUA_REGISTRYINDEX, &EM);
      e.em = lua_rawequal(U, -1, -2);
      lua_pop(U, 1);
      lua_rawgetp(U, LUA_REGISTRYINDEX, &H);
      e.h = lua_rawequal(U, -1, -2);
      lua_pop(U, 2);
    }
    lua_pushcfunction(T, errin);
    lua_pushlightuserdata(T, &e);
    lua_pushvalue(T, A_OBJS);
    lua_pushvalue(T, A_OBJMT);
    lua_pcall(T, 3, 1, 0);
    lua_pushboolean(T, 0);
    lua_pushboolean(T, e.em);
    nres = 4;
  }
  u.closing = 1;
  us = &u;
  lua_close(U);
  us = u.up;
  lua_setallocf(T, u.ta, u.tu);
  if (u.att)
    acct_ldetach(u.la);
  lua_pushnil(T);
  lua_rawsetp(T, LUA_REGISTRYINDEX, &u);
  lua_pushnil(T);
  lua_rawsetp(T, LUA_REGISTRYINDEX, &u.gen);
  if (nres == 4) {
    pushtrace(T, &u);
    nres = 5;
  }
  return nres;
}
int luaopen_usand(lua_State *L) {
  lua_newtable(L);
  lua_pushcfunction(L, l_run);
  lua_setfield(L, -2, "run");
  lua_pushcfunction(L, l_where);
  lua_setfield(L, -2, "where");
  return 1;
}
