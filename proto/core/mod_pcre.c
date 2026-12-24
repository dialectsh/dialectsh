// mod_pcre.c - Lua module "pcre": PCRE2 (8-bit, UTF) for rg and grep -P. SPDX-License-Identifier: MIT
// No process globals: every compiled pattern owns its match data and match context; all state lives in userdata.
// Compiled with the Lua headers only (no shim): libc malloc is used through the PCRE2 general context, freed by __gc.
// Untrusted or under a policy, that context charges the run account (core/acct.h): the compiled code, the match data
// and the backtracking frames. Past it a compile or a match fails, and the message names the limit.
#define PCRE2_CODE_UNIT_WIDTH 8
#include <pcre2.h>
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <string.h>
#include <stdlib.h>
#include "lua.h"
#include "lauxlib.h"
#include "acct.h"
int vp_pending_sig(void);
void vp_checkint(lua_State *L);
#define RE "dsh.pcre"
typedef struct {
  pcre2_code *code;
  pcre2_match_data *md;
  pcre2_match_context *mc;
  pcre2_general_context *gc;
  const char *lit;
  size_t litn;
  int fixed; // literal fast path: a case-sensitive literal pattern
  char *litbuf;
} Re;
static Re *chk(lua_State *L) {
  Re *r = luaL_checkudata(L, 1, RE);
  if (!r->code)
    luaL_error(L, "pattern closed");
  return r;
}
static int re_gc(lua_State *L) {
  Re *r = luaL_checkudata(L, 1, RE);
  if (r->md)
    pcre2_match_data_free(r->md);
  if (r->mc)
    pcre2_match_context_free(r->mc);
  if (r->code)
    pcre2_code_free(r->code);
  if (r->gc)
    pcre2_general_context_free(r->gc);
  free(r->litbuf);
  memset(r, 0, sizeof *r);
  return 0;
}
// PCRE2's text for rc; for want of memory that the account refused, the account's
static const char *emsg(int rc, char *m, size_t n) {
  if ((rc == PCRE2_ERROR_NOMEMORY || rc == PCRE2_ERROR_HEAP_FAILED) && acct_hit)
    return acct_msg(m, n, acct_hit);
  pcre2_get_error_message(rc, (PCRE2_UCHAR *)m, n);
  return m;
}
static int pusherr(lua_State *L, int rc, PCRE2_SIZE off) {
  char m[320];
  emsg(rc, m, sizeof m);
  lua_pushnil(L);
  lua_pushstring(L, m);
  lua_pushinteger(L, (lua_Integer)off);
  return 3;
}
static void *gmalloc(size_t n, void *a) {
  return acct_malloc(a, n);
}
static void gfree(void *p, void *a) {
  (void)a;
  acct_free(p);
}
static int nomem(lua_State *L) {
  char m[320];
  if (acct_hit)
    return luaL_error(L, "pcre: %s", acct_msg(m, sizeof m, acct_hit));
  return luaL_error(L, "pcre: out of memory");
}
// pcre.compile(pattern, flags) flags: i m s x (as perl), u (UTF+UCP, invalid UTF tolerated), L (pattern is a literal),
// n (no UTF), J (a name may name several groups), U (UTF+UCP for subjects known to be valid UTF-8: the DFA matcher
// works; jq's regexes), D (jq: deep patterns and long subjects, as Oniguruma allows them; the match limit still bounds
// the time)
static int l_compile(lua_State *L) {
  size_t n, fn;
  const char *p = luaL_checklstring(L, 1, &n);
  const char *f = luaL_optlstring(L, 2, "", &fn);
  uint32_t o = 0;
  int lit = 0, deep = 0;
  for (size_t i = 0; i < fn; i++)
    switch (f[i]) {
    case 'i':
      o |= PCRE2_CASELESS;
      break;
    case 'm':
      o |= PCRE2_MULTILINE;
      break;
    case 's':
      o |= PCRE2_DOTALL;
      break;
    case 'x':
      o |= PCRE2_EXTENDED;
      break;
    case 'u':
      o |= PCRE2_UTF | PCRE2_UCP | PCRE2_MATCH_INVALID_UTF;
      break;
    case 'L':
      o |= PCRE2_LITERAL;
      lit = 1;
      break;
    case 'n':
      break;
    case 'J':
      o |= PCRE2_DUPNAMES;
      break;
    case 'U':
      o |= PCRE2_UTF | PCRE2_UCP;
      break;
    case 'D':
      deep = 1;
      break;
    default:
      return luaL_error(L, "pcre.compile: unknown flag '%c'", f[i]);
    }
  if (lit)
    o &= ~PCRE2_UCP; // not allowed with PCRE2_LITERAL (a literal has no classes)
  Re *r = lua_newuserdatauv(L, sizeof *r, 0);
  memset(r, 0, sizeof *r);
  luaL_setmetatable(L, RE);
  // libc malloc/free; restricted: charged to the run account
  Acct *a = vp_acct();
  acct_hit = NULL;
  r->gc = a ? pcre2_general_context_create(gmalloc, gfree, a) : pcre2_general_context_create(NULL, NULL, NULL);
  if (!r->gc)
    return nomem(L);
  pcre2_compile_context *cc = pcre2_compile_context_create(r->gc);
  if (!cc)
    return nomem(L);
  pcre2_set_newline(cc, PCRE2_NEWLINE_LF);
  pcre2_set_parens_nest_limit(cc, deep ? 1000 : 250);
  int rc;
  PCRE2_SIZE off;
  r->code = pcre2_compile((PCRE2_SPTR)p, n, o, &rc, &off, cc);
  pcre2_compile_context_free(cc);
  if (!r->code) {
    lua_pop(L, 1);
    return pusherr(L, rc, off);
  }
  // match data: made at the first match (see md())
  r->mc = pcre2_match_context_create(r->gc);
  if (!r->mc)
    return nomem(L);
  // grep -P: a small backtracking depth; jq: a group repeated once per character of a long string is ordinary
  pcre2_set_match_limit(r->mc, 10000000);
  pcre2_set_depth_limit(r->mc, deep ? 10000000 : 10000);
  // the backtracking frames' heap (KiB): 1 GiB for jq's deep mode, else 64 MiB (PCRE2's own default is 20 GB: a frame
  // holds every capture, so many groups times the depth limit went far past any cap). See shrink() too
  pcre2_set_heap_limit(r->mc, deep ? 1u << 20 : 64u * 1024);
  if (lit && !(o & PCRE2_CASELESS) && n > 0) {
    r->litbuf = malloc(n);
    if (!r->litbuf)
      return luaL_error(L, "pcre.compile: out of memory");
    memcpy(r->litbuf, p, n);
    r->lit = r->litbuf;
    r->litn = n;
  }
  return 1;
}
// the match data, made when a match needs it: its vector holds two offsets per group, 128 KiB for 8,000 groups, and
// thousands of live regexes that never match kept theirs (1.7 GB)
static pcre2_match_data *md(lua_State *L, Re *r) {
  acct_hit = NULL;
  if (!r->md && !(r->md = pcre2_match_data_create_from_pattern(r->code, r->gc)))
    nomem(L);
  return r->md;
}
// after a match, its results copied out: match data whose frames grew past 1 MiB, or whose vector is over 64 KiB, is
// freed (made again by the next match), so a regex that stays alive keeps neither
static void shrink(Re *r) {
  if (!r->md ||
      (pcre2_get_match_data_heapframes_size(r->md) <= (1u << 20) && pcre2_get_match_data_size(r->md) <= (64u << 10)))
    return;
  pcre2_match_data_free(r->md);
  r->md = NULL;
}
// one match from init (0-based). \K in a group that a lookaround calls can put the match's start past its end, or before
// init: no caller could take it as text or search on after it, so it is refused, as pcre2_substitute() does
static int match_from(lua_State *L, Re *r, const char *s, size_t n, size_t init, uint32_t opts) {
  int rc = pcre2_match(r->code, (PCRE2_SPTR)s, n, init, opts, md(L, r), r->mc);
  if (rc < 0)
    return rc;
  PCRE2_SIZE *ov = pcre2_get_ovector_pointer(r->md);
  return ov[0] > ov[1] || ov[0] < init ? PCRE2_ERROR_BADSUBSPATTERN : rc;
}
static uint32_t mopts(lua_State *L, const char *f);
// re:find(s [, init [, flags]]) -> first, last (1-based, inclusive), cap1, cap2, ... | nil | nil, errmsg; flags as in
// re:exec: with V, and a regex compiled with U, a loop over one long line does not check all the rest of it each time
static int find_(lua_State *L) {
  Re *r = chk(L);
  size_t n;
  const char *s = luaL_checklstring(L, 2, &n);
  lua_Integer init = luaL_optinteger(L, 3, 1);
  if (init < 1)
    init = 1;
  if ((size_t)init > n + 1) {
    lua_pushnil(L);
    return 1;
  }
  uint32_t mo = mopts(L, luaL_optstring(L, 4, ""));
  int rc = match_from(L, r, s, n, init - 1, mo);
  if (rc == PCRE2_ERROR_NOMATCH) {
    lua_pushnil(L);
    return 1;
  }
  if (rc < 0) {
    char m[320];
    lua_pushnil(L);
    lua_pushstring(L, emsg(rc, m, sizeof m));
    return 2;
  }
  PCRE2_SIZE *ov = pcre2_get_ovector_pointer(r->md);
  lua_pushinteger(L, ov[0] + 1);
  lua_pushinteger(L, ov[1]);
  luaL_checkstack(L, rc + 2, "captures");
  for (int i = 1; i < rc; i++) {
    if (ov[2 * i] == PCRE2_UNSET)
      lua_pushboolean(L, 0);
    else
      lua_pushlstring(L, s + ov[2 * i], ov[2 * i + 1] - ov[2 * i]);
  }
  return 2 + rc - 1;
}
static int l_find(lua_State *L) {
  int k = find_(L);
  shrink(chk(L));
  return k;
}
// one line [ls,le) (LF excluded): match?  -1 on error (limits); the line is a separate subject so ^ $ \s [^x] cannot
// cross lines
static int line_match(Re *r, const char *b, size_t ls, size_t le) {
  if (r->lit)
    return le - ls >= r->litn && memmem(b + ls, le - ls, r->lit, r->litn) != NULL;
  int rc = pcre2_match(r->code, (PCRE2_SPTR)b + ls, le - ls, 0, 0, r->md, r->mc);
  if (rc >= 0)
    return 1;
  if (rc == PCRE2_ERROR_NOMATCH)
    return 0;
  return rc == PCRE2_ERROR_NOMEMORY && acct_hit ? -2 : -1;
}
// re:lines(buf, pos0, invert, max) -> array {ls0, le0, ...} (0-based, LF excluded), next pos0 (== #buf when done)
// Scans whole lines of buf from pos0; reports lines that match (or do not, with invert); stops after max lines.
static int l_lines(lua_State *L) {
  Re *r = chk(L);
  size_t n;
  const char *b = luaL_checklstring(L, 2, &n);
  size_t pos = luaL_optinteger(L, 3, 0);
  int inv = lua_toboolean(L, 4);
  lua_Integer max = luaL_optinteger(L, 5, 1 << 30), got = 0;
  lua_newtable(L);
  lua_Integer k = 0;
  int cancelled = 0;
  if (!r->lit)
    md(L, r);
  while (pos < n && got < max) {
    // cancellation point, every line: one match is bounded by the match limit, a run of lines was not
    if (vp_pending_sig()) {
      cancelled = 1;
      break;
    }
    if (r->lit && !inv) { // jump straight to the next occurrence, then widen to its line
      const char *h = memmem(b + pos, n - pos, r->lit, r->litn);
      if (!h) {
        pos = n;
        break;
      }
      size_t at = h - b;
      const char *nl;
      size_t ls = at;
      while (ls > pos && b[ls - 1] != '\n')
        ls--;
      nl = memchr(b + at, '\n', n - at);
      size_t le = nl ? (size_t)(nl - b) : n;
      if (memchr(b + ls, '\n', at - ls) == NULL &&
          (le - ls >= r->litn)) { // the literal itself cannot contain LF unless the pattern does
        if (!memchr(r->lit, '\n', r->litn)) {
          lua_pushinteger(L, ls);
          lua_rawseti(L, -2, ++k);
          lua_pushinteger(L, le);
          lua_rawseti(L, -2, ++k);
          got++;
        }
      }
      pos = le + 1;
      continue;
    }
    const char *nl = memchr(b + pos, '\n', n - pos);
    size_t le = nl ? (size_t)(nl - b) : n;
    int m = line_match(r, b, pos, le);
    if (m < 0) {
      shrink(r);
      if (m == -2)
        return nomem(L);
      return luaL_error(L, "matching limit exceeded");
    } // neither a match nor none
    if (m != inv) {
      lua_pushinteger(L, pos);
      lua_rawseti(L, -2, ++k);
      lua_pushinteger(L, le);
      lua_rawseti(L, -2, ++k);
      got++;
    }
    pos = le + 1;
  }
  shrink(r);
  if (cancelled)
    vp_checkint(L);
  lua_pushinteger(L, pos > n ? n : pos);
  return 2;
}
// pcre.countnl(buf, from0, to0) -> number of LF in buf[from,to)
static int l_countnl(lua_State *L) {
  size_t n;
  const char *b = luaL_checklstring(L, 1, &n);
  size_t f = luaL_checkinteger(L, 2), t = luaL_checkinteger(L, 3), c = 0;
  if (t > n)
    t = n;
  while (f < t) {
    const char *p = memchr(b + f, '\n', t - f);
    if (!p)
      break;
    c++;
    f = p - b + 1;
  }
  lua_pushinteger(L, c);
  return 1;
}
// pcre.back(buf, pos0, k) -> start offset of the line k lines before the line starting at pos0 (clamped at 0)
static int l_back(lua_State *L) {
  size_t n;
  const char *b = luaL_checklstring(L, 1, &n);
  size_t p = luaL_checkinteger(L, 2);
  lua_Integer k = luaL_checkinteger(L, 3);
  if (p > n)
    p = n; // a position past the end (or negative) read before the buffer's end
  while (k-- > 0 && p > 0) {
    p--;
    while (p > 0 && b[p - 1] != '\n')
      p--;
  }
  lua_pushinteger(L, p);
  return 1;
}
// pcre.fwd(buf, pos0, k) -> offset after skipping k lines from pos0 (clamped at #buf)
static int l_fwd(lua_State *L) {
  size_t n;
  const char *b = luaL_checklstring(L, 1, &n);
  size_t p = luaL_checkinteger(L, 2);
  lua_Integer k = luaL_checkinteger(L, 3);
  while (k-- > 0 && p < n) {
    const char *q = memchr(b + p, '\n', n - p);
    p = q ? (size_t)(q - b) + 1 : n;
  }
  lua_pushinteger(L, p);
  return 1;
}
// pcre.lastnl(buf) -> 1-based index of the last LF, 0 if none
static int l_lastnl(lua_State *L) {
  size_t n;
  const char *b = luaL_checklstring(L, 1, &n);
  const char *p = n ? memrchr(b, '\n', n) : NULL;
  lua_pushinteger(L, p ? p - b + 1 : 0);
  return 1;
}
static int l_ncap(lua_State *L) {
  Re *r = chk(L);
  uint32_t c = 0;
  pcre2_pattern_info(r->code, PCRE2_INFO_CAPTURECOUNT, &c);
  lua_pushinteger(L, c);
  return 1;
}
// re:anybyte() -> whether \C is in the pattern: a match may then end inside a character, where no find with V may start
static int l_anybyte(lua_State *L) {
  Re *r = chk(L);
  uint32_t c = 0;
  pcre2_pattern_info(r->code, PCRE2_INFO_HASBACKSLASHC, &c);
  lua_pushboolean(L, c != 0);
  return 1;
}
static int l_close(lua_State *L) {
  return re_gc(L);
}
static int l_version(lua_State *L) {
  char v[64];
  pcre2_config(PCRE2_CONFIG_VERSION, v);
  lua_pushstring(L, v);
  return 1;
}
// re:names() -> {name = group number, ...}, true when a name is used twice ((?J)), {{name, group}, ...} (every entry)
static int l_names(lua_State *L) {
  Re *r = chk(L);
  uint32_t cnt = 0, size = 0;
  PCRE2_SPTR tab = NULL;
  int dup = 0;
  pcre2_pattern_info(r->code, PCRE2_INFO_NAMECOUNT, &cnt);
  pcre2_pattern_info(r->code, PCRE2_INFO_NAMEENTRYSIZE, &size);
  pcre2_pattern_info(r->code, PCRE2_INFO_NAMETABLE, &tab);
  lua_createtable(L, 0, (int)cnt);
  lua_createtable(L, (int)cnt, 0);
  for (uint32_t i = 0; i < cnt; i++) {
    PCRE2_SPTR e = tab + i * size;
    int g = (e[0] << 8) | e[1];
    lua_getfield(L, -2, (const char *)(e + 2));
    if (!lua_isnil(L, -1))
      dup = 1;
    lua_pop(L, 1);
    lua_pushinteger(L, g);
    lua_setfield(L, -3, (const char *)(e + 2));
    lua_createtable(L, 2, 0);
    lua_pushstring(L, (const char *)(e + 2));
    lua_rawseti(L, -2, 1);
    lua_pushinteger(L, g);
    lua_rawseti(L, -2, 2);
    lua_rawseti(L, -2, (lua_Integer)i + 1);
  }
  lua_pushboolean(L, dup);
  lua_insert(L, -2);
  return 3;
}
static uint32_t mopts(lua_State *L, const char *f) {
  uint32_t o = 0;
  for (; *f; f++)
    switch (*f) {
    case 'A':
      o |= PCRE2_ANCHORED;
      break;
    case 'E':
      o |= PCRE2_ENDANCHORED;
      break;
    case 'N':
      o |= PCRE2_NOTEMPTY;
      break;
    case 'S':
      o |= PCRE2_NOTEMPTY_ATSTART;
      break;
    case 'V':
      o |= PCRE2_NO_UTF_CHECK;
      break;
    default:
      luaL_error(L, "pcre: unknown match flag '%c'", *f);
    }
  return o;
}
// re:exec(s [, init [, flags]]) -> {[0] = {first, last}, [i] = {first, last} | false} (1-based, inclusive) | nil | nil,
// errmsg flags: A anchored, E end-anchored, N not empty, S not empty at the start (jq's regex builtins need the
// offsets)
static int exec_(lua_State *L) {
  Re *r = chk(L);
  size_t n;
  const char *s = luaL_checklstring(L, 2, &n);
  lua_Integer init = luaL_optinteger(L, 3, 1);
  const char *f = luaL_optstring(L, 4, "");
  if (init < 1)
    init = 1;
  if ((size_t)init > n + 1) {
    lua_pushnil(L);
    return 1;
  }
  uint32_t mo = mopts(L, f);
  int rc = match_from(L, r, s, n, init - 1, mo);
  if (rc == PCRE2_ERROR_NOMATCH) {
    lua_pushnil(L);
    return 1;
  }
  if (rc < 0) {
    char m[320];
    lua_pushnil(L);
    lua_pushstring(L, emsg(rc, m, sizeof m));
    return 2;
  }
  PCRE2_SIZE *ov = pcre2_get_ovector_pointer(r->md);
  uint32_t nc = 0;
  pcre2_pattern_info(r->code, PCRE2_INFO_CAPTURECOUNT, &nc);
  lua_createtable(L, (int)nc, 1);
  for (uint32_t i = 0; i <= nc; i++) {
    if ((int)i >= rc || ov[2 * i] == PCRE2_UNSET)
      lua_pushboolean(L, 0);
    else {
      lua_createtable(L, 2, 0);
      lua_pushinteger(L, ov[2 * i] + 1);
      lua_rawseti(L, -2, 1);
      lua_pushinteger(L, ov[2 * i + 1]);
      lua_rawseti(L, -2, 2);
    }
    lua_rawseti(L, -2, i);
  }
  return 1;
}
static int l_exec(lua_State *L) {
  int k = exec_(L);
  shrink(chk(L));
  return k;
}
// re:longest(s, init [, flags]) -> first, last (1-based, inclusive) of the leftmost match at or after init, the
// longest one there (DFA; flag A anchors it at init) | nil | nil, errmsg (the DFA cannot run the pattern, or limits)
static int longest_(lua_State *L) {
  Re *r = chk(L);
  size_t n;
  const char *s = luaL_checklstring(L, 2, &n);
  lua_Integer init = luaL_checkinteger(L, 3);
  const char *f = luaL_optstring(L, 4, "");
  if (init < 1 || (size_t)init > n + 1) {
    lua_pushnil(L);
    return 1;
  }
  uint32_t mo = mopts(L, f);
  pcre2_match_data *d = md(L, r);
  int sws[1000], *ws = sws;
  size_t wn = 1000;
  int rc;
  for (;;) {
    rc = pcre2_dfa_match(r->code, (PCRE2_SPTR)s, n, init - 1, mo, d, r->mc, ws, wn);
    if (rc != PCRE2_ERROR_DFA_WSSIZE || wn >= 1000000)
      break;
    // (a larger pattern needs a larger workspace)
    if (ws != sws)
      free(ws);
    wn *= 10;
    ws = malloc(wn * sizeof *ws);
    if (!ws)
      return luaL_error(L, "pcre: out of memory");
  }
  if (ws != sws)
    free(ws);
  if (rc == PCRE2_ERROR_NOMATCH) {
    lua_pushnil(L);
    return 1;
  }
  if (rc < 0) {
    char m[320];
    lua_pushnil(L);
    lua_pushstring(L, emsg(rc, m, sizeof m));
    return 2;
  }
  PCRE2_SIZE *ov = pcre2_get_ovector_pointer(r->md);
  lua_pushinteger(L, ov[0] + 1);
  lua_pushinteger(L, ov[1]);
  return 2;
}
static int l_longest(lua_State *L) {
  int k = longest_(L);
  shrink(chk(L));
  return k;
}
static const luaL_Reg M[] = {{"find", l_find}, {"exec", l_exec},   {"longest", l_longest}, {"lines", l_lines},
                             {"ncap", l_ncap}, {"names", l_names}, {"close", l_close},     {"anybyte", l_anybyte},
                             {0, 0}};
int luaopen_pcre(lua_State *L) {
  luaL_newmetatable(L, RE);
  lua_pushcfunction(L, re_gc);
  lua_setfield(L, -2, "__gc");
  luaL_newlib(L, M);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  lua_newtable(L);
  lua_pushcfunction(L, l_compile);
  lua_setfield(L, -2, "compile");
  lua_pushcfunction(L, l_version);
  lua_setfield(L, -2, "version");
  lua_pushcfunction(L, l_countnl);
  lua_setfield(L, -2, "countnl");
  lua_pushcfunction(L, l_back);
  lua_setfield(L, -2, "back");
  lua_pushcfunction(L, l_fwd);
  lua_setfield(L, -2, "fwd");
  lua_pushcfunction(L, l_lastnl);
  lua_setfield(L, -2, "lastnl");
  return 1;
}
