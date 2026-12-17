// mod_hash.c - dhash: the hashes and HMAC of dialectsh scripts (spec/16 §6.1) over mbedTLS's md layer (plain C, built
// in every configuration, also DSH_HTTP=0). SPDX-License-Identifier: MIT
//   dhash.digest(alg, data) -> raw bytes     dhash.hmac(alg, key, data) -> raw bytes
//   dhash.new(alg [, key]) -> h; h:update(data); h:finish() -> raw bytes (streamed, for files)
// alg: md5 sha1 sha224 sha256 sha384 sha512 sha3-224 sha3-256 sha3-384 sha3-512. An unknown name is nil, message.
#include "lua.h"
#include "lauxlib.h"
#include <string.h>
#include "mbedtls/md.h"

static const struct {
  const char *n;
  mbedtls_md_type_t t;
} ALG[] = {{"md5", MBEDTLS_MD_MD5},
           {"sha1", MBEDTLS_MD_SHA1},
           {"sha224", MBEDTLS_MD_SHA224},
           {"sha256", MBEDTLS_MD_SHA256},
           {"sha384", MBEDTLS_MD_SHA384},
           {"sha512", MBEDTLS_MD_SHA512},
           {"sha3-224", MBEDTLS_MD_SHA3_224},
           {"sha3-256", MBEDTLS_MD_SHA3_256},
           {"sha3-384", MBEDTLS_MD_SHA3_384},
           {"sha3-512", MBEDTLS_MD_SHA3_512},
           {0, 0}};
static const mbedtls_md_info_t *info(lua_State *L, int i) {
  const char *n = luaL_checkstring(L, i);
  for (int k = 0; ALG[k].n; k++)
    if (!strcmp(ALG[k].n, n))
      return mbedtls_md_info_from_type(ALG[k].t);
  return 0;
}
static int noalg(lua_State *L) {
  lua_pushnil(L);
  lua_pushfstring(
      L, "unknown hash algorithm '%s'; one of md5 sha1 sha224 sha256 sha384 sha512 sha3-224 sha3-256 sha3-384 sha3-512",
      lua_tostring(L, 1));
  return 2;
}
static int l_digest(lua_State *L) {
  const mbedtls_md_info_t *m = info(L, 1);
  size_t n;
  const char *s = luaL_checklstring(L, 2, &n);
  if (!m)
    return noalg(L);
  unsigned char out[MBEDTLS_MD_MAX_SIZE];
  if (mbedtls_md(m, (const unsigned char *)s, n, out))
    return luaL_error(L, "digest failed");
  lua_pushlstring(L, (char *)out, mbedtls_md_get_size(m));
  return 1;
}
static int l_hmac(lua_State *L) {
  const mbedtls_md_info_t *m = info(L, 1);
  size_t kn, n;
  const char *k = luaL_checklstring(L, 2, &kn), *s = luaL_checklstring(L, 3, &n);
  if (!m)
    return noalg(L);
  unsigned char out[MBEDTLS_MD_MAX_SIZE];
  if (mbedtls_md_hmac(m, (const unsigned char *)k, kn, (const unsigned char *)s, n, out))
    return luaL_error(L, "hmac failed");
  lua_pushlstring(L, (char *)out, mbedtls_md_get_size(m));
  return 1;
}
typedef struct {
  mbedtls_md_context_t c;
  int mac, live;
} H;
static H *ck(lua_State *L) {
  H *h = luaL_checkudata(L, 1, "dhash");
  if (!h->live)
    luaL_error(L, "the hash is finished");
  return h;
}
static int l_gc(lua_State *L) {
  H *h = luaL_checkudata(L, 1, "dhash");
  if (h->live) {
    mbedtls_md_free(&h->c);
    h->live = 0;
  }
  return 0;
}
static int l_new(lua_State *L) {
  const mbedtls_md_info_t *m = info(L, 1);
  size_t kn = 0;
  const char *k = luaL_optlstring(L, 2, 0, &kn);
  if (!m)
    return noalg(L);
  H *h = lua_newuserdatauv(L, sizeof *h, 0);
  memset(h, 0, sizeof *h);
  mbedtls_md_init(&h->c);
  h->live = 1;
  luaL_setmetatable(L, "dhash");
  if (mbedtls_md_setup(&h->c, m, k != 0))
    return luaL_error(L, "hash setup failed");
  h->mac = k != 0;
  if (h->mac ? mbedtls_md_hmac_starts(&h->c, (const unsigned char *)k, kn) : mbedtls_md_starts(&h->c))
    return luaL_error(L, "hash start failed");
  return 1;
}
static int l_update(lua_State *L) {
  H *h = ck(L);
  size_t n;
  const char *s = luaL_checklstring(L, 2, &n);
  if (h->mac ? mbedtls_md_hmac_update(&h->c, (const unsigned char *)s, n)
             : mbedtls_md_update(&h->c, (const unsigned char *)s, n))
    return luaL_error(L, "hash update failed");
  lua_settop(L, 1);
  return 1;
}
static int l_finish(lua_State *L) {
  H *h = ck(L);
  unsigned char out[MBEDTLS_MD_MAX_SIZE];
  size_t n = mbedtls_md_get_size(mbedtls_md_info_from_ctx(&h->c));
  int r = h->mac ? mbedtls_md_hmac_finish(&h->c, out) : mbedtls_md_finish(&h->c, out);
  mbedtls_md_free(&h->c);
  h->live = 0;
  if (r)
    return luaL_error(L, "hash finish failed");
  lua_pushlstring(L, (char *)out, n);
  return 1;
}
int luaopen_dhash(lua_State *L) {
  static const luaL_Reg m[] = {{"update", l_update}, {"finish", l_finish}, {"__gc", l_gc}, {0, 0}};
  static const luaL_Reg f[] = {{"digest", l_digest}, {"hmac", l_hmac}, {"new", l_new}, {0, 0}};
  luaL_newmetatable(L, "dhash");
  luaL_setfuncs(L, m, 0);
  lua_pushvalue(L, -1);
  lua_setfield(L, -2, "__index");
  lua_pop(L, 1);
  luaL_newlib(L, f);
  return 1;
}
