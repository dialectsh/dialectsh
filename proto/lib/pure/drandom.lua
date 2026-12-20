-- SPDX-License-Identifier: MIT
-- random numbers and UUIDs of the dsh library (spec/16 §6.1). MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("drandom")). Random is xoshiro256** (Blackman and Vigna, public
-- domain), seeded by splitmix64 from an Int, or from the host's getrandom (M.hostrandom(n) -> n bytes; level 3: over
-- the bridge). SecureRandom, uuid() and uuid7() take every bit from getrandom.
local type, getmetatable, setmetatable, pairs, byte, char = type, getmetatable, setmetatable, pairs, string.byte, string.char
return function(M)
  local fail, str, isint, kind = M.fail, M.str, M.isint, M.kind
  local MAXI = math.maxinteger
  local RND = {__name = "Random"}
  local function rotl(x, k) return (x << k) | (x >> (64 - k)) end
  -- splitmix64: the state from one 64-bit seed (never all zero)
  local function seeded(seed) local s, x = {}, seed
    for i = 1, 4 do
      x = x + 0x9E3779B97F4A7C15
      local z = x z = (z ~ (z >> 30)) * 0xBF58476D1CE4E5B9 z = (z ~ (z >> 27)) * 0x94D049BB133111EB s[i] = z ~ (z >> 31)
    end
    return setmetatable({s1 = s[1], s2 = s[2], s3 = s[3], s4 = s[4]}, RND) end
  local function next64(r)
    local s1, s2, s3, s4 = r.s1, r.s2, r.s3, r.s4
    local out = rotl(s2 * 5, 7) * 9
    local t = s2 << 17
    s3 = s3 ~ s1 s4 = s4 ~ s2 s2 = s2 ~ s3 s1 = s1 ~ s4 s3 = s3 ~ t s4 = rotl(s4, 45)
    r.s1, r.s2, r.s3, r.s4 = s1, s2, s3, s4
    return out end
  local function hostbytes(n) local b = M.hostrandom(n) if type(b) ~= "string" or #b ~= n then fail("no random bytes from the system") end return b end
  local function u64(b, i) local v = 0 for k = i, i + 7 do v = v << 8 | byte(b, k) end return v end
  -- the default source (Random.nextInt(…)): seeded from getrandom on first use
  local default
  local function dflt() if not default then default = seeded(u64(hostbytes(8), 1)) end return default end
  -- a uniform integer in [0, n), n read as unsigned (1 to 2^64 - 1): rejection, so no value is more likely than another.
  -- A span below 2^63 takes 63 bits and keeps the remainders that divide evenly; a wider one takes all 64 bits and
  -- keeps those below n (at least half of them)
  local function below(src, n)
    if n > 0 then local rem = (MAXI % n + 1) % n
      while true do local r = src() & MAXI if r <= MAXI - rem then return r % n end end end
    while true do local r = src() if math.ult(r, n) then return r end end end
  -- a uniform integer in [a, b) for a < b: b - a wraps to the unsigned span, and a + it wraps back into [a, b)
  local function between(src, a, b) return a + below(src, b - a) end
  local function range(src, a, b, what)
    if b == nil then a, b = 0, a end
    if not isint(a) or not isint(b) then fail(what .. "(a, b) needs two integers, not " .. kind(a) .. " and " .. kind(b)) end
    if b <= a then fail(what .. "(" .. str(a) .. ", " .. str(b) .. "): the range is empty (b is excluded, so it must be larger than a)") end
    return between(src, a, b) end
  local function gen(r) return function() return next64(r) end end
  local function rand(r, what)
    if r == nil then
      return dflt()
    end
    if getmetatable(r) ~= RND then
      fail(what .. " takes a Random (Random(seed)), not " .. kind(r))
    end
    return r
  end
  local m = {}
  function m.nextInt(r, a, b) return range(gen(r), a, b, "nextInt") end
  function m.nextDouble(r) return (next64(r) >> 11) * 0x1p-53 end
  function m.nextBoolean(r) return next64(r) < 0 end
  M.register(RND, {name = "Random", m = m, arity = {nextInt = 2, nextDouble = 0, nextBoolean = 0}, str = function() return "Random" end})
  -- Random itself: Random(seed) and the default source's methods
  local CLS = {__name = "Random class"}
  CLS.__call = function(_, seed)
    if not isint(seed) then fail("Random(seed) takes an Int, not " .. kind(seed) .. "; Random.nextInt(a, b) uses a source seeded by the system") end
    return seeded(seed) end
  local cm = {}
  for k, f in pairs(m) do cm[k] = function(_, ...) return f(dflt(), ...) end end
  M.register(CLS, {name = "Random class", m = cm, arity = {nextInt = 2, nextDouble = 0, nextBoolean = 0}, str = function() return "Random" end})
  -- SecureRandom: every value from getrandom
  local SEC = {__name = "SecureRandom"}
  local function secsrc() local buf, at = "", 1
    return function() if at > #buf then buf, at = hostbytes(64), 1 end local v = u64(buf, at) at = at + 8 return v end end
  local codec
  local sm = {}
  function sm.bytes(_, n) if not isint(n) or n < 0 or n > 65536 then fail("SecureRandom.bytes(n) takes a count from 0 to 65536, not " .. str(n)) end
    return M.ext("dbytes").new(hostbytes(n)) end
  function sm.nextInt(_, a, b) return range(secsrc(), a, b, "SecureRandom.nextInt") end
  -- token(n): n random bytes as base64url text without padding (Python's secrets.token_urlsafe)
  function sm.token(_, n) if n == nil then n = 32 end
    if not isint(n) or n < 1 or n > 65536 then fail("SecureRandom.token(n) takes a count of bytes from 1 to 65536, not " .. str(n)) end
    codec = codec or M.ext("codec") return codec.enc64(hostbytes(n), true) end
  M.register(SEC, {name = "SecureRandom", m = sm, arity = {bytes = 1, nextInt = 2, token = 1}, str = function() return "SecureRandom" end})
  -- UUIDs (RFC 9562): the text form, lower case
  local function text(b)
    local h = M.ext("codec").tohex(b)
    return h:sub(1, 8) .. "-" .. h:sub(9, 12) .. "-" .. h:sub(13, 16) .. "-" .. h:sub(17, 20) .. "-" .. h:sub(21)
  end
  local function uuid4() local b = hostbytes(16)
    return text(b:sub(1, 6) .. char(byte(b, 7) & 15 | 0x40) .. b:sub(8, 8) .. char(byte(b, 9) & 63 | 0x80) .. b:sub(10)) end
  -- version 7: 48 bits of Unix milliseconds, then 12 bits that count up within one millisecond (RFC 9562 6.2 method 1),
  -- so the UUIDs one process makes sort in the order it made them, in every Lua state (the host's clock, M.hostu7); the
  -- rest random
  local function uuid7()
    local s, ms = M.hostwall() local b = hostbytes(10)
    local c = M.hostu7(s * 1000 + (ms or 0), byte(b, 1) << 8 | byte(b, 2))
    local t, seq = c >> 12, c & 4095
    local head = char(t >> 40 & 255, t >> 32 & 255, t >> 24 & 255, t >> 16 & 255, t >> 8 & 255, t & 255, 0x70 | seq >> 8, seq & 255)
    return text(head .. char(byte(b, 3) & 63 | 0x80) .. b:sub(4, 10)) end
  -- xs.random(), xs.shuffled(), xs.shuffle(): Kotlin's, with an optional Random
  local function lrandom(l, r)
    r = rand(r, "random")
    if l.n == 0 then
      fail("random() of an empty list; check isEmpty() first")
    end
    return l[below(gen(r), l.n) + 1]
  end
  local function shuffle(o, r) r = rand(r, "shuffle") local g = gen(r)
    for i = o.n, 2, -1 do local j = below(g, i) + 1 o[i], o[j] = o[j], o[i] end return o end
  return {Random = setmetatable({}, CLS), SecureRandom = setmetatable({}, SEC), uuid = uuid4, uuid7 = uuid7, random = lrandom, shuffle = shuffle,
      RND = RND, between = between}
end
