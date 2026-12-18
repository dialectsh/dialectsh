// SPDX-License-Identifier: MIT
// vp_xcopy.c - the deep copy of plain data from one Lua state to another (core/vp.c: a strand's state and arguments,
// its result, a held state), with the registered types of vp.xtype. The serialised form that crosses to a process
// strand as bytes is core/vp.c's (bval, rval). MIT
#include <stdio.h>
#include <string.h>
#include "lua.h"
#include "lauxlib.h"
#include "vp_int.h"
// ---------- deep copy of plain data between states (parent is parked)
_Thread_local int vp_xbad; // set when something cannot cross (function, coroutine, too deep)
// a table reached by several paths (or a cycle) is copied once: the copy keeps the sharing, as fork() would, and a
// small graph of shared subtables cannot grow into an exponential tree. xseen: B's index of {source table -> copy}
static _Thread_local int xseen;
// ---------- registered types (vp.xtype): a table whose metatable is registered crosses as a deep copy of its contents
// and gets the metatable of the same name on the far side; a refused one names why (vp_xmsg). No Lua runs in the source
// state (it is parked or another thread's), so the contents are the serialised form. Registry of each state at XTK:
// {[mt] = name | {message}, [name] = mt}. A state where the name is not registered loads its module (R.pure of the
// name's part before the first "."); a state without the runtime keeps a stand-in metatable that carries the name on
char vp_missing; // vp.MISSING: a cell the row does not have (tables); one address, so it crosses every copy as itself
static char XTK;
_Thread_local char vp_xmsg[200];
static void xrefuse(const char *m) {
  if (!vp_xmsg[0])
    snprintf(vp_xmsg, sizeof vp_xmsg, "%s", m);
}
// the table at i of A (absolute): 0 not registered, 1 its type name pushed on A, 2 refused (vp_xmsg)
int vp_xtof(lua_State *A, int i) {
  if (!lua_getmetatable(A, i))
    return 0;
  if (lua_rawgetp(A, LUA_REGISTRYINDEX, &XTK) != LUA_TTABLE) {
    lua_pop(A, 2);
    return 0;
  }
  lua_pushvalue(A, -2);
  int t = lua_rawget(A, -2);
  lua_remove(A, -2);
  lua_remove(A, -2);
  if (t == LUA_TSTRING)
    return 1;
  if (t == LUA_TTABLE) {
    lua_rawgeti(A, -1, 1);
    xrefuse(lua_isstring(A, -1) ? lua_tostring(A, -1) : "a value of this type cannot cross strands");
    lua_pop(A, 2);
    return 2;
  }
  lua_pop(A, 1);
  return 0;
}
// the metatable for name pushed on B (B protected: it may raise and allocate)
static int xtget(lua_State *B, const char *n) {
  if (lua_rawgetp(B, LUA_REGISTRYINDEX, &XTK) != LUA_TTABLE) {
    lua_pop(B, 1);
    return 0;
  }
  if (lua_getfield(B, -1, n) != LUA_TTABLE) {
    lua_pop(B, 2);
    return 0;
  }
  lua_remove(B, -2);
  return 1;
}
static void xtreg(lua_State *B) {
  if (lua_rawgetp(B, LUA_REGISTRYINDEX, &XTK) == LUA_TTABLE)
    return;
  lua_pop(B, 1);
  lua_newtable(B);
  lua_pushvalue(B, -1);
  lua_rawsetp(B, LUA_REGISTRYINDEX, &XTK);
}
int vp_xtset(lua_State *B, const char *n) {
  if (!xtget(B, n)) {
    const char *e = strchr(n, '.');
    if (lua_getglobal(B, "R") == LUA_TTABLE) {
      if (lua_getfield(B, -1, "pure") == LUA_TFUNCTION) {
        lua_pushlstring(B, n, e ? (size_t)(e - n) : strlen(n));
        if (lua_pcall(B, 1, 0, 0))
          lua_pop(B, 1);
      } else
        lua_pop(B, 1);
    }
    lua_pop(B, 1);
    if (!xtget(B, n)) {
      xtreg(B);
      lua_pushfstring(B, "?%s", n);
      if (lua_rawget(B, -2) != LUA_TTABLE) {
        lua_pop(B, 1);
        lua_newtable(B);
        lua_pushfstring(B, "?%s", n);
        lua_pushvalue(B, -2);
        lua_rawset(B, -4);
        lua_pushvalue(B, -1);
        lua_pushstring(B, n);
        lua_rawset(B, -4);
      }
      lua_remove(B, -2);
    }
  }
  lua_setmetatable(B, -2);
  // the type's own rebuild, in B (protected): mt.__xrebuild(copy), e.g. charging the copy to B's memory budget. Its
  // error (the budget refused) refuses the value, with the message -> 1
  if (lua_getmetatable(B, -1)) {
    lua_pushliteral(B, "__xrebuild");
    if (lua_rawget(B, -2) == LUA_TFUNCTION) {
      lua_pushvalue(B, -3);
      if (lua_pcall(B, 1, 0, 0)) {
        const char *m = lua_tostring(B, -1);
        if (!m && lua_istable(B, -1)) {
          lua_getfield(B, -1, "msg");
          m = lua_tostring(B, -1);
          if (m)
            xrefuse(m);
          lua_pop(B, 1);
        } else
          xrefuse(m ? m : "a value could not be rebuilt");
        lua_pop(B, 2);
        return 1;
      }
      lua_pop(B, 1);
    } else
      lua_pop(B, 2);
  }
  // the type's own value for the copy, which takes its place: mt.__xintern(copy) (protected). A value interned per
  // state (a Rational, lib/rt/dshcore.lua) is looked up again here, so raw == and table keys see one form per value
  if (lua_getmetatable(B, -1)) {
    lua_pushliteral(B, "__xintern");
    if (lua_rawget(B, -2) == LUA_TFUNCTION) {
      lua_remove(B, -2);
      lua_pushvalue(B, -2);
      if (lua_pcall(B, 1, 1, 0)) {
        const char *m = lua_tostring(B, -1);
        xrefuse(m ? m : "a value could not be rebuilt");
        lua_pop(B, 1);
        return 1;
      }
      lua_remove(B, -2);
    } else
      lua_pop(B, 2);
  }
  return 0;
}
// vp.xtype(mt, name): tables with metatable mt cross strands, rebuilt with the metatable registered as name there (and
// its __xrebuild run on the copy);
// vp.xtype(mt, false, message): they are refused with message
int vp_l_xtype(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  xtreg(L);
  lua_pushvalue(L, 1);
  if (lua_isstring(L, 2)) {
    lua_pushvalue(L, 2);
    lua_rawset(L, -3);
    lua_pushvalue(L, 2);
    lua_pushvalue(L, 1);
    lua_rawset(L, -3);
  } else {
    lua_createtable(L, 1, 0);
    lua_pushstring(L, luaL_checkstring(L, 3));
    lua_rawseti(L, -2, 1);
    lua_rawset(L, -3);
  }
  return 0;
}
static void xcopyr(lua_State *A, int i, lua_State *B, int d) {
  i = lua_absindex(A, i);
  switch (lua_type(A, i)) {
  case LUA_TNIL:
    lua_pushnil(B);
    break;
  case LUA_TBOOLEAN:
    lua_pushboolean(B, lua_toboolean(A, i));
    break;
  case LUA_TNUMBER:
    if (lua_isinteger(A, i))
      lua_pushinteger(B, lua_tointeger(A, i));
    else
      lua_pushnumber(B, lua_tonumber(A, i));
    break;
  case LUA_TSTRING: {
    size_t n;
    const char *s = lua_tolstring(A, i, &n);
    lua_pushlstring(B, s, n);
    break;
  }
  case LUA_TLIGHTUSERDATA:
    lua_pushlightuserdata(B, lua_touserdata(A, i));
    break;
  case LUA_TTABLE:
    lua_pushliteral(A, "t");
    lua_rawget(A, i);
    if (lua_type(A, -1) == LUA_TSTRING && !strcmp(lua_tostring(A, -1), "null")) {
      lua_pop(A, 1);
      if (lua_getglobal(B, "__NULL") != LUA_TNIL)
        break;
      lua_pop(B, 1);
    } else
      lua_pop(A, 1);
    lua_pushlightuserdata(B, (void *)lua_topointer(A, i));
    if (lua_rawget(B, xseen) != LUA_TNIL)
      break;
    lua_pop(B, 1);
    {
      int xt = d < 60 && lua_checkstack(A, 24) ? vp_xtof(A, i) : 0;
      if (xt == 2) {
        vp_xbad = 1;
        lua_pushnil(B);
        break;
      }
      lua_newtable(B);
      lua_pushlightuserdata(B, (void *)lua_topointer(A, i));
      lua_pushvalue(B, -2);
      lua_rawset(B, xseen);
      if (d >= 60 || !lua_checkstack(A, 20) || !lua_checkstack(B, 20))
        vp_xbad = 1;
      else {
        lua_pushnil(A);
        while (lua_next(A, i)) {
          xcopyr(A, -2, B, d + 1);
          xcopyr(A, -1, B, d + 1);
          lua_rawset(B, -3);
          lua_pop(A, 1);
        }
      }
      // (xseen: a value vp_xtset put in the copy's place is what the other paths to it get)
      if (xt == 1) {
        if (vp_xtset(B, lua_tostring(A, -1)))
          vp_xbad = 1;
        lua_pop(A, 1);
        lua_pushlightuserdata(B, (void *)lua_topointer(A, i));
        lua_pushvalue(B, -2);
        lua_rawset(B, xseen);
      }
    }
    break;
  default:
    vp_xbad = 1;
    lua_pushnil(B);
  }
}
// B must be in a protected call: a failed allocation raises there
void vp_xcopy(lua_State *A, int i, lua_State *B, int d) {
  int o = xseen;
  i = lua_absindex(A, i);
  lua_newtable(B);
  xseen = lua_gettop(B);
  xcopyr(A, i, B, d);
  lua_remove(B, xseen);
  xseen = o;
}
