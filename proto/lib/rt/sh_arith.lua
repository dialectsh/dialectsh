-- SPDX-License-Identifier: MIT
local R = R
local trim = R.need("trim").both
local M = {}
local acache, acount = {}, 0
local evaluate
local function acompile(src)
  local i = 1
  local function ws() i = src:find("[^ \t\n]", i) or #src + 1 end
  local function peek(s)
    ws()
    return src:sub(i, i + #s - 1) == s
  end
  local expr
  local function fail(m) error({k = "arith", m = m}, 0) end
  local function num(S, v, d)
    if v == nil or v == "" then return 0 end
    if type(v) == "number" then return v end
    -- Loop counters normally contain positive decimal text. Skip whitespace,
    -- sign and radix handling only when there cannot be a leading zero.
    if v == "0" then return 0 end
    if v:match("^[1-9]%d*$") then return tonumber(v, 10) end
    local x = trim(tostring(v))
    local sg = 1
    local y = x:match("^%-(.*)")
    if y then
      sg = -1
      x = y
    else
      y = x:match("^%+(.*)")
      if y then x = y end
    end
    if x:match("^0%d+$") and x:find("[89]") then fail("invalid number: " .. v) end
    if x:match("^0[xX]%x+$") then
      return sg * math.tointeger(tonumber(x))
    elseif x:match("^0[0-7]*$") then
      return sg * (tonumber(x, 8) or 0)
    elseif x:match("^%d+$") then
      -- An explicit base keeps conversion in integer arithmetic even beyond INT64_MAX.
      return sg * tonumber(x, 10)
    end
    if d > 20 then fail("variable recursion too deep: " .. v) end
    return evaluate(S, tostring(v), d + 1)
  end
  -- Display attributes affect expansion only. Arithmetic uses the stored
  -- number, so reading a padded integer cannot turn it into an octal literal.
  local function numberof(S, name)
    local x = S.vars[name]
    if x and x.assoc then return x.ivalues and x.ivalues["0"] or x.items["0"] end
    if x and x.ivalue then return x.ivalue end
    return R.get(S, name)
  end
  local function store_number(S, name, value)
    local x = S.vars[name]
    if x and x.assoc then
      R.sharrays.put(S, name, "0", tostring(value))
    else
      R.set(S, name, tostring(value))
    end
  end
  local function update(name, op, post)
    local step = op == "++" and 1 or -1
    return function(S, d)
      local v = numberof(S, name)
      if v == nil and S.opts.nounset then R.die(S, name .. ": parameter not set", 2) end
      local old = num(S, v, d)
      store_number(S, name, old + step)
      return post and old or old + step
    end
  end
  local function prim(negated, canassign)
    ws()
    local c = src:sub(i, i)
    if c == "(" then
      i = i + 1
      local e = expr(0)
      ws()
      if src:sub(i, i) ~= ")" then fail() end
      i = i + 1
      return e
    end
    local sign = src:sub(i, i + 1)
    if sign == "++" or sign == "--" then
      local name, after = src:match("^%s*([%a_][%w_]*)()", i + 2)
      if name then
        i = after
        return update(name, sign, false)
      end
    end
    if c == "-" or c == "+" or c == "!" or c == "~" then
      i = i + 1
      local e = prim(c == "-")
      if c == "-" then
        return function(S, d) return -e(S, d) end
      elseif c == "+" then
        return e
      elseif c == "!" then
        return function(S, d) return e(S, d) == 0 and 1 or 0 end
      else
        return function(S, d) return ~e(S, d) end
      end
    end
    if c == "1" and src:sub(i + 1, i + 1) == "#" then
      -- A Korn base-one literal consumes a character, even punctuation.
      -- Validate the character mode at evaluation: compiled expressions
      -- can outlive a change of locale or set -U.
      local char = R.chat(true, src, i + 2)
      i = i + 2 + #char
      return function(S)
        if S.dialect ~= "sh" then fail("invalid base") end
        return R.need("sh_typeset").character(S, char) or fail("expected one character after 1#")
      end
    end
    local base, digits, after = src:match("^([1-9]%d*)#([%w@_]+)()", i)
    if base then
      base = tonumber(base)
      if base < 2 or base > 64 then fail() end
      local n = R.basedint(base, digits)
      if not n then fail() end
      i = after
      return function() return n end
    end
    local t = src:match("^%d%w*", i)
    if t then
      i = i + #t
      if not (t:match("^0[xX]%x+$") or t:match("^%d+$")) then fail() end
      local n = num(nil, t)
      -- Decimal literals are positive before unary negation. Clamp a signed overflow
      -- after the 64-bit conversion, leaving masks in variables and other bases alone.
      if not negated and n < 0 and t:match("^[1-9]") then n = math.maxinteger end
      return function() return n end
    end
    t = src:match("^[%a_][%w_]*", i)
    if not t then fail() end
    i = i + #t
    -- In an indexed read a scalar occupies slot zero. Compile the index
    -- here but evaluate it only when the expression actually reads it.
    if peek("[") then
      i = i + 1
      local start = i
      local index = expr(0)
      if not peek("]") then fail() end
      -- A named key is literal for an associative variable. Do not
      -- execute its text as an arithmetic expression with side effects.
      local key = src:sub(start, i - 1)
      i = i + 1
      return function(S, d)
        local x = S.vars[t]
        local k = x and x.assoc and key or index(S, d)
        if type(k) == "number" and k < 0 then fail(t .. ": bad array subscript") end
        local v
        if k == 0 then v = numberof(S, t)
        elseif x and x.items then v = x.ivalues and x.ivalues[k] or x.items[k] end
        if v == nil and S.opts.nounset then R.die(S, t .. "[" .. k .. "]: parameter not set", 2) end
        return num(S, v, d)
      end
    end
    local a3, a2 = src:sub(i, i + 2), src:sub(i, i + 1)
    local op
    if a2 == "++" or a2 == "--" then
      i = i + 2
      return update(t, a2, true)
    end
    if a3 == "<<=" or a3 == ">>=" then
      op = a3
    elseif a2:match("^[%+%-%*/%%&|%^]=$") then
      op = a2
    elseif src:sub(i, i) == "=" and a2 ~= "==" then
      op = "="
    end
    if op then
      if not canassign then fail() end
      i = i + #op
      local base = op == "=" and tonumber(src:match("^%s*[-+]?(%d+)#", i))
      local e = expr(1)
      local o = op:sub(1, -2)
      local f = o ~= "" and R.aop[o]
      return function(S, d)
        local r = e(S, d)
        if f then r = f(num(S, numberof(S, t), d), r) end
        local x = S.vars[t]
        if base and base <= 36 and x and x.ibase == 0 and not x.ro then x.ibase = base end
        store_number(S, t, r)
        return r
      end
    end
    return function(S, d)
      local v = numberof(S, t)
      if v == nil and S.opts.nounset then R.die(S, t .. ": parameter not set", 2) end
      return num(S, v, d)
    end
  end
  local prec = {
    ["||"] = 2, ["&&"] = 3, ["|"] = 4, ["^"] = 5, ["&"] = 6, ["=="] = 7, ["!="] = 7, ["<"] = 8, [">"] = 8, ["<="] = 8,
    [">="] = 8, ["<<"] = 9, [">>"] = 9, ["+"] = 10, ["-"] = 10, ["*"] = 11, ["/"] = 11, ["%"] = 11, ["**"] = 12
  }
  local function op()
    ws()
    local a = src:sub(i, i + 1)
    if prec[a] then return a end
    a = src:sub(i, i)
    if prec[a] then return a end
  end
  function expr(min, conditional)
    -- Assignment binds below ?: and every binary operator. Parentheses and
    -- the middle arm of ?: start a fresh expression.
    local l = prim(false, min <= 1 and not conditional)
    while true do
      local o = op()
      if o and prec[o] >= math.max(min, 2) then
        i = i + #o
        local r = expr(prec[o] + (o == "**" and 0 or 1))
        local a = l
        local f = R.aop[o]
        if o == "&&" then
          l = function(S, d) return a(S, d) ~= 0 and r(S, d) ~= 0 and 1 or 0 end
        elseif o == "||" then
          l = function(S, d) return (a(S, d) ~= 0 or r(S, d) ~= 0) and 1 or 0 end
        else
          l = function(S, d)
            local x = a(S, d)
            return f(x, r(S, d))
          end
        end
      elseif min == 0 and peek(",") then
        i = i + 1
        local first, nextval = l, expr(1)
        l = function(S, d)
          first(S, d)
          return nextval(S, d)
        end
      elseif peek("?") and min <= 1 then
        i = i + 1
        local a = l
        local y = expr(0)
        ws()
        if src:sub(i, i) ~= ":" then fail() end
        i = i + 1
        local z = expr(1, true)
        l = function(S, d)
          if a(S, d) ~= 0 then
            return y(S, d)
          else
            return z(S, d)
          end
        end
      else
        return l
      end
    end
  end
  ws()
  if i > #src then return function() return 0 end end
  local e = expr(0)
  ws()
  if i <= #src then fail() end
  return e
end
local function tdiv(a, b)
  if b == 0 then error({k = "arith", m = "division by zero"}, 0) end
  if b == -1 then return -a end
  local q = a // b
  if q < 0 and q * b ~= a then q = q + 1 end
  return q
end
local function b(x) return x and 1 or 0 end
R.aop = {
  ["+"] = function(a, c) return a + c end,
  ["-"] = function(a, c) return a - c end,
  ["*"] = function(a, c) return a * c end,
  ["**"] = function(a, c)
    if c < 0 then error({k = "arith", m = "exponent less than 0"}, 0) end
    return R.intpow(a, c)
  end,
  ["/"] = tdiv,
  ["%"] = function(a, c) return a - tdiv(a, c) * c end,
  ["<<"] = function(a, c) return a << (c & 63) end,
  [">>"] = function(a, c)
    c = c & 63
    local r = a >> c
    if a < 0 and c > 0 then r = r | ~(-1 >> c) end
    return r
  end,
  ["&"] = function(a, c) return a & c end,
  ["|"] = function(a, c) return a | c end,
  ["^"] = function(a, c) return a ~ c end,
  ["=="] = function(a, c) return b(a == c) end,
  ["!="] = function(a, c) return b(a ~= c) end,
  ["<"] = function(a, c) return b(a < c) end,
  [">"] = function(a, c) return b(a > c) end,
  ["<="] = function(a, c) return b(a <= c) end,
  [">="] = function(a, c) return b(a >= c) end
}
function evaluate(S, src, d)
  local f = acache[src]
  if not f then
    local ok
    ok, f = pcall(acompile, src)
    if not ok then
      R.nomem(f)
      error({k = "arith", syntax = src}, 0)
    end
    if acount >= 4096 then acache, acount = {}, 0 end
    acount = acount + 1
    acache[src] = f
  end
  return f(S, d)
end
function M.arith(S, src, d, soft)
  local ok, r = pcall(evaluate, S, src, d or 0)
  if ok then return r end
  if type(r) == "table" and r.k ~= "arith" then error(r, 0) end
  R.nomem(r)
  local msg = type(r) == "table" and r.m or "invalid expression: " .. src
  if type(r) == "table" and r.syntax then
    msg = "arithmetic syntax error: " .. r.syntax
  else
    msg = "arithmetic: " .. msg
  end
  if soft then return nil, msg end
  R.die(S, msg, 2)
end
return M
