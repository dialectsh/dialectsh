-- SPDX-License-Identifier: MIT
-- Share character matching rules between the re compiler and matcher.
local U = R.need("python/unicode")
local M = {}
M.IGNORECASE, M.LOCALE, M.MULTILINE = 2, 4, 8
M.DOTALL, M.UNICODE, M.VERBOSE, M.ASCII = 16, 32, 64, 256

-- Match dotted capital I (U+0130) to i (U+0069) as a single code point.
local DOTTED_I, SMALL_I = 0x0130, 0x0069
local equivalents

-- Collect single-character case pairs, including alternate lowercase forms.
local function case_sets()
  local maps = R.pure("ucase")
  local sets = {}
  local function join(a, b)
    local x, y = sets[a] or {a}, sets[b] or {b}
    if a == b or x == y then return end
    sets[a] = x
    for _, c in ipairs(y) do
      x[#x+1], sets[c] = c, x
    end
  end
  for _, map in ipairs({maps.lower, maps.upper, maps.fold}) do
    for code, s in pairs(map) do
      if type(s)=="number" then join(code,s) end
    end
  end
  local expansions={}
  for code,fold in pairs(maps.fold) do
    if type(fold)=="string" then
      if expansions[fold] then join(code,expansions[fold]) end
      expansions[fold]=code
    end
  end
  join(DOTTED_I, SMALL_I)
  return sets
end

function M.category(k, c, ascii)
  if not c then return false end
  local neg = k == "W" or k == "D" or k == "S"
  local yes
  if c >= 128 then
    if ascii then yes = false
    elseif k == "s" or k == "S" then yes = U.space(c)
    elseif k == "d" or k == "D" then yes = U.methods.isdecimal(utf8.char(c))
    else yes = U.methods.isalnum(utf8.char(c)) end
  elseif k == "s" or k == "S" then
    yes = c == 32 or c >= 9 and c <= 13 or not ascii and c >= 28 and c <= 31
  elseif k == "d" or k == "D" then
    yes = c >= 48 and c <= 57
  else
    yes = c == 95 or c >= 48 and c <= 57 or c >= 65 and c <= 90 or c >= 97 and c <= 122
  end
  return yes ~= neg
end

local function within(c, lo, hi, flags)
  if lo <= c and c <= hi then return true end
  if flags & M.IGNORECASE == 0 then return false end
  if flags & M.ASCII ~= 0 then
    if c >= 65 and c <= 90 then c = c + 32
    elseif c >= 97 and c <= 122 then c = c - 32
    else return false end
    return lo <= c and c <= hi
  end
  equivalents = equivalents or case_sets()
  for _, n in ipairs(equivalents[c] or {}) do
    if lo <= n and n <= hi then return true end
  end
  return false
end

function M.test(items, neg, flags)
  local ascii = flags & M.ASCII ~= 0
  local cache = {}
  return function(c)
    if cache[c] ~= nil then return cache[c] end
    local yes = false
    for _, item in ipairs(items) do
      if item.cat and M.category(item.cat, c, ascii)
          or item.lo and within(c, item.lo, item.hi or item.lo, flags) then
        yes = true
        break
      end
    end
    cache[c] = yes ~= neg
    return cache[c]
  end
end

function M.equal(a, b, flags)
  if a == b then return true end
  if flags & M.IGNORECASE == 0 then return false end
  if flags & M.ASCII ~= 0 then return within(a, b, b, flags) end
  local lower = R.pure("ucase").lower
  return (a == DOTTED_I and SMALL_I or lower[a] or a) == (b == DOTTED_I and SMALL_I or lower[b] or b)
end

function M.reader(s, bytes, fail)
  local t = {i=1, fail=fail, bytes=bytes}
  if bytes then
    for i=1,#s do t[i] = s:sub(i,i) end
  else
    for _, c in utf8.codes(s,true) do t[#t+1] = utf8.char(c) end
  end
  function t:take()
    local c = self[self.i]
    self.i = self.i + 1
    return c
  end
  function t:eat(c)
    if self[self.i] == c then return self:take() end
  end
  function t:digits(pat, limit)
    local i = self.i
    while self.i-i < (limit or math.huge) and (self[self.i] or ""):match(pat or "%d") do self:take() end
    return table.concat(self,"",i,self.i-1)
  end
  function t:name(stop, numeric)
    local i = self.i
    while self[self.i] and self[self.i] ~= stop do self:take() end
    if self.i == i then fail("missing group name",i) end
    if not self:eat(stop) then fail("missing "..stop..", unterminated name",i) end
    local name = table.concat(self,"",i,self.i-2)
    if numeric and name:match("^%d+$") then return tonumber(name) end
    if bytes and name:find("[\128-\255]") or not U.methods.isidentifier(name) then
      if bytes then
        name=name:gsub("[\128-\255]",function(c) return string.format("\\x%02x",c:byte()) end)
      end
      fail("bad character in group name '"..name.."'",i)
    end
    return name
  end
  return t
end

local special = {a=7,b=8,f=12,n=10,r=13,t=9,v=11,["\\"]=92}
function M.escape(t, mode)
  local i = t.i-1
  local c = t:take()
  if not c then t.fail("bad escape (end of pattern)",i) end
  if mode ~= "template" then
    if c=="N" and not t.bytes then
      if not t:eat("{") then t.fail("missing {",t.i) end
      local start=t.i
      while t[t.i] and t[t.i]~="}" do t:take() end
      if start==t.i then t.fail("missing character name",start) end
      if not t:eat("}") then t.fail("missing }, unterminated name",start) end
      local name=table.concat(t,"",start,t.i-2)
      local value=R.need("python/ucd").lookup(name,false,true)
      if not value then t.fail("undefined character name '"..name.."'",i) end
      return {lo=utf8.codepoint(value)}
    end
    if c:match("[dDsSwW]") then return {cat=c} end
    if mode == "atom" and c:match("[bBAZ]") then return {anchor=c} end
    local n = c == "x" and 2 or not t.bytes and (c == "u" and 4 or c == "U" and 8)
    if n then
      local s = t:digits("%x",n)
      if #s < n then t.fail("incomplete escape \\"..c..s,i) end
      if tonumber(s,16)>0x10ffff then t.fail("bad escape \\"..c..s,i) end
      return {lo=tonumber(s,16)}
    end
  end
  if c:match("%d") then
    local oct = c:match("[0-7]") and (c..t:digits("[0-7]",2))
    if oct and (c=="0" or #oct==3 or mode=="class") then
      if tonumber(oct,8)>255 then t.fail("octal escape value \\"..oct.." outside of range 0-0o377",i) end
      return {lo=tonumber(oct,8)}
    end
    if mode~="class" then
      t.i = i+2
      return {ref=tonumber(c..t:digits("%d",1))}
    end
  end
  if special[c] then return {lo=special[c]} end
  if c:match("[A-Za-z0-9]") then t.fail("bad escape \\"..c,i) end
  return {lo=t.bytes and c:byte() or utf8.codepoint(c,1,1,true), literal="\\"..c}
end
return M
