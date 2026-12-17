// SPDX-License-Identifier: MIT
// Force-included (-include) into Lua and awk (build.sh). With DSH_CRMATH=1 their libm calls go to CORE-MATH
// (third_party/core-math): correctly rounded, so dialectsh script, every Lua frontend and awk give the same digits on
// every C library, version and machine (spec/16 §6.2). sqrt is exact in IEEE already and stays libc's. jq's maths
// (core/mod_jqm.c) is not compiled with this file: jq matches a jq on the same C library (spec/14).
#include <math.h>
#if DSH_CRMATH
double cr_exp(double);
double cr_log(double);
double cr_log2(double);
double cr_log10(double);
double cr_sin(double);
double cr_cos(double);
double cr_tan(double);
double cr_asin(double);
double cr_acos(double);
double cr_atan(double);
double cr_atan2(double, double);
double cr_pow(double, double);
double cr_cbrt(double);
#define exp cr_exp
#define log cr_log
#define log2 cr_log2
#define log10 cr_log10
// a NaN goes through as it came, payload and sign (CORE-MATH's sin returns its own NaN; the 12 others keep the input's)
static inline double dsh_cr_sin(double x) {
  return x != x ? x + x : cr_sin(x);
}
#define sin dsh_cr_sin
#define cos cr_cos
#define tan cr_tan
#define asin cr_asin
#define acos cr_acos
#define atan cr_atan
#define atan2 cr_atan2
#define pow cr_pow
#define cbrt cr_cbrt
#endif
// lmathlib.c: its luaopen_math is wrapped by core/mods.c's, which adds math.cbrt and makes math.atan(y) atan's
#ifdef DSH_LMATHLIB
#define luaopen_math dsh_lmathlib_open
#endif
