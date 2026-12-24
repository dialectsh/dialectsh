-- SPDX-License-Identifier: MIT
-- pure/longlists.lua: the Lua code of && / || lists and of if with its elifs, for the sh, bash and zsh frontends, so
-- that the time grows with the length however long they are.
local concat = table.concat
local M = {}
-- the nodes of a left-deep tree in the order they are written, and the operator before each (none before the first):
-- {t = "andor", l = {t = "andor", l = a, op = "&&", r = b}, op = "||", r = c} -> {a, b, c}, {false, "&&", "||"}
function M.items(n)
  local back, count = {}, 0
  while n.t == "andor" do
    count = count + 1
    back[count] = n
    n = n.l
  end
  local items, ops = {n}, {false}
  for i = count, 1, -1 do
    items[#items + 1] = back[i].r
    ops[#ops + 1] = back[i].op
  end
  return items, ops
end
-- (Lua counts the functions made in one function: a long list is cut into functions of this many commands)
local CHUNK = 1000
-- a && / || list. The parser's tree is as deep as the list is long; the code is flat, so that neither the generator nor
-- Lua's own compiler nests once per command, and there is no limit but memory.
-- one(node): a command's code; fn(code): a function of it. Every command but the last runs under R.cond (set -e and
-- the ERR trap are off in it); one that is not reached leaves the status of the last that ran.
function M.andor(n, one, fn)
  local items, ops = M.items(n)
  local last = #items
  local function test(i)
    return "if S.st" .. (ops[i] == "&&" and "==" or "~=") .. "0 then "
  end
  local first = "R.cond(S," .. fn(one(items[1])) .. ")"
  if last == 2 then return "if " .. (ops[2] == "&&" and "" or "not ") .. first .. " then " .. one(items[2]) .. " end" end
  local o, parts = {first}, {}
  for i = 2, last - 1 do
    o[#o + 1] = test(i) .. "R.cond(S," .. fn(one(items[i])) .. ") end"
    if #o == CHUNK then
      parts[#parts + 1] = "do local part=" .. fn(concat(o, "\n")) .. " part(S) end"
      o = {}
    end
  end
  o[#o + 1] = test(last) .. one(items[last]) .. " end"
  parts[#parts + 1] = concat(o, "\n")
  return concat(parts, "\n")
end
-- if: arms {{condition, body}, ...}, the condition an expression, and the code of else. Lua's compiler walks the whole
-- chain of an elseif at each of them, so a long one is continued in its else (which nests: 190 times this many).
local ARMS = 1000
function M.arms(arms, els)
  local o, ends = {}, 1
  for i, arm in ipairs(arms) do
    local word = i == 1 and "if " or "elseif "
    if i > 1 and i % ARMS == 1 then
      word = "else if "
      ends = ends + 1
    end
    o[#o + 1] = word .. arm[1] .. " then " .. arm[2]
  end
  o[#o + 1] = "else " .. els .. (" end"):rep(ends)
  return concat(o, " ")
end
-- expressions joined by "and" or "or" ([[ a && b ]], the patterns of a case arm): a long chain in parts, each a call,
-- as Lua's compiler walks a chain again at each operand
function M.join(parts, op)
  local sep = " " .. op .. " "
  if #parts <= CHUNK then return concat(parts, sep) end
  local o = {}
  for i = 1, #parts, CHUNK do
    local part = concat(parts, sep, i, math.min(i + CHUNK - 1, #parts))
    o[#o + 1] = "(function() return " .. part .. " end)()"
  end
  return concat(o, sep)
end
return M
