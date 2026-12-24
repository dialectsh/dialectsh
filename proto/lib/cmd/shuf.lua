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
    if o.lo then H.fail("shuf: multiple -i options specified", 1) end
    local lo, hi = v:match("^(%d+)%-(%d+)$")
    lo, hi = tonumber(lo), tonumber(hi)
    -- (numbers past 63 bits, and a range of more than that many, are not integers here)
    if math.type(lo) ~= "integer" or math.type(hi) ~= "integer" or lo - 1 > hi or hi - lo == math.maxinteger then
      H.fail("shuf: invalid input range: '" .. v .. "'", 1)
    end
    o.lo, o.hi = lo, hi
  else
    if k == "o" and o.o and o.o ~= v then H.fail("shuf: multiple output files specified", 1) end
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
    elseif x:match("^%-.") then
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
  if o.e and o.lo then usage("cannot combine -e and -i options") end
  return o, ops
end

-- the records of DATA, which end with SEP
local function records(data, sep)
  local items, p = {}, 1
  while p <= #data do
    local q = data:find(sep, p, true) or #data + 1
    items[#items + 1] = data:sub(p, q - 1)
    p = q + 1
  end
  return items
end

-- the generator's seed from FILE: its first bytes only, as the file can be a device without an end
local SEEDBYTES = 4096
local function seed(file)
  local fd, e = 0, nil
  if file ~= "-" then fd, e = vp.open(file, "r") end
  if not fd then H.fail("shuf: " .. file .. ": " .. tostring(e), 1) end
  local h, left = 0, SEEDBYTES
  while left > 0 do
    local s
    s, e = vp.read(fd, left)
    if not s then H.fail("shuf: " .. file .. ": read error: " .. tostring(e), 1) end
    if s == "" then break end
    for k = 1, #s do h = (h * 31 + s:byte(k)) % 2147483647 end
    left = left - #s
  end
  if fd ~= 0 then vp.close(fd) end
  math.randomseed(h)
end

-- the output, standard output or the file of -o, which is opened once the input is read (it may be the same file)
-- -> put(line), done(): false when standard output fails
local function output(o)
  local fd, lines = 1, {}
  local function check(ok, e)
    if not ok and o.o then H.fail("shuf: " .. o.o .. ": " .. tostring(e), 1) end
    return ok
  end
  if o.o then
    local e
    fd, e = vp.open(o.o, "w")
    check(fd, e)
  end
  local function flush()
    local s = table.concat(lines)
    lines = {}
    return s == "" or check(vp.write(fd, s))
  end
  local function put(line)
    lines[#lines + 1] = line
    return #lines < 4096 or flush()
  end
  return put, function()
    local ok = flush()
    -- (some file systems tell a failed write only when the file is closed)
    if o.o then check(vp.close(fd)) end
    return ok
  end
end

local function run(S, a)
  local o, ops = parse(a)
  local items
  local sep = o.z and "\0" or "\n"
  if o.e then
    items = ops
  elseif o.lo then
    if #ops > 0 then usage("extra operand '" .. ops[1] .. "'") end
  else
    if #ops > 1 then usage("extra operand '" .. ops[2] .. "'") end
    local data, e = H.read(ops[1])
    if not data then H.fail("shuf: " .. (ops[1] or "-") .. ": " .. tostring(e), 1) end
    items = records(data, sep)
  end
  if o.S then seed(o.S) end
  local total = items and #items or o.hi - o.lo + 1
  local function item(k) return (items and items[k] or tostring(o.lo + k - 1)) .. sep end
  local count = o.n or math.huge
  if o.r and total == 0 and count > 0 then H.fail("shuf: no lines to repeat", 1) end
  local put, done = output(o)
  if o.r then
    while count > 0 do
      if not put(item(math.random(total))) then return 1 end
      count = count - 1
    end
  else
    -- the places not taken yet, from k on: in a list, or for a few numbers of a large range only those that moved
    local moved, all = {}, items or count > total // 8
    if all then for k = 1, total do moved[k] = k end end
    for k = 1, math.min(total, count) do
      local j = math.random(k, total)
      if not put(item(moved[j] or j)) then return 1 end
      moved[j] = moved[k] or k
      if not all then moved[k] = nil end
    end
  end
  return done() and 0 or 1
end

return {run = run}
