// SPDX-License-Identifier: MIT
// vp_pool.c - the Lua states that strands run in: made, kept for the next strand and taken on for an account
// (vp_getstate, vp_putstate), the signal an error value stands for (vp_sigerr), and the question a utility's open asks
// the policy's hook in such a state (vp_askopen). A move out of core/vp.c. MIT
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include "acct.h"
#include "vp_int.h"
#include "vp_strand.h"
// A thread of ours that calls Lua itself has no protected call around it: there a refused allocation (a string pushed,
// a field looked up) is a panic, which ends the whole shell. So what such code pushes and reads, it does in small
// functions run by lua_pcall, as those below; lua_pushcfunction, lua_pushlightuserdata, raw reads of what is already on
// the stack and lua_next allocate nothing
//
// the function R.chunkflush, or nil
static int flusher(lua_State *L) {
  if (lua_getglobal(L, "R") == LUA_TTABLE)
    lua_getfield(L, -1, "chunkflush");
  return lua_isfunction(L, -1) ? 1 : 0;
}
static int resetstate(lua_State *L) {
  lua_getglobal(L, "__reset");
  lua_call(L, 0, 1);
  return 1;
}
// a state made for the pool (a strand's, or the one a utility's open asks the policy in) passes on the bytecode of
// the library files it compiled (R.chunkflush), so the next one loads them without compiling them again: under a
// policy no state goes back to the pool, and each open a utility makes boots a new one (spec/06 "Policy")
static lua_State *newpooled(void) {
  lua_State *L = vp_mkstate();
  if (!L)
    return 0;
  lua_pushcfunction(L, flusher);
  if (!lua_pcall(L, 0, 1, 0) && lua_isfunction(L, -1))
    lua_pcall(L, 0, 0, 0);
  lua_settop(L, 0);
  return L;
}
static lua_State *pool[16];
static int npool;
static pthread_mutex_t poolmu = PTHREAD_MUTEX_INITIALIZER;
int vp_poolmax = 8;
// a state for strand code, taken on for account a (all it holds is charged while it is used; force: a policy hook's,
// charged but never refused). 0: no memory, or a cannot hold it (acct_hit says which)
// cancellation hook only while strand code runs: never during boot or reset
lua_State *vp_getstate(Acct *a, int force) {
  lua_State *L = 0;
  pthread_mutex_lock(&poolmu);
  if (npool)
    L = pool[--npool];
  pthread_mutex_unlock(&poolmu);
  if (!L)
    L = newpooled();
  if (!L)
    return 0;
  if (!acct_lattach(acct_lof(L), a, force)) {
    lua_settop(L, 0);
    pthread_mutex_lock(&poolmu);
    if (npool < vp_poolmax) {
      pool[npool++] = L;
      L = 0;
    }
    pthread_mutex_unlock(&poolmu);
    if (L)
      lua_close(L);
    return 0;
  }
  return L;
}
// the reset runs charged and is never refused for memory; then the account is given back what the state holds
void vp_putstate(lua_State *L) {
  AcctL *s = acct_lof(L);
  hk_leave(L);
  lua_sethook(L, 0, 0, 0);
  lua_settop(L, 0);
  acct_lforce(s);
  lua_pushcfunction(L, resetstate);
  int clean = !lua_pcall(L, 0, 1, 0) && lua_toboolean(L, -1); /* a reset that fails: the state is closed */
  lua_settop(L, 0);
  acct_ldetach(s);
  pthread_mutex_lock(&poolmu);
  if (clean && npool < vp_poolmax) {
    pool[npool++] = L;
    L = 0;
  }
  pthread_mutex_unlock(&poolmu);
  if (L)
    lua_close(L);
}
// the signal an error stands for ({k="sig",n=N}: cancelled outside the body), else 0
static int sigof(lua_State *L) {
  lua_getfield(L, 1, "k");
  const char *k = lua_tostring(L, -1);
  if (!k || strcmp(k, "sig"))
    return 0;
  lua_getfield(L, 1, "n");
  return 1;
}
int vp_sigerr(lua_State *L) {
  if (!lua_istable(L, -1) || !lua_checkstack(L, 2))
    return 0;
  lua_pushcfunction(L, sigof);
  lua_pushvalue(L, -2);
  int n = lua_pcall(L, 1, 1, 0) ? 0 : (int)lua_tointeger(L, -1);
  lua_pop(L, 1);
  return n;
}
// what vp_askopen asks: the hook's entry and its arguments
typedef struct {
  const char *path, *real, *mode;
  int excl;
} Ask;
static int askargs(lua_State *L) {
  const Ask *a = lua_touserdata(L, 1);
  lua_getglobal(L, "__openhook");
  lua_pushstring(L, a->path);
  lua_pushstring(L, a->real);
  lua_pushstring(L, a->mode);
  lua_pushboolean(L, a->excl);
  return 5;
}
int vp_askopen(const char *path, const char *real, const char *mode, int excl) {
  lua_State *L = vp_getstate(vp_cur->acct, 1);
  if (!L)
    return 1; /* no state to ask in: denied */
  Ask a = {path, real, mode, excl};
  int m = vp_cur->mask;
  vp_cur->mask = m + 1; /* signals wait until the answer is there, KILL excepted */
  hk_enter(L, &vp_cur->pend, &vp_cur->mask, vp_hook);
  lua_pushcfunction(L, askargs);
  lua_pushlightuserdata(L, &a);
  int bad = lua_pcall(L, 1, 5, 0) || lua_pcall(L, 4, 1, 0); // no memory to ask: denied
  int deny = bad || !lua_isboolean(L, -1) || lua_toboolean(L, -1), sig = bad ? vp_sigerr(L) : 0;
  vp_cur->mask = m;
  if (sig)
    vp_post(vp_cur, sig); // not the hook's: back to the utility
  vp_putstate(L);
  if (vp_cur->kind == K_APPLET)
    vp_poll();
  return deny;
}
