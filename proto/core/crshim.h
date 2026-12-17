// SPDX-License-Identifier: MIT
// Force-included (-include) when compiling third_party/core-math (build.sh); the vendored files stay as upstream wrote them.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
// atan2 and pow print "Unexpected worst-case found" on stdout and call exit(1) where their accurate phase cannot round,
// which upstream's proofs and worst-case searches rule out. In dialectsh that would write on the process's stdout and end
// every strand, so the binary traps there instead: the same end, without the process-wide stream and exit
#define printf(...) ((void)0)
#define exit(c) __builtin_trap()
// __builtin_roundeven is a call to roundeven() without SSE4.1, and musl has none: an exact round-half-even on the bits,
// the same on every C library and in every rounding mode
#define __builtin_roundeven dsh_cr_roundeven
static inline double dsh_cr_roundeven(double x) {
  union { double f; uint64_t u; } v = { x };
  int e = (int)((v.u >> 52) & 0x7ff) - 1023;
  uint64_t s = v.u & 0x8000000000000000ull;
  if (e >= 52) return x;
  if (e < -1) { v.u = s; return v.f; }
  if (e == -1) { v.u = (v.u & ~s) == 0x3fe0000000000000ull ? s : (s | 0x3ff0000000000000ull); return v.f; }
  uint64_t one = 1ull << (52 - e), half = one >> 1, r = v.u & (one - 1);
  v.u &= ~(one - 1);
  if (r > half || (r == half && (v.u & one))) v.u += one;
  return v.f;
}
