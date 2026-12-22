-- SPDX-License-Identifier: MIT
-- typeset -T pairs a scalar with an indexed array. Each half names its peer so
-- the shell's ordinary local-variable and subshell handling scopes both halves.
local J = R.need("zsh_opts")
local X, Z = J.X, J.Z

-- (zsh typeset -U: an array keeps the first of equal elements, after every change to it; the mark is the variable's
-- own, so it goes with a local's scope and with unset)
function X.zuniq(r)
  if not (r and r.U and r.a) then return end
  local seen, values = {}, {}
  local duplicate = false
  for _, k in ipairs(X.akeys(r.a)) do
    local v = r.a[k]
    if seen[v] then duplicate = true
    else
      seen[v] = true
      values[#values + 1] = v
    end
  end
  if duplicate then r.a = table.move(values, 1, #values, 0, {}) end
end

local function split(text, sep)
  local a, i, start = {}, 0, 1
  while true do
    local pos = text:find(sep, start, true)
    a[i] = text:sub(start, pos and pos - 1 or -1)
    if not pos then return a end
    i, start = i + 1, pos + #sep
  end
end

-- A local may hide just one half of a tie. Updates to the other half still
-- belong to the pair in the enclosing frame, which is restored on return.
local function peer(S, name, target)
  local r = S.vars[target]
  if r and r.zpeer == name then return r end
  for i = #S.frames, 1, -1 do
    local frame = S.frames[i]
    if frame[name] ~= nil then break end
    r = frame[target]
    if r and r.zpeer == name then return r end
  end
end

function Z.syncarray(S, name, array)
  local scalar = peer(S, name, array.zpeer)
  if not scalar then return end
  local seen, words = {}, {}
  for _, k in ipairs(X.akeys(array.a)) do
    local value = array.a[k]
    if not scalar.U or not seen[value] then words[#words + 1] = value end
    seen[value] = true
  end
  if scalar.U then array.a = table.move(words, 1, #words, 0, {}) end
  scalar.v = X.casefold(S, scalar, table.concat(words, scalar.zsep))
  scalar.decl, array.decl = nil, nil
end

local paths = {PATH = "path", CDPATH = "cdpath", MANPATH = "manpath"}
function Z.syncscalar(S, name, scalar)
  if scalar.zpeer then
    local array = peer(S, name, scalar.zpeer)
    if not array then return end
    array.a = split(scalar.v or "", scalar.zsep)
    Z.syncarray(S, scalar.zpeer, array)
  elseif paths[name] and S.zuniq[paths[name]] then
    local seen, words = {}, {}
    for part in (scalar.v .. ":"):gmatch("([^:]*):") do
      if not seen[part] then
        seen[part] = true
        words[#words + 1] = part
      end
    end
    scalar.v = table.concat(words, ":")
  end
end

local function fail(S, msg)
  Z.say(S, "typeset: " .. msg)
  return 1
end

local function argument(arg)
  local name, value = arg:match("^([%a_][%w_]*)=(.*)$")
  return name or arg:match("^[%a_][%w_]*$"), value
end

function Z.tie(S, opts, args, i, unique)
  if not args[i + 1] or args[i + 3] then return fail(S, "expected two names and an optional separator") end
  local upper, value = argument(args[i])
  local lower, list = argument(args[i + 1])
  if not upper or not lower or upper == lower then return fail(S, "invalid tied parameter names") end
  if value and value:match("^%zarr%d+$") then return fail(S, "cannot assign an array to the scalar") end
  if value and list then return fail(S, "only one tied parameter can be assigned") end
  local sep = args[i + 2] or ":"
  sep = sep == "" and "\0" or sep:sub(1, 1)
  if paths[lower] or Z.TIED[upper] then return fail(S, "cannot change a special parameter tie") end
  if Z.TIED[lower] or paths[upper] then
    if Z.TIED[lower] ~= upper or sep ~= ":" then return fail(S, "cannot change a special parameter tie") end
    if value or list then J.refuse(S, "typeset -T assignment to a special parameter") end
    if unique ~= nil then
      S.zuniq = S.zuniq or {}
      S.zuniq[lower] = unique or nil
      if unique then Z.settied(S, lower, false, Z.get(S, lower) or {}) end
    end
    return 0
  end
  local scalar, array = S.vars[upper], S.vars[lower]
  local frame = opts[1] == "local" and S.frames[#S.frames]
  if frame then
    if frame[upper] == nil then scalar = nil end
    if frame[lower] == nil then array = nil end
  end
  local fromscalar = scalar and scalar.v ~= nil
  local rejoin = scalar and scalar.zpeer and scalar.zsep ~= sep
  if scalar and scalar.zpeer and scalar.zpeer ~= lower or array and array.zpeer and array.zpeer ~= upper then
    return fail(S, "parameter already tied")
  end
  if X.isro(S, upper) or X.isro(S, lower) then return fail(S, "read-only variable") end
  if scalar and (scalar.A or scalar.a) or array and array.A then return fail(S, "incompatible parameter type") end
  local arr = {opts[1], "-a"}
  for k = 2, #opts do
    if opts[k]:find("[^+%-grxul]") then J.refuse(S, "typeset -T " .. opts[k]) end
    local flag = opts[k]:gsub("[xul]", "")
    if #flag > 1 then arr[#arr + 1] = flag end
  end
  opts[#opts + 1] = args[i]
  arr[#arr + 1] = args[i + 1]
  if J.BB.declare(S, opts) ~= 0 or J.BB.declare(S, arr) ~= 0 then return 1 end
  scalar, array = S.vars[upper], S.vars[lower]
  if not scalar or scalar.a or scalar.A or not array or not array.a then return fail(S, "incompatible parameter type") end
  array.zpeer, scalar.zpeer, scalar.zsep = upper, lower, sep
  if unique ~= nil then scalar.U, array.U = unique, unique end
  if rejoin and not value and not list then
    scalar.v = table.concat(Z.get(S, lower), sep)
  end
  if not list and not value and not fromscalar then array.a = {} end
  if value or not list and (rejoin or fromscalar) then
    Z.syncscalar(S, upper, scalar)
  else
    X.zuniq(array)
    Z.syncarray(S, lower, array)
  end
  return 0
end

local concat, find, match, quote = J.concat, J.find, J.match, J.quote
local say, sort, sub = J.say, J.sort, J.sub
-- typeset -p name: zsh's form, typeset -a a=( x 'y z' ), typeset -A h=( [k]=v ), export e=x
function Z.printparam(S, n, mode)
  local r = S.vars[n]
  -- The path arrays are views of their uppercase scalars, without their own records.
  local lower = n:lower()
  local upper = Z.TIED[lower]
  local path = upper and (n == upper or n == lower) and Z.istied(S, lower) and not (r and r.zpeer)
  local v = r and (r.zwidth or r.zbase) and r.v or Z.get(S, n)
  if path and n == lower and v ~= nil then r = {a = true} end
  if not r or v == nil and not r.decl and not r.a and not r.A then say(S, "no such variable: " .. n) return 1 end
  local q = function(x) return quote(x, "+", S) end
  local fl = (r.a and "a" or "") .. (r.A and "A" or "") .. (r.E and "E" or "") .. (r.F and "F" or "") ..
    (r.i and "i" .. (r.zbase or "") or "") .. (r.lc and "l" or "") .. (r.ro and "r" or "") ..
    (r.uc and "u" or "") .. (r.t and "t" or "") .. ((r.U or Z.TIED[n] and S.zuniq and S.zuniq[n]) and "U" or "")
  if r.zwidth then
    if r.i and r.zbase then fl = fl .. " -" end
    if r.zleft then fl = fl .. "L" .. r.zwidth end
    if r.zzero then fl = fl .. (r.zleft and " -" or "") .. "Z" .. r.zwidth
    elseif not r.zleft then fl = fl .. "R" .. r.zwidth end
  end
  -- (an exported parameter is shown as export, with its other flags)
  local head = r.x and "export " .. (fl ~= "" and "-" .. fl .. " " or "") or "typeset " .. (fl ~= "" and "-" .. fl .. " " or "")

  local suffix = ""
  if path and (mode == "-p" or mode == "-p1" or mode == "-pm") then
    head = (r.x and "export -" or "typeset -") .. fl .. "T " .. upper .. " "
    n, v = lower, Z.get(S, lower) or {}
  elseif r.zpeer and mode ~= "+m" and mode ~= "-m" and mode ~= "export" and mode ~= "readonly" then
    local upper = r.a and r.zpeer or n
    local lower = r.a and n or r.zpeer
    local scalar = S.vars[upper]
    if scalar and scalar.zpeer == lower then
      head = "typeset -" .. fl .. (r.x and "x" or "") .. "T " .. upper .. " "
      if scalar.zsep ~= ":" then suffix = " " .. q(scalar.zsep == "\0" and "" or scalar.zsep) end
      n, v = lower, Z.get(S, lower)
    end
  end
  local kind = Z.ptype(S, n, v)
  local islocal = find(kind, "-local", 1, true)
  if not r.zpeer and r.x and (r.a or r.A or islocal) then head = "typeset -" .. fl .. "x " end
  if mode == "export" or mode == "readonly" then
    head = mode .. " "
  elseif mode == "+m" or mode == "list" then
    local typ = match(kind, "^[^-]+")
    local label = typ == "scalar" and "" or typ .. " "
    if r.i and r.zbase then label = label .. r.zbase .. " " end
    if islocal then label = label .. "local " end
    if r.zwidth then
      if r.zleft then label = label .. "left justified " .. r.zwidth .. " " end
      if r.zzero then label = label .. "zero filled " .. r.zwidth .. " "
      elseif not r.zleft then label = label .. "right justified " .. r.zwidth .. " " end
    end
    if r.x and islocal then label = label .. "exported " end
    if r.uc then label = label .. "uppercase " end
    if r.lc then label = label .. "lowercase " end
    if r.ro then label = label .. "readonly " end
    if r.t then label = label .. "tagged " end
    if r.U then label = label .. "unique " end
    if r.zpeer then label = label .. "tied " .. r.zpeer .. " " end
    head = label
  elseif mode == "-m" then
    head = ""
  elseif not r.x and not islocal and #S.frames > 0 then
    head = "typeset -g " .. sub(head, 9)
  end
  if mode == "+m" or r.decl and v == nil or r.zhideval and mode ~= "-m" then
    vp.write(1, head .. n .. "\n")
    return 0
  end
  local val
  if type(v) == "table" then
    local o = {}
    if v.keys then
      local keys = table.move(v.keys, 1, #v.keys, 1, {})
      sort(keys)
      for i, key in ipairs(keys) do
        o[i] = "[" .. q(key) .. "]=" .. q(r.A[key])
      end
    else
      for i, x in ipairs(v) do o[i] = q(x) end
    end
    if mode == "-p1" then
      val = #o == 0 and "()" or "(\n  " .. concat(o, "\n  ") .. "\n)"
    else
      -- (an empty association is "( )", an empty array "(  )", as zsh writes them)
      val = (#o == 0 and v.keys) and "( )" or "( " .. concat(o, " ") .. " )"
    end
  else val = q((r.i and (v == nil or v == "")) and "0" or v or "") end
  vp.write(1, head .. n .. "=" .. val .. suffix .. "\n")
  return 0
end
return true
