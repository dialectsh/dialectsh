-- SPDX-License-Identifier: MIT
-- pure/dmap.lua: the members of maps of dialectsh script (spec/10 "Member access"): size, keys and values, entries,
-- a record's fields (mapget, mapset), copy, count, forEach, map and filter. A part of lib/rt/dshcore.lua, which loads
-- it at once, where this code was (part("dmap", I)); I holds the locals of dshcore.lua it uses.
-- Returns mapget and mapset, which dshcore.lua declares earlier and its index operators call.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable, rawequal, rawget, concat, mtype, fmt = type, select, tostring, getmetatable, setmetatable, rawequal, rawget, table.concat, math.type, string.format
local host, D, NT, CLS, CMDT, MAP, MMETH, MPROP = I.host, I.D, I.NT, I.CLS, I.CMDT, I.MAP, I.MMETH, I.MPROP
local fail, fn, grew, keyof, mdel, mget, uget, twin, put, str, newlist, newmap = I.fail, I.fn, I.grew, I.keyof, I.mdel, I.mget, I.uget, I.twin, I.put, I.str, I.newlist, I.newmap
local mapget, mapset
-- members of maps (spec/10 "Member access"): size, keys and values are properties, the rest methods; a member name is
-- never read as a key by '.', and a map that also has that key makes '.name' an error (m["name"] is the key). A record
-- (a
-- data class value) has its fields instead, and of the map methods only copy.
function MPROP.size(m) return #m.k end
function MPROP.keys(m)
  local o = newlist(#m.k)
  for i, k in ipairs(m.k) do o[i] = k end
  return o
end
-- an entry the runtime makes (entries, for (e in m), a map's one-parameter lambda): marked, so that `e in m` names the
-- mistake while a JSON object with the fields key and value stays a plain map
local function entry(k, v)
  local e = newmap()
  put(e, "key", k)
  put(e, "value", v)
  e.entry = true
  return e
end
-- a lambda kept in a value (val f = { e -> ... }; m.map(f)) has no mark from the compiler (D.m1): one with one named
-- parameter gets the entry too, as Kotlin's does; host.arity(f) gives a Lua function's fixed number of parameters.
-- One that uses it takes ... (D.itarg), so the compiler registers it (D.itl): it has one parameter too
-- a lambda value with the static shape of a table map { } (fe_dsh's lamshape: "same" or a list of names), which a
-- Table's map(f) takes as map { … } written inline does
do
  local LSH = setmetatable({}, {__mode = "k"})
  function D.lshape(f, sh)
    LSH[f] = sh
    return f
  end
  function M.lshape(f) return LSH[f] end
end
-- NEED: the arguments a call must give, where a function's own parameters do not tell: a fun with defaults (D.need,
-- from the compiler) and a wrapper of ... (a declared type's: its parameters; a stub: its function's)
do
  local ITL, NEED = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "k"})
  function D.itl(f)
    ITL[f] = true
    return f
  end
  local function unary(f) return ITL[f] or host.arity(f) == 1 end
  function NT.kvf(f)
    if unary(f) then return function(k, v) return f(entry(k, v)) end end
    return f
  end
  function D.need(f, n)
    NEED[f] = n
    return f
  end
  -- -> the number of arguments f needs, nil when unknown (a vararg one, a library function)
  function M.needs(f)
    if NEED[f] then return NEED[f] end
    if ITL[f] then return 1 end
    return host.arity(f)
  end
  -- w, a wrapper that calls f (n: its declared parameters): what f is to a map's method, a declared type and a table's
  -- map
  function M.fnlike(w, f, n)
    if f == nil then return w end
    if n == nil and unary(f) or n == 1 then ITL[w] = true end
    NEED[w] = n or M.needs(f)
    local sh = M.lshape(f)
    if sh then D.lshape(w, sh) end
    if CMDT[f] then CMDT[w] = CMDT[f] end
    return w
  end
end
M.entry = entry
function MPROP.entries(m)
  local o = newlist(#m.k)
  for i, k in ipairs(m.k) do o[i] = entry(k, m.v[k]) end
  return o
end
-- [key: k, value: v] each
function MPROP.values(m)
  local o = newlist(#m.k)
  for i, k in ipairs(m.k) do o[i] = m.v[k] end
  return o
end
local OWN = {toString = true, toJson = true}
M.DATAWAY = {
  size = "m.count()", keys = "m.map { k, _ -> k }", values = "m.map { _, v -> v }", entries = "for ((k, v) in m)"
}
local MEMBERWAY = {
  size = "m.entries.size", keys = "m.entries.map { it.key }", values = "m.entries.map { it.value }",
  entries = "m.keys.map { [key: it, value: m[it]] }"
}
function mapget(o, n)
  if o.cls then
    if o.i[n] ~= nil then return o.v[n] end
    -- every error record answers why and status, null when it has none: catch (e) { log(e.why) } is safe
    if o.cid == "error" and (n == "why" or n == "status") then return nil end
    fail(o.cls .. " has no property '" .. str(n) .. "'"
      .. (n == "copy" and "; it is a method: write .copy(…)"
        or o.cid == "match"
          and "; a match has value, start, end and groups (groups[0] the whole match, groups[1] the first group)"
            .. (n == "named" and ", and named when the pattern names its groups: (?<year>…)" or "")
        or o.cid == "groups" and "; the pattern names " .. concat(o.k, ", ")
        or o.cid == "cli" and "; the options and arguments are " .. concat(o.k, ", ") or ""))
  end
  if o.cols and o.i[n] == nil and not MPROP[n] and not MMETH[n] and not OWN[n] then
    -- a SQL row: its columns are known (Java's getString throws too)
    local c = {}
    for i = 1, math.min(#o.k, 12) do c[i] = str(o.k[i]) end
    fail("the row has no column '" .. str(n) .. "' (it has " .. concat(c, ", ") .. (#o.k > 12 and ", …" or "")
      .. "); r[\"" .. str(n) .. "\"] gives null for a column that may be missing")
  end
  local p = MPROP[n]
  -- a map read from data (JSON, CSV, a SQL row): its keys are not the script's, so m.size could be a field or the
  -- count, whatever this one holds; always an error, never the count for a missing field
  if p and (o.data or o.cols) then
    fail("'" .. n .. "' on a map read from data could be its field or its " .. (n == "size" and "count" or n)
      .. ": write m[\"" .. n .. "\"] for the field (null when missing), " .. M.DATAWAY[n] .. " for the "
      .. (n == "size" and "count" or n))
  end
  if p then
    if o.i[n] ~= nil then
      fail("'" .. n .. "' is both a key of this map and its " .. (n == "size" and "count" or n) .. ": write m[\"" .. n
        .. "\"] for the key"
        .. (MEMBERWAY[n] and ", " .. MEMBERWAY[n] .. " for the " .. (n == "size" and "count" or n) or ""))
    end
    return p(o)
  end
  if MMETH[n] or OWN[n] then
    fail("'" .. n .. "' is a method of maps: write m." .. n .. "(…)"
      .. (o.i[n] ~= nil and "; for the key write m[\"" .. n .. "\"]" or ""))
  end
  return mget(o, n)
end
function mapset(o, n, v)
  if o.cls then
    if o.i[n] == nil then fail(o.cls .. " has no property '" .. str(n) .. "'") end
    if o.cid == "error" then fail("an Error cannot be changed; throw a new value instead") end
    local c = CLS[o.cid]
    if not (c and c.var[n]) then
      fail(o.cls .. "." .. str(n) .. " is a val; declare it var to change it, or make a changed copy: .copy(" .. str(n)
        .. " = …)")
    end
    if c.ty and c.ty[n] then v = D.ty(v, c.ty[n], "property " .. n .. " of " .. o.cls) end
    put(o, n, v)
    return
  end
  if MPROP[n] or MMETH[n] or OWN[n] then
    fail("'" .. n .. "' is a member of maps, not a key: write m[\"" .. n .. "\"] = … for the key")
  end
  put(o, n, v)
end
-- p.copy(y = 3): a record (or map) with some values replaced; a record keeps its class and refuses new keys
function MMETH.copy(m, ch)
  -- a row's copy is a row
  local o = newmap()
  for _, k in ipairs(m.k) do put(o, k, m.v[k]) end
  o.cls, o.cid, o.cols, o.data = m.cls, m.cid, m.cols, m.data
  if ch ~= nil then
    if getmetatable(ch) ~= MAP then fail("copy takes name = value arguments") end
    local c = m.cid and CLS[m.cid]
    for _, k in ipairs(ch.k) do
      if m.cls and not m.i[k] then fail(m.cls .. " has no property '" .. str(k) .. "'") end
      local v = ch.v[k]
      if c and c.ty and c.ty[k] then v = D.ty(v, c.ty[k], "property " .. k .. " of " .. m.cls) end
      put(o, k, v)
    end
  end
  return o
end
function MMETH.isEmpty(m) return #m.k == 0 end
-- m.count() (Kotlin's): the number of keys, or of the entries a predicate takes { k, v -> … }
function MMETH.count(m, f)
  if f == nil then return #m.k end
  f = NT.watch(m, NT.kvf(fn(f, "count")), "count")
  local c = 0
  for _, k in ipairs(m.k) do
    if D.b(f(k, m.v[k])) then c = c + 1 end
  end
  return c
end
function MMETH.isNotEmpty(m) return #m.k > 0 end
function MMETH.containsKey(m, k)
  if type(k) ~= "string" and mtype(k) ~= "integer" then
    k = keyof(k, "has")
  elseif m.fold and type(k) == "string" then
    k = k:lower()
  end
  return twin(m, k) ~= nil and m.i[k] ~= nil
end
function MMETH.get(m, k) return uget(m, k) end
function MMETH.getOrPut(m, k, f)
  fn(f, "getOrPut")
  local v = uget(m, k)
  if v ~= nil then return v end
  v = f()
  put(m, k, v)
  return v
end
function MMETH.getOrElse(m, k, f)
  fn(f, "getOrElse")
  local v = uget(m, k)
  if v ~= nil then return v end
  return f()
end
-- a stored null too (Kotlin)
function MMETH.mapValues(m, f)
  f = NT.watch(m, NT.kvf(fn(f, "mapValues")), "mapValues")
  local o = newmap()
  for _, k in ipairs(m.k) do put(o, k, f(k, m.v[k])) end
  return o
end
-- Kotlin's mapKeys: a new map with each key replaced (a later entry wins when two keys come out the same)
function MMETH.mapKeys(m, f)
  f = NT.watch(m, NT.kvf(fn(f, "mapKeys")), "mapKeys")
  local o = newmap()
  for _, k in ipairs(m.k) do put(o, f(k, m.v[k]), m.v[k]) end
  return o
end
-- Kotlin's putAll: the entries of another map, in its order, into this one
function MMETH.putAll(m, other)
  if getmetatable(other) ~= MAP or other.cls then fail("putAll takes a map, not " .. I.kind(other)) end
  for _, k in ipairs(other.k) do put(m, k, other.v[k]) end
end
function MMETH.getOrDefault(m, k, d)
  if type(k) ~= "string" and mtype(k) ~= "integer" then
    k = keyof(k, true)
  elseif m.fold and type(k) == "string" then
    k = k:lower()
  end
  twin(m, k)
  if m.i[k] ~= nil then return m.v[k] end
  return d
end
function MMETH.put(m, k, v)
  local old = mget(m, k)
  put(m, k, v)
  return old
end
function MMETH.remove(m, k) return mdel(m, k) end
function MMETH.toSortedMap(m)
  local ks = {}
  for i, k in ipairs(m.k) do ks[i] = k end
  table.sort(ks, function(a, b) return D.cmp("<", a, b) end)
  local o = newmap()
  for _, k in ipairs(ks) do put(o, k, m.v[k]) end
  return o
end
-- the compiler's call for one of these with a one-parameter lambda: Kotlin's it would be an entry, dsh passes k, v
local MAPKV = {forEach = true, map = true, filter = true, mapValues = true, mapKeys = true, count = true}
-- the lambda gets the entry [key: k, value: v],
-- as for (e in m) does; a stored lambda (m.map(f)) is not marked: kvf reads its parameters
function D.m1(o, n, f)
  if getmetatable(o) == MAP and not o.cls and MAPKV[n] then
    fn(f, n)
    return D.m(o, n, function(k, v) return f(entry(k, v)) end)
  end
  return D.m(o, n, f)
end
function MMETH.forEach(m, f)
  fn(f, "forEach")
  f = NT.kvf(f)
  local n, removals = #m.k, m.removals
  for i = 1, n do
    grew(m, n, removals, "map")
    local k = m.k[i]
    f(k, m.v[k])
  end
  grew(m, n, removals, "map")
end
function MMETH.map(m, f)
  f = NT.watch(m, NT.kvf(fn(f, "map")), "map")
  local o = newlist(#m.k)
  for i, k in ipairs(m.k) do o[i] = f(k, m.v[k]) end
  return o
end
function MMETH.filter(m, f)
  f = NT.watch(m, NT.kvf(fn(f, "filter")), "filter")
  local o = newmap()
  for _, k in ipairs(m.k) do
    if D.b(f(k, m.v[k])) then put(o, k, m.v[k]) end
  end
  return o
end
return {mapget = mapget, mapset = mapset}
end
