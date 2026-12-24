-- SPDX-License-Identifier: MIT
-- rt/jq_onig.lua: a regex in the syntax of jq's Oniguruma (ONIG_SYNTAX_PERL_NT) written for PCRE2, for
-- lib/rt/jq_regex.lua. What PCRE2 reads differently is rewritten, or refused, and never matched differently. MIT
local J = R.need("jq_value")
local concat, unsupported = J.concat, J.unsupported
-- Oniguruma's POSIX-bracket properties PCRE2 has no \p name for (\p{Word}, \p{Alnum} ...): written as PCRE2's
-- Unicode-aware POSIX classes (UCP), \w for Word. Oniguruma ignores case, spaces, _ and - in the name
local ONIGPROP = { word = "word", alnum = "alnum", blank = "blank", cntrl = "cntrl", digit = "digit", graph = "graph",
  print = "print", punct = "punct", xdigit = "xdigit" }

-- jq's Oniguruma takes \h and \H as plain letters (PCRE2: horizontal space)
local function check_escape(re, i, d)
  if d == "h" or d == "H" then
    unsupported("regex escape \\" .. d .. " (Oniguruma reads it as a letter, PCRE2 as horizontal space)")
  elseif d == "v" or d == "V" then
    unsupported("regex escape \\" .. d .. " (Oniguruma reads it as a letter, PCRE2 as vertical space)")
  elseif d == "C" then
    unsupported("regex escape \\C (one byte, not one character)")
  elseif (d == "p" or d == "P") and re:sub(i + 2, i + 2) ~= "{" then
    unsupported("regex escape \\" .. d .. " without braces (Oniguruma needs \\" .. d .. "{...})")
  end
end

-- the escape at i, inside a class or not: what PCRE2 gets for it, and the position after it
local function escape(re, i, inclass)
  local d = re:sub(i + 1, i + 1)
  check_escape(re, i, d)
  if d == "p" or d == "P" then
    local caret, name, e = re:match("^{(%^?)([%a_ %-]+)}()", i + 2)
    local px = name and ONIGPROP[name:lower():gsub("[_ %-]", "")]
    if px then
      local neg = (d == "P") ~= (caret == "^")
      if px == "word" then return neg and "\\W" or "\\w", e end
      if inclass then return "[:" .. (neg and "^" or "") .. px .. ":]", e end
      return (neg and "[^[:" or "[[:") .. px .. ":]]", e
    end
    e = re:match("^{[^}]*}()", i + 2) or i + 2
    return re:sub(i, e - 1), e
  end
  return re:sub(i, i + 1), i + 2
end

-- the class that begins at i: a "]" that comes first and the one of [:alpha:] do not end it, a "[" in it is a plain
-- character, and there is no quoting with \Q
local function class(re, i)
  local n = #re
  local j = re:match("^%[%^?%]?()", i)
  local out = { re:sub(i, j - 1) }
  local set = false -- (after a set such as \w a "-" is a plain character; PCRE2 refuses it as a range)
  while j <= n do
    local c = re:sub(j, j)
    if c == "]" then
      out[#out + 1] = c
      return concat(out), j + 1
    elseif c == "\\" then
      local d = re:sub(j + 1, j + 1)
      if d == "Q" or d == "E" then
        out[#out + 1] = d
        j, set = j + 2, false
      else
        out[#out + 1], j = escape(re, j, true)
        set = d:find("^[pPwWdDsS]") ~= nil
      end
    elseif c == "-" and set then
      out[#out + 1] = "\\-"
      j, set = j + 1, false
    else
      local e = c == "[" and re:match("^%[:%^?%a+:%]()", j)
      out[#out + 1] = re:sub(j, e and e - 1 or j)
      j, set = e or j + 1, e and true or false
    end
  end
  return concat(out), j
end

-- the beginning of a group at i, a comment (?#...) or flags alone (?x): the text to copy, the position after it, the
-- flag x (spaces and # comments are ignored) from there on, and true when no ")" is to come for it
local function group(re, i, x)
  if re:sub(i + 1, i + 1) ~= "?" then return "(", i + 1, x, false end
  local kind = re:sub(i + 2, i + 2)
  if kind == "~" then unsupported("regex absent operator (?~...) of Oniguruma") end
  if kind == "P" then unsupported("regex group syntax (?P...) of PCRE") end
  if kind == "#" then
    local e = re:match("^[^)\\]*()", i + 3)
    while re:sub(e, e) == "\\" do e = re:match("^[^)\\]*()", e + 2) end
    if e > #re then return "(?#", e, x, true end
    return "", e + 1, x, true
  end
  local on, off, stop = re:match("^(%a*)%-?(%a*)([:)])", i + 2)
  if not on then return "(?", i + 2, x, false end
  if on:find("x", 1, true) then x = true end
  if off:find("x", 1, true) then x = false end
  local e = i + 3 + #re:match("^[%a%-]*", i + 2)
  return re:sub(i, e - 1), e, x, stop == ")"
end

-- the regex for PCRE2; x: the flag x is on from the beginning
return function(re, x)
  local i, n = 1, #re
  local out, outer = {}, {} -- (outer: the x of the groups around)
  while i <= n do
    local c = re:sub(i, i)
    local text, nexti = c, i + 1
    if c == "\\" then
      if re:sub(i + 1, i + 1) == "Q" then
        local e = re:find("\\E", i + 2, true)
        nexti = e and e + 2 or n + 1
        text = re:sub(i, nexti - 1)
      else
        text, nexti = escape(re, i, false)
      end
    elseif c == "[" then
      text, nexti = class(re, i)
    elseif c == "(" then
      local inner, whole
      text, nexti, inner, whole = group(re, i, x)
      if not whole then outer[#outer + 1] = x end
      x = inner
    elseif c == ")" then
      if #outer > 0 then x = table.remove(outer) end
    elseif c == "#" and x then
      nexti = (re:find("\n", i, true) or n) + 1
      text = re:sub(i, nexti - 1)
    elseif c == "{" and re:find("^{,%d+}", i) then
      -- (Oniguruma: a literal brace; PCRE2 10.43 and later: a quantifier)
      text = "\\{"
    end
    out[#out + 1] = text
    i = nexti
  end
  return concat(out)
end
