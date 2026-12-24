// mod_gzc.c - Lua module "dgzc": the gzip codec of dialectsh scripts (spec/16 §4) on zlib. SPDX-License-Identifier: MIT
// New code for the File API, written from zlib's manual (zlib.h): kept separate from mod_gz.c.
// A context compresses to the gzip format (RFC 1952) or decompresses it; decompressed output is counted while it is
// made and stops past the caller's cap, so a bomb never fills memory; nothing is sized from a header. Several members
// are read one after another, as gzip -d does. Stateless otherwise: each context owns its z_stream.
#include <zlib.h>
#include <string.h>
#include <stdlib.h>
#include <sys/types.h>
#include "lua.h"
#include "lauxlib.h"
#include "modio.h"
#include "acct.h"
#define GCTX "dsh.dgzc.ctx"
#define OB 65536
typedef struct {
  z_stream z;
  int dec, live, inmember, members;
} Gc;
// untrusted or under a policy, zlib's state is charged to the run account (core/acct.h)
static voidpf zal(voidpf a, uInt n, uInt m) {
  return acct_malloc(a, (size_t)n * m);
}
static void zfr(voidpf a, voidpf p) {
  (void)a;
  acct_free(p);
}
static _Thread_local char memm[320];
static const char *mwhy(void) {
  return acct_hit ? acct_msg(memm, sizeof memm, acct_hit) : "out of memory";
}
static Gc *ckg(lua_State *L) {
  Gc *g = luaL_checkudata(L, 1, GCTX);
  if (!g->live)
    luaL_error(L, "the gzip stream is closed");
  return g;
}
static int g_gc(lua_State *L) {
  Gc *g = luaL_checkudata(L, 1, GCTX);
  if (g->live) {
    if (g->dec)
      inflateEnd(&g->z);
    else
      deflateEnd(&g->z);
  }
  g->live = 0;
  return 0;
}
// dgzc.new("c", level) | dgzc.new("d") -> context
static int l_new(lua_State *L) {
  const char *m = luaL_checkstring(L, 1);
  int lvl = (int)luaL_optinteger(L, 2, 6);
  Gc *g = lua_newuserdatauv(L, sizeof *g, 0);
  memset(g, 0, sizeof *g);
  luaL_setmetatable(L, GCTX);
  g->dec = *m == 'd';
  acct_hit = NULL;
  {
    Acct *a = vp_acct();
    if (a) {
      g->z.zalloc = zal;
      g->z.zfree = zfr;
      g->z.opaque = a;
    }
  }
  // windowBits 15 + 16: the gzip wrapper, header and trailer (CRC-32, size) made and checked by zlib
  int r = g->dec ? inflateInit2(&g->z, 15 + 16) : deflateInit2(&g->z, lvl, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY);
  if (r != Z_OK)
    return luaL_error(L, "gzip: %s", r == Z_STREAM_ERROR ? "bad level" : mwhy());
  g->live = 1;
  return 1;
}
static int fail(lua_State *L, const char *why, const char *msg) {
  lua_pushnil(L);
  lua_pushstring(L, why);
  lua_pushstring(L, msg ? msg : "");
  return 3;
}
// one step over the input; end: finish the member (compression). -> 0 with the output pushed, or 3 (nil, why, msg)
static int gstep(lua_State *L, Gc *g, const unsigned char *s, size_t n, int end, lua_Integer max, int part,
                 size_t *usedp) {
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  lua_Integer made = 0;
  size_t used = 0;
  acct_hit = NULL;
  for (;;) {
    // zero bytes after a member are padding (a tape's block, RFC 1952 readers skip it); then only a member may follow
    if (g->dec && g->members && !g->inmember) {
      while (used < n && !s[used])
        used++;
      if (used < n && s[used] != 0x1f)
        return fail(L, "data", "trailing data after the last gzip member");
    }
    unsigned char *p = (unsigned char *)luaL_prepbuffsize(&b, OB);
    size_t ia = n - used > (1u << 30) ? (1u << 30) : n - used;
    g->z.next_in = (Bytef *)s + used;
    g->z.avail_in = (uInt)ia;
    g->z.next_out = p;
    g->z.avail_out = OB;
    int r;
    if (!g->dec)
      r = deflate(&g->z, end ? Z_FINISH : Z_NO_FLUSH);
    else {
      if (!ia && !g->inmember)
        break;
      r = inflate(&g->z, Z_NO_FLUSH);
      // not gzip at all: the first member's header is wrong; after a member, what follows must be another one
      if (r == Z_NEED_DICT || r == Z_DATA_ERROR) {
        const char *m = g->z.msg ? g->z.msg : "invalid compressed data";
        int hdr = !strcmp(m, "incorrect header check") || !strcmp(m, "unknown compression method");
        if (hdr && g->members)
          return fail(L, "data", "trailing data after the last gzip member");
        return fail(L, hdr && !g->members ? "format" : "data", m);
      }
      if (r == Z_MEM_ERROR)
        return fail(L, "data", mwhy());
    }
    size_t got = OB - g->z.avail_out;
    used += ia - g->z.avail_in;
    luaL_addsize(&b, got);
    made += (lua_Integer)got;
    if (part && made >= max) {
      if (g->dec && r == Z_STREAM_END) {
        g->members++;
        g->inmember = 0;
        inflateReset(&g->z);
      } else if (g->dec)
        g->inmember = 1;
      break;
    }
    if (max >= 0 && made > max)
      return fail(L, "tooLarge", NULL);
    if (vp_pending_sig())
      vp_checkint(L);
    if (g->dec) {
      if (r == Z_STREAM_END) {
        g->members++;
        g->inmember = 0;
        inflateReset(&g->z);
        if (used == n)
          break;
        continue;
      }
      g->inmember = 1;
      if (used == n && got < OB)
        break;
      if (r == Z_BUF_ERROR && got == 0 && used == n)
        break;
    } else {
      if (end ? r == Z_STREAM_END : (used == n && got < OB))
        break;
    }
  }
  if (usedp)
    *usedp = used;
  luaL_pushresult(&b);
  return 0;
}
// ctx:feed(text [, max]) -> output | nil, why, msg ; why: tooLarge, format, data
// part: stop once max bytes are out, and say how much of the text was taken: -> output, bytes taken
static int g_feed(lua_State *L) {
  Gc *g = ckg(L);
  size_t n, used = 0;
  const char *s = luaL_checklstring(L, 2, &n);
  lua_Integer max = luaL_optinteger(L, 3, -1);
  int part = lua_toboolean(L, 4) && max > 0;
  int r = gstep(L, g, (const unsigned char *)s, n, 0, max, part, &used);
  if (r)
    return r;
  if (part) {
    lua_pushinteger(L, (lua_Integer)used);
    return 2;
  }
  return 1;
}
// ctx:finish() -> the last output | nil, "eof" (decompression: the input ended inside a member, or held none)
static int g_finish(lua_State *L) {
  Gc *g = ckg(L);
  if (g->dec) {
    if (g->inmember || !g->members)
      return fail(L, g->members || g->inmember ? "eof" : "format", NULL);
    lua_pushliteral(L, "");
    return 1;
  }
  int r = gstep(L, g, (const unsigned char *)"", 0, 1, -1, 0, NULL);
  return r ? r : 1;
}
static int l_version(lua_State *L) {
  lua_pushstring(L, zlibVersion());
  return 1;
}
int luaopen_dgzc(lua_State *L) {
  static const luaL_Reg F[] = {{"new", l_new}, {"version", l_version}, {0, 0}};
  static const luaL_Reg C[] = {{"feed", g_feed}, {"finish", g_finish}, {"close", g_gc}, {0, 0}};
  luaL_newmetatable(L, GCTX);
  lua_pushcfunction(L, g_gc);
  lua_setfield(L, -2, "__gc");
  luaL_newlib(L, C);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newlib(L, F);
  return 1;
}
