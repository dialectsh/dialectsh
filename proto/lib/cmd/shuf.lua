-- SPDX-License-Identifier: MIT
-- shuf [-rz] [-n COUNT] [-o FILE] [--random-source=FILE] [FILE] | -e ARG... | -i LO-HI: a random permutation of the
-- input lines, the arguments or a range, as GNU shuf. --random-source seeds the generator from the file's bytes (the
-- order differs from GNU's for the same file; GNU documents it as unspecified across versions). MIT
local R = ...
local H = vp.libload(DSH_LIB .. "/cmd/_misc.lua", _ENV)(R)

local function usage(msg)
  H.fail("shuf: " .. msg .. "\nTry 'shuf --help' for more information.", 1)
end

local LONG = {["echo"] = "e", ["input-range"] = "i", ["head-count"] = "n", ["output"] = "o", ["repeat"] = "r",
  ["zero-terminated"] = "z", ["random-source"] = "S"}
local TAKES = {i = true, n = true, o = true, S = true}

local function set(o, k, v)
  if k == "n" then
    if not v:match("^%d+$") then H.fail("shuf: invalid line count: '" .. v .. "'", 1) end
    local n = tonumber(v)
    o.n = o.n and math.min(o.n, n) or n
  elseif k == "i" then
    local lo, hi = v:match("^(%d+)%-(%d+)$")
    if not lo or tonumber(lo) > tonumber(hi) + 1 then H.fail("shuf: invalid input range: '" .. v .. "'", 1) end
    o.lo, o.hi = tonumber(lo), tonumber(hi)
  else
    o[k] = v or true
  end
end

local function parse(a)
  local o, ops, i = {}, {}, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #ops + 1, ops)
      break
    elseif x:match("^%-%-.") then
      local name, eq, v = x:match("^%-%-([^=]+)(=?)(.*)$")
      local k
      for l, s in pairs(LONG) do
        if l == name then k = s break end
        if l:sub(1, #name) == name then
          if k then usage("option '" .. x .. "' is ambiguous") end
          k = s
        end
      end
      if not k then usage("unrecognized option '" .. x .. "'") end
      if TAKES[k] and eq == "" then
        i = i + 1
        v = a[i]
        if not v then usage("option '--" .. name .. "' requires an argument") end
      end
      set(o, k, TAKES[k] and v or nil)
    elseif x:match("^%-.") and not o.e then
      local p = 2
      while p <= #x do
        local c = x:sub(p, p)
        if not ("einorz"):find(c, 1, true) then usage("invalid option -- '" .. c .. "'") end
        if TAKES[c] then
          local v = x:sub(p + 1)
          if v == "" then
            i = i + 1
            v = a[i]
            if not v then usage("option requires an argument -- '" .. c .. "'") end
          end
          set(o, c, v)
          break
        end
        set(o, c)
        p = p + 1
      end
    else ops[#ops + 1] = x end
    i = i + 1
  end
  return o, ops
end

local function run(S, a)
  local o, ops = parse(a)
  local items
  local sep = o.z and "\0" or "\n"
  if o.e then
    items = ops
  elseif o.lo then
    if #ops > 0 then usage("extra operand '" .. ops[1] .. "'") end
    items = {}
    if not o.r then for v = o.lo, o.hi do items[#items + 1] = tostring(v) end end
  else
    if #ops > 1 then usage("extra operand '" .. ops[2] .. "'") end
    local data, e = H.read(ops[1])
    if not data then H.fail("shuf: " .. (ops[1] or "-") .. ": " .. tostring(e), 1) end
    items = {}
    for rec in data:gmatch("([^" .. sep .. "]*)" .. sep) do items[#items + 1] = rec end
    local tail = data:match("([^" .. sep .. "]+)$")
    if tail then items[#items + 1] = tail end
  end
  if o.S then
    local seed, e = H.read(o.S)
    if not seed then H.fail("shuf: " .. o.S .. ": " .. tostring(e), 1) end
    local h = 0
    for k = 1, math.min(#seed, 4096) do h = (h * 31 + seed:byte(k)) % 2147483647 end
    math.randomseed(h)
  end
  local out = {}
  if o.r then
    local count = o.n or math.huge
    local m = o.lo and (o.hi - o.lo + 1) or #items
    if m == 0 then
      if count > 0 then H.fail("shuf: no lines to repeat", 1) end
    else
      if count == math.huge then count = 1 << 62 end
      for _ = 1, count do
        local k = math.random(m)
        out[#out + 1] = (o.lo and tostring(o.lo + k - 1) or items[k]) .. sep
        if #out >= 4096 then
          if not vp.write(1, table.concat(out)) then return 1 end
          out = {}
        end
      end
    end
  else
    for k = #items, 2, -1 do
      local j = math.random(k)
      items[k], items[j] = items[j], items[k]
    end
    for k = 1, math.min(#items, o.n or #items) do out[#out + 1] = items[k] .. sep end
  end
  local s = table.concat(out)
  if o.o then
    local ok, e = H.write(o.o, s)
    if not ok then H.fail("shuf: " .. o.o .. ": " .. tostring(e), 1) end
  elseif not vp.write(1, s) then
    return 1
  end
  return 0
end

return {run = run}
