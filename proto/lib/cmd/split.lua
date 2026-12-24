-- SPDX-License-Identifier: MIT
-- split [OPTION]... [INPUT [PREFIX]]: write INPUT in pieces PREFIXaa, PREFIXab, ..., as GNU split: -l LINES, -b SIZE,
-- -C SIZE (whole lines up to SIZE bytes), -n CHUNKS (N, K/N, l/N, l/K/N, r/N, r/K/N), -a, -d/--numeric-suffixes,
-- -x/--hex-suffixes, --additional-suffix, -e, -t SEP, --verbose. Input is streamed, except -n of an input whose size
-- is unknown (a pipe), which is read whole first. MIT
local R = ...
local H = vp.libload(DSH_LIB .. "/cmd/_misc.lua", _ENV)(R)

local function usage(msg)
  H.fail("split: " .. msg .. "\nTry 'split --help' for more information.", 1)
end

local UNITS = {[""] = 1, b = 512, K = 1024, KiB = 1024, KB = 1000, k = 1024}
for i, l in ipairs {"M", "G", "T", "P", "E"} do
  UNITS[l], UNITS[l .. "iB"], UNITS[l .. "B"] = 1024 ^ (i + 1), 1024 ^ (i + 1), 1000 ^ (i + 1)
end

local function size(v, what)
  local n, u = tostring(v):match("^(%d+)(%a*)$")
  local m = n and UNITS[u]
  if not m or tonumber(n) * m < 1 then H.fail("split: invalid number of " .. what .. ": '" .. tostring(v) .. "'", 1) end
  return math.floor(tonumber(n) * m)
end

local LONG = {["suffix-length"] = "a", ["bytes"] = "b", ["line-bytes"] = "C", ["lines"] = "l", ["number"] = "n",
  ["numeric-suffixes"] = "d", ["hex-suffixes"] = "x", ["additional-suffix"] = "A", ["elide-empty-files"] = "e",
  ["separator"] = "t", ["verbose"] = "v", ["unbuffered"] = "u"}
local TAKES = {a = true, b = true, C = true, l = true, n = true, A = true, t = true}
local OPTIONAL = {d = true, x = true}

local function set(o, k, v)
  if k == "a" then
    if not tostring(v):match("^%d+$") or tonumber(v) < 1 then H.fail("split: invalid suffix length: '" .. v .. "'", 1) end
    o.a, o.fixed = tonumber(v), true
  elseif k == "b" or k == "C" or k == "l" or k == "n" then
    if o.mode and o.mode ~= k then usage("cannot split in more than one way") end
    o.mode = k
    if k == "b" then o.size = size(v, "bytes")
    elseif k == "C" then o.size = size(v, "bytes")
    elseif k == "l" then o.size = size(v, "lines")
    else o.chunks = v end
  elseif k == "d" or k == "x" then
    o.digits = k == "d" and "0123456789" or "0123456789abcdef"
    if v then
      if not v:match("^%d+$") then H.fail("split: invalid start value for numerical suffix: '" .. v .. "'", 1) end
      o.from = tonumber(v)
    end
  elseif k == "A" then
    if v:find("/", 1, true) then H.fail("split: invalid suffix '" .. v .. "', contains directory separator", 1) end
    o.add = v
  elseif k == "t" then
    if v == "\\0" then v = "\0" end
    if #v ~= 1 then H.fail("split: multi-character separator '" .. v .. "'", 1) end
    o.sep = v
  else o[k] = true end
end

local function parse(a)
  local o, ops, i = {a = 2, sep = "\n", add = ""}, {}, 2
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
      if not k then
        R.need("hints_util").refuse("split", x, nil, a)
        usage("unrecognized option '" .. x .. "'")
      end
      if TAKES[k] and eq == "" then
        i = i + 1
        v = a[i]
        if not v then usage("option '--" .. name .. "' requires an argument") end
      end
      set(o, k, (TAKES[k] or OPTIONAL[k] and eq ~= "") and v or nil)
    elseif x:match("^%-%d+$") then
      set(o, "l", x:sub(2))
    elseif x:match("^%-.") then
      local p = 2
      while p <= #x do
        local c = x:sub(p, p)
        if not ("abCdelntuvx"):find(c, 1, true) then usage("invalid option -- '" .. c .. "'") end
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
  if #ops > 2 then usage("extra operand '" .. ops[3] .. "'") end
  o.mode = o.mode or "l"
  o.size = o.size or 1000
  return o, ops[1] or "-", ops[2] or "x"
end

-- the names: suffixes of o.a letters (or digits), widened as GNU's when -a was not given: after yz come zaaa..zyzz,
-- then zzaaaa.., each time the first letter would become the alphabet's last
local function namer(o, prefix)
  local abc = o.digits or "abcdefghijklmnopqrstuvwxyz"
  local base, n, width, pre = #abc, o.from or 0, o.a, ""
  local widen = not o.fixed and not o.from
  return function()
    if widen and n == (base - 1) * base ^ (width - 1) then
      pre, width, n = pre .. abc:sub(base, base), width + 1, 0
    end
    local s, v = {}, n
    for k = width, 1, -1 do
      s[k] = abc:sub(v % base + 1, v % base + 1)
      v = v // base
    end
    if v > 0 then H.fail("split: output file suffixes exhausted", 1) end
    n = n + 1
    return prefix .. pre .. table.concat(s) .. o.add
  end
end

local function input(path)
  if path == "-" then return 0 end
  local fd, e = vp.open(path, "r")
  if not fd then H.fail("split: cannot open '" .. path .. "' for reading: " .. tostring(e), 1) end
  return fd
end

-- an output name that is the input file itself is refused before anything is written to it (split xaa), as GNU
local function guard(o, name)
  local st, inp = vp.stat(name), o.instat
  if st and inp and st.ino == inp.ino and st.dev == inp.dev then
    H.fail("split: '" .. name .. "' would overwrite input; aborting", 1)
  end
end

local function writer(o, nextname)
  local w = {}
  function w.open()
    w.close()
    local name = nextname()
    guard(o, name)
    if o.v then vp.write(1, "creating file '" .. name .. "'\n") end
    local fd, e = vp.open(name, "w")
    if not fd then H.fail("split: " .. name .. ": " .. tostring(e), 1) end
    w.fd, w.name = fd, name
  end
  function w.write(s)
    if s == "" then return end
    if not w.fd then w.open() end
    local ok, e = vp.write(w.fd, s)
    if not ok then H.fail("split: " .. w.name .. ": " .. tostring(e), 1) end
  end
  function w.close()
    local fd = w.fd
    w.fd = nil
    -- (some file systems tell a failed write only when the file is closed)
    local ok, e = true, nil
    if fd then ok, e = vp.close(fd) end
    if not ok then H.fail("split: " .. w.name .. ": " .. tostring(e), 1) end
  end
  return w
end

-- -C: whole lines while they fit, a longer line in pieces of SIZE. A line is held only until it ends or is longer than
-- SIZE: -> add(text, ended, last), last: the input ends (GNU gives a last line without its end a new file already when
-- it would fill the one before)
local function lines(o, w)
  local used = 0
  local held, len, long = {}, 0, false
  local function put(s)
    local p = 1
    while p <= #s do
      if used == 0 then w.open() end
      local take = math.min(#s - p + 1, o.size - used)
      w.write(s:sub(p, p + take - 1))
      p, used = p + take, (used + take) % o.size
    end
  end
  return function(s, ended, last)
    if long then put(s)
    else
      held[#held + 1], len = s, len + #s
      long = len > o.size
      if long or ended then
        if used + len > o.size or last and used + len == o.size then used = 0 end
        for _, piece in ipairs(held) do put(piece) end
        held, len = {}, 0
      end
    end
    if ended then long = false end
  end
end

-- -b, -l and -C, streamed
local function stream(o, fd, w)
  local left = o.size
  local line = o.mode == "C" and lines(o, w)
  -- -b and -l: whether the current part has begun (its first line may still lack its end)
  local begun = false
  local function begin()
    if not begun then w.open() end
    begun = true
  end
  local function count(n)
    left = left - n
    if left == 0 then left, begun = o.size, false end
  end
  while true do
    local s, e = vp.read(fd, 65536)
    if not s then H.fail("split: read error: " .. tostring(e), 1) end
    if s == "" then break end
    local p = 1
    while p <= #s do
      if o.mode == "b" then
        local take = math.min(left, #s - p + 1)
        begin()
        w.write(s:sub(p, p + take - 1))
        p = p + take
        count(take)
      elseif o.mode == "l" then
        begin()
        local q = s:find(o.sep, p, true)
        if not q then
          w.write(s:sub(p))
          break
        end
        w.write(s:sub(p, q))
        p = q + 1
        count(1)
      else
        local q = s:find(o.sep, p, true)
        line(s:sub(p, q or #s), q ~= nil)
        p = (q or #s) + 1
      end
    end
  end
  if line then line("", true, true) end
  w.close()
end

-- -n: the whole input, then N chunks
local function chunks(o, data, nextname)
  local kind, k, n = o.chunks:match("^([lr])/(%d+)/(%d+)$")
  if not kind then kind, n = o.chunks:match("^([lr])/(%d+)$") end
  if not kind then k, n = o.chunks:match("^(%d+)/(%d+)$") end
  if not n then n = o.chunks:match("^(%d+)$") end
  if not n or tonumber(n) == 0 then H.fail("split: invalid number of chunks: '" .. o.chunks .. "'", 1) end
  n, k = tonumber(n), k and tonumber(k)
  if k and (k < 1 or k > n) then H.fail("split: invalid chunk number: '" .. k .. "'", 1) end
  local size, parts = #data, {}
  if kind == "r" then
    for i = 1, n do parts[i] = {} end
    local i, p = 0, 1
    while p <= #data do
      local q, part = data:find(o.sep, p, true) or #data, parts[i % n + 1]
      part[#part + 1] = data:sub(p, q)
      i, p = i + 1, q + 1
    end
    for i2 = 1, n do parts[i2] = table.concat(parts[i2]) end
  else
    -- (chunks as GNU's: the first size % n get one byte more, l/N then ends each at a line end)
    local from, q, r = 1, size // n, size % n
    for i = 1, n do
      local to = i * q + math.min(i, r)
      if kind == "l" and i < n and to >= from then
        local q = data:find(o.sep, math.max(to, 1), true)
        to = q or size
      end
      if to < from - 1 then to = from - 1 end
      parts[i] = data:sub(from, to)
      from = to + 1
    end
  end
  if k then
    vp.write(1, parts[k])
    return
  end
  for i = 1, n do
    if not (o.e and parts[i] == "") then
      local name = nextname()
      guard(o, name)
      if o.v then vp.write(1, "creating file '" .. name .. "'\n") end
      local ok, e = H.write(name, parts[i])
      if not ok then H.fail("split: " .. name .. ": " .. tostring(e), 1) end
    end
  end
end

local function run(S, a)
  local o, path, prefix = parse(a)
  local fd = input(path)
  local st = require("dfs").fstat(fd)
  o.instat = st and st.type == "f" and st or nil
  if o.mode == "n" then
    local nn = tonumber(o.chunks:match("(%d+)$") or "")
    if nn and not o.chunks:find("/%d+/") and not o.chunks:match("^%d+/") then
      local width = 1
      local base = o.digits and #o.digits or 26
      while base ^ width < nn do width = width + 1 end
      if width > o.a then
        if o.fixed then H.fail("split: the suffix length needs to be at least " .. width, 1) end
        o.a = width
      end
    end
    o.fixed = true
    local data, e = H.read(path)
    if fd ~= 0 then vp.close(fd) end
    if not data then H.fail("split: " .. path .. ": " .. tostring(e), 1) end
    chunks(o, data, namer(o, prefix))
    return 0
  end
  stream(o, fd, writer(o, namer(o, prefix)))
  if fd ~= 0 then vp.close(fd) end
  return 0
end

return {run = run}
