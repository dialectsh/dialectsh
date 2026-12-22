-- SPDX-License-Identifier: MIT
-- rt/zsh_assign.lua: zsh assignments to subscripts, to the special arrays (argv, dirstack, the tied path arrays) and to
-- functions[name], for lib/rt/zsh.lua (a part of it moved out, as R.bx.Z)
local J = R.need("zsh_opts")
local X, Z = J.X, J.Z
local concat, find, match, say, sub = J.concat, J.find, J.match, J.say, J.sub
local arith, pos1, quote = J.zarith, J.pos1, J.quote

-- assignment to a subscript: a[i,j]=(list), a[i]=(list), s[i]=x on a scalar, an index off the start.
-- Negative indices count from the end; a range that ends before the start inserts there; past the end pads with ''
local function zrange(i, j, len)
  if i < 0 then i = len + 1 + i end
  if j < 0 then j = len + 1 + j end
  if i < 1 then if j < 1 then return 1, 0 end i = 1 end
  if j > len then j = len end
  return i, j
end
local function splitix(S, ix)
  local d, k = 0, 1
  for p = 1, #ix do local c = sub(ix, p, p)
    if c == "(" or c == "[" then d = d + 1 elseif c == ")" or c == "]" then d = d - 1
    elseif c == "," and d == 0 then return arith(S, sub(ix, 1, p - 1)), arith(S, sub(ix, p + 1)) end end
  local i = arith(S, ix)
  return i, i
end
-- whether X.tassign hands this one here: a range, a scalar's characters, an index before the start
function Z.wantsub(S, n, ix, append)
  if type(ix) ~= "string" or ix == "@" or ix == "*" or match(ix, "^%(") then return false end
  local r = S.vars[n]
  if r and (r.A or r.K) then return false end
  -- (s[i]+=x: inserted after i; a[i]+=x on an array adds to that element)
  if append then return type(Z.get(S, n)) ~= "table" or find(ix, ",", 1, true) ~= nil end
  if find(ix, ",", 1, true) then return true end
  local v = Z.get(S, n)
  if type(v) == "string" and r and r.v ~= nil then return true end
  if type(v) == "table" then local i = arith(S, ix) return i < 0 and -i > #v end
  -- (a negative index on a name not set yet: an array of that one element, as zsh makes it)
  if v == nil and not r then return arith(S, ix) < 0 end
  return false
end
function Z.setsub(S, n, ix, vals, islist, append)
  local cur = Z.get(S, n)
  local i, j = splitix(S, ix)
  local function at(a, b)
    if not append then return a, b end
    local pos = math.max(b, i == j and a - 1 or 0) + 1
    return pos, pos - 1
  end
  local r = S.vars[n]
  if append and r and (r.i or r.F or r.E) and not r.a then
    say(S, "attempt to add to slice of a numeric variable")
    X.exitnow(S, 1, {err = true})
  end
  if type(cur) == "string" and S.vars[n] and S.vars[n].v ~= nil then
    if islist then say(S, n .. ": attempt to assign array value to non-array") error({k = "exit", n = 1, err = true, zerr = true}, 0) end
    local cs = X.chars(S, cur)
    local a, b = at(zrange(i, j, #cs))
    -- (past the end: added at the end)
    if a > #cs + 1 then a = #cs + 1 end
    local o = concat(cs, "", 1, a - 1) .. (vals[1] or "") .. concat(cs, "", math.max(b + 1, a), #cs)
    X.assign(S, n, nil, false, o)
    return 0
  end
  local list = type(cur) == "table" and table.move(cur, 1, #cur, 1, {}) or {}
  if i == 0 and j == 0 and not find(ix, ",", 1, true) then
    say(S, n .. ": assignment to invalid subscript range")
    error({k = "exit", n = 1, err = true, zerr = true}, 0)
  end
  -- A scalar extends the final element of the slice. A list inserts after it.
  if append and not islist and type(cur) == "table" then
    return X.assign(S, n, X.aindex(S, n, tostring(j)), true, vals[1] or "")
  end
  local a, b = at(zrange(i, j, #list))
  local o = {}
  for k = 1, a - 1 do o[k] = list[k] or "" end
  for _, x in ipairs(vals) do o[#o + 1] = x end
  for k = math.max(b + 1, a), #list do o[#o + 1] = list[k] end
  X.setarr(S, n, false, function() return o end)
  return 0
end
function Z.slicearr(S, n, ix, append, arrfn)
  if type(ix) == "function" then ix = ix(S) end
  ix = Z.flagix(S, n, ix) or ix
  local r = S.vars[n]
  if r and (r.A or r.K) then say(S, n .. ": attempt to set slice of associative array") error({k = "exit", n = 1, err = true, zerr = true}, 0) end
  local vals = {} for _, x in ipairs(arrfn(S)) do if type(x) ~= "table" then vals[#vals + 1] = x end end
  return Z.setsub(S, n, ix, vals, true, append)
end
function Z.specialarr(S, n, append, e)
  -- Assignments to the function table install definitions without removing
  -- the other entries, even for functions=(...) without a plus.
  if n == "functions" and not S.vars.functions then
    Z.checkpairs(S, e)
    if type(e[1]) == "table" then
      for _, entry in ipairs(e) do
        local name, body = entry[4] or entry[1], entry[2]
        if entry[3] then body = (Z.functiontext(S, name, nil, true) or "") .. body end
        Z.setfunc(S, name, body)
      end
    else
      for i = 1, #e, 2 do Z.setfunc(S, e[i], e[i + 1]) end
    end
    return true
  end
  if S.vars[n] and S.vars[n].zsep then
    say(S, n .. ": attempt to assign array value to non-array")
    X.exitnow(S, 1, {err = true})
  end
  if n == "argv" and not S.vars.argv then
    local o = append and table.move(S.pos, 1, #S.pos, 1, {}) or {}
    for _, x in ipairs(e) do if type(x) ~= "table" then o[#o + 1] = x end end
    S.pos = o
    return true
  end
  if n == "dirstack" and not S.vars.dirstack then
    local o = append and table.move(S.dirstack or {}, 1, #(S.dirstack or {}), 1, {}) or {}
    for _, x in ipairs(e) do if type(x) ~= "table" then table.insert(o, 1, x) end end
    S.dirstack = o
    return true
  end
  -- (zsh: typeset -U keeps the first of equal elements)
  if Z.TIED[n] and Z.istied(S, n) then
    Z.settied(S, n, append, e)
    return true
  end
  return false
end

-- An associative assignment uses either alternating keys and values or [key]=value throughout.
function Z.checkpairs(S, e)
  local odd = type(e[1]) == "string" and #e % 2 ~= 0
  for _, element in ipairs(e) do
    if odd or type(element) ~= type(e[1]) then
      say(S, "bad set of key/value pairs for associative array")
      X.exitnow(S, 1, {err = true})
    end
  end
end

-- path, cdpath, manpath: arrays tied to PATH, CDPATH, MANPATH; what is written to one is the other, joined by colons
Z.TIED = {path = "PATH", cdpath = "CDPATH", manpath = "MANPATH"}
-- (tied unless made a variable of its own: typeset -U path keeps the tie)
function Z.istied(S, n) local r = S.vars[n] return not r or r.tied or (r.a == nil and r.v == nil and not r.A) end
function Z.settied(S, n, append, e)
  local o = append and Z.get(S, n) or {}
  for _, x in ipairs(e) do if type(x) ~= "table" then o[#o + 1] = x end end
  if S.zuniq and S.zuniq[n] then local seen, u = {}, {} for _, x in ipairs(o) do if not seen[x] then u[#u + 1] = x seen[x] = true end end o = u end
  X.assign(S, Z.TIED[n], nil, false, concat(o, ":"))
end
-- path[i]=x, path[i,j]=x, path[i]+=x: the list changed and written back to PATH
function Z.settiedix(S, n, ix, v, append)
  if append and not find(ix, ",", 1, true) then
    local cur = Z.get(S, n) or {}
    local i = pos1(S, arith(S, ix), #cur)
    if i >= 1 then v = (cur[i] or "") .. v append = false end
  end
  return Z.setsub(S, n, ix, {v}, false, append)
end
-- functions[name]=body defines the function
function Z.setfunc(S, name, body)
  X.eval(S, quote(name, 2, S) .. "() {\n" .. body .. "\n}", "functions", 0)
end
J.splitix = splitix
return J
