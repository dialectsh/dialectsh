-- SPDX-License-Identifier: MIT
-- diff's ed script (-e), forward ed script (-f), RCS (-n) and if-then-else (-D NAME, --LTYPE-line-format,
-- --GTYPE-group-format) outputs, as GNU diffutils 3.10 writes them. An edit is {i, u, j, v}: old lines i..u-1
-- become new lines j..v-1 (lib/rt/edits.lua). MIT
local out = R.need("compare").out
local M = {}

-- old lines i..u-1 as ed names them
local function range(i, u)
  if u - i <= 1 then return tostring(i) end
  return i .. "," .. (u - 1)
end

local function body(b, e)
  for k = e.j, e.v - 1 do
    local line = b[k]
    out(line:sub(-1) == "\n" and line or line .. "\n")
  end
  out(".\n")
end

function M.ed(a, b, edits)
  for n = #edits, 1, -1 do
    local e = edits[n]
    if e.j == e.v then out(range(e.i, e.u) .. "d\n")
    elseif e.i == e.u then
      out((e.i - 1) .. "a\n")
      body(b, e)
    else
      out(range(e.i, e.u) .. "c\n")
      body(b, e)
    end
  end
end

function M.forward(a, b, edits)
  for _, e in ipairs(edits) do
    local r = e.u - e.i <= 1 and tostring(e.i) or e.i .. " " .. (e.u - 1)
    if e.j == e.v then out("d" .. r .. "\n")
    elseif e.i == e.u then
      out("a" .. (e.i - 1) .. "\n")
      body(b, e)
    else
      out("c" .. r .. "\n")
      body(b, e)
    end
  end
end

function M.rcs(a, b, edits)
  for _, e in ipairs(edits) do
    if e.u > e.i then out("d" .. e.i .. " " .. (e.u - e.i) .. "\n") end
    if e.v > e.j then
      out("a" .. (e.u - 1) .. " " .. (e.v - e.j) .. "\n")
      for k = e.j, e.v - 1 do out(b[k]) end
    end
  end
end

-- the formats GNU uses for -D NAME, and those it uses when only line formats are given
local function formats(o)
  local f, given = {}, o.formats or {}
  local name = o.D
  local line = given["line-format"]
  for _, t in ipairs {"old", "new", "unchanged"} do
    f[t .. "line"] = given[t .. "-line-format"] or line or "%l\n"
  end
  f.oldgroup = given["old-group-format"] or name and "#ifndef " .. name .. "\n%<#endif /* ! " .. name .. " */\n" or "%<"
  f.newgroup = given["new-group-format"] or name and "#ifdef " .. name .. "\n%>#endif /* " .. name .. " */\n" or "%>"
  f.changedgroup = given["changed-group-format"]
    or name and "#ifndef " .. name .. "\n%<#else /* " .. name .. " */\n%>#endif /* " .. name .. " */\n" or "%<%>"
  f.unchangedgroup = given["unchanged-group-format"] or "%="
  return f
end

-- printf of one number of a format (%dn, %5x...): the conversion and the value
local function number(spec, n)
  local flags, conv = spec:match("^(.-)([doxX])$")
  return ("%" .. flags .. (conv == "d" and "d" or conv)):format(n)
end

-- a line format applied to one line (its number n)
local function lineout(fmt, line, n)
  local text = line:gsub("\n$", "")
  local i = 1
  local t = {}
  while i <= #fmt do
    local c = fmt:sub(i, i)
    if c ~= "%" then
      t[#t + 1] = c
      i = i + 1
    else
      local d = fmt:sub(i + 1, i + 1)
      local spec, letter = fmt:match("^([%-%d]*[doxX])(n)", i + 1)
      if d == "L" then t[#t + 1] = line:sub(-1) == "\n" and line or line .. "\n"
      elseif d == "l" then t[#t + 1] = text
      elseif d == "%" then t[#t + 1] = "%"
      elseif d == "c" and fmt:sub(i + 2, i + 2) == "'" then
        local ch = fmt:match("^'(.-)'", i + 2) or ""
        t[#t + 1] = ch:gsub("^\\(%d+)$", function(o8) return string.char(tonumber(o8, 8)) end)
        i = i + #ch + 2
      elseif spec then
        t[#t + 1] = number(spec, n)
        i = i + #spec + #letter - 1
      else t[#t + 1] = "%" .. d end
      i = i + 2
    end
  end
  out(table.concat(t))
end

-- a group format: %< %> %= the lines, %c'X', %% and the numbers (e f l m n of the old file, E F L M N of the new)
local function groupout(f, fmt, a, b, i, u, j, v)
  local nums = {e = i - 1, f = i, l = u - 1, m = u, n = u - i, E = j - 1, F = j, L = v - 1, M = v, N = v - j}
  local k = 1
  local t = {}
  local function flush()
    out(table.concat(t))
    t = {}
  end
  while k <= #fmt do
    local c = fmt:sub(k, k)
    if c ~= "%" then
      t[#t + 1] = c
      k = k + 1
    else
      local d = fmt:sub(k + 1, k + 1)
      local spec, letter = fmt:match("^([%-%d]*[doxX])([eflmnEFLMN])", k + 1)
      if d == "<" or d == ">" or d == "=" then
        flush()
        local lines, from, to, lf = a, i, u, f.oldline
        if d == ">" then lines, from, to, lf = b, j, v, f.newline end
        if d == "=" then lf = f.unchangedline end
        for x = from, to - 1 do lineout(lf, lines[x], x) end
        k = k + 2
      elseif d == "%" then
        t[#t + 1] = "%"
        k = k + 2
      elseif d == "c" and fmt:sub(k + 2, k + 2) == "'" then
        local ch = fmt:match("^'(.-)'", k + 2) or ""
        t[#t + 1] = ch
        k = k + #ch + 4
      elseif spec then
        t[#t + 1] = number(spec, nums[letter])
        k = k + 1 + #spec + 1
      else
        t[#t + 1] = "%"
        k = k + 1
      end
    end
  end
  flush()
end

function M.ifdef(o, a, b, edits)
  local f = formats(o)
  local i, j = 1, 1
  for _, e in ipairs(edits) do
    if e.i > i then groupout(f, f.unchangedgroup, a, b, i, e.i, j, e.j) end
    local g = e.i == e.u and f.newgroup or e.j == e.v and f.oldgroup or f.changedgroup
    groupout(f, g, a, b, e.i, e.u, e.j, e.v)
    i, j = e.u, e.v
  end
  if i <= #a then groupout(f, f.unchangedgroup, a, b, i, #a + 1, j, #b + 1) end
end

return M
