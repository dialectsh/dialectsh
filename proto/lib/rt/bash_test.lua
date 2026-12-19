-- SPDX-License-Identifier: MIT
-- rt/bash_test.lua: test and the bracket builtin.
local R = R
local X = R.need("bash")
local BB = X.BB
local match = string.match
local say = X.say

-- test and [ (the POSIX argument-count rules, bash operators) ------------------------------------------
local UNARY = {}
for o in ("-a -b -c -d -e -f -g -h -k -p -r -s -t -u -w -x -G -L -N -O -S -z -n -o -v -R"):gmatch("%S+") do
  UNARY[o] = true
end
local BIN = {}
for o in ("= == != < > -eq -ne -lt -le -gt -ge -ef -nt -ot"):gmatch("%S+") do
  BIN[o] = true
end
local function tnum(S, name, s)
  local v = match(s, "^%s*([-+]?%d+)%s*$")
  -- (a number past 64 bits is read as a float: no integer either)
  local n = v and tonumber(v)
  if n and math.type(n) ~= "integer" then
    n = nil
  end
  if not n then
    error({k = "test", m = name .. ": " .. s .. ": integer expected"}, 0)
  end
  return n
end
local function tbin(S, name, op, x, y)
  if op == "=" or op == "==" then
    return x == y
  elseif op == "!=" then
    return x ~= y
  elseif op == "<" then
    if S.opts.posix then
      return X.collate(S, x, y) < 0
    end
    return x < y
  elseif op == ">" then
    if S.opts.posix then
      return X.collate(S, x, y) > 0
    end
    return x > y
  end
  if op == "-eq" or op == "-ne" or op == "-lt" or op == "-le" or op == "-gt" or op == "-ge" then
    local a, b = tnum(S, name, x), tnum(S, name, y)
    if op == "-eq" then
      return a == b
    elseif op == "-ne" then
      return a ~= b
    elseif op == "-lt" then
      return a < b
    elseif op == "-le" then
      return a <= b
    elseif op == "-gt" then
      return a > b
    else
      return a >= b
    end
  end
  return X.test2(S, op, x, y)
end
local function tun(S, op, x, name)
  -- (test: a -v operand's subscript is expanded once; not in [[ ]])
  local ok, r = pcall(X.test1, S, op, x, true)
  if not ok then
    if type(r) == "table" and r.k == "cond2" then
      error({k = "test", m = (r.cmd and r.m) and (name .. ": " .. r.m) or r.m}, 0)
    end
    error(r, 0)
  end
  return r
end
local TEST
local function texpr(S, name, t)
  local p = 1
  local orx
  local function prim()
    local x = t[p]
    if x == nil then
      error({k = "test", m = name .. ": argument expected"}, 0)
    end
    if x == "!" then
      p = p + 1
      return not prim()
    end
    if x == "(" then
      p = p + 1
      do
        local j = p
        while t[j] and t[j] ~= ")" do
          j = j + 1
        end
        if t[j] and j - p >= 1 and j - p <= 3 then
          local r = TEST(S, name, table.move(t, p, j - 1, 1, {}))
          p = j + 1
          return r
        end
      end
      local r = orx()
      if t[p] ~= ")" then
        error({k = "test", m = name .. ": `)' expected" .. (t[p] and ", found " .. t[p] or "")}, 0)
      end
      p = p + 1
      return r
    end
    if t[p + 1] and BIN[t[p + 1]] and t[p + 2] ~= nil then
      local r = tbin(S, name, t[p + 1], x, t[p + 2])
      p = p + 3
      return r
    end
    if UNARY[x] and t[p + 1] ~= nil then
      p = p + 2
      return tun(S, x, t[p - 1], name)
    end
    p = p + 1
    return x ~= ""
  end
  local function andx()
    local r = prim()
    while t[p] == "-a" do
      p = p + 1
      local r2 = prim()
      r = r and r2
    end
    return r
  end
  function orx()
    local r = andx()
    while t[p] == "-o" do
      p = p + 1
      local r2 = andx()
      r = r or r2
    end
    return r
  end
  local r = orx()
  if t[p] ~= nil then
    error({k = "test", m = name .. (UNARY[t[p]] and ": syntax error: `" .. t[p] .. "' unexpected" or ": too many arguments")}, 0)
  end
  return r
end
local function test(S, name, t)
  TEST = test
  local n = #t
  local function go()
    if n == 0 then
      return false
    end
    if n == 1 then
      return t[1] ~= ""
    end
    if n == 2 then
      if t[1] == "!" then
        return t[2] == ""
      end
      if UNARY[t[1]] then
        return tun(S, t[1], t[2], name)
      end
      error({k = "test", m = name .. ": " .. t[1] .. ": unary operator expected"}, 0)
    end
    if n == 3 then
      if BIN[t[2]] then
        return tbin(S, name, t[2], t[1], t[3])
      end
      if t[2] == "-a" then
        return t[1] ~= "" and t[3] ~= ""
      end
      if t[2] == "-o" then
        return t[1] ~= "" or t[3] ~= ""
      end
      if t[1] == "!" then
        local u = {t[2], t[3]}
        return not test(S, name, u)
      end
      if t[1] == "(" and t[3] == ")" then
        return t[2] ~= ""
      end
      error({k = "test", m = name .. ": " .. t[2] .. ": binary operator expected"}, 0)
    end
    if n == 4 then
      if t[1] == "!" then
        return not test(S, name, {t[2], t[3], t[4]})
      end
      if t[1] == "(" and t[4] == ")" then
        return test(S, name, {t[2], t[3]})
      end
    end
    return texpr(S, name, t)
  end
  return go()
end
BB.test = function(S, a)
  local t = table.move(a, 2, #a, 1, {})
  local ok, r = pcall(test, S, "test", t)
  if not ok then
    if type(r) == "table" and r.k == "test" then
      if r.m then
        say(S, r.m)
      end
      return 2
    end
    error(r, 0)
  end
  return r and 0 or 1
end
BB["["] = function(S, a)
  if a[#a] ~= "]" then
    say(S, "[: missing `]'")
    return 2
  end
  local t = table.move(a, 2, #a - 1, 1, {})
  local ok, r = pcall(test, S, "[", t)
  if not ok then
    if type(r) == "table" and r.k == "test" then
      if r.m then
        say(S, r.m)
      end
      return 2
    end
    error(r, 0)
  end
  return r and 0 or 1
end
