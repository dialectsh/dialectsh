-- SPDX-License-Identifier: MIT
-- The POSIX binding returns the whole match and at most 99 subexpressions.
-- Replay just that span with the bundled deep-pattern matcher. Never let
-- replay choose the match or replace any of the POSIX engine's captures.
local function more(m, pattern, mb, icase)
  local flags = "sD" .. (mb and "u" or "") .. (icase and "i" or "")
  local h = require("pcre").compile("\\A(?:" .. pattern .. ")\\z", flags)
  if not h then return end
  local n = h:ncap()
  local fields = table.pack(h:find(m[0]))
  h:close()
  if not fields[1] then return end
  for i = 1, 99 do
    if (fields[i + 2] or false) ~= m[i] then return end
  end
  for i = 100, n do m[i] = fields[i + 2] or false end
end

-- In C.UTF-8 the collation table has only single-byte symbols. Malformed
-- bytes in a set stand for no character. Replace them with a character
-- absent from the subject so negation and other members still work.
local function brackets(re, absent, single)
  local out, start, inside = {}, 1, false
  local i = 1
  while i <= #re do
    local c = re:sub(i, i)
    if not inside and c == "\\" then
      i = i + 1
    elseif not inside and c == "[" then
      inside = true
      if re:sub(i + 1, i + 1) == "^" then i = i + 1 end
      if re:sub(i + 1, i + 1) == "]" then i = i + 1 end
    elseif c == "]" then
      inside = false
    elseif inside and c == "[" then
      local kind, name, last = re:match("^%[([.=:])([^%]]*)%1%]()", i)
      if kind then
        if single and kind ~= ":" and #name > 1 then return nil end
        i = last - 1
      end
    elseif inside and c:byte() >= 128 then
      local last = i + 1
      while (re:byte(last) or 0) & 192 == 128 do last = last + 1 end
      if not utf8.len(re, i, last - 1) then
        out[#out + 1] = re:sub(start, i - 1)
        out[#out + 1] = absent or re:sub(i, last - 1)
        start = last
      end
      i = last - 1
    end
    i = i + 1
  end
  out[#out + 1] = re:sub(start)
  return table.concat(out)
end

-- glibc's case-insensitive comparison uses uppercase. Kelvin and capital
-- sharp s have lowercase mappings that do not round trip. Keep them
-- separate from K and sharp s even in an insensitive bracket expression.
local wide = "[\240-\244][\128-\191][\128-\191][\128-\191]"
local function separate(s, re, icase, single)
  local undo, marks, code = {}, {}, 0x40000
  local function unused()
    while code <= 0x10ffff and marks[utf8.char(code)] do code = code + 1 end
    if code > 0x10ffff then return nil end
    code = code + 1
    return utf8.char(code - 1)
  end
  local function protect(c)
    if not marks[c] then
      local mark = unused()
      if not mark then return c end
      marks[c], undo[mark] = mark, c
    end
    return marks[c]
  end
  -- glibc decodes four to six byte sequences beyond Unicode as single values.
  -- Its dot also consumes a surrogate sequence as a unit.
  local function map(t)
    if icase then
      if re:find("K") or re:find("[kK]") then t = t:gsub("K", protect) end
      if re:find("ẞ") or re:find("ß") then t = t:gsub("ẞ", protect) end
    end
    if re:find(".", 1, true) then t = t:gsub("\237[\160-\191][\128-\191]", protect) end
    local tail = "[\128-\191]"
    t = t:gsub("\244[\144-\191]" .. tail:rep(2), protect)
    t = t:gsub("[\245-\247]" .. tail:rep(3), protect)
    t = t:gsub("\248[\136-\191]" .. tail:rep(3), protect)
    t = t:gsub("[\249-\251]" .. tail:rep(4), protect)
    t = t:gsub("\252[\132-\191]" .. tail:rep(4), protect)
    return (t:gsub("\253" .. tail:rep(5), protect))
  end
  for c in s:gmatch(wide) do
    if c:byte() < 244 or c:byte(2) < 144 then marks[c] = c end
  end
  for c in re:gmatch(wide) do
    if c:byte() < 244 or c:byte(2) < 144 then marks[c] = c end
  end
  s, re = map(s), map(re)
  if re:find("[", 1, true) then re = brackets(re, unused(), single) end
  return s, re, undo
end

return function(S, s, re)
  local X = R.bx
  local mb, icase = X.ismb(S), S.shopt and S.shopt.nocasematch
  local undo
  if mb and not S.zsh and (re:find("[\128-\255]") or s:find("[\237\244-\253]") or icase and (s:find("K") or s:find("ẞ"))) then
    local coll = X.collname(S) or ""
    local single = coll == "C" or coll:lower():match("^c%.utf%-?8$")
    s, re, undo = separate(s, re, icase, single)
    if not re then return nil, "Invalid collation character" end
  end
  local m, e = vp.regex(re, s, icase, mb and "" or "c", X.ctypename(S), X.collname(S))
  if m == false and undo and not utf8.len(re) and not re:find("[%^%$%(%)%%%.%[%]%*%+%?\\|{}]") then
    m, e = vp.regex(re, s, icase, "c")
  end
  if m and #m == 99 and not S.zsh then more(m, re, mb, icase) end
  if m and undo and next(undo) then
    for i = 0, #m do
      if m[i] then m[i] = m[i]:gsub(wide, undo) end
    end
  end
  return m, e
end
