// mod_jqm.c - the C library's math functions for jq's math builtins (lib/rt/jq.lua), so that results are libm's to
// the last bit as in jq. require("jqmath"): f1[name](x), f2[name](a, b), fma(a, b, c), frexp(x) -> m, e,
// modf(x) -> frac, int, lgamma_r(x) -> v, sign. SPDX-License-Identifier: MIT
#include <math.h>
#include <limits.h>
#include "lua.h"
#include "lauxlib.h"

#define D1(n)                                                                                                          \
  static int f_##n(lua_State *L) {                                                                                     \
    lua_pushnumber(L, n(luaL_checknumber(L, 1)));                                                                      \
    return 1;                                                                                                          \
  }
#define D2(n)                                                                                                          \
  static int f_##n(lua_State *L) {                                                                                     \
    lua_pushnumber(L, n(luaL_checknumber(L, 1), luaL_checknumber(L, 2)));                                              \
    return 1;                                                                                                          \
  }
D1(acos)
D1(acosh) D1(asin) D1(asinh) D1(atan) D1(atanh) D1(cbrt) D1(cos) D1(cosh) D1(exp) D1(exp2) D1(expm1) D1(log) D1(log10)
    D1(log1p) D1(log2) D1(logb) D1(tgamma) D1(erf) D1(erfc) D1(j0) D1(j1) D1(y0) D1(y1) D1(rint) D1(nearbyint) D1(sin)
        D1(sinh) D1(sqrt) D1(tan) D1(tanh) D1(floor) D1(ceil) D1(round) D1(trunc) D1(fabs) D2(atan2) D2(copysign)
            D2(fdim) D2(fmax) D2(fmin) D2(fmod) D2(hypot) D2(nextafter) D2(remainder)
                D2(pow) static double exp10_(double x) {
  return pow(10.0, x);
}
static int f_exp10(lua_State *L) {
  lua_pushnumber(L, exp10_(luaL_checknumber(L, 1)));
  return 1;
}
// significand: scalbn(x, -ilogb(x)) as jq's fallback (glibc's own gives the same)
static int f_significand(lua_State *L) {
  double x = luaL_checknumber(L, 1);
  lua_pushnumber(L, (x == 0 || isinf(x) || isnan(x)) ? x : scalbn(x, -ilogb(x)));
  return 1;
}
// lgamma_r: lgamma writes the process-global signgam, and jq runs on several threads of one process
static int f_lgamma(lua_State *L) {
  int s;
  lua_pushnumber(L, lgamma_r(luaL_checknumber(L, 1), &s));
  return 1;
}
static int f_gamma(lua_State *L) {
  int s;
  lua_pushnumber(L, lgamma_r(luaL_checknumber(L, 1), &s));
  return 1;
}
static int f_drem(lua_State *L) {
  lua_pushnumber(L, remainder(luaL_checknumber(L, 1), luaL_checknumber(L, 2)));
  return 1;
}
static int f_nexttoward(lua_State *L) {
  lua_pushnumber(L, nexttoward(luaL_checknumber(L, 1), (long double)luaL_checknumber(L, 2)));
  return 1;
}
static int f_scalb(lua_State *L) {
  double x = luaL_checknumber(L, 1), y = luaL_checknumber(L, 2);
  // scalb(x, y) for an integral y; otherwise NaN as the C library's
  lua_pushnumber(L, (isnan(y) || (isfinite(y) && y != floor(y))) ? NAN
                    : isinf(y)                                   ? (y > 0 ? x * INFINITY : x / INFINITY)
                                                                 : scalbn(x, (int)fmax(fmin(y, 65000), -65000)));
  return 1;
}
static int f_scalbln(lua_State *L) {
  double y = luaL_checknumber(L, 2);
  long e = isnan(y) ? 0 : y > 1e9 ? 1000000000L : y < -1e9 ? -1000000000L : (long)y;
  lua_pushnumber(L, scalbln(luaL_checknumber(L, 1), e));
  return 1;
}
static int f_ldexp(lua_State *L) {
  double y = luaL_checknumber(L, 2);
  int e = isnan(y) ? 0 : y > 1e9 ? 1000000000 : y < -1e9 ? -1000000000 : (int)y;
  lua_pushnumber(L, ldexp(luaL_checknumber(L, 1), e));
  return 1;
}
// jq casts the order to int: NaN or a value outside int is undefined behaviour there (x86-64 gives INT_MIN, and what
// jn/yn make of INT_MIN differs between glibc versions). Here such an order has no answer, NaN (jq's null), the same
// on every host; jq's own jn gives that too, its yn not (t/jq/cases18.sh, the k cases)
static int order(double y, int *ok) {
  *ok = !(isnan(y) || y >= 2147483648.0 || y <= -2147483649.0);
  return *ok ? (int)y : 0;
}
static int f_jn(lua_State *L) {
  int ok, n = order(luaL_checknumber(L, 1), &ok);
  double x = luaL_checknumber(L, 2);
  lua_pushnumber(L, ok ? jn(n, x) : NAN);
  return 1;
}
static int f_yn(lua_State *L) {
  int ok, n = order(luaL_checknumber(L, 1), &ok);
  double x = luaL_checknumber(L, 2);
  lua_pushnumber(L, ok ? yn(n, x) : NAN);
  return 1;
}
static int f_fma(lua_State *L) {
  lua_pushnumber(L, fma(luaL_checknumber(L, 1), luaL_checknumber(L, 2), luaL_checknumber(L, 3)));
  return 1;
}
static int f_frexp(lua_State *L) {
  int e;
  double m = frexp(luaL_checknumber(L, 1), &e);
  lua_pushnumber(L, m);
  lua_pushnumber(L, e);
  return 2;
}
static int f_modf(lua_State *L) {
  double i;
  double f = modf(luaL_checknumber(L, 1), &i);
  lua_pushnumber(L, f);
  lua_pushnumber(L, i);
  return 2;
}
static int f_lgamma_r(lua_State *L) {
  int s;
  double v = lgamma_r(luaL_checknumber(L, 1), &s);
  lua_pushnumber(L, v);
  lua_pushnumber(L, s);
  return 2;
}

static const luaL_Reg F1[] = {{"acos", f_acos},
                              {"acosh", f_acosh},
                              {"asin", f_asin},
                              {"asinh", f_asinh},
                              {"atan", f_atan},
                              {"atanh", f_atanh},
                              {"cbrt", f_cbrt},
                              {"cos", f_cos},
                              {"cosh", f_cosh},
                              {"exp", f_exp},
                              {"exp2", f_exp2},
                              {"exp10", f_exp10},
                              {"expm1", f_expm1},
                              {"log", f_log},
                              {"log10", f_log10},
                              {"log1p", f_log1p},
                              {"log2", f_log2},
                              {"logb", f_logb},
                              {"lgamma", f_lgamma},
                              {"tgamma", f_tgamma},
                              {"gamma", f_gamma},
                              {"erf", f_erf},
                              {"erfc", f_erfc},
                              {"j0", f_j0},
                              {"j1", f_j1},
                              {"y0", f_y0},
                              {"y1", f_y1},
                              {"rint", f_rint},
                              {"nearbyint", f_nearbyint},
                              {"sin", f_sin},
                              {"sinh", f_sinh},
                              {"sqrt", f_sqrt},
                              {"tan", f_tan},
                              {"tanh", f_tanh},
                              {"significand", f_significand},
                              {"floor", f_floor},
                              {"ceil", f_ceil},
                              {"round", f_round},
                              {"trunc", f_trunc},
                              {"fabs", f_fabs},
                              {0, 0}};
static const luaL_Reg F2[] = {{"atan2", f_atan2},
                              {"copysign", f_copysign},
                              {"drem", f_drem},
                              {"fdim", f_fdim},
                              {"fmax", f_fmax},
                              {"fmin", f_fmin},
                              {"fmod", f_fmod},
                              {"hypot", f_hypot},
                              {"nextafter", f_nextafter},
                              {"nexttoward", f_nexttoward},
                              {"remainder", f_remainder},
                              {"scalb", f_scalb},
                              {"scalbln", f_scalbln},
                              {"ldexp", f_ldexp},
                              {"jn", f_jn},
                              {"yn", f_yn},
                              {"pow", f_pow},
                              {0, 0}};
static const luaL_Reg FX[] = {{"fma", f_fma}, {"frexp", f_frexp}, {"modf", f_modf}, {"lgamma_r", f_lgamma_r}, {0, 0}};

int luaopen_jqmath(lua_State *L) {
  luaL_newlib(L, FX);
  luaL_newlib(L, F1);
  lua_setfield(L, -2, "f1");
  luaL_newlib(L, F2);
  lua_setfield(L, -2, "f2");
  return 1;
}
