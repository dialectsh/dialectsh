// SPDX-License-Identifier: MIT
// t/usand.sh: what core/mod_usand.c needs from vp.c, a quarantine for the untrusted state's memory, and probes of the
// trusted state's internals. MIT
// mod_usand.c is compiled with free/realloc renamed to q_free/q_realloc: a freed block is filled with 0xA5 and kept for
// a while (up to QMAX bytes), so a use after free reads poison and fails at once instead of by chance.
#include <stdlib.h>
#include <string.h>
#include <malloc.h>
#include "lua.h"
#include "lauxlib.h"
#include "lstate.h"
#include "acct.h"
static int sig;
char vp_missing; // core/vp.c's vp.MISSING
static int p_missing(lua_State *L) {
  lua_pushlightuserdata(L, &vp_missing);
  return 1;
}
// USAND_ACCT=limit: T charges the run account (core/acct.c) as in dialectsh, with that limit, instead of the cap of its
// own
Acct *vp_acct(void) {
  static int on = -1;
  if (on < 0) {
    const char *e = getenv("USAND_ACCT");
    on = e && *e;
    if (on)
      atomic_store(&acct_run.lim, atoll(e));
  }
  return on ? &acct_run : 0;
}
static int p_acct(lua_State *L) {
  lua_pushinteger(L, (lua_Integer)atomic_load(&acct_run.used));
  return 1;
}
// a pending signal is raised in the trusted state as the runtime does: an error {k = "sig", n = 15}
void vp_checkint(lua_State *L) {
  if (!sig)
    return;
  sig = 0;
  lua_createtable(L, 0, 2);
  lua_pushliteral(L, "sig");
  lua_setfield(L, -2, "k");
  lua_pushinteger(L, 15);
  lua_setfield(L, -2, "n");
  lua_error(L);
}
int vp_pending_sig(void) {
  return sig;
}
#ifdef USAND_ASAN
void q_free(void *p) {
  free(p);
}
void *q_realloc(void *p, size_t n) {
  return realloc(p, n);
}
#else
enum { QN = 1 << 16 };
static const size_t QMAX = (size_t)64 << 20;
static void *qp[QN];
static size_t qs[QN], qbytes;
static unsigned qh, qt;
void q_free(void *p) {
  if (!p)
    return;
  size_t n = malloc_usable_size(p);
  memset(p, 0xA5, n);
  qp[qt] = p;
  qs[qt] = n;
  qt = (qt + 1) % QN;
  qbytes += n;
  while (qbytes > QMAX || qt == qh) {
    free(qp[qh]);
    qbytes -= qs[qh];
    qh = (qh + 1) % QN;
  }
}
void *q_realloc(void *p, size_t n) {
  if (!p)
    return malloc(n);
  void *q = malloc(n);
  if (!q)
    return 0;
  size_t o = malloc_usable_size(p);
  memcpy(q, p, o < n ? o : n);
  q_free(p);
  return q;
}
#endif
static int p_errjmp(lua_State *L) {
  lua_pushlightuserdata(L, (void *)L->errorJmp);
  return 1;
}
static int p_nccalls(lua_State *L) {
  lua_pushinteger(L, (lua_Integer)L->nCcalls);
  return 1;
}
static int p_allocf(lua_State *L) {
  void *ud;
  lua_Alloc f = lua_getallocf(L, &ud);
  lua_pushlightuserdata(L, (void *)f);
  lua_pushlightuserdata(L, ud);
  return 2;
}
static int p_sig(lua_State *L) {
  sig = lua_toboolean(L, 1);
  return 0;
}
int luaopen_probe(lua_State *L) {
  lua_newtable(L);
  lua_pushcfunction(L, p_errjmp);
  lua_setfield(L, -2, "errjmp");
  lua_pushcfunction(L, p_nccalls);
  lua_setfield(L, -2, "nccalls");
  lua_pushcfunction(L, p_allocf);
  lua_setfield(L, -2, "allocf");
  lua_pushcfunction(L, p_sig);
  lua_setfield(L, -2, "sig");
  lua_pushcfunction(L, p_acct);
  lua_setfield(L, -2, "acct");
  lua_pushcfunction(L, p_missing);
  lua_setfield(L, -2, "missing");
  return 1;
}
