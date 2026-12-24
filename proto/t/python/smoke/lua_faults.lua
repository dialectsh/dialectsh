-- SPDX-License-Identifier: MIT
-- Which plain Lua errors Python code may catch (lib/rt/python/lua_faults.lua): the faults that Lua words itself, and
-- nothing else.
local F = R.need("python/lua_faults")
local function caught(text) return F.is(F.body(text)) end

-- faults made here, with Lua's own words
local function gen() coroutine.yield() end
local co = coroutine.wrap(gen)
local loop = setmetatable({}, {}) getmetatable(loop).__index = loop
local a, s, z = nil, "x", 0
local faults = {
  function() return a.field end, function() return a() end, function() return a .. s end, function() return #a end,
  function() return a + 1 end, function() return s | 1 end, function() return 1.5 | 1 end, function() return a < 1 end,
  function() return {} < {} end, function() return 1 // z end, function() return 1 % z end,
  function() for _ = 1, 2, z do end end, function() for _ = a, 2 do end end, function() for _ = 1, {} do end end,
  function() for _ = 1, 2, s do end end, function() return loop.x end, function() ({})[a] = 1 end,
  function() ({})[0 / 0] = 1 end, function() next({}, "absent") end, function() local _ <close> = 5 end,
  function() ("x"):rep(1, 2, 3):rep({}) end, function() ("x"):rep(1 << 60) end, function() ("%"):find("%") end,
  function() ("x"):find("[") end, function() ("x"):find("%f") end, function() ("x"):find("%b") end,
  function() ("x"):find("(") end, function() ("x"):match("x)") end, function() ("x"):find("%1") end,
  function() ("x"):find(("()"):rep(40)) end, function() ("x"):gsub("x", "%2") end, function() ("x"):gsub("x", "%a") end,
  function() ("x"):gsub("x", function() return {} end) end, function() ("%y"):format(1) end,
  function() ("%d"):format("x") end, function() ("%d"):format(1.5) end, function() ("%5q"):format(1) end,
  function() string.pack("i99", 1) end, function() string.pack("y", 1) end, function() string.pack("c", s) end,
  function() string.unpack("i4", s) end, function() string.unpack("i9", ("\255"):rep(8) .. "\1") end,
  function() table.concat({{}}) end, function() table.insert({}, 1, 2, 3) end, function() table.unpack({}, 1, 1e8) end,
  function() table.sort({3, 1, 2, 5, 4, 9, 7, 8}, function() return true end) end,
  function() utf8.codepoint("\255") end, function() utf8.offset("\u{e9}", 1, 2) end, function() utf8.char(-1) end,
  function() for _ in utf8.codes("\255") do end end, function() setmetatable(setmetatable({}, {__metatable = 1}), {}) end,
  function() tostring(setmetatable({}, {__tostring = function() return {} end})) end,
  function() table.insert(setmetatable({}, {__len = function() return "x" end}), 1) end,
  function() co() co() co() end, function() os.time({}) end, function() assert(false) end,
}
local missed = 0
for i, f in ipairs(faults) do
  local ok, e = pcall(f)
  if ok or not caught(e) then
    missed = missed + 1
    print("not caught", i, debug.getinfo(f, "S").linedefined, ok, e)
  end
end
print(#faults, "faults", missed, "missed")

-- the words after the position decide, whatever name stands in the position or in the message
for _, text in ipairs {
  "lib/policy.lua:7: attempt to index a nil value (field 'policy')",
  "lib/x.lua:7: attempt to index a nil value (field 'limit exceeded')",
  "attempt to index a nil value (local 'out of memory')",
} do print(caught(text), text) end

-- limits, refusals and failures of the system
for _, text in ipairs {
  "lib/rt/strands.lua:12: cannot create scope: Cannot allocate memory",
  "lib/rt/strands.lua:12: cannot create strand: Resource temporarily unavailable",
  "cannot create strand: out of memory",
  "lib/rt/resolve.lua:271: secret: Permission denied",
  "secret:1: Permission denied",
  "lib/rt/resolve.lua:271: denied: secret",
  "denied by policy: secret",
  "127.0.0.1:80: denied: none",
  "lib/x.lua:1: zstd: Frame requires too much memory for decoding",
  "lib/x.lua:1: pcre: out of memory: the limit is 1 MiB (R.limits.memory in the policy)",
  "lib/x.lua:1: out of memory",
  "lib/x.lua:1: not enough memory",
  "lib/x.lua:1: matching limit exceeded",
  "lib/x.lua:1: os.tmpname makes a name no policy was asked about; use R.opentmp",
  "policy hook failed: p.lua:1: attempt to index a nil value",
  "lib/x.lua:1: policy hook failed: p.lua:1: attempt to index a nil value",
  "attempt to write a readonly database",
  "the database is closed",
} do print(caught(text), text) end
