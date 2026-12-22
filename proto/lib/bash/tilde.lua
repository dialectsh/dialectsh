-- SPDX-License-Identifier: MIT
-- tilde expansion: at the word start, and after = and : in assignments
-- assign: true in an assignment's value (a tilde after each : too); "op": the word of ${x-word} (a leading tilde
-- ends at a : as well); "asgop": such a word within an assignment's value (a tilde after a : too, unless posix)
local function tilde(w, assign, zsh)
  local out = {} local changed = false
  local function piece(txt, last)
    local u, rest = txt:match("^~([%w_%-%.%+]*)(.*)$")
    if zsh and txt:sub(1, 2) == "~[" then
      u, rest = txt:match("^~(%b[])(.*)$")
    end
    if u and ((rest == "" and last) or rest:sub(1, 1) == "/" or rest:sub(1, 1) == ":") then
      changed = true out[#out + 1] = {t = "tilde", u = u} return rest end
    return txt
  end
  for k, f in ipairs(w) do
    if f.t == "lit" and not f.q then
      local txt = f.s local last = k == #w
      if k == 1 then txt = piece(txt, last) end
      if assign == true or assign == "asgop" then
        local pos = 1
        while true do
          local c = txt:find(":~", pos, true)
          if not c then break end
          out[#out + 1] = {t = "lit", s = txt:sub(1, c)}
          local r = piece(txt:sub(c + 1), last)
          if r == txt:sub(c + 1) then out[#out] = {t = "lit", s = txt:sub(1, c + 1)} txt = txt:sub(c + 2)
          -- (in ${x-word}: not in posix mode)
          else txt = r if assign == "asgop" then out[#out].arg = true end end
        end
      end
      if txt ~= "" then out[#out + 1] = {t = "lit", s = txt} end
    else out[#out + 1] = f end
  end
  return changed and out or w
end
-- an argument that looks like an assignment (name=, name[sub]=, name+=): outside posix mode bash expands ~ after
-- its = and after each : as in an assignment; such tildes are marked so they stay literal under set -o posix
local function argtilde(w)
  local f = w[1]
  if not (f and f.t == "lit" and not f.q) then return tilde(w) end
  local pre = f.s:match("^[%a_][%w_]*%+?=")
  -- (name[sub]=, brackets in the subscript balanced)
  if not pre and f.s:match("^[%a_][%w_]*%[") then
    local i, d = #f.s:match("^[%a_][%w_]*") + 1, 0
    while i <= #f.s do local c = f.s:sub(i, i)
      if c == "[" then d = d + 1 elseif c == "]" then d = d - 1 if d == 0 then break end end
      i = i + 1 end
    local eq = d == 0 and f.s:match("^%+?=", i + 1)
    if eq then pre = f.s:sub(1, i) .. eq end
  end
  -- (name[$i]=: the subscript holds an expansion)
  if not pre and f.s:match("^[%a_][%w_]*%[[^%]]*$") then
    for k = 2, #w do local x = w[k]
      if x.t == "lit" and not x.q then local e = x.s:match("^[^%]]*%]%+?=")
        if e then local head = {} for j = 1, k - 1 do head[j] = w[j] end head[k] = {t = "lit", s = e}
          local rest = {} if #x.s > #e then rest[1] = {t = "lit", s = x.s:sub(#e + 1)} end for j = k + 1, #w do rest[#rest + 1] = w[j] end
          local t = tilde(rest, true) if t == rest then return w end
          for _, y in ipairs(t) do if y.t == "tilde" then y = {t = "tilde", u = y.u, arg = true} end head[#head + 1] = y end
          return head end
        if x.s:find("]", 1, true) then break end end end
  end
  if not pre then return tilde(w) end
  local rest = {{t = "lit", s = f.s:sub(#pre + 1)}} for k = 2, #w do rest[#rest + 1] = w[k] end
  if rest[1].s == "" then table.remove(rest, 1) end
  local t = tilde(rest, true)
  if t == rest then return w end
  local out = {{t = "lit", s = pre}}
  for _, x in ipairs(t) do if x.t == "tilde" then x = {t = "tilde", u = x.u, arg = true} end out[#out + 1] = x end
  return out
end

-- MAGIC_EQUAL_SUBST accepts any prefix, including a quoted one.
local function zargument(w)
  for k, x in ipairs(w) do
    local pos = x.t == "lit" and not x.q and x.s:find("=", 1, true)
    if pos then
      local rest = x.s:sub(pos + 1)
      local value = {{t = "lit", s = rest}}
      for j = k + 1, #w do value[#value + 1] = w[j] end
      local result = tilde(value, true, true)
      if rest:sub(1, 1) == "=" and k == #w then
        result = {{t = "zequals", s = rest}}
      elseif result == value then
        return tilde(w, nil, true)
      end
      local out = {}
      for j = 1, k - 1 do out[j] = w[j] end
      out[k] = {t = "lit", s = x.s:sub(1, pos)}
      for _, y in ipairs(result) do
        if y.t == "tilde" then y.arg = true end
        out[#out + 1] = y
      end
      return out
    end
  end
  return tilde(w, nil, true)
end
return {word = tilde, argument = argtilde, zargument = zargument}
