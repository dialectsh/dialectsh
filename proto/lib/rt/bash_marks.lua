-- SPDX-License-Identifier: MIT
-- rt/bash_marks.lua: arithmetic text and the marks beside it, {from, to, kind}, which tell what a subscript quotes
-- and what an expansion gave it; lib/bash/marks.lua says which text gets them, and what the kinds are.
local concat = table.concat
-- the kinds as digits: plain text, in single quotes (in an inner subscript or outside one), an expansion's, after a
-- backslash outside an inner subscript
local PLAIN, QUOTED, EXPANDED, OUTER, ESCAPED = string.byte("01256", 1, 5)
local OPEN = string.byte("[")
local byte, find, gsub, rep, sub = string.byte, string.find, string.gsub, string.rep, string.sub
return function(X, aerr)
  local M = {}
  X.marks = M
  -- What could be taken for more than a character of a key: any other text of an expansion needs no mark
  local SPECIAL = "[][$`'\"\\,;?:(){}%z\1-\31]"
  -- the texts of lists (strings or fragments), and whether one needs its mark
  local function expand(S, lists, kinds)
    local o, need = {}, false
    for i = 1, #lists do
      local s, kind = lists[i], byte(kinds, i)
      if type(s) ~= "string" then s = R.str(S, s) end
      o[i] = s
      need = need or kind ~= PLAIN and (kind ~= EXPANDED or find(s, SPECIAL) ~= nil)
    end
    return o, need
  end
  -- The text of lists and its marks, for each the digit in kinds
  function X.atext(S, lists, kinds)
    local o, need = expand(S, lists, kinds)
    local text = concat(o)
    if not need then return text end
    return text, M.marks(o, kinds)
  end
  -- the same for one expansion's text s between two constant pieces
  function X.amark(before, s, after)
    local text = before .. s .. after
    if not find(s, SPECIAL) then return text end
    return text, {{#before + 1, #before + #s, 2}}
  end
  -- the marks of the text whose pieces are o; nil: none
  function M.marks(o, kinds)
    local marks, at = nil, 1
    for i, s in ipairs(o) do
      local kind = byte(kinds, i)
      if kind ~= PLAIN and kind < OUTER and s ~= "" then
        marks = marks or {}
        marks[#marks + 1] = {at, at + #s - 1, kind - PLAIN}
      end
      at = at + #s
    end
    return marks
  end
  -- A subscript expanded once: its text as an associative array's key, and as an indexed one's arithmetic, which keeps
  -- the single quotes, with the marks of that (nil: the text is the key's)
  function X.marktext(S, lists, kinds)
    local text, need = expand(S, lists, kinds)
    if not need then return concat(text) end
    local key = {}
    for i, s in ipairs(text) do
      local kind = byte(kinds, i)
      key[i] = (kind == QUOTED or kind == OUTER) and sub(s, 2, -2) or kind == ESCAPED and sub(s, 2) or s
    end
    return concat(key), concat(text), M.marks(text, kinds)
  end
  function X.ixmarked(S, lists, kinds)
    local key, text, marks = X.marktext(S, lists, kinds)
    if text then S.ixraw = {key, text, marks} end
    return key
  end
  -- A text with marks is searched only in its mask, which has a NUL for each byte of marked text, and cut only by cut.
  function M.mask(text, marks)
    if not marks then return text end
    if #marks == 1 then
      local from, to = marks[1][1], marks[1][2]
      return sub(text, 1, from - 1) .. rep("\0", to - from + 1) .. sub(text, to + 1)
    end
    local o, at = {}, 1
    for _, m in ipairs(marks) do
      o[#o + 1] = sub(text, at, m[1] - 1)
      o[#o + 1] = rep("\0", m[2] - m[1] + 1)
      at = m[2] + 1
    end
    o[#o + 1] = sub(text, at)
    return concat(o)
  end
  -- The text between from and to and its marks (nil: none in it); first: no mark before that one is there; then the
  -- first one after it. An end inside a mark is an error, for a part of a key must never be read as an expression.
  function M.cut(S, text, marks, from, to, first)
    local o
    local i = first or 1
    while marks and marks[i] and marks[i][1] <= to do
      local m = marks[i]
      if m[2] >= from then
        if m[1] < from or m[2] > to then aerr(S, text, "bad array subscript", text) end
        o = o or {}
        o[#o + 1] = {m[1] - from + 1, m[2] - from + 1, m[3]}
      end
      i = i + 1
    end
    return sub(text, from, to), o, i
  end
  -- The marks of an indexed array's subscript, for the evaluation of its text: only those of the keys in it, as what is
  -- outside them is arithmetic, v[$k + 1]. Text in double quotes there is arithmetic too, v["m[$k]"]: its brackets open
  -- a key and end one that they opened, v["m["$k"]"]; in a key that began outside the quotes they are of the key.
  function M.inner(text, marks)
    local o, depth, inner = nil, 0, false
    local function keep(from, to, kind)
      if to >= from then
        o = o or {}
        o[#o + 1] = {from, to, kind}
      end
    end
    -- the brackets of the text from at to last (quoted: in double quotes, what is between them is then a key's)
    local function scan(at, last, quoted)
      while true do
        local i = find(text, "[][]", at)
        if not i or i > last then break end
        if quoted and depth > 0 then keep(at, i - 1, 3) end
        if byte(text, i) == OPEN then
          if depth == 0 then inner = quoted end
          depth = depth + 1
        elseif depth > 0 then
          depth = depth - 1
        end
        at = i + 1
      end
      if quoted and depth > 0 then keep(at, last, 3) end
    end
    local at = 1
    for _, m in ipairs(marks) do
      local from, to, kind = m[1], m[2], m[3]
      if from > at then scan(at, from - 1, false) end
      if kind == 3 and (depth == 0 or inner) then
        scan(from, to, true)
      elseif depth > 0 then
        keep(from, to, kind)
      end
      at = to + 1
    end
    return o
  end
  -- an associative array's key from the text of its subscript: without the quotes
  function M.key(ix, marks)
    local o, at
    for _, m in ipairs(marks) do
      if m[3] == 1 or m[3] == 4 then
        o, at = o or {}, at or 1
        o[#o + 1] = sub(ix, at, m[1] - 1)
        o[#o + 1] = sub(ix, m[1] + 1, m[3] == 1 and m[2] - 1 or m[2])
        at = m[2] + 1
      end
    end
    if not o then return ix end
    o[#o + 1] = sub(ix, at)
    return concat(o)
  end
  -- the same for one without marks, whose quotes are looked at now; nothing in it is expanded
  function M.unquoted(ix)
    if not find(ix, "['\"\\]") then return ix end
    local o, at, double = {}, 1, false
    while true do
      local i = find(ix, double and '["\\]' or "['\"\\]", at)
      if not i then break end
      o[#o + 1] = sub(ix, at, i - 1)
      at = i + 1
      local c = sub(ix, i, i)
      if c == '"' then
        double = not double
      elseif c == "'" then
        local close = find(ix, "'", at, true) or #ix + 1
        o[#o + 1] = sub(ix, at, close - 1)
        at = close + 1
      else
        local quoted = sub(ix, at, at)
        if double and not find(quoted, '[$`"\\]') then o[#o + 1] = c end
        o[#o + 1] = quoted
        at = at + 1
      end
    end
    o[#o + 1] = sub(ix, at)
    return concat(o)
  end
  -- the text as a trace shows it: a bracket that an expansion gave has a backslash (bash)
  function M.shown(s, marks)
    if not marks then return s end
    local o, at = {}, 1
    for _, m in ipairs(marks) do
      if m[3] == 2 then
        o[#o + 1] = sub(s, at, m[1] - 1)
        o[#o + 1] = gsub(sub(s, m[1], m[2]), "[%[%]]", "\\%0")
        at = m[2] + 1
      end
    end
    o[#o + 1] = sub(s, at)
    return concat(o)
  end
  -- the name of a tree kept for a text with marks (a value holds no \0 in bash)
  function M.name(expr, marks)
    local one = marks[1]
    if not marks[2] then return expr .. "\0" .. one[1] .. " " .. one[2] .. " " .. one[3] end
    local o = {expr}
    for i, m in ipairs(marks) do o[i + 1] = concat(m, " ") end
    return concat(o, "\0")
  end
  return M
end
