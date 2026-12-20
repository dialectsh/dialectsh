-- SPDX-License-Identifier: MIT
-- Bytes (spec/16 L2): immutable bytes as a dsh value. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dbytes")), in the script's own state at level 3, where a
-- Bytes crosses the bridge as a tagged string ({Y = text}). Made by s.toBytes(), "00ff".fromHex(), s.fromBase64(),
-- s.fromBase64Url(), Bytes.of(1, 2, 255). The codecs are lib/pure/codec.lua.
local type, select, getmetatable, setmetatable, char, byte, concat = type, select, getmetatable, setmetatable, string.char, string.byte, table.concat
return function(M)
  local fail, kind, str, isint = M.fail, M.kind, M.str, M.isint
  local BYTES = {__name = "Bytes"}
  local function new(s) return setmetatable({s = s}, BYTES) end
  local function isb(x) return getmetatable(x) == BYTES end
  local function want(x, what)
    if not isb(x) then
      fail(what .. " takes Bytes, not " .. kind(x) .. (type(x) == "string" and "; for text write s.toBytes()" or ""))
    end
    return x.s
  end
  local m = {}
  -- slice(r): the bytes at the range's indexes in its order, as a list's slice takes them (a step, downTo too)
  function m.slice(b, r)
    if getmetatable(r) ~= M.RANGE then fail("slice takes a range: b.slice(0 until 4)") end
    -- z: the last index the range reaches (0..10 step 3 ends at 9), by rsteps as a loop over the range finds it
    local a, z, s = M.rb(r) local n = #b.s
    local q = M.rsteps(a, z, s) if not q then return new("") end z = a + q * s
    local lo, hi = a, z if s < 0 then lo, hi = z, a end
    if lo < 0 or hi >= n then fail("slice " .. str(r) .. " is out of range (size " .. n .. ")") end
    if s == 1 then return new(b.s:sub(a + 1, z + 1)) end
    M.room((hi - lo) // (s < 0 and -s or s) + 1, "slice")
    local o, k = {}, 0
    for i = a, z, s do k = k + 1 o[k] = b.s:sub(i + 1, i + 1) end
    return new(concat(o)) end
  function m.indexOf(b, x) local p = b.s:find(want(x, "indexOf"), 1, true) return p and p - 1 or -1 end
  function m.startsWith(b, x) local t = want(x, "startsWith") return b.s:sub(1, #t) == t end
  function m.toList(b) local o = M.newlist(#b.s) for i = 1, #b.s do o[i] = byte(b.s, i) end return o end
  local codec
  local function C() codec = codec or M.ext("codec") return codec end
  function m.toHex(b) return C().tohex(b.s) end
  function m.toBase64(b) return C().enc64(b.s) end
  function m.toBase64Url(b) return C().enc64(b.s, true) end
  function m.crc32(b) return C().crc32(b.s) end
  function m.md5(b) return M.ext("dnet").hexof("md5", b.s, "md5") end
  function m.sha1(b) return M.ext("dnet").hexof("sha1", b.s, "sha1") end
  function m.sha256(b) return M.ext("dnet").hexof("sha256", b.s, "sha256") end
  function m.sha512(b) return M.ext("dnet").hexof("sha512", b.s, "sha512") end
  -- a.equalsConstantTime(b): for secrets (a MAC against the expected one); the time depends on the size only
  function m.equalsConstantTime(b, x) return C().ctequal(b.s, want(x, "equalsConstantTime")) end
  -- the bytes as text, exactly (a string keeps bytes that are not UTF-8: spec/10 "Strings")
  function m.toText(b) return b.s end
  function m.isZstd(b) return b.s:sub(1, 4) == "\40\181\47\253" end
  function m.isGzip(b) return b.s:sub(1, 2) == "\31\139" end
  -- compression (spec/16 §4): lib/pure/dfile.lua has the codec calls
  function m.zstd(b, ...) return M.ext("dfile").pack(b, "zstd", ...) end
  function m.gzip(b, ...) return M.ext("dfile").pack(b, "gzip", ...) end
  function m.unzstd(b, ...) return M.ext("dfile").unpack(b, "zstd", ...) end
  function m.gunzip(b, ...) return M.ext("dfile").unpack(b, "gzip", ...) end
  M.register(BYTES, {name = "Bytes", m = m, get = {size = function(b) return #b.s end},
    opts = {zstd = {"level", "ultra"}, gzip = {"level"}, unzstd = {"maxSize", "maxWindow"}, gunzip = {"maxSize"}},
    arity = {slice = 1, indexOf = 1, startsWith = 1, toList = 0, toHex = 0, toBase64 = 0, toBase64Url = 0, crc32 = 0, md5 = 0, sha1 = 0, sha256 = 0,
        sha512 = 0, equalsConstantTime = 1, toText = 0, isZstd = 0, isGzip = 0},
    str = function(b) return "Bytes(size=" .. #b.s .. ")" end,
    idx = function(b, i) if not isint(i) then fail("a Bytes index is an integer, not " .. kind(i)) end
      local n = #b.s if i < 0 or i >= n then fail("index " .. i .. " is out of range (size " .. n .. ")") end return byte(b.s, i + 1) end,
    add = function(a, x)
      if not isb(x) then
        fail("'+' joins Bytes with Bytes, not " .. kind(x) .. (type(x) == "string" and "; write s.toBytes(), or b.toText() + s for text" or ""))
      end
      M.room(#a.s + #x.s, "+") return new(a.s .. x.s) end,
    eq = function(a, x) return a.s == x.s end,
    noarg = "Bytes is not a command argument; write b.toText() for its text, or give it to the command's input: run { … }.input(b)",
    json = "; write b.toBase64() for its text",
    text = function(b) return b.s end,
    cross = function(b) return {Y = b.s} end})
  local function of(...)
    local n, o, t = select("#", ...), {}, {}
    for i = 1, n do local v = select(i, ...) if not isint(v) or v < 0 or v > 255 then fail("Bytes.of takes integers from 0 to 255, not " .. str(v)) end
      t[#t + 1] = v if #t == 100 then o[#o + 1] = char(table.unpack(t)) t = {} end end
    if #t > 0 then o[#o + 1] = char(table.unpack(t)) end
    return new(concat(o)) end
  local function fromhex(s) return new(C().fromhex(s)) end
  local function from64(s, url) return new(C().dec64(s, url)) end
  return {new = new, BYTES = BYTES, of = of, fromHex = fromhex, from64 = from64, isbytes = isb}
end
