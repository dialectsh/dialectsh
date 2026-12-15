// SPDX-License-Identifier: MIT
// t/usand.sh: a plain Lua host with usand (core/mod_usand.c) and probe (stub.c); usand DRIVER SCENARIO. MIT
#include <stdio.h>
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
#include <stdlib.h>
#include "acct.h"
int luaopen_usand(lua_State*L); int luaopen_probe(lua_State*L);
int main(int argc,char**argv){ if(argc<3){ fprintf(stderr,"usage: usand driver.lua scenario\n"); return 2; }
  lua_State*L=getenv("USAND_ACCT")?acct_newstate(0):luaL_newstate(); luaL_openlibs(L);
  luaL_requiref(L,"usand",luaopen_usand,0); lua_pop(L,1); luaL_requiref(L,"probe",luaopen_probe,0); lua_pop(L,1);
  lua_newtable(L); for(int i=2;i<argc;i++){ lua_pushstring(L,argv[i]); lua_rawseti(L,-2,i-1); } lua_setglobal(L,"arg");
  if(luaL_loadfile(L,argv[1])||lua_pcall(L,0,0,0)){ fprintf(stderr,"host: error: %s\n",lua_tostring(L,-1)); return 1; }
  lua_close(L); fprintf(stderr,"host: clean exit\n"); return 0; }
