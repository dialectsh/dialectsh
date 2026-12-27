-- SPDX-License-Identifier: MIT
-- Readers for single quotes and ANSI C quotes, including continued input.
local concat, sub, find, match = table.concat, string.sub, string.find, string.match
return function(P, opts, more, syntax, decode)
  -- at $'
  local function ansi(parts)
    -- the end first (a backslash takes the character after it, a line read on when needed), then decode
    local i = P.i + 2
    -- an unterminated quote is reported where it opened
    local l0 = P.line
    while true do
      local k = sub(P.src, i, i)
      if k == "" then if not more("$'") then syntax("unexpected EOF while looking for matching `''", l0, true) end
      elseif k == "'" then break
      elseif k == "\\" then if sub(P.src, i + 1, i + 1) == "" then more("$'") end i = i + 2
      else i = i + 1 end
    end
    local body = sub(P.src, P.i + 2, i - 1)
    local _, nl = body:gsub("\n", "") P.line = P.line + nl
    local s, unicode = decode(body, true, P.zsh)
    local s0 = P.i P.i = i + 1
    -- a NUL ends the text (\0, \000, \x00 ...), not in zsh
    if not P.zsh then s = match(s, "^[^%z]*") end
    -- POSIX_STRINGS and the character encoding can change after parsing, even inside a function.
    local kind = P.zsh and (unicode or find(s, "\0", 1, true)) and "zansi" or "lit"
    parts[#parts + 1] = {t = kind, s = s, q = true, ansi = true, unicode = unicode, s0 = s0, s1 = i}
  end
  local function squote(parts)
    local i, e = P.i + 1
    local rc = P.zsh and opts.zoption and opts.zoption("rcquotes")
    repeat
      e = find(P.src, "'", i, true)
      while not e and more("'") do e = find(P.src, "'", i, true) end
      if not e then syntax("unexpected EOF while looking for matching `''", P.line, true) end
      i = e + 2
    until not rc or sub(P.src, e + 1, e + 1) ~= "'"
    local s = sub(P.src, P.i + 1, e - 1)
    if rc then s = s:gsub("''", "'") end
    for _ in s:gmatch("\n") do P.line = P.line + 1 end
    -- (sq: written in single quotes; an indexed array's subscript keeps them, lib/fe_bash.lua)
    parts[#parts + 1] = {t = "lit", s = s, q = true, sq = true}
    P.i = e + 1
  end
  -- quote removal alone (a here-document's delimiter word)
  local function unquote(s)
    local o, i, dq = {}, 1, false
    while i <= #s do
      local c = sub(s, i, i)
      if c == "$" and not dq and sub(s, i + 1, i + 1) == "'" then
        local j = i + 2 while j <= #s and sub(s, j, j) ~= "'" do if sub(s, j, j) == "\\" then j = j + 1 end j = j + 1 end
        o[#o + 1] = match(concat({decode(sub(s, i + 2, j - 1), true)}), "^[^%z]*") i = j
      elseif c == "$" and not dq and sub(s, i + 1, i + 1) == '"' then
      elseif c == '"' then dq = not dq
      elseif c == "'" and not dq then local e = find(s, "'", i + 1, true) or #s + 1 o[#o + 1] = sub(s, i + 1, e - 1) i = e
      elseif c == "\\" and (not dq or find("$`\"\\\n", sub(s, i + 1, i + 1), 1, true)) and i < #s then o[#o + 1] = sub(s, i + 1, i + 1) i = i + 1
      else o[#o + 1] = c end
      i = i + 1
    end
    return concat(o)
  end
  local function lits(w) local o = {} for i, p in ipairs(w) do if p.t ~= "lit" then return nil end o[i] = p.s end return concat(o) end
  return ansi, squote, unquote, lits
end
