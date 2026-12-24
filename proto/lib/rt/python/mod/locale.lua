-- SPDX-License-Identifier: MIT
-- Python imports locale for locale settings and numeric conversion.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local names = {"LC_CTYPE","LC_NUMERIC","LC_TIME","LC_COLLATE","LC_MONETARY","LC_MESSAGES","LC_ALL"}
  local state = {}
  for i,name in ipairs(names) do
    G[name] = i-1
    state[i-1] = i == 1 and "C.UTF-8" or "C"
  end
  G.CHAR_MAX = 127
  G.Error = P.class("Error",{B.Exception},{__module__="locale"})
  local function query(c)
    if not state[c] then raiseConstructed(P,H,G.Error,"unsupported locale setting") end
    if c ~= G.LC_ALL then return state[c] end
    local all,same = {},true
    for i=0,5 do
      all[i+1] = names[i+1].."="..state[i]
      same = same and state[i] == state[0]
    end
    return same and state[0] or table.concat(all,";")
  end
  local function invalid()
    raiseConstructed(P,H,G.Error,"unsupported locale setting")
  end
  local function normalize(name)
    if name=="" then return "C.UTF-8" end
    if name=="POSIX" then return "C" end
    if name=="C" or name=="C.UTF-8" or name=="C.utf8" then return name end
    invalid()
  end
  G.setlocale = P.native(function(a,k)
    local o=H.bind(a,k,{"category","locale"})
    local c,name=P.index(o.category),o.locale
    local previous=query(c)
    if name==nil or name==N then return previous end
    if type(name)~="string" then
      P.fail("TypeError", "'"..P.type_name(name).."' object is not a locale name")
    end
    if c==G.LC_ALL and name:find("=",1,true) then
      local updates={}
      for part in (name..";"):gmatch("([^;]*);") do
        local key,value=part:match("^(LC_%u+)=(.+)$")
        local id=G[key]
        if not id or id==G.LC_ALL or updates[id] then invalid() end
        updates[id]=normalize(value)
      end
      for i=0,5 do if not updates[i] then invalid() end end
      for i=0,5 do state[i]=updates[i] end
    elseif c==G.LC_ALL then
      local value=normalize(name)
      for i=0,5 do state[i]=value end
    else state[c]=normalize(name) end
    return query(c)
  end)
  G.getlocale = P.native(function(a,k)
    local c = a[1] or H.options(k).category or 0
    if c == G.LC_ALL then P.fail("TypeError","category LC_ALL is not supported") end
    if query(c) == "C" then return P.tuple({N,N}) end
    return P.tuple({"en_US","UTF-8"})
  end)
  G.getencoding = P.native(function() return state[0] == "C" and "ANSI_X3.4-1968" or "UTF-8" end)
  G.getpreferredencoding = P.native(function(a,k)
    if not H.enabled(H.optional(a[1],H.options(k).do_setlocale)) then return H.call(G.getencoding) end
    return "UTF-8"
  end)
  G.localeconv = P.native(function()
    local d = P.dict()
    P.set(d,"decimal_point",".")
    for key in ("int_curr_symbol currency_symbol mon_decimal_point mon_thousands_sep positive_sign negative_sign thousands_sep"):gmatch("%S+") do
      P.set(d,key,"")
    end
    for key in ("int_frac_digits frac_digits p_cs_precedes p_sep_by_space n_cs_precedes n_sep_by_space p_sign_posn n_sign_posn"):gmatch("%S+") do
      P.set(d,key,127)
    end
    P.set(d,"grouping",P.list({}))
    P.set(d,"mon_grouping",P.list({}))
    return d
  end)
  G.strcoll = P.native(function(a) return a[1]==a[2] and 0 or a[1]<a[2] and -1 or 1 end)
  G.strxfrm = P.native(function(a) return a[1] end)
  G.delocalize,G.localize = G.strxfrm,G.strxfrm
  G.atof = P.native(function(a) return H.call(a[2] or B.float,a[1]) end)
  G.atoi = P.native(function(a) return H.call(B.int,a[1]) end)
  G.format_string = P.native(function(a) return P.bin("Mod",a[1],a[2]) end)
end
return M
