// translit.c - the one transliteration table of dialectsh, the same in every locale and on every C library.
// SPDX-License-Identifier: MIT
// dsh_translit(c, &s): the ASCII text of the code point c past ASCII: its length (0 for a combining mark) with s at
// the text, or -1 when c has none (the caller writes "?" or its replacement). The table is core/translit.h, written by
// t/translit/gen.py, which states the rule. Its users: iconv's //TRANSLIT (core/iconv.c) and the dialectsh script's
// s.toAscii() through the Lua module dtranslit: toascii(s[, repl[, max]]) -> s with each character past ASCII replaced
// by its text, and a character without one, or a byte that is not part of a valid UTF-8 character, by repl ("?"); nil
// when the result would be longer than max bytes. The one rule of context: a fraction after a digit gets a blank before
// its text (dsh_translit_frac)
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
// DSH_LOCALE=0 (build.sh) leaves the table out: then the combining marks give no text, U+00C0 to U+017F their base
// letter (tl_min), and every other character none
#ifndef DSH_LOCALE
#define DSH_LOCALE 1
#endif
#include "translit.h"
int dsh_is_mark(unsigned c) {
  size_t lo = 0, hi = sizeof tl_mark / sizeof *tl_mark / 2;
  while (lo < hi) {
    size_t m = (lo + hi) / 2;
    if (c < tl_mark[2 * m])
      hi = m;
    else if (c > tl_mark[2 * m + 1])
      lo = m + 1;
    else
      return 1;
  }
  return 0;
}
#if !DSH_LOCALE
int dsh_translit(unsigned c, const char **s) {
  if (dsh_is_mark(c)) {
    *s = "";
    return 0;
  }
  if (c < 0xC0 || c >= 0x180 || tl_min[c - 0xC0] == '?')
    return -1;
  *s = tl_min + (c - 0xC0);
  return 1;
}
#else
int dsh_translit(unsigned c, const char **s) {
  if (dsh_is_mark(c)) {
    *s = "";
    return 0;
  }
  unsigned b = c >> 8, k = c & 0xFF;
  if (b >= TL_NBLK)
    return -1;
  size_t lo = tl_blk[b], hi = tl_blk[b + 1];
  while (lo < hi) {
    size_t m = (lo + hi) / 2;
    if (k < tl_lo[m])
      hi = m;
    else if (k > tl_lo[m])
      lo = m + 1;
    else {
      const char *p = tl_pool + tl_val[m];
      *s = p + 1;
      return (unsigned char)*p;
    }
  }
  return -1;
}
#endif
// a vulgar fraction (U+00BC..U+00BE, U+2150..U+215F, U+2189): its text ("1/2") goes after a blank when the text
// written before it ends in an ASCII digit, so "1½" is "1 1/2", not the other number "11/2", and so is "１½" (a
// fullwidth 1, written 1); a combining mark between writes nothing and changes nothing (glibc writes the blank always)
int dsh_translit_frac(unsigned c) { return (c >= 0xBC && c <= 0xBE) || (c >= 0x2150 && c <= 0x215F) || c == 0x2189; }
// the code point of the valid UTF-8 character at s (n bytes left) and its length in *len, or -1 (*len 1): overlong
// forms, surrogates and values past U+10FFFF are not valid
static long utf8at(const unsigned char *s, size_t n, size_t *len) {
  static const unsigned min[] = {0, 0, 0x80, 0x800, 0x10000};
  unsigned c = s[0];
  size_t k = c >= 0xF0 ? 4 : c >= 0xE0 ? 3 : c >= 0xC0 ? 2 : 1;
  *len = 1;
  if (k == 1 || c > 0xF4 || k > n)
    return -1;
  c &= 0x3F >> (k - 1);
  for (size_t i = 1; i < k; i++) {
    if ((s[i] & 0xC0) != 0x80)
      return -1;
    c = c << 6 | (s[i] & 0x3F);
  }
  if (c < min[k] || c > 0x10FFFF || (c >= 0xD800 && c < 0xE000))
    return -1;
  *len = k;
  return (long)c;
}
static int l_toascii(lua_State *L) {
  size_t n, rn, i = 0;
  const unsigned char *s = (const unsigned char *)luaL_checklstring(L, 1, &n);
  const char *r = luaL_optlstring(L, 2, "?", &rn);
  lua_Integer max = luaL_optinteger(L, 3, LUA_MAXINTEGER);
  size_t out = 0;
  luaL_Buffer b;
  luaL_buffinit(L, &b);
  int dig = 0;
  while (i < n) {
    size_t j = i;
    while (j < n && s[j] < 0x80)
      j++;
    out += j - i;
    if (max >= 0 && out > (lua_Unsigned)max) {
      lua_pushnil(L);
      return 1;
    }
    luaL_addlstring(&b, (const char *)s + i, j - i);
    if (j > i)
      dig = s[j - 1] >= '0' && s[j - 1] <= '9';
    if (j == n)
      break;
    size_t k;
    long c = utf8at(s + j, n - j, &k);
    const char *t;
    int tn = c < 0 ? -1 : dsh_translit((unsigned)c, &t);
    size_t tl = tn < 0 ? rn : (size_t)tn;
    if (tn < 0)
      t = r;
    int sp = tn > 0 && dig && dsh_translit_frac((unsigned)c);
    out += tl + (size_t)sp;
    if (max >= 0 && out > (lua_Unsigned)max) {
      lua_pushnil(L);
      return 1;
    }
    if (sp)
      luaL_addchar(&b, ' ');
    luaL_addlstring(&b, t, tl);
    if (tl > 0)
      dig = t[tl - 1] >= '0' && t[tl - 1] <= '9';
    i = j + k;
  }
  luaL_pushresult(&b);
  return 1;
}
static const luaL_Reg F[] = {{"toascii", l_toascii}, {0, 0}};
int luaopen_dtranslit(lua_State *L) {
  luaL_newlib(L, F);
  return 1;
}
