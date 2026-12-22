-- SPDX-License-Identifier: MIT
-- cmp as GNU diffutils 3.10's: its options (getopt_long through lib/clitools/clilib.opt.lua), its messages and
-- statuses (0 same, 1 different, 2 trouble). MIT
local R = ...
local C = R.need("compare")
local D = R.need("diffopts")
local opt = R.need("../clitools/clilib.opt")
local help = R.pure("gnuhelp")

local SPEC = opt.spec {
  {"n", "bytes", arg = true}, {"help"}, {"i", "ignore-initial", arg = true}, {"b", "print-bytes"},
  {"c", "print-chars", key = "print-bytes"}, {"s", "quiet", "silent"}, {"l", "verbose"}, {"v", "version"},
}

local function show(c)
  local prefix = c >= 128 and "M-" or ""
  c = c % 128
  if c < 32 or c == 127 then return prefix .. "^" .. string.char(c ~ 64) end
  return prefix .. string.char(c)
end

local function reader(name, skip)
  local fd, e = 0
  if name ~= "-" then fd, e = vp.open(name, "r") end
  if not fd then return nil, e end
  local handle = setmetatable({}, {__close = function()
    if name ~= "-" then vp.close(fd) end
  end})
  local buf, pos = "", 1
  function handle.byte(left)
    while pos > #buf do
      buf, e = vp.read(fd, math.min(65536, skip > 0 and skip or left))
      if not buf then error({k = "read", name = name, e = e}, 0) end
      if buf == "" then return end
      local discard = math.min(skip, #buf)
      pos, skip = discard + 1, skip - discard
    end
    pos = pos + 1
    return buf:byte(pos - 1)
  end
  return handle
end

-- GNU's message catalogue says "char" in the C locale and "byte" in the others
local function unit(S)
  local loc
  for _, n in ipairs {"LC_ALL", "LC_MESSAGES", "LANG"} do
    local v = R.get(S, n)
    if v and v ~= "" then
      loc = v
      break
    end
  end
  return (not loc or loc == "C" or loc == "POSIX") and "char" or "byte"
end

local function compare(S, o, f, sx, sy, n)
  local x <close>, ex = reader(f[1], sx)
  if not x then return D.fail("cmp", f[1] .. ": " .. tostring(ex), o.s) end
  local y <close>, ey = reader(f[2], sy)
  if not y then return D.fail("cmp", f[2] .. ": " .. tostring(ey), o.s) end
  local function size(path, skip)
    local s = path ~= "-" and vp.stat(path)
    return s and s.type == "f" and math.max(0, s.size - skip) or n
  end
  local width = #tostring(math.min(n, size(f[1], sx), size(f[2], sy)))
  local line, status, nl = 1, 0, false
  for i = 1, n do
    local b, c = x.byte(n - i + 1), y.byte(n - i + 1)
    if not b and not c then break end
    if b ~= c then
      if o.s then return 1 end
      if not b or not c then
        local name = b and f[2] or f[1]
        -- (the line of the last byte read: "line N" when a newline ended it, "in line N" inside it)
        local at = nl and ", line " .. (line - 1) or ", in line " .. line
        local tail = i == 1 and " which is empty" or " after byte " .. (i - 1) .. (o.l and "" or at)
        vp.write(2, "cmp: EOF on " .. name .. tail .. "\n")
        return 1
      end
      if not o.l then
        local tail = o.b and (" is %3o %s %3o %s"):format(b, show(b), c, show(c)) or ""
        C.out(("%s %s differ: %s %d, line %d%s\n"):format(f[1], f[2], o.b and "byte" or unit(S), i, line, tail))
        return 1
      end
      status = 1
      local pair = o.b and ("%3o %-4s %3o %s"):format(b, show(b), c, show(c)) or ("%3o %3o"):format(b, c)
      C.out(("%" .. width .. "d %s\n"):format(i, pair))
    end
    nl = b == 10
    if nl then line = line + 1 end
  end
  return status
end

-- the options and operands: -> o, files, skips, limit | nil, status
local function parse(S, a)
  local argv = table.move(a, 2, #a, 1, {})
  local o, f = {}, {}
  for row, v in opt.each(SPEC, argv, {posixly = R.get(S, "POSIXLY_CORRECT") ~= nil}, f) do
    if not row then return nil, D.usage("cmp", v) end
    o[row.key] = v or true
  end
  if o.version or o.help then
    vp.write(1, o.version and help.version("cmp", "GNU diffutils 3.10") or help.text("cmp"))
    return nil, 0
  end
  o.b, o.s, o.l = o["print-bytes"], o.quiet, o.verbose
  local skip = {}
  local v = o["ignore-initial"]
  if v then
    local l, r = v:match("^([^:]*):(.*)$")
    skip[1], skip[2] = D.size(l or v), D.size(r or v)
    if not skip[1] or not skip[2] then
      return nil, D.usage("cmp", nil, "invalid --ignore-initial value '" .. (skip[1] and r or l or v) .. "'")
    end
  end
  local n = math.maxinteger
  if o.bytes then n = D.size(o.bytes) end
  if not n then return nil, D.usage("cmp", nil, "invalid --bytes value '" .. o.bytes .. "'") end
  if #f == 0 then return nil, D.usage("cmp", nil, "missing operand after 'cmp'") end
  if #f > 4 then return nil, D.usage("cmp", nil, "extra operand '" .. f[5] .. "'") end
  for k = 3, #f do
    local s = D.size(f[k])
    if not s then return nil, D.usage("cmp", nil, "invalid --ignore-initial value '" .. f[k] .. "'") end
    skip[k - 2] = skip[k - 2] or s
  end
  if o.l and o.s then return nil, D.usage("cmp", nil, "options -l and -s are incompatible") end
  f[2] = f[2] or "-"
  return o, f, skip, n
end

local function run(S, a)
  local o, f, skip, n = parse(S, a)
  if not o then return f end
  for k = 1, 2 do
    local st = f[k] ~= "-" and vp.stat(f[k])
    if st and st.type == "d" then return D.fail("cmp", f[k] .. ": Is a directory") end
  end
  local ok, r = pcall(compare, S, o, f, skip[1] or 0, skip[2] or 0, n)
  if ok then return r end
  if type(r) == "table" and r.k == "read" then return D.fail("cmp", r.name .. ": " .. tostring(r.e), o.s) end
  error(r, 0)
end
return {run = run, accepts = function() return true end}
