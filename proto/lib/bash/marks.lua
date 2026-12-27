-- SPDX-License-Identifier: MIT
-- bash/marks.lua: what is quoted and what an expansion gave in the subscripts of an arithmetic text, m['a b'], m[$k].
-- Bash expands and unquotes each subscript by itself: a bracket, comma or quote in such a piece is a character of the
-- key and has no part in where a subscript, an operand or a clause ends. That is told beside the text and never by
-- characters in it, for a key can hold any byte. A mark is {from, to, kind}, places in the text; the kinds:
--   1 text in single quotes or $'...', with the quotes, which are not of the key    2 what an expansion gave
--   3 text that was in double quotes or after a backslash, without them             4 a backslash and its character
-- (rt/bash_marks.lua uses them; a text with marks is searched and cut only by its functions.)
-- A text without any expansion has none: it is one string for bash, whose quotes are looked at as it is evaluated.
local concat, find, sub = table.concat, string.find, string.sub
local M = {}

-- the part of the literal piece p from a to b (esc: the places of characters that a backslash quoted)
local function part(p, a, b)
  local o = {}
  for k, v in pairs(p) do o[k] = v end
  o.s, o.esc = sub(p.s, a, b), nil
  for at in pairs(p.esc or {}) do
    if at >= a and at <= b then
      o.esc = o.esc or {}
      o.esc[at - a + 1] = true
    end
  end
  return o
end
M.part = part

-- the pieces of a for (( )) header split at each ; (a quoted one is no separator: $'\x3b', ';', \;)
function M.clauses(parts)
  local clauses, clause = {}, {}
  for _, p in ipairs(parts) do
    if p.t ~= "lit" or p.dqt or p.sq or p.ansi then
      clause[#clause + 1] = p
    else
      local s, at, i = p.s, 1, 1
      while true do
        i = find(s, "[;\\]", i) or #s + 1
        if sub(s, i, i) == "\\" then
          i = i + (p.esc and p.esc[i] and 1 or 2)
        else
          if i > at then clause[#clause + 1] = part(p, at, i - 1) end
          if i > #s then break end
          clauses[#clauses + 1] = clause
          clause = {}
          i = i + 1
          at = i
        end
      end
    end
  end
  clauses[#clauses + 1] = clause
  return clauses
end

local function dynamic(parts)
  for _, p in ipairs(parts) do
    if p.t ~= "lit" or p.ansi then return true end
  end
  return false
end
M.dynamic = dynamic
-- (for bash a quoted $ or ` is a sign of one too: m[\\'x$'] is not one string that is unquoted as it is evaluated)
local function expands(parts)
  if dynamic(parts) then return true end
  for _, p in ipairs(parts) do
    if find(p.s, "[$`]") then return true end
  end
  return false
end

-- The pieces of a text in runs of one kind: the runs (lists of pieces), and each one's kind, 0 for text without a
-- mark; nil when none has one. mode: "arith" for (( )) and a slice, "word" for an operand of [[ -eq ]], whose quotes
-- are gone, "index" for a word's subscript. There, outside an inner subscript, 5 is single-quoted text and, with keep,
-- 6 a backslash and its character: no marks, but characters of the text that the key does not have.
-- loose: a bracket in double quotes ends a subscript that began outside them, m["$k]" (bash; read so only when it has
-- no other end). Last: whether a subscript is left open.
local function kinds(parts, mode, zsh, keep, loose)
  local runs, kinds, any = {}, {}, false
  -- (inner: the subscript's [ is itself in quotes, "m[$k]": then so is its ])
  local depth, inner = 0, false
  local function add(p, kind)
    if p.t == "lit" and p.s == "" then return end
    if kind == 0 and kinds[#kinds] == 0 then
      local run = runs[#runs]
      run[#run + 1] = p
    else
      runs[#runs + 1] = {p}
      kinds[#kinds + 1] = kind
      any = any or kind ~= 0
    end
  end
  local function scan(p, quoted)
    local s, at, i = p.s, 1, 1
    local function mark(last, kind)
      if depth > 0 then
        add(part(p, at, i - 1), 0)
        add(part(p, i, last), kind)
        at = last + 1
      end
      i = last + 1
    end
    local stops = keep and p.esc and "." or "[][\\$`\"';]"
    while true do
      i = find(s, stops, i)
      if not i then break end
      local c = sub(s, i, i)
      if p.esc and p.esc[i] and keep and depth == 0 and not find(c, '[$`"\\]') then
        add(part(p, at, i - 1), 0)
        add({t = "lit", s = "\\" .. c}, 6)
        i = i + 1
        at = i
      elseif p.esc and p.esc[i] then
        mark(i, 3)
      elseif c == "\\" and mode == "arith" and not zsh and i < #s then
        mark(i + 1, 4)
      else
        if c == "[" then
          depth = depth + 1
          if depth == 1 then inner = quoted or loose end
        elseif c == "]" and depth > 0 then
          depth = depth - 1
        end
        i = i + 1
      end
    end
    add(at == 1 and p or part(p, at, #s), 0)
  end
  for _, p in ipairs(parts) do
    if p.t ~= "lit" then
      add(p, depth > 0 and 2 or 0)
    elseif mode ~= "word" and (p.sq or p.ansi) then
      add(p, depth > 0 and 1 or mode == "index" and 5 or 0)
    else
      local quoted = p.dqt or p.xdq or mode == "word" and p.q
      if quoted and depth > 0 and not inner then
        add(p, find(p.s, "[^%w_ ]") and 3 or 0)
      else
        scan(p, quoted)
      end
    end
  end
  return any and runs, kinds, depth > 0
end
function M.kinds(parts, mode, zsh, keep)
  if mode == "word" and zsh then return end
  if mode ~= "word" and not zsh and not (mode == "arith" and expands or dynamic)(parts) then return end
  local runs, digits, open = kinds(parts, mode, zsh, keep, false)
  if open then
    local runs2, digits2, open2 = kinds(parts, mode, zsh, keep, true)
    if not open2 then runs, digits = runs2, digits2 end
  end
  if runs then return runs, digits end
end

-- The same for a word's subscript, whose pieces have lost their single quotes: they are put back, as the arithmetic of
-- an indexed array's subscript has them. (given: the subscript is a text given at run time, where only $'...' keeps them)
function M.index(parts, given)
  local o = {}
  for i, p in ipairs(parts) do
    if p.t == "lit" and (p.ansi or p.sq and not given) then
      p = part(p, 1, #p.s)
      p.s, p.sq = "'" .. p.s .. "'", true
    elseif p.sq then
      p = part(p, 1, #p.s)
      p.sq, p.dqt = nil, true
    end
    o[i] = p
  end
  local runs, kinds = M.kinds(o, "index", false, not given)
  return runs or {o}, kinds or {0}
end

-- whether the runs hold no expansion; then: their text, and the marks as the text of a table
function M.constant(runs)
  for _, run in ipairs(runs) do
    for _, p in ipairs(run) do
      if p.t ~= "lit" then return false end
    end
  end
  return true
end
local function textof(run)
  local o = {}
  for i, p in ipairs(run) do o[i] = p.s end
  return concat(o)
end
function M.text(runs)
  local o = {}
  for i, run in ipairs(runs) do o[i] = textof(run) end
  return concat(o)
end
function M.places(runs, kinds)
  local o, at = {}, 1
  for i, run in ipairs(runs) do
    local size = #textof(run)
    if kinds[i] ~= 0 and size > 0 then o[#o + 1] = "{" .. at .. "," .. at + size - 1 .. "," .. kinds[i] .. "}" end
    at = at + size
  end
  return "{" .. concat(o, ",") .. "}"
end
return M
