// mod_zstd.c - Lua module "dzs": streaming zstd compress/decompress between descriptors. SPDX-License-Identifier: MIT
// Stateless: each call owns its context; blocking I/O through mio_read/mio_write (modio.h; a pending signal ends the
// call and raises the runtime's exit error).
#define ZSTD_STATIC_LINKING_ONLY
#include <zstd.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <sys/types.h>
#include "lua.h"
#include "lauxlib.h"
#include "modio.h"
#include "acct.h"
// untrusted or under a policy, contexts and buffers are charged to the run account (core/acct.h)
static void *zsalloc(void *a, size_t n) {
  return acct_malloc(a, n);
}
static void zsfree(void *a, void *p) {
  (void)a;
  acct_free(p);
}
static ZSTD_CCtx *newc(void) {
  Acct *a = vp_acct();
  acct_hit = NULL;
  if (!a)
    return ZSTD_createCCtx();
  ZSTD_customMem m = {zsalloc, zsfree, a};
  return ZSTD_createCCtx_advanced(m);
}
static ZSTD_DCtx *newd(void) {
  Acct *a = vp_acct();
  acct_hit = NULL;
  if (!a)
    return ZSTD_createDCtx();
  ZSTD_customMem m = {zsalloc, zsfree, a};
  return ZSTD_createDCtx_advanced(m);
}
// "memory", or the account's limit when it refused
static _Thread_local char memm[320];
static const char *memwhy(void) {
  return acct_hit ? acct_msg(memm, sizeof memm, acct_hit) : "memory";
}
static int wr(int fd, const void *p, size_t n) {
  const char *s = p;
  while (n) {
    ssize_t k = mio_write(fd, s, n);
    if (k < 0)
      return -1;
    s += k;
    n -= k;
  }
  return 0;
}
static int fail(lua_State *L, const char *where, const char *msg, int e) {
  if (e == EINTR)
    vp_checkint(L);
  lua_pushnil(L);
  lua_pushstring(L, where);
  lua_pushstring(L, msg);
  lua_pushinteger(L, e);
  return 4;
}
// dzs.compress(infd, outfd, level [, size]) -> in_bytes, out_bytes | nil, where, msg, errno   (size: pledged source
// size, e.g. a regular file's)
static int l_compress(lua_State *L) {
  int in = (int)luaL_checkinteger(L, 1), out = (int)luaL_checkinteger(L, 2), lvl = (int)luaL_optinteger(L, 3, 3);
  ZSTD_CCtx *c = newc();
  if (!c)
    return fail(L, "mem", memwhy(), 0);
  ZSTD_CCtx_setParameter(c, ZSTD_c_compressionLevel, lvl);
  ZSTD_CCtx_setParameter(c, ZSTD_c_checksumFlag, 1);
  if (!lua_isnoneornil(L, 4))
    ZSTD_CCtx_setPledgedSrcSize(c, (unsigned long long)luaL_checkinteger(L, 4));
  size_t ib = ZSTD_CStreamInSize(), ob = ZSTD_CStreamOutSize();
  char *ibuf = acct_malloc(vp_acct(), ib), *obuf = acct_malloc(vp_acct(), ob);
  if (!ibuf || !obuf) {
    acct_free(ibuf);
    acct_free(obuf);
    ZSTD_freeCCtx(c);
    return fail(L, "mem", memwhy(), 0);
  }
  uint64_t tin = 0, tout = 0;
  int last = 0;
  const char *where = NULL;
  int en = 0;
  while (!last) {
    ssize_t k = mio_read(in, ibuf, ib);
    if (k < 0) {
      where = "read";
      en = errno;
      break;
    }
    last = k == 0;
    tin += k;
    ZSTD_inBuffer ibf = {ibuf, (size_t)k, 0};
    int done;
    do {
      ZSTD_outBuffer obf = {obuf, ob, 0};
      size_t r = ZSTD_compressStream2(c, &obf, &ibf, last ? ZSTD_e_end : ZSTD_e_continue);
      if (ZSTD_isError(r)) {
        where = ZSTD_getErrorCode(r) == ZSTD_error_memory_allocation && acct_hit ? "mem" : "data";
        break;
      }
      if (obf.pos) {
        if (wr(out, obuf, obf.pos)) {
          where = "write";
          en = errno;
          break;
        }
        tout += obf.pos;
      }
      done = last ? r == 0 : ibf.pos == ibf.size;
      if (vp_pending_sig()) {
        where = "read";
        en = EINTR;
        break;
      }
    } while (!done);
    if (where)
      break;
  }
  acct_free(ibuf);
  acct_free(obuf);
  ZSTD_freeCCtx(c);
  if (where)
    return fail(L, where, en ? strerror(en) : !strcmp(where, "mem") ? memwhy() : "compression error", en);
  lua_pushinteger(L, tin);
  lua_pushinteger(L, tout);
  return 2;
}
// dzs.decompress(infd, outfd [, passthrough]) -> out_bytes, in_bytes | nil, where, msg, errno ; where: read write
// format data eof ; passthrough: input that is not zstd at all is copied unchanged (zstd -dcf) ; outfd < 0 = test only
static int l_decompress(lua_State *L) {
  int in = (int)luaL_checkinteger(L, 1), out = (int)luaL_checkinteger(L, 2), pass = lua_toboolean(L, 3);
  ZSTD_DCtx *d = newd();
  if (!d)
    return fail(L, "mem", memwhy(), 0);
  // the window, the decoder's memory: 2^27 (128 MiB), zstd's default, set here so it does not depend on it
  ZSTD_DCtx_setParameter(d, ZSTD_d_windowLogMax, 27);
  size_t ib = ZSTD_DStreamInSize(), ob = ZSTD_DStreamOutSize();
  char *ibuf = acct_malloc(vp_acct(), ib), *obuf = acct_malloc(vp_acct(), ob);
  if (!ibuf || !obuf) {
    acct_free(ibuf);
    acct_free(obuf);
    ZSTD_freeDCtx(d);
    return fail(L, "mem", memwhy(), 0);
  }
  uint64_t tin = 0, tout = 0;
  const char *where = NULL;
  int en = 0;
  size_t hint = 1;
  int frames = 0, infr = 0;
  for (;;) {
    ssize_t k = mio_read(in, ibuf, ib);
    if (k < 0) {
      where = "read";
      en = errno;
      break;
    }
    if (k == 0) {
      if (infr)
        where = "eof";
      else if (!frames)
        where = "format";
      break;
    }
    tin += k;
    ZSTD_inBuffer ibf = {ibuf, (size_t)k, 0};
    while (ibf.pos < ibf.size) {
      ZSTD_outBuffer obf = {obuf, ob, 0};
      hint = ZSTD_decompressStream(d, &obf, &ibf);
      if (ZSTD_isError(hint)) {
        int fmt = !frames && !infr && ZSTD_getErrorCode(hint) == ZSTD_error_prefix_unknown;
        if (fmt && pass && tout == 0) { // not zstd: copy the whole input as it is
          if (out >= 0 && wr(out, ibuf, k)) {
            where = "write";
            en = errno;
            break;
          }
          tout = k;
          for (;;) {
            ssize_t m = mio_read(in, ibuf, ib);
            if (m < 0) {
              where = "read";
              en = errno;
              break;
            }
            if (m == 0)
              break;
            if (out >= 0 && wr(out, ibuf, m)) {
              where = "write";
              en = errno;
              break;
            }
            tout += m;
            if (vp_pending_sig()) {
              where = "read";
              en = EINTR;
              break;
            }
          }
          tin = tout;
          goto copied;
        }
        where = fmt ? "format" : ZSTD_getErrorCode(hint) == ZSTD_error_memory_allocation && acct_hit ? "mem" : "data";
        break;
      }
      infr = hint != 0;
      if (hint == 0)
        frames++;
      if (obf.pos) {
        tout += obf.pos;
        if (out >= 0 && wr(out, obuf, obf.pos)) {
          where = "write";
          en = errno;
          break;
        }
      }
      if (vp_pending_sig()) {
        where = "read";
        en = EINTR;
        break;
      }
    }
    if (where)
      break;
  }
copied:
  acct_free(ibuf);
  acct_free(obuf);
  ZSTD_freeDCtx(d);
  if (where)
    return fail(L, where, en ? strerror(en) : !strcmp(where, "mem") ? memwhy() : "error", en);
  lua_pushinteger(L, tout);
  lua_pushinteger(L, tin);
  return 2;
}
static int l_version(lua_State *L) {
  lua_pushstring(L, ZSTD_versionString());
  return 1;
}
// ---- in-memory and streaming codec for dialectsh scripts (spec/16 §4): a context compresses or decompresses what it
// is fed; decompressed output is counted while it is made, and past the caller's cap the call stops (a bomb never
// fills memory); nothing is sized from a frame header. Checksums are on.
#define ZCTX "dsh.dzs.ctx"
// a decoder checks each frame's header itself before the frame reaches ZSTD_decompressStream (whose one-pass path
// for a whole small frame skips ZSTD_d_windowLogMax): hdr holds the header bytes seen so far, hok says it passed
typedef struct {
  ZSTD_CCtx *c;
  ZSTD_DCtx *d;
  int inframe, frames, hok, wlog;
  size_t hlen;
  unsigned char hdr[ZSTD_FRAMEHEADERSIZE_MAX];
} Zc;
static Zc *ckz(lua_State *L) {
  Zc *z = luaL_checkudata(L, 1, ZCTX);
  if (!z->c && !z->d)
    luaL_error(L, "the zstd stream is closed");
  return z;
}
static int z_gc(lua_State *L) {
  Zc *z = luaL_checkudata(L, 1, ZCTX);
  if (z->c)
    ZSTD_freeCCtx(z->c);
  if (z->d)
    ZSTD_freeDCtx(z->d);
  z->c = NULL;
  z->d = NULL;
  return 0;
}
// dzs.new("c", level) | dzs.new("d", windowLogMax) -> context
static int l_new(lua_State *L) {
  const char *m = luaL_checkstring(L, 1);
  int v = (int)luaL_optinteger(L, 2, *m == 'c' ? 3 : 27);
  Zc *z = lua_newuserdatauv(L, sizeof *z, 0);
  memset(z, 0, sizeof *z);
  luaL_setmetatable(L, ZCTX);
  if (*m == 'c') {
    if (!(z->c = newc()))
      return luaL_error(L, "zstd: %s", acct_hit ? memwhy() : "out of memory");
    ZSTD_CCtx_setParameter(z->c, ZSTD_c_compressionLevel, v);
    ZSTD_CCtx_setParameter(z->c, ZSTD_c_checksumFlag, 1);
  } else {
    if (!(z->d = newd()))
      return luaL_error(L, "zstd: %s", acct_hit ? memwhy() : "out of memory");
    size_t r = ZSTD_DCtx_setParameter(z->d, ZSTD_d_windowLogMax, v);
    if (ZSTD_isError(r))
      return luaL_error(L, "zstd: maxWindow %d: %s", v, ZSTD_getErrorName(r));
    z->wlog = v;
  }
  return 1;
}
// one step: in -> out text; returns 0, or an error: pushes nil, why, message
static int zstep(lua_State *L, Zc *z, const char *s, size_t n, int end, lua_Integer max, int part, size_t *usedp) {
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  size_t ob = z->c ? ZSTD_CStreamOutSize() : ZSTD_DStreamOutSize();
  lua_Integer made = 0;
  acct_hit = NULL;
  ZSTD_inBuffer in = {s, n, 0};
  for (;;) {
    char *p = luaL_prepbuffsize(&b, ob);
    ZSTD_outBuffer out = {p, ob, 0};
    size_t r, before = in.pos;
    ZSTD_inBuffer *use = &in, hpart;
    // at a frame's start: its header first. Incomplete: the bytes there are given to the decoder (a part of a header
    // decodes nothing) and kept here, and the next text completes it; complete: its window is checked
    if (z->d && !z->hok && in.pos < in.size) {
      unsigned char t[ZSTD_FRAMEHEADERSIZE_MAX];
      size_t k = in.size - in.pos;
      if (k > sizeof t - z->hlen)
        k = sizeof t - z->hlen;
      memcpy(t, z->hdr, z->hlen);
      memcpy(t + z->hlen, (const char *)in.src + in.pos, k);
      ZSTD_frameHeader fh;
      size_t hr = ZSTD_getFrameHeader(&fh, t, z->hlen + k);
      if (!ZSTD_isError(hr) && hr > 0) {
        memcpy(z->hdr + z->hlen, (const char *)in.src + in.pos, k);
        z->hlen += k;
        hpart.src = in.src;
        hpart.size = in.pos + k;
        hpart.pos = in.pos;
        use = &hpart;
      } else {
        if (!ZSTD_isError(hr) && fh.frameType == ZSTD_frame && fh.windowSize > (1ULL << z->wlog)) {
          lua_pushnil(L);
          lua_pushliteral(L, "window");
          lua_pushliteral(L, "Frame requires too much memory for decoding");
          return 3;
        }
        z->hok = 1;
        z->hlen = 0;
      }
    }
    if (z->c)
      r = ZSTD_compressStream2(z->c, &out, &in, end ? ZSTD_e_end : ZSTD_e_continue);
    else {
      r = ZSTD_decompressStream(z->d, &out, use);
      if (use == &hpart)
        in.pos = hpart.pos;
    }
    if (ZSTD_isError(r)) {
      ZSTD_ErrorCode c = ZSTD_getErrorCode(r);
      if (c == ZSTD_error_memory_allocation && acct_hit) {
        lua_pushnil(L);
        lua_pushliteral(L, "mem");
        lua_pushstring(L, memwhy());
        return 3;
      }
      lua_pushnil(L);
      lua_pushstring(L, c == ZSTD_error_frameParameter_windowTooLarge                 ? "window"
                        : c == ZSTD_error_prefix_unknown && !z->frames && !z->inframe ? "format"
                                                                                      : "data");
      lua_pushstring(L, ZSTD_getErrorName(r));
      return 3;
    }
    if (z->d && (in.pos > before || out.pos)) {
      if (r == 0) {
        z->frames++;
        z->inframe = 0;
        z->hok = 0;
        z->hlen = 0;
      } else
        z->inframe = 1;
    }
    luaL_addsize(&b, out.pos);
    made += (lua_Integer)out.pos;
    if (part && made >= max)
      break;
    if (max >= 0 && made > max) {
      lua_pushnil(L);
      lua_pushliteral(L, "tooLarge");
      lua_pushliteral(L, "");
      return 3;
    }
    if (vp_pending_sig()) {
      vp_checkint(L);
    }
    if (z->c) {
      if (end ? r == 0 : (in.pos == in.size && out.pos < ob))
        break;
    } else if (in.pos == in.size && out.pos < ob)
      break;
  }
  if (usedp)
    *usedp = in.pos;
  luaL_pushresult(&b);
  return 0;
}
// ctx:feed(text [, max [, part]]) -> output | nil, why, msg ; why: tooLarge (more than max bytes out), format, data,
// window part: stop once max bytes are out, and say how much of the text was taken: -> output, bytes taken
static int z_feed(lua_State *L) {
  Zc *z = ckz(L);
  size_t n, used = 0;
  const char *s = luaL_checklstring(L, 2, &n);
  lua_Integer max = luaL_optinteger(L, 3, -1);
  int part = lua_toboolean(L, 4) && max > 0;
  int r = zstep(L, z, s, n, 0, max, part, &used);
  if (r)
    return r;
  if (part) {
    lua_pushinteger(L, (lua_Integer)used);
    return 2;
  }
  return 1;
}
// ctx:finish() -> the last output | nil, "eof" (decompression: the input ended inside a frame, or held no frame)
static int z_finish(lua_State *L) {
  Zc *z = ckz(L);
  if (z->d) {
    if (z->inframe || !z->frames) {
      lua_pushnil(L);
      lua_pushstring(L, z->frames || z->inframe ? "eof" : "format");
      lua_pushliteral(L, "");
      return 3;
    }
    lua_pushliteral(L, "");
    return 1;
  }
  int r = zstep(L, z, "", 0, 1, -1, 0, NULL);
  return r ? r : 1;
}
static int z_isd(lua_State *L) {
  Zc *z = ckz(L);
  lua_pushboolean(L, z->d != NULL);
  return 1;
}
int luaopen_dzs(lua_State *L) {
  static const luaL_Reg F[] = {
      {"compress", l_compress}, {"decompress", l_decompress}, {"version", l_version}, {"new", l_new}, {0, 0}};
  static const luaL_Reg C[] = {{"feed", z_feed}, {"finish", z_finish}, {"isdecoder", z_isd}, {"close", z_gc}, {0, 0}};
  luaL_newmetatable(L, ZCTX);
  lua_pushcfunction(L, z_gc);
  lua_setfield(L, -2, "__gc");
  luaL_newlib(L, C);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newlib(L, F);
  return 1;
}
