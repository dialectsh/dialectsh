-- SPDX-License-Identifier: MIT
-- Escape decoding and quote removal for zsh parameter flags.
local M = {}
function M.decode(s, options, escapes)
  local octal = options:find('o', 1, true)
  local caret = options:find('c', 1, true)
  local emacs = options:find('e', 1, true)
  local function one(i)
    local c = s:sub(i, i)
    if c == '^' and caret and i < #s then
      local n = s:byte(i + 1)
      return string.char(n == 63 and 127 or n & 31), i + 2
    end
    if c ~= '\\' or i == #s then return c, i + 1 end
    local d = s:sub(i + 1, i + 1)
    if emacs and (d == 'C' or d == 'M') then
      local start = i + (s:sub(i + 2, i + 2) == '-' and 3 or 2)
      local x, j = one(start)
      if x == '' then return '\\' .. d .. '-', j end
      local n = x:byte()
      n = d == 'C' and (n == 63 and 127 or n & 31) or n | 128
      return string.char(n) .. x:sub(2), j
    end
    local digits
    if octal and d:match('[0-7]') then
      digits = s:match('^[0-7][0-7]?[0-7]?', i + 1)
      return string.char(tonumber(digits, 8) & 255), i + 1 + #digits
    elseif d == '0' then
      digits = s:match('^[0-7]?[0-7]?[0-7]?', i + 2)
      return string.char(tonumber(digits ~= '' and digits or '0', 8) & 255), i + 2 + #digits

    elseif d == 'x' or d == 'u' or d == 'U' then
      local limit = d == 'x' and 2 or d == 'u' and 4 or 8
      local j = i + 2
      while j < i + 2 + limit and s:sub(j, j):match('%x') do j = j + 1 end
      return (escapes(s:sub(i, j - 1))), j
    elseif d:match('[1-9]') or d == 'C' or d == 'M' or d == 'c' then
      return '\\' .. d, i + 2
    end
    local x = escapes(s:sub(i, i + 1))
    if emacs and x == '\\' .. d then x = d end
    return x, i + 2
  end
  local out, i = {}, 1
  while i <= #s do
    local x
    x, i = one(i)
    out[#out + 1] = x
  end
  return table.concat(out)
end

local sub, find = string.sub, string.find
local concat = table.concat
function M.unquote(S, s, strict)
  local function unmatched(c)
    if strict then
      local J = R.need("zsh_opts")
      J.say(S, "unmatched " .. c)
      J.X.exitnow(S, 1, {err = true})
    end
    return s
  end
  local o, i = {}, 1
  while i <= #s do local c = sub(s, i, i)
    if c == "\\" then o[#o + 1] = sub(s, i + 1, i + 1) i = i + 2
    elseif c == "'" then
      local e = find(s, "'", i + 1, true)
      if not e then return unmatched("'") end
      o[#o + 1] = sub(s, i + 1, e - 1)
      i = e + 1
    elseif c == '"' then
      i = i + 1
      while i <= #s and sub(s, i, i) ~= '"' do
        local d = sub(s, i, i)
        if d == "\\" and find(sub(s, i + 1, i + 1), '[\\"$`]') then
          o[#o + 1] = sub(s, i + 1, i + 1)
          i = i + 2
        else
          o[#o + 1] = d
          i = i + 1
        end
      end
      if i > #s then return unmatched('"') end
      i = i + 1
    elseif c == "$" and sub(s, i + 1, i + 1) == "'" then
      local e = i + 2
      while e <= #s and sub(s, e, e) ~= "'" do
        if sub(s, e, e) == "\\" then e = e + 1 end
        e = e + 1
      end
      if e > #s then return unmatched("'") end
      o[#o + 1] = R.frontend("bash").ansidecode(sub(s, i + 2, e - 1), false, true)
      i = e + 1
    else o[#o + 1] = c i = i + 1 end end
  return concat(o)
end
-- (q-) escapes single quotes individually and quotes only the pieces that need it.
-- (q+) also protects nonprinting characters, using ANSI-C quoting for the whole word.
function M.minimal(s, plus, rc, bytes, extended, magic)
  if s == "" then return "''" end
  local meta = bytes and find(s, "[\128-\255]")
  if plus and (meta or find(s, "[%z\1-\31\127]")) then
    local pattern = meta and "[%z\1-\31\127-\255'\\]" or "[%z\1-\31\127'\\]"
    local body = s:gsub(pattern, function(c)
      if c:byte() > 127 then
        local n = c:byte() - 128
        if n < 32 or n == 127 then return "\\M-\\C-" .. string.char(n ~ 64) end
        return "\\M-" .. string.char(n)
      end
      if c == "'" or c == "\\" then return "\\" .. c end
      if c == "\n" then return "\\n" end
      if c == "\t" then return "\\t" end
      return "\\C-" .. string.char(c:byte() ~ 64)
    end)
    return "$'" .. body .. "'"
  end
  local all = plus and find(s, "['=~]")
  local specials = "[ \t\n\\`$\"#%^&*(){}%[%]|;<>?]"
  -- (~ anywhere with extendedglob, and ~ and = after = or : with magicequalsubst, as at the start)
  local function expands(part)
    return find(part, specials) or extended and find(part, "~", 1, true) or magic and find(part, "[=:][=~]")
  end
  if rc and (all or expands(s) or find(s, "^[~=]")) then
    return "'" .. s:gsub("'", "''") .. "'"
  end
  local out = {}
  for i, part in s:gmatch("()([^']*)") do
    if i > 1 then out[#out + 1] = "\\'" end
    if part ~= "" then
      if all or expands(part) or i == 1 and find(part, "^[~=]") then
        part = "'" .. part .. "'"
      end
      out[#out + 1] = part
    end
  end
  return concat(out)
end
return M
