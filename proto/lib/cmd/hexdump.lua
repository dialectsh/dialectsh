-- SPDX-License-Identifier: MIT
-- hexdump -e FORMAT and -f FILE: util-linux's format language, with -n, -s and -v. The canned displays (none, -b,
-- -c, -C, -d, -o, -x) are the toybox applet's. A format is units, each [COUNT][/BYTES] "TEXT": the conversions of
-- TEXT are printf's (d i o u x X e E f g G c) and hexdump's own (%_a and %_A addresses, %_c %_p %_u characters).
-- The input goes in blocks as long as the longest format; every format reads the same block. A block like the one
-- before is shown as a single "*" (unless -v); past the end of the input a conversion is blanks of its width; the
-- last iteration of a counted unit drops its trailing blanks; %_A is shown once, after the input.
local R = ...
local SIZE = {d = 4, i = 4, o = 4, u = 4, x = 4, X = 4, e = 8, E = 8, f = 8, g = 8, G = 8, c = 1}
local ESC = {n = "\n", t = "\t", a = "\a", b = "\b", f = "\f", r = "\r", v = "\v", ["0"] = "\0"}
local NAMES = {"nul", "soh", "stx", "etx", "eot", "enq", "ack", "bel", "bs", "ht", "lf", "vt", "ff", "cr", "so", "si",
  "dle", "dc1", "dc2", "dc3", "dc4", "nak", "syn", "etb", "can", "em", "sub", "esc", "fs", "gs", "rs", "us"}
local CESC = {[0] = "\\0", [7] = "\\a", [8] = "\\b", [9] = "\\t", [10] = "\\n", [11] = "\\v", [12] = "\\f",
  [13] = "\\r"}

local function bad(msg) error({hexdump = msg}, 0) end

-- whether BYTES suits the conversion KIND
local function fits(kind, bytes)
  if kind:match("[eEfgG]") then return bytes == 4 or bytes == 8 end
  if kind:match("[diouxX]") then return bytes == 1 or bytes == 2 or bytes == 4 or bytes == 8 end
  return bytes == 1
end

-- the items of one unit's TEXT: plain text and conversions
local function items(text, bytes, explicit)
  local out, i, consuming = {}, 1, 0
  while i <= #text do
    local p = text:find("%", i, true)
    if not p then
      out[#out + 1] = {text = text:sub(i)}
      break
    end
    if p > i then out[#out + 1] = {text = text:sub(i, p - 1)} end
    if text:sub(p + 1, p + 1) == "%" then
      out[#out + 1] = {text = "%"}
      i = p + 2
    else
      local spec, rest = text:match("^(%%[-+ #0]*%d*%.?%d*)(.*)$", p)
      local kind, conv = rest:match("^(_[aA])([dox])")
      if not kind then kind = rest:match("^_[cpu]") or rest:match("^[diouxXeEfgGc]") end
      if not kind then bad("bad conversion character %" .. rest:sub(1, 1)) end
      local it = {spec = spec, kind = kind, conv = conv}
      if not kind:match("^_[aA]") then
        it.size = kind:sub(1, 1) == "_" and 1 or SIZE[kind]
        if explicit then
          if not fits(kind, bytes) then bad("bad byte count for conversion character " .. kind) end
          it.size = bytes
        end
        consuming = consuming + 1
      end
      out[#out + 1] = it
      i = p + #spec + #kind + (conv and 1 or 0)
    end
  end
  if explicit and consuming > 1 then bad("byte count with multiple conversion characters") end
  return out
end

local function unescape(s)
  return (s:gsub("\\(.)", function(c) return ESC[c] or c end))
end

-- one -e argument: its units
local function format(arg)
  local units, i = {}, 1
  while true do
    i = arg:find("%S", i)
    if not i then break end
    local reps, bytes, q = arg:match("^(%d*)%s*/?%s*(%d*)%s*()\"", i)
    if not q then bad("bad format {" .. arg .. "}") end
    local j = q + 1
    while j <= #arg and arg:sub(j, j) ~= '"' do j = j + (arg:sub(j, j) == "\\" and 2 or 1) end
    if j > #arg then bad("bad format {" .. arg .. "}") end
    local explicit = arg:sub(i, q - 1):find("/") ~= nil
    if explicit and not tonumber(bytes) then bad("bad format {" .. arg .. "}") end
    local u = {reps = tonumber(reps), items = items(unescape(arg:sub(q + 1, j - 1)), tonumber(bytes), explicit)}
    u.size = 0
    for _, it in ipairs(u.items) do
      u.size = u.size + (it.size or 0)
      if it.kind == "_A" then u.final = true end
    end
    units[#units + 1] = u
    i = j + 1
  end
  return units
end

-- the block size; a format whose last consuming unit has no count repeats that unit to fill the block
local function layout(formats)
  local block = 0
  for _, f in ipairs(formats) do
    f.size, f.fill = 0, nil
    for k = #f, 1, -1 do
      if f[k].size > 0 then
        if not f[k].reps then f.fill = f[k] end
        break
      end
    end
    for _, u in ipairs(f) do f.size = f.size + u.size * (u.reps or 1) end
    block = math.max(block, f.size)
  end
  for _, f in ipairs(formats) do
    for _, u in ipairs(f) do u.n = u.reps or 1 end
    if f.fill then f.fill.n = 1 + (block - f.size) // f.fill.size end
  end
  return block
end

local function value(it, s)
  local size, k = it.size, it.kind
  s = s .. string.rep("\0", size - #s)
  if k:match("[eEfgG]") then return (string.unpack(size == 4 and "<f" or "<d", s)) end
  return (string.unpack((k == "d" or k == "i") and "<i" .. size or "<I" .. size, s))
end

local function char(it, b)
  local k, s = it.kind
  if k == "c" then return string.format(it.spec .. "c", b) end
  if k == "_p" then s = (b >= 32 and b < 127) and string.char(b) or "."
  elseif k == "_u" then
    s = b < 32 and NAMES[b + 1] or b == 127 and "del" or b > 127 and ("%02x"):format(b) or string.char(b)
  else s = CESC[b] or (b >= 32 and b < 127) and string.char(b) or ("%03o"):format(b) end
  return string.format(it.spec:gsub("[0#+ ]", "") .. "s", s)
end

-- past the end of the input: as many blanks as the conversion's field width (none without one)
local function blank(it)
  return string.rep(" ", tonumber(it.spec:match("^%%[-+ #0]*(%d*)")) or 0)
end

local function convert(it, data, pos)
  if pos >= #data then return blank(it) end
  local k = it.kind
  if k == "c" or k:match("^_[cpu]") then return char(it, data:byte(pos + 1)) end
  local v = value(it, data:sub(pos + 1, pos + it.size))
  if k == "u" then return string.format(it.spec .. "d", v) end
  return string.format(it.spec .. k, v)
end

-- the text of one format for a block at ADDR (FINAL: the %_A units once the input is done)
local function show(f, data, addr, out, final)
  local pos = 0
  for _, u in ipairs(f) do
    if (final or false) == (u.final or false) then
      for r = 1, u.n do
        for k, it in ipairs(u.items) do
          if it.text then
            local t = it.text
            if r == u.n and u.n > 1 and k == #u.items then t = t:gsub("%s+$", "") end
            out[#out + 1] = t
          elseif it.conv then
            if (it.kind == "_A") == (final or false) then
              out[#out + 1] = string.format(it.spec .. it.conv, addr + pos)
            end
          elseif not final then
            out[#out + 1] = convert(it, data, pos)
            pos = pos + it.size
          end
        end
      end
    end
  end
end

local MULT = {[""] = 1, b = 512, k = 1024, K = 1024, m = 1048576, M = 1048576, G = 1073741824}

-- -e/-f with -n, -s, -v and the files; nil for anything else (the toybox applet's)
local function parse(a)
  local o, i = {formats = {}, skip = 0}, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      i = i + 1
      break
    end
    if x:sub(1, 1) ~= "-" or x == "-" then break end
    local n = 2
    while n <= #x do
      local c = x:sub(n, n)
      if c == "v" then o.v = true
      elseif c:match("[efns]") then
        local v = x:sub(n + 1)
        if v == "" then
          i = i + 1
          v = a[i]
        end
        if not v then return end
        if c == "e" then o.formats[#o.formats + 1] = v
        elseif c == "f" then o.formats[#o.formats + 1] = {file = v}
        else
          local num, suf = v:match("^(%d+)([bkmKMG]?)$")
          if not num then return end
          if c == "n" then o.limit = tonumber(num) * MULT[suf] else o.skip = tonumber(num) * MULT[suf] end
        end
        break
      else return end
      n = n + 1
    end
    i = i + 1
  end
  if #o.formats == 0 then return end
  o.inputs = table.move(a, i, #a, 1, {})
  return o
end

local function readfile(name)
  local fd, e = vp.open(name, "r")
  if not fd then bad(name .. ": " .. tostring(e)) end
  local t = {}
  while true do
    local d, why = vp.read(fd, 65536)
    if not d then
      vp.close(fd)
      bad(name .. ": " .. tostring(why))
    end
    if d == "" then break end
    t[#t + 1] = d
  end
  vp.close(fd)
  return table.concat(t)
end

local function formats(o)
  local list = {}
  for _, f in ipairs(o.formats) do
    if type(f) == "table" then
      for line in readfile(f.file):gmatch("[^\n]+") do
        if not line:match("^%s*#") and line:match("%S") then list[#list + 1] = format(line) end
      end
    else list[#list + 1] = format(f) end
  end
  return list
end

local function dump(o)
  local list = formats(o)
  local block = layout(list)
  local st = {addr = o.skip, prev = nil, star = false}
  local function emit(data)
    local out = {}
    if not o.v and st.prev == data and #data == block then
      if not st.star then out[1] = "*\n" end
      st.star = true
    else
      st.star = false
      for _, f in ipairs(list) do show(f, data, st.addr, out) end
    end
    st.prev = data
    st.addr = st.addr + #data
    vp.write(1, table.concat(out))
  end
  local status, skip, limit, total, pending = 0, o.skip, o.limit, 0, ""
  for _, name in ipairs(#o.inputs > 0 and o.inputs or {"-"}) do
    local fd, e = 0
    if name ~= "-" then fd, e = vp.open(name, "r") end
    if not fd then
      vp.write(2, "hexdump: " .. name .. ": " .. tostring(e) .. "\n")
      status = 1
    else
      while not limit or limit > 0 do
        local d, why = vp.read(fd, 65536)
        if not d then
          vp.write(2, "hexdump: " .. name .. ": " .. tostring(why) .. "\n")
          status = 1
        end
        if not d or d == "" then break end
        if skip > 0 then
          local cut = math.min(skip, #d)
          d, skip = d:sub(cut + 1), skip - cut
        end
        if limit then
          d = d:sub(1, limit)
          limit = limit - #d
        end
        total, pending = total + #d, pending .. d
        while block > 0 and #pending >= block do
          emit(pending:sub(1, block))
          pending = pending:sub(block + 1)
        end
      end
      if name ~= "-" then vp.close(fd) end
    end
  end
  if #pending > 0 then emit(pending) end
  if total > 0 then
    local out = {}
    for _, f in ipairs(list) do show(f, "", st.addr, out, true) end
    vp.write(1, table.concat(out))
  end
  return status
end

local function run(S, a)
  local o = parse(a)
  if not o then return R.exec(S, a, nil, "util", {"applet"}) end
  local ok, res = pcall(dump, o)
  if ok then return res end
  if type(res) == "table" and res.hexdump then
    vp.write(2, "hexdump: " .. res.hexdump .. "\n")
    return 1
  end
  error(res, 0)
end

return {run = run, wraps = function(a) return not parse(a) end, accepts = function(a) return parse(a) ~= nil or R.need("tbopts").accepts(a) end}
