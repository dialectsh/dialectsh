-- SPDX-License-Identifier: MIT
-- rt/bash_acomp.lua - bash arithmetic trees (rt/bash_arith.lua) made into Lua closures, used by X.arith for bash (not
-- zsh). A closure does what aeval in rt/bash.lua does for its node, in the same order; a node it has no closure of its
-- own for (an element, $?, a character) is left to aeval. Values in bash arithmetic are integers.
local find, tonumber, tointeger, type = string.find, tonumber, math.tointeger, type
return function(H)
  local aeval, avalue, binop, aset, aint = H.aeval, H.avalue, H.binop, H.aset, H.aint
  local compile
  -- a plain variable: its value when it is a plain decimal (avalue's first answer), else avalue's
  local function rdvar(e)
    local n = e.n
    return function(S, x)
      local r = S.vars[n]
      if r and not r.n and not r.a and not r.A then
        local v = r.v
        if type(v) == "string" then
          if #v <= 18 and find(v, "^%-?[1-9]%d*$") then return tointeger(tonumber(v)) end
          if v == "0" then return 0 end
        end
      end
      return avalue(S, e, x)
    end
  end
  local function tree(e) return function(S, x) return aeval(S, e, x) end end
  -- + - * and the comparisons give what binop gives for any operands; the rest go through binop
  local BIN = {
    ["+"] = function(l, r) return function(S, x) return l(S, x) + r(S, x) end end,
    ["-"] = function(l, r) return function(S, x) return l(S, x) - r(S, x) end end,
    ["*"] = function(l, r) return function(S, x) return l(S, x) * r(S, x) end end,
    ["<"] = function(l, r) return function(S, x) return l(S, x) < r(S, x) and 1 or 0 end end,
    [">"] = function(l, r) return function(S, x) return l(S, x) > r(S, x) and 1 or 0 end end,
    ["<="] = function(l, r) return function(S, x) return l(S, x) <= r(S, x) and 1 or 0 end end,
    [">="] = function(l, r) return function(S, x) return l(S, x) >= r(S, x) and 1 or 0 end end,
    ["=="] = function(l, r) return function(S, x) return l(S, x) == r(S, x) and 1 or 0 end end,
    ["!="] = function(l, r) return function(S, x) return l(S, x) ~= r(S, x) and 1 or 0 end end,
  }
  local C = {}
  function C.num(e) local v = e.v return function() return v end end
  function C.var(e) if e.ix == nil then return rdvar(e) end return tree(e) end
  function C.bin(e)
    local l, r, op, et = compile(e.l), compile(e.r), e.op, e.et
    local b = BIN[op]
    if b then return b(l, r) end
    return function(S, x) return binop(S, x, op, l(S, x), r(S, x), et) end
  end
  function C.un(e)
    local c, op = compile(e.e), e.op
    if op == "-" then return function(S, x) return -c(S, x) end end
    if op == "+" then return c end
    if op == "!" then return function(S, x) return c(S, x) == 0 and 1 or 0 end end
    return function(S, x) return ~aint(c(S, x)) end
  end
  C["&&"] = function(e)
    local l, r = compile(e.l), compile(e.r)
    return function(S, x) if l(S, x) == 0 then return 0 end return r(S, x) ~= 0 and 1 or 0 end
  end
  C["||"] = function(e)
    local l, r = compile(e.l), compile(e.r)
    return function(S, x) if l(S, x) ~= 0 then return 1 end return r(S, x) ~= 0 and 1 or 0 end
  end
  C["?"] = function(e)
    local c, a, b = compile(e.c), compile(e.a), compile(e.b)
    return function(S, x) if c(S, x) ~= 0 then return a(S, x) end return b(S, x) end
  end
  C[","] = function(e)
    local l, r = compile(e.l), compile(e.r)
    return function(S, x) l(S, x) return r(S, x) end
  end
  -- assignments to a plain variable (its key is none); one to an element is aeval's
  function C.asg(e)
    local l = e.l
    if l.ix ~= nil then return tree(e) end
    local r, op, et, get = compile(e.r), e.op, e.et, rdvar(l)
    if op == true then return function(S, x) return aset(S, l, r(S, x), nil, true) end end
    return function(S, x)
      local old = get(S, x)
      return aset(S, l, binop(S, x, op, old, r(S, x), et), nil)
    end
  end
  function C.pre(e)
    local l = e.l
    if l.ix ~= nil then return tree(e) end
    local get, d = rdvar(l), e.op == "++" and 1 or -1
    return function(S, x) return aset(S, l, get(S, x) + d, nil) end
  end
  function C.post(e)
    local l = e.l
    if l.ix ~= nil then return tree(e) end
    local get, d = rdvar(l), e.op == "++" and 1 or -1
    return function(S, x) local v = get(S, x) aset(S, l, v + d, nil) return v end
  end
  function compile(e)
    local c = C[e.k]
    if c then return c(e) end
    return tree(e)
  end
  return compile
end
