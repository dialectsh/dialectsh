-- SPDX-License-Identifier: MIT
-- pure/dchar.lua: the characters of a dialectsh script string (spec/10 "Strings"): UTF-8 sequences as characters, an
-- invalid byte as one of its own; the byte path for ASCII, kept positions for long strings (clen, csub, cindex, cfind
-- ...). A part of lib/rt/dshcore.lua, which loads it at once, where this code was (part("dchar", I)), at both levels;
-- it uses no local of dshcore.lua (I is empty). Returns the locals of it that the rest of dshcore.lua uses.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable = type, select, tostring, getmetatable, setmetatable
local rawequal, rawget, concat, mtype, fmt = rawequal, rawget, table.concat, math.type, string.format
-- characters (spec/10 "Strings"): a valid UTF-8 sequence is one character, an invalid byte one of its own, so any bytes
-- (file names, command output) keep their order and round-trip. ASCII text takes the byte path; for a few recent other
-- strings every 32nd character's byte is kept (half the string's size), so s[i] in a loop does not count from the
-- start.
local sbyte = string.byte
local function cend(s, p)
  -- the last byte of the character at p
  local c = sbyte(s, p)
  if c < 0x80 then return p end
  local c2, c3, c4 = sbyte(s, p + 1, p + 3)
  c2, c3, c4 = c2 or 0, c3 or 0, c4 or 0
  if c >= 0xC2 and c <= 0xDF then
    if c2 >= 0x80 and c2 <= 0xBF then return p + 1 end
  elseif c >= 0xE0 and c <= 0xEF then
    local lo, hi = c == 0xE0 and 0xA0 or 0x80, c == 0xED and 0x9F or 0xBF
    if c2 >= lo and c2 <= hi and c3 >= 0x80 and c3 <= 0xBF then return p + 2 end
  elseif c >= 0xF0 and c <= 0xF4 then
    local lo, hi = c == 0xF0 and 0x90 or 0x80, c == 0xF4 and 0x8F or 0xBF
    if c2 >= lo and c2 <= hi and c3 >= 0x80 and c3 <= 0xBF and c4 >= 0x80 and c4 <= 0xBF then return p + 3 end
  end
  return p
end
local STEP = 32
local function scan(s)
  -- false (ASCII), or {n = characters, [k] = the byte of character (k - 1) * STEP}
  if not s:find("[\128-\255]") then return false end
  local o, p, n, z = {}, 1, 0, #s
  while p <= z do
    if n % STEP == 0 then o[n // STEP + 1] = p end
    n = n + 1
    p = cend(s, p) + 1
  end
  o.n = n
  return o
end
-- the 16 long strings used last, most recent first
local CK, CV = {}, {}
local function starts(s)
  if #s <= 64 then return scan(s) or nil end
  for i = 1, #CK do
    if CK[i] == s then
      local o = CV[i]
      if i > 1 then
        table.remove(CK, i)
        table.remove(CV, i)
        table.insert(CK, 1, s)
        table.insert(CV, 1, o)
      end
      return o or nil
    end
  end
  local o = scan(s)
  table.insert(CK, 1, s)
  table.insert(CV, 1, o)
  if #CK > 16 then CK[17], CV[17] = nil, nil end
  return o or nil
end
-- the last position found: s[i] in order steps on from it
local LS, LI, LP
local function cpos(s, o, i)
  -- the byte where character i (0-based) starts; #s + 1 at the end
  if i >= o.n then return #s + 1 end
  local p, k
  if LS == s and LI <= i and i - LI < i % STEP + 1 then
    p, k = LP, i - LI
  else
    p, k = o[i // STEP + 1], i % STEP
  end
  for _ = 1, k do p = cend(s, p) + 1 end
  LS, LI, LP = s, i, p
  return p
end
local function clen(s)
  local o = starts(s)
  return o and o.n or #s
end
local function csub(s, a, b)
  -- characters a+1 .. b (0-based, b exclusive)
  local o = starts(s)
  if not o then return s:sub(a + 1, b) end
  if a >= b then return "" end
  return s:sub(cpos(s, o, a), cpos(s, o, b) - 1)
end
local function cindex(s, bytepos)
  -- the index of the character a byte belongs to
  local o = starts(s)
  if not o then return bytepos - 1 end
  local lo, hi = 1, #o
  while lo < hi do
    local m = (lo + hi + 1) // 2
    if o[m] <= bytepos then
      lo = m
    else
      hi = m - 1
    end
  end
  local p, c = o[lo], (lo - 1) * STEP
  while true do
    local q = cend(s, p) + 1
    if q > bytepos then return c end
    p, c = q, c + 1
  end
end
local function cstart(s, bytepos)
  -- does a character start at this byte (or the string end there)?
  if bytepos > #s then return true end
  local o = starts(s)
  if not o then return true end
  return cpos(s, o, cindex(s, bytepos)) == bytepos
end
local function cfind(s, p)
  -- the character index of p in s, or -1: only a match of whole characters counts
  local init = 1
  while true do
    local a = s:find(p, init, true)
    if not a then return -1 end
    if cstart(s, a) and cstart(s, a + #p) then return cindex(s, a) end
    init = a + 1
  end
end
M.clen, M.cend = clen, cend
function M.cindex(s, bytepos)
  if bytepos > #s then return clen(s) end
  return cindex(s, bytepos)
end
-- for match positions
function M.cbyte(s, i)
  local o = starts(s)
  if not o then return i + 1 end
  return cpos(s, o, i)
end
-- character i -> byte
return {sbyte = sbyte, cend = cend, clen = clen, csub = csub, cindex = cindex, cstart = cstart, cfind = cfind}
end
