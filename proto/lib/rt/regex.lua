-- SPDX-License-Identifier: MIT
-- nu/re.lua: small backtracking regex for the common subset of Rust regex syntax (bytes, UTF-8 aware dot). MIT
-- supported: literals . [] [^] \d \w \s \D \W \S \b \B ^ $ ( ) (?: ) (?<name> ) | * + ? {n,m} lazy variants, (?i); others fail loudly.
local M = {}
local function fail(m) error({k="err", msg="regex: unsupported or invalid pattern: "..m, status=1, value=nil}, 0) end
-- Unicode's White_Space (Rust's \s): besides ASCII, NEL, NBSP, U+1680, U+2000..U+200A, U+2028, U+2029, U+202F, U+205F, U+3000
local USPACE = {[0x85]=true, [0xA0]=true, [0x1680]=true, [0x2028]=true, [0x2029]=true, [0x202F]=true, [0x205F]=true, [0x3000]=true}
-- the character at s[i]: its code point and length in bytes (a byte that starts no UTF-8 character is itself)
local function charat(s, i)
  local b = s:byte(i) if not b then return nil end
  if b < 192 then return b, 1 end
  local L = b >= 240 and 4 or b >= 224 and 3 or 2
  local c = b & (L == 4 and 7 or L == 3 and 15 or 31)
  for j = 1, L - 1 do local x = s:byte(i + j) if not x or x < 128 or x >= 192 then return b, 1 end c = (c << 6) | (x & 63) end
  return c, L
end

local function parse(pat)
  local i, n = 1, #pat
  local ncap = 0
  local names = {}
  local icase = false
  local alt
  local function peek() return pat:sub(i, i) end
  local function cls(c) -- escape class
    if c == "d" then return function(b) return b >= 48 and b <= 57 end
    elseif c == "w" then return function(b) return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95 or b >= 128 end
    elseif c == "s" then return function(b) return b == 32 or (b >= 9 and b <= 13) or (b >= 0x85 and (USPACE[b] or (b >= 0x2000 and b <= 0x200A))) end
    elseif c == "D" then local f = cls("d") return function(b) return not f(b) end
    elseif c == "W" then local f = cls("w") return function(b) return not f(b) end
    elseif c == "S" then local f = cls("s") return function(b) return not f(b) end end
  end
  local ESC = {n="\n", t="\t", r="\r", ["0"]="\0", f="\f", v="\v"}
  local function atom()
    local c = peek()
    if c == "(" then
      i = i + 1
      local cap, name = true, nil
      if pat:sub(i, i + 1) == "?:" then cap = false i = i + 2
      elseif pat:sub(i, i + 1) == "?<" or pat:sub(i, i + 2) == "?P<" then
        local a = pat:find("<", i, true) local e = pat:find(">", a, true) if not e then fail(pat) end
        name = pat:sub(a + 1, e - 1) i = e + 1
        if name:sub(1, 1) == "=" or name:sub(1, 1) == "!" then fail("lookbehind") end
      elseif pat:sub(i, i + 1) == "?i" and pat:sub(i + 2, i + 2) == ")" then icase = true i = i + 3 return {t="empty"}
      elseif peek() == "?" then fail("group flag "..pat:sub(i, i + 1)) end
      local idx
      if cap then ncap = ncap + 1 idx = ncap if name then names[name] = idx end end
      local r = alt()
      if peek() ~= ")" then fail("unclosed group") end
      i = i + 1
      return {t="group", e=r, idx=idx}
    elseif c == "[" then
      i = i + 1
      local neg = false
      if peek() == "^" then neg = true i = i + 1 end
      local items = {}
      local first = true
      while true do
        local d = peek()
        if d == "" then fail("unclosed class") end
        if d == "]" and not first then i = i + 1 break end
        first = false
        if d == "[" and pat:sub(i, i + 1) == "[:" then
          local e = pat:find(":]", i, true) if not e then fail("posix class") end
          local nm = pat:sub(i + 2, e - 1) i = e + 2
          local map = {alpha="%a", digit="%d", alnum="%w", space="%s", upper="%u", lower="%l", punct="%p", xdigit="%x"}
          if not map[nm] then fail("[:"..nm..":]") end
          local lp = map[nm] items[#items + 1] = function(b) return b < 128 and string.char(b):find(lp) ~= nil end
        else
          local lo
          if d == "\\" then
            local e = pat:sub(i + 1, i + 1) i = i + 2
            local f = cls(e)
            if f then items[#items + 1] = f goto cont end
            lo = (ESC[e] or e):byte()
          else local L lo, L = charat(pat, i) i = i + L end
          if peek() == "-" and pat:sub(i + 1, i + 1) ~= "]" and pat:sub(i + 1, i + 1) ~= "" then
            i = i + 1 local hi
            if peek() == "\\" then local h = pat:sub(i + 1, i + 1) i = i + 2 hi = (ESC[h] or h):byte()
            else local L hi, L = charat(pat, i) i = i + L end
            items[#items + 1] = function(b) return b >= lo and b <= hi end
          else items[#items + 1] = function(b) return b == lo end end
        end
        ::cont::
      end
      return {t="set", items=items, neg=neg}
    elseif c == "." then i = i + 1 return {t="any"}
    elseif c == "^" then i = i + 1 return {t="bol"}
    elseif c == "$" then i = i + 1 return {t="eol"}
    elseif c == "\\" then
      local e = pat:sub(i + 1, i + 1) i = i + 2
      if e == "b" then return {t="wb"} elseif e == "B" then return {t="nwb"} elseif e == "A" then return {t="bol"} elseif e == "z" then return {t="eol"} end
      local f = cls(e)
      if f then return {t="set", items={f}, neg=false} end
      if e:match("%d") then fail("backreference") end
      if e == "p" or e == "P" or e == "u" or e == "x" then fail("\\"..e) end
      return {t="char", c=ESC[e] or e}
    elseif c == "*" or c == "+" or c == "?" then fail("nothing to repeat")
    else
      -- one UTF-8 char as a literal
      local ch = pat:match("^[\192-\255][\128-\191]*", i) or c
      i = i + #ch
      return {t="char", c=ch}
    end
  end
  local function seq()
    local items = {}
    while i <= n do
      local c = peek()
      if c == "|" or c == ")" then break end
      local a = atom()
      while true do
        local q = peek()
        local lo, hi
        if q == "*" then lo, hi = 0, math.huge i = i + 1
        elseif q == "+" then lo, hi = 1, math.huge i = i + 1
        elseif q == "?" then lo, hi = 0, 1 i = i + 1
        elseif q == "{" and pat:match("^{%d*,?%d*}", i) then
          local a1, c1, b1 = pat:match("^{(%d*)(,?)(%d*)}", i)
          if a1 == "" and b1 == "" then break end
          lo = tonumber(a1) or 0 hi = c1 == "" and lo or (tonumber(b1) or math.huge)
          i = i + #pat:match("^{[%d,]*}", i)
        else break end
        local lazy = false
        if peek() == "?" then lazy = true i = i + 1 end
        a = {t="rep", e=a, lo=lo, hi=hi, lazy=lazy}
      end
      items[#items + 1] = a
    end
    return {t="seq", items=items}
  end
  function alt()
    local alts = {seq()}
    while peek() == "|" do i = i + 1 alts[#alts + 1] = seq() end
    if #alts == 1 then return alts[1] end
    return {t="alt", alts=alts}
  end
  local ast = alt()
  if i <= n then fail("unmatched ) in "..pat) end
  return ast, ncap, names, icase
end

local function isw(b) return b and ((b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95) end

local function build(node, icase)
  local t = node.t
  if t == "empty" then return function(s, i, caps, k) return k(i) end
  elseif t == "char" then
    local c = node.c local L = #c
    if icase then local lc = c:lower() return function(s, i, caps, k) if s:sub(i, i + L - 1):lower() == lc then return k(i + L) end end end
    return function(s, i, caps, k) if s:sub(i, i + L - 1) == c then return k(i + L) end end
  elseif t == "any" then
    return function(s, i, caps, k)
      local b = s:byte(i) if not b or b == 10 then return nil end
      local L = 1 if b >= 240 then L = 4 elseif b >= 224 then L = 3 elseif b >= 192 then L = 2 end
      return k(i + L)
    end
  elseif t == "set" then
    local items, neg = node.items, node.neg
    return function(s, i, caps, k)
      local b, L = charat(s, i) if not b then return nil end
      local m = false
      for j = 1, #items do if items[j](b) then m = true break end end
      if not m and icase and b < 128 then local l, u = string.char(b):lower():byte(), string.char(b):upper():byte() for j = 1, #items do if items[j](l) or items[j](u) then m = true break end end end
      if m == neg then return nil end
      return k(i + L)
    end
  elseif t == "bol" then return function(s, i, caps, k) if i == 1 then return k(i) end end
  elseif t == "eol" then return function(s, i, caps, k) if i == #s + 1 then return k(i) end end
  elseif t == "wb" then return function(s, i, caps, k) if (isw(s:byte(i - 1)) or false) ~= (isw(s:byte(i)) or false) then return k(i) end end
  elseif t == "nwb" then return function(s, i, caps, k) if (isw(s:byte(i - 1)) or false) == (isw(s:byte(i)) or false) then return k(i) end end
  elseif t == "seq" then
    local fs = {} for j, it in ipairs(node.items) do fs[j] = build(it, icase) end
    local n = #fs
    if n == 0 then return function(s, i, caps, k) return k(i) end end
    return function(s, i, caps, k)
      local function step(j, p)
        if j > n then return k(p) end
        return fs[j](s, p, caps, function(q) return step(j + 1, q) end)
      end
      return step(1, i)
    end
  elseif t == "alt" then
    local fs = {} for j, a in ipairs(node.alts) do fs[j] = build(a, icase) end
    return function(s, i, caps, k) for j = 1, #fs do local r = fs[j](s, i, caps, k) if r then return r end end end
  elseif t == "group" then
    local f = build(node.e, icase) local idx = node.idx
    if not idx then return f end
    return function(s, i, caps, k)
      local os, oe = caps[idx * 2 - 1], caps[idx * 2]
      local r = f(s, i, caps, function(q) local ps, pe = caps[idx * 2 - 1], caps[idx * 2] caps[idx * 2 - 1], caps[idx * 2] = i, q local r = k(q) if not r then caps[idx * 2 - 1], caps[idx * 2] = ps, pe end return r end)
      if not r then caps[idx * 2 - 1], caps[idx * 2] = os, oe end
      return r
    end
  elseif t == "rep" then
    local f = build(node.e, icase) local lo, hi, lazy = node.lo, node.hi, node.lazy
    return function(s, i, caps, k)
      local function try(count, p)
        if lazy then
          if count >= lo then local r = k(p) if r then return r end end
          if count < hi then return f(s, p, caps, function(q) if q == p and count >= lo then return nil end return try(count + 1, q) end) end
        else
          if count < hi then
            local r = f(s, p, caps, function(q) if q == p then return nil end return try(count + 1, q) end)
            if r then return r end
          end
          if count >= lo then return k(p) end
        end
      end
      return try(0, i)
    end
  end
  fail("node "..tostring(t))
end

local cache = {}
function M.compile(pat)
  local c = cache[pat]
  if c then return c end
  local ast, ncap, names, icase = parse(pat)
  local f = build(ast, icase)
  local re = {ncap=ncap, names=names}
  local anch = ast.t == "seq" and ast.items[1] and ast.items[1].t == "bol"
  -- find(s, init) -> start, end(exclusive), caps; a match starts at a character, not inside one
  function re:find(s, init)
    init = init or 1
    for st = init, #s + 1 do
      local b = s:byte(st)
      if st == init or not b or b < 128 or b >= 192 then
        local caps = {}
        local e = f(s, st, caps, function(q) return q end)
        if e then return st, e, caps end
        if anch then break end
      end
    end
  end
  cache[pat] = re
  return re
end
return M
