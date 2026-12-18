// SPDX-License-Identifier: MIT
// fz.h - shared by the fuzz harnesses (t/fuzz). MIT
#ifndef FZ_H
#define FZ_H
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
int LLVMFuzzerTestOneInput(const uint8_t *d, size_t n);
#ifdef LUA_VERSION_NUM
void fz_lua_init(const char *src, const lua_CFunction *mods);
#endif
void fz_lua_run(const uint8_t *d, size_t n, long budget);
// the first byte of every Lua-driven input: 0xF0 and above simulate a signal after (c & 15) * 8 polls, so the cancel
// paths run; anything else none
static inline long fz_pickbudget(uint8_t c) { return c >= 0xF0 ? (long)(c & 15) * 8 : -1; }
#endif
