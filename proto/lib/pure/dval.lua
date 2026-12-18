-- SPDX-License-Identifier: MIT
-- pure/dval.lua: lists and maps of dialectsh script as values: keyed reads and deletes (mget, uget, mdel), the other
-- spelling of a key (twin), map literals (MM), islist, ismap, tolist (a range too), and str, the text of any value.
-- A part of lib/rt/dshcore.lua, which loads it at once, where this code was (part("dval", I)), at both levels; I holds
-- the locals of dshcore.lua it uses. Returns the locals of it that the rest of dshcore.lua uses.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable = type, select, tostring, getmetatable, setmetatable
local rawequal, rawget, concat, mtype, fmt = rawequal, rawget, table.concat, math.type, string.format
local untrusted, spec, BOX, LIST, MAP, RANGE, THROWN, NOKEY = I.untrusted, I.spec, I.BOX, I.LIST, I.MAP, I.RANGE, I.THROWN, I.NOKEY
local fail, isint, keyof, kind, numstr, put = I.fail, I.isint, I.keyof, I.kind, I.numstr, I.put
local newlist, newmap, rb, rsize, room = I.newlist, I.newmap, I.rb, I.rsize, I.room
local function mget(m, k)
  if type(k) ~= "string" and mtype(k) ~= "integer" then k = keyof(k, true) end
  return m.v[k]
end
local function twin(m, k)
  -- a key not in m whose other spelling (1 / "1") is: an error, as 1 == "1" is
  if type(k) ~= "string" and not isint(k) or m.i[k] ~= nil then return k end
  if type(k) ~= "string" then
    local o = tostring(k)
    if m.i[o] ~= nil then
      fail("the map has the key \"" .. o .. "\" (text), not " .. o .. " (a number); look it up as k.toString()")
    end
    return k
  end
  if k:find("^%-?%d+$") then
    local o = math.tointeger(tonumber(k))
    if o and tostring(o) == k and isint(o) and m.i[o] ~= nil then
      fail("the map has the key " .. k .. " (a number), not \"" .. k .. "\" (text); look it up as k.toInt()")
    end
  end
  return k
end
-- a lookup the script wrote: the key as stored (1.0 is 1), and its text twin checked on that key, as 'in' does
-- m.fold: a map of HTTP headers (lower-case keys): a lookup folds the key's case
local function uget(m, k)
  if type(k) ~= "string" and mtype(k) ~= "integer" then
    k = keyof(k, true)
  elseif m.fold and type(k) == "string" then
    k = k:lower()
  end
  local v = m.v[k]
  if v == nil and k ~= NOKEY then twin(m, k) end
  return v
end
-- Length catches growth. Count removals too, since an insertion can restore the length before the next iteration.
function M.removed(o) o.removals = (o.removals or 0) + 1 end
local function mdel(m, k)
  if type(k) ~= "string" and mtype(k) ~= "integer" then k = keyof(k, true) end
  local p = m.i[k]
  if not p then return nil end
  local v = m.v[k]
  M.removed(m)
  table.remove(m.k, p)
  m.i[k] = nil
  m.v[k] = nil
  for j = p, #m.k do m.i[m.k[j]] = j end
  return v
end
M.mdel = mdel
local function MM(...)
  local m = newmap()
  local n = select("#", ...)
  for i = 1, n, 2 do
    local k, v = select(i, ...)
    put(m, k, v)
  end
  return m
end
-- the text of a value (below; tolist names a range with it)
local str
local function islist(x) return getmetatable(x) == LIST end
local function ismap(x) return getmetatable(x) == MAP end
local function tolist(x)
  -- list from a list, range or plain array
  if islist(x) then return x end
  local m = getmetatable(x)
  if m == RANGE then
    local n = rsize(x)
    if n > 1 << 26 then
      fail("the range " .. str(x) .. " has " .. n .. " elements, too many to make a list; loop over it with for")
    end
    local o = newlist()
    local a, z, s = rb(x)
    for i = a, z, s do
      o.n = o.n + 1
      o[o.n] = i
    end
    return o
  end
  if type(x) == "table" and m == nil then
    local o = newlist(#x)
    for i = 1, #x do o[i] = x[i] end
    return o
  end
  fail("expected a list, not " .. kind(x))
end
M.newlist, M.newmap, M.put, M.islist, M.ismap, M.tolist = newlist, newmap, put, islist, ismap, tolist
M.mget = mget

function str(x, depth, on)
  -- on: the lists and maps being printed, so a cycle prints […]
  local t = type(x)
  if t == "string" then return x end
  if x == nil then return "null" end
  if t == "number" then return numstr(x) end
  if t == "boolean" then return x and "true" or "false" end
  if getmetatable(x) == BOX then return numstr(x) end
  depth = (depth or 0) + 1
  if depth > 50 then return "…" end
  local m = getmetatable(x)
  if m == LIST or m == MAP then
    if on and on[x] then return "[…]" end
    -- on.n: the bytes of the whole text so far, kept as it grows, so a text past MAXSTR (one list many times) is
    -- refused before it is built. A part's text sets it exactly (put), whatever the part counted itself
    on = on or {n = 0}
    on[x] = true
    local r, start = nil, on.n
    local function part(y)
      local mark = on.n
      local s = str(y, depth, on)
      on.n = mark + #s
      room(on.n, "toString")
      return s
    end
    if m == LIST then
      local o = {}
      for i = 1, x.n do
        o[i] = part(x[i])
        on.n = on.n + 2
      end
      r = "[" .. concat(o, ", ") .. "]"
    elseif x.cid == "error" then
      local f, l = x.v.file, x.v.line
      r = (f ~= nil and l ~= nil and str(f) .. ":" .. str(l) .. ": " or "") .. part(x.v.message)
    elseif x.cls then
      local o = {}
      for i, k in ipairs(x.k) do
        o[i] = part(k) .. "=" .. part(x.v[k])
        on.n = on.n + 3
      end
      r = x.cls .. "(" .. concat(o, ", ") .. ")"
    elseif #x.k == 0 then
      r = "[:]"
    else
      local o = {}
      for i, k in ipairs(x.k) do
        o[i] = part(k) .. ": " .. part(x.v[k])
        on.n = on.n + 4
      end
      r = "[" .. concat(o, ", ") .. "]"
    end
    on[x] = nil
    on.n = start + #r
    room(on.n, "toString")
    return r
  end
  if m == RANGE then
    local s = x.s or 1
    return numstr(x.a) .. (s < 0 and " downTo " or x.incl and ".." or " until ") .. numstr(x.b)
      .. ((s ~= 1 and s ~= -1) and " step " .. math.abs(s) or "")
  end
  if m == THROWN then return str(x.value, depth, on) end
  if t == "function" then return "function" end
  local s = spec(x, m)
  if s then return s.str and s.str(x) or s.name end
  if untrusted() then return (kind(x):gsub("^an? ", "")) end
  -- never a foreign __tostring
  local ok, r = pcall(tostring, x)
  return ok and r or "object"
end
M.str = str
return {
  mget = mget, twin = twin, uget = uget, mdel = mdel, MM = MM, str = str, islist = islist, ismap = ismap,
  tolist = tolist
}
end
