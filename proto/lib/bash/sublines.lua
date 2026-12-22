-- SPDX-License-Identifier: MIT
-- the body of a $( ), ` ` or <( ): bash parses it again as it runs, from the line of the command it is in, so its
-- first command is at that line ($( ) and <( ) skip blank lines and comments before it; a ` ` text counts from its
-- start) and the rest follow from there
local SHIFTF = {line = true, eline = true, sline = true, bline = true, rline = true, l0 = true}
local function shiftlines(t, d, seen)
  if seen[t] then return end
  seen[t] = true
  for k, v in pairs(t) do
    if type(v) == "number" and SHIFTF[k] then t[k] = v + d elseif type(v) == "table" then shiftlines(v, d, seen) end
  end
end
local function firstline(t, seen, m)
  seen = seen or {}
  if seen[t] then return m end
  seen[t] = true
  for k, v in pairs(t) do
    if k == "line" and type(v) == "number" and (not m or v < m) then m = v
    elseif type(v) == "table" then m = firstline(v, seen, m) end
  end
  return m
end
return function(p, base)
  local first = p.l0 or firstline(p.body)
  if base and first and not p.shifted and base ~= first then shiftlines(p.body, base - first, {}) end
  p.shifted = true
end
