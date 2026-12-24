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
  -- With array_expand_once, test and [ receive an already expanded subscript.
  local expand = S.dialect ~= "bash" or op ~= "-v" or not S.shopt.array_expand_once
  -- (text that names no element, m[it's], m[a]b]: not set, whatever the option)
  if not expand and x:find("[", 1, true) and not (X.refname(x) and X.lvname(S, x)) then return false end
  local ok, r = pcall(X.test1, S, op, x, expand)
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
    -- In a zsh test chain, a quoted value can itself be a bang. A following
    -- comparison or logical separator makes it an operand.
    local nextword = t[p + 1]
    local operand = S.zsh and (not nextword or nextword == "-a" or nextword == "-o" or BIN[nextword])
    if x == "!" and not operand then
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
        local found = t[p] or (name == "[" and "]")
        error({k = "test", m = name .. ": `)' expected" .. (found and ", found " .. found or "")}, 0)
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
    error({k = "test", m = name .. (match(t[p], "^%-") and ": syntax error: `" .. t[p] .. "' unexpected" or ": too many arguments")}, 0)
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
-- the common forms without a copy or a pcall: one word, -n and -z, string equality, and integer comparison of two
-- plain decimal numbers (as tnum reads them); nil for the rest. a[i..j] are the operands
local ICMP = {
  ["-eq"] = function(x, y) return x == y end, ["-ne"] = function(x, y) return x ~= y end,
  ["-lt"] = function(x, y) return x < y end, ["-le"] = function(x, y) return x <= y end,
  ["-gt"] = function(x, y) return x > y end, ["-ge"] = function(x, y) return x >= y end
}
local function plainint(x) return #x <= 18 and match(x, "^%-?%d+$") and tonumber(x) end
local function quick(a, i, j)
  local k = j - i + 1
  if k == 1 then return a[i] ~= "" end
  if k == 2 then
    if a[i] == "-n" then return a[j] ~= "" elseif a[i] == "-z" then return a[j] == "" end
    return nil
  end
  if k ~= 3 then return nil end
  local op, x, y = a[i + 1], a[i], a[j]
  if op == "=" or op == "==" then return x == y elseif op == "!=" then return x ~= y end
  local c = ICMP[op]
  local u, v = c and plainint(x), c and plainint(y)
  if u and v then return c(u, v) end
end
BB.test = function(S, a)
  local q = quick(a, 2, #a)
  if q ~= nil then return q and 0 or 1 end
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
  local q = quick(a, 2, #a - 1)
  if q ~= nil then return q and 0 or 1 end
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

local sub, find, gsub, concat = string.sub, string.find, string.gsub, table.concat
-- the right side of =~: quoted parts match themselves (] and } with no escape: alone they are themselves, bash)
-- (st: whether an unquoted [ has opened a bracket expression, across the pieces)
function X.rpat(S, fr, st)
  -- A lone unquoted fragment needs no escaping. Bracket state matters
  -- only when another fragment follows, including in an enclosing list.
  if not st and #fr == 1 and (fr[1][1] == 1 or fr[1][1] == 2) then
    return fr[1][2]
  end
  local outer = not st
  st = st or {out = {}}
  local o = st.out
  for _, f in ipairs(fr) do
    if f[1] == 6 then X.rpat(S, f[2], st)
    else
      local v = f[1] >= 4 and concat(f[2], f[3] and R.ifs1(S, R.get(S, "IFS")) or " ") or f[2]
      if f[1] == 3 or f[1] == 4 then
        if not (S.shopt and S.shopt.compat31) then
          local escaped = gsub(v, "[%.%[%(%)%*%+%?{|%^%$\\]", "\\%0")
          if st.inb then
            st.pending = st.pending or {}
            st.pending[#o + 1] = escaped
          else
            v = escaped
          end
        end
        if v ~= "" then st.first = false end
      else
        local i, n = 1, #v
        while i <= n do
          local c = sub(v, i, i)
          if not st.inb then
            if c == "\\" then i = i + 1 elseif c == "[" then st.inb, st.first = true, true if sub(v, i + 1, i + 1) == "^" then i = i + 1 end end
          else
            local nx = sub(v, i + 1, i + 1)
            if c == "[" and (nx == ":" or nx == "." or nx == "=") then local e = find(v, nx .. "]", i + 2, true) if e then i = e + 1 end
            elseif c == "]" and not st.first then st.inb, st.pending = false, nil end
            st.first = false
          end
          i = i + 1
        end
      end
      o[#o + 1] = v
    end
  end
  if not outer then return end
  -- Only a complete bracket expression suppresses quoting of metacharacters.
  if st.pending then
    for i, v in pairs(st.pending) do o[i] = v end
  end
  return concat(o)
end

-- Compound conditional commands.
local kstatus = X.kstatus
function X.condcmd(S, f, sl, line, text)
  S.line = sl
  if text and not S.trapping then S.bashcmd = text end
  if text ~= false and S.dbg and X.debug(S) then return end
  S.line = line
  local ic = S.incond S.incond = true
  local ok, r = pcall(f, S)
  -- (its operands read at the line it ends on; what it then says, and its ERR trap, at the line it starts on)
  if sl then S.line = sl end
  -- (PIPESTATUS as the last pipeline left it while the operands are read, bash)
  if ok then X.jumpnow(S) else S.pendjump = nil end
  S.incond = ic
  local last = S.clast
  S.clast = nil
  if ok and (last == 3 or last == 2 and not r) then return kstatus(S, last) end
  if not ok then
    if type(r) == "table" and r.k == "cond2" then if r.m then say(S, (r.cmd and "[[: " or "") .. r.m) end return kstatus(S, 2) end
    if type(r) == "table" and r.k == "cond1" then return kstatus(S, 1) end
    S.pipestatus = nil
    error(r, 0)
  end
  return kstatus(S, r and 0 or 1)
end
