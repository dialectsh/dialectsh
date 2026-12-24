// SPDX-License-Identifier: MIT
// mod_bz2.c - Lua module "dbz2": bzip2 compression and decompression contexts on the vendored libbzip2 1.0.8
// (third_party/bzip2-1.0.8, BZ_NO_STDIO), for Python's bz2 module. The two contexts follow CPython's _bz2 module:
// the same loops, output block sizes and states (eof, needs_input, unused_data), so a caller sees the same chunks.
// A decompressor keeps the input it has not used yet as a Lua string in its user value; nothing else is held.
#define BZ_NO_STDIO
#include <bzlib.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "modio.h"
#include "acct.h"
#define BZC "dsh.dbz2.c"
#define BZD "dsh.dbz2.d"
typedef struct {
  bz_stream s;
  int live, flushed;
} Bc;
typedef struct {
  bz_stream s;
  int live, eof, needs_input, bzerror;
} Bd;
// libbzip2 built with BZ_NO_STDIO calls this when one of its internal checks fails (a bug in it, never the input)
void bz_internal_error(int errcode) {
  (void)errcode;
  abort();
}
// untrusted or under a policy, libbzip2's state is charged to the run account (core/acct.h)
static void *bzal(void *a, int n, int m) {
  return acct_malloc(a, (size_t)n * (size_t)m);
}
static void bzfr(void *a, void *p) {
  (void)a;
  acct_free(p);
}
static void setalloc(bz_stream *s) {
  Acct *a = vp_acct();
  acct_hit = NULL;
  if (a) {
    s->bzalloc = bzal;
    s->bzfree = bzfr;
    s->opaque = a;
  }
}
static _Thread_local char memm[320];
// -> nil, Python exception name, message (CPython's catch_bz2_error); 0 when r is not an error
static int bzerr(lua_State *L, int r) {
  const char *k, *m;
  switch (r) {
  case BZ_OK:
  case BZ_RUN_OK:
  case BZ_FLUSH_OK:
  case BZ_FINISH_OK:
  case BZ_STREAM_END:
    return 0;
  case BZ_PARAM_ERROR:
    k = "ValueError", m = "Internal error - invalid parameters passed to libbzip2";
    break;
  case BZ_MEM_ERROR:
    k = "MemoryError", m = acct_hit ? acct_msg(memm, sizeof memm, acct_hit) : "";
    break;
  case BZ_DATA_ERROR:
  case BZ_DATA_ERROR_MAGIC:
    k = "OSError", m = "Invalid data stream";
    break;
  case BZ_IO_ERROR:
    k = "OSError", m = "Unknown I/O error";
    break;
  case BZ_UNEXPECTED_EOF:
    k = "EOFError", m = "Compressed file ended before the logical end-of-stream was detected";
    break;
  case BZ_SEQUENCE_ERROR:
    k = "RuntimeError", m = "Internal error - Invalid sequence of commands sent to libbzip2";
    break;
  default:
    lua_pushnil(L);
    lua_pushliteral(L, "OSError");
    lua_pushfstring(L, "Unrecognized error from libbzip2: %d", r);
    return 3;
  }
  lua_pushnil(L);
  lua_pushstring(L, k);
  lua_pushstring(L, m);
  return 3;
}
static int fail(lua_State *L, const char *k, const char *m) {
  lua_pushnil(L);
  lua_pushstring(L, k);
  lua_pushstring(L, m);
  return 3;
}
// CPython's output buffer blocks (Include/internal/pycore_blocks_output_buffer.h): the first is 32 KiB, or
// max_length when that is smaller; each later block is the next size, the last repeated
static const size_t BLOCKS[] = {32768, 65536, 262144, 1048576, 4194304, 8388608, 16777216, 16777216, 33554432,
                                33554432, 33554432, 33554432, 67108864, 67108864, 134217728, 134217728, 268435456};
#define NBLOCKS (sizeof BLOCKS / sizeof BLOCKS[0])
typedef struct {
  luaL_Buffer b;
  size_t made, room, k;
  lua_Integer max;
  char *p;
} Out;
// the next block of output space (the current one is full), at most what is left to max_length
static void grow(Out *o, bz_stream *s) {
  if (o->room)
    luaL_addsize(&o->b, o->room);
  o->made += o->room;
  size_t n = BLOCKS[o->k < NBLOCKS ? o->k : NBLOCKS - 1];
  o->k++;
  if (o->max >= 0 && n > (size_t)o->max - o->made)
    n = (size_t)o->max - o->made;
  if (n > UINT_MAX)
    n = UINT_MAX;
  o->p = luaL_prepbuffsize(&o->b, n ? n : 1);
  o->room = n;
  s->next_out = o->p;
  s->avail_out = (unsigned)n;
}
// push the output: the full blocks and what the stream wrote of the current one
static void done(Out *o, bz_stream *s) {
  luaL_addsize(&o->b, o->room - s->avail_out);
  luaL_pushresult(&o->b);
}
static void outinit(lua_State *L, Out *o, bz_stream *s, lua_Integer max) {
  o->made = o->room = o->k = 0;
  o->max = max;
  luaL_buffinit(L, &o->b);
  grow(o, s);
}
// dbz2.compressor(level) -> context | nil, exception, message
static int l_compressor(lua_State *L) {
  int lvl = (int)luaL_optinteger(L, 1, 9);
  if (lvl < 1 || lvl > 9)
    return fail(L, "ValueError", "compresslevel must be between 1 and 9");
  Bc *c = lua_newuserdatauv(L, sizeof *c, 0);
  memset(c, 0, sizeof *c);
  luaL_setmetatable(L, BZC);
  setalloc(&c->s);
  int r = BZ2_bzCompressInit(&c->s, lvl, 0, 0);
  if (r != BZ_OK)
    return bzerr(L, r);
  c->live = 1;
  return 1;
}
static int c_gc(lua_State *L) {
  Bc *c = luaL_checkudata(L, 1, BZC);
  if (c->live)
    BZ2_bzCompressEnd(&c->s);
  c->live = 0;
  return 0;
}
// CPython's compress(): action BZ_RUN until the input is taken, BZ_FINISH until the stream ends
static int crun(lua_State *L, Bc *c, const char *in, size_t n, int action) {
  bz_stream *s = &c->s;
  Out o;
  outinit(L, &o, s, -1);
  s->next_in = (char *)in;
  s->avail_in = 0;
  acct_hit = NULL;
  for (;;) {
    if (s->avail_in == 0 && n > 0) {
      s->avail_in = n > UINT_MAX ? UINT_MAX : (unsigned)n;
      n -= s->avail_in;
    }
    if (action == BZ_RUN && s->avail_in == 0)
      break;
    if (s->avail_out == 0)
      grow(&o, s);
    int r = BZ2_bzCompress(s, action);
    if (bzerr(L, r))
      return 3;
    if (action == BZ_FINISH && r == BZ_STREAM_END) {
      BZ2_bzCompressEnd(s);
      c->live = 0;
      break;
    }
    if (vp_pending_sig())
      vp_checkint(L);
  }
  done(&o, s);
  return 1;
}
static Bc *ckc(lua_State *L) {
  Bc *c = luaL_checkudata(L, 1, BZC);
  return c->live && !c->flushed ? c : NULL;
}
// ctx:compress(data) -> output | nil, exception, message
static int c_compress(lua_State *L) {
  size_t n;
  const char *in = luaL_checklstring(L, 2, &n);
  Bc *c = ckc(L);
  if (!c)
    return fail(L, "ValueError", "Compressor has been flushed");
  return crun(L, c, in, n, BZ_RUN);
}
// ctx:flush() -> the end of the stream | nil, exception, message
static int c_flush(lua_State *L) {
  Bc *c = ckc(L);
  if (!c)
    return fail(L, "ValueError", "Repeated call to flush()");
  c->flushed = 1;
  return crun(L, c, "", 0, BZ_FINISH);
}
// dbz2.decompressor() -> context | nil, exception, message
static int l_decompressor(lua_State *L) {
  Bd *d = lua_newuserdatauv(L, sizeof *d, 1);
  memset(d, 0, sizeof *d);
  luaL_setmetatable(L, BZD);
  setalloc(&d->s);
  int r = BZ2_bzDecompressInit(&d->s, 0, 0);
  if (r != BZ_OK)
    return bzerr(L, r);
  d->live = 1;
  d->needs_input = 1;
  lua_pushliteral(L, "");
  lua_setiuservalue(L, -2, 1);
  return 1;
}
static int d_gc(lua_State *L) {
  Bd *d = luaL_checkudata(L, 1, BZD);
  if (d->live)
    BZ2_bzDecompressEnd(&d->s);
  d->live = 0;
  return 0;
}
// CPython's decompress_buf(): stops at the end of the stream, when the input is used up, or at max_length
static int drun(lua_State *L, Bd *d, const char *in, size_t n, lua_Integer max, size_t *left) {
  bz_stream *s = &d->s;
  Out o;
  outinit(L, &o, s, max);
  s->next_in = (char *)in;
  acct_hit = NULL;
  for (;;) {
    s->avail_in = n > UINT_MAX ? UINT_MAX : (unsigned)n;
    n -= s->avail_in;
    int r = BZ2_bzDecompress(s);
    n += s->avail_in;
    if (bzerr(L, r)) {
      d->bzerror = r;
      d->needs_input = 0;
      return 3;
    }
    if (r == BZ_STREAM_END) {
      // several megabytes that Lua's collector does not count: a file may hold thousands of streams
      BZ2_bzDecompressEnd(s);
      d->live = 0;
      d->eof = 1;
      break;
    }
    if (n == 0)
      break;
    if (s->avail_out == 0) {
      if (max >= 0 && o.made + o.room == (size_t)max)
        break;
      grow(&o, s);
    }
    if (vp_pending_sig())
      vp_checkint(L);
  }
  *left = n;
  done(&o, s);
  return 0;
}
// ctx:decompress(data, max_length) -> output | nil, exception, message
static int d_decompress(lua_State *L) {
  Bd *d = luaL_checkudata(L, 1, BZD);
  size_t n, pn, left = 0;
  const char *in = luaL_checklstring(L, 2, &n);
  lua_Integer max = luaL_optinteger(L, 3, -1);
  if (d->eof)
    return fail(L, "EOFError", "End of stream already reached");
  if (!d->live)
    return fail(L, "ValueError", "the decompressor is closed");
  // re-entering BZ2_bzDecompress() after an error can write out of bounds
  if (d->bzerror)
    return fail(L, "ValueError", "Decompressor is unusable after a previous error");
  lua_getiuservalue(L, 1, 1);
  lua_tolstring(L, -1, &pn);
  if (pn) {
    // input left from an earlier call: the new data goes after it
    lua_pushvalue(L, 2);
    lua_concat(L, 2);
    lua_replace(L, 2);
    in = lua_tolstring(L, 2, &n);
  } else
    lua_pop(L, 1);
  if (drun(L, d, in, n, max, &left)) {
    // the input is dropped with the error
    lua_pushliteral(L, "");
    lua_setiuservalue(L, 1, 1);
    return 3;
  }
  // keep what was not used (as unused data after the end of the stream)
  lua_pushlstring(L, in + (n - left), left);
  lua_setiuservalue(L, 1, 1);
  if (d->eof)
    d->needs_input = 0;
  else
    d->needs_input = left == 0;
  return 1;
}
// ctx:state() -> eof, needs_input, unused input
static int d_state(lua_State *L) {
  Bd *d = luaL_checkudata(L, 1, BZD);
  lua_pushboolean(L, d->eof);
  lua_pushboolean(L, d->needs_input);
  if (d->eof)
    lua_getiuservalue(L, 1, 1);
  else
    lua_pushliteral(L, "");
  return 3;
}
static int l_version(lua_State *L) {
  lua_pushstring(L, BZ2_bzlibVersion());
  return 1;
}
static void meta(lua_State *L, const char *name, const luaL_Reg *m, lua_CFunction gc) {
  luaL_newmetatable(L, name);
  lua_pushcfunction(L, gc);
  lua_setfield(L, -2, "__gc");
  lua_newtable(L);
  luaL_setfuncs(L, m, 0);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
}
int luaopen_dbz2(lua_State *L) {
  static const luaL_Reg F[] = {
      {"compressor", l_compressor}, {"decompressor", l_decompressor}, {"version", l_version}, {0, 0}};
  static const luaL_Reg C[] = {{"compress", c_compress}, {"flush", c_flush}, {"close", c_gc}, {0, 0}};
  static const luaL_Reg D[] = {{"decompress", d_decompress}, {"state", d_state}, {"close", d_gc}, {0, 0}};
  meta(L, BZC, C, c_gc);
  meta(L, BZD, D, d_gc);
  luaL_newlib(L, F);
  return 1;
}
