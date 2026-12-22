-- SPDX-License-Identifier: MIT
-- Validate the destination of printf -v, read and wait -p.
local sub, match, find = string.sub, string.match, string.find
local function valid(S, s)
  local n = match(s, "^[%a_][%w_]*")
  if not n then return false end
  if #n == #s then return true end
  if sub(s, #n + 1, #n + 1) ~= "[" then return false end
  -- An already expanded associative key can contain unmatched quotes or brackets.
  if S.shopt.array_expand_once and (S.vars[R.bx.deref(S, n)] or {}).A then
    return #s > #n + 2 and sub(s, -1) == "]"
  end
  local i, d = #n + 2, 1
  while i <= #s do
    local c = sub(s, i, i)
    if c == "\\" then i = i + 1
    elseif c == "'" then
      i = find(s, "'", i + 1, true)
      if not i then return false end
    elseif c == '"' then
      i = i + 1
      while i <= #s and sub(s, i, i) ~= '"' do
        if sub(s, i, i) == "\\" then i = i + 1 end
        i = i + 1
      end
      if i > #s then return false end
    elseif c == "$" and sub(s, i + 1, i + 1) == "(" then
      local depth = 1
      i = i + 2
      while i <= #s do
        local ch = sub(s, i, i)
        if ch == "(" then depth = depth + 1 end
        if ch == ")" then depth = depth - 1 end
        if depth == 0 then break end
        i = i + 1
      end
      if i > #s then return false end
    elseif c == "[" then d = d + 1
    elseif c == "]" then d = d - 1 if d == 0 then return i == #s and i > #n + 2 end end
    i = i + 1
  end
  return false
end

-- unset map["$key"] has already expanded the key between bare brackets.
-- Keep that distinction from unset 'map[$key]' until the builtin runs.
local function keyfields(S, a, frags)
  local first = #a + 1
  R.fields(S, a, frags)
  if a[1] == "unset" and #a >= first then
    a.literalKeys = a.literalKeys or {}
    for i = first, #a do a.literalKeys[i] = a[i] end
  end
end

return {valid = valid, fields = keyfields}
