-- SPDX-License-Identifier: MIT
-- pure/darith.lua: the operators on numbers and values of dialectsh script (spec/10 "Numbers", "Operators"): + - * /,
-- %, div, floorDiv and mod, comparison, ==, === and when, 'in'. A part of lib/rt/dshcore.lua, which loads it at once,
-- where this code was (part("darith", I)), at both levels; I holds the locals of dshcore.lua it uses. Returns uparts,
-- eq and mixed, which the rest of dshcore.lua uses too.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable = type, select, tostring, getmetatable, setmetatable
local rawequal, rawget, concat, mtype, fmt = rawequal, rawget, table.concat, math.type, string.format
local memory, spec, D, NT, OBJ, BOX, LIST, MAP, RANGE = I.memory, I.spec, I.D, I.NT, I.OBJ, I.BOX, I.LIST, I.MAP, I.RANGE
local NOKEY, MAXI, MININT, fail, numover, isexact, isint, israt = I.NOKEY, I.MAXI, I.MININT, I.fail, I.numover, I.isexact, I.isint, I.israt
local isnum, islist, ismap, kind, numstr, str, keyof, twin = I.isnum, I.islist, I.ismap, I.kind, I.numstr, I.str, I.keyof, I.twin
local num, parts, pack, ratio, gcd, asdouble, ncmp, addp, mulp = I.num, I.parts, I.pack, I.ratio, I.gcd, I.asdouble, I.ncmp, I.addp, I.mulp
local umul, rb, rsteps, cfind, newlist, newmap, put = I.umul, I.rb, I.rsteps, I.cfind, I.newlist, I.newmap, I.put
local big, bcmp, bdiv, bdivw, bint, bmul, bsub, btrim = I.big, I.bcmp, I.bdiv, I.bdivw, I.bint, I.bmul, I.bsub, I.btrim
-- arithmetic: Ints in 64 bits on the fast path; rationals exact; an overflow an error (numover); a Double only beside a
-- Double or an integer
local exact = isexact
-- a * b, or a / b when inv, of two exact numbers, one of them a Rational: nil when the result does not fit. -2^63 has
-- no
-- fraction form, so it goes in halved (-2^62) and the result is doubled (or halved, as the divisor): a result that fits
-- comes through the halved step too (its denominator is even where -2^63 cancels, so the step's fits)
local function mulx(a, b, inv)
  if not inv and mtype(a) == "integer" and mtype(b) == "integer" then
    local r = a * b
    if a == 0 or (r // a == b and (a ~= -1 or b ~= MININT)) then return r end
    return nil
  end
  if a == MININT then
    local r = mulx(-(1 << 62), b, inv)
    return r and mulx(r, 2)
  end
  if b == MININT then
    local r = mulx(a, -(1 << 62), inv)
    return r and (inv and mulx(r, 2, true) or mulx(r, 2))
  end
  local na, pa, qa = parts(a)
  local nb, pb, qb = parts(b)
  if inv then pb, qb = qb, pb end
  return mulp(na, pa, qa, nb, pb, qb)
end
-- parts for the wide paths: -2^63's magnitude as the word itself, which big() reads unsigned
local function uparts(x)
  if x == MININT then return true, MININT, 1 end
  return parts(x)
end
-- text + a value: the text, then the value's text, as a template shows it (a fraction with no decimal form is refused)
function NT.join(a, b)
  if b == nil then
    fail("'+' joins text with null; to show the word null write s + x.toString(), if nothing is meant s + (x ?: \"\")")
  end
  local sa, sb = str(a), M.shown(b)
  if memory and #sa + #sb > 1048576 then memory(#sa + #sb) end
  return sa .. sb
end
-- the advice of D.add for text that reads as a number: the conversion that takes this text, and a join that shows
-- this number (a template refuses a fraction with no decimal form)
-- (the conversion of text s that reads as the number v)
function NT.textnum(s, v)
  return not isint(v) and "s.toRational()" or s:find("^[+-]?%d+$") and "s.toInt()"
    or s:find("^%s*[+-]?%d+%s*$") and "s.trim().toInt()" or "s.toRational()"
end
-- (v nil: text too large or small to read exactly, whose sum is a Double's; a fraction has none)
function NT.plusway(a, b, v)
  return (v ~= nil and "for the sum, if it fits, write " .. NT.textnum(a, v) .. " + n; " or a:find("/", 1, true) and ""
      or "for an approximate sum write s.toDouble() + n; ")
    .. "to join write " .. (M.finite(b) and "\"$s$n\" or " or "") .. "s + n.toString()"
end
function D.add(a, b)
  if mtype(a) == "integer" and mtype(b) == "integer" then
    local r = a + b
    if (a ~ r) & (b ~ r) >= 0 then return r end
    return numover("+", a, b)
  end
  -- two strings join (NT.join without its checks, which pass)
  if type(a) == "string" and type(b) == "string" then
    if memory and #a + #b > 1048576 then memory(#a + #b) end
    return a .. b
  end
  if isnum(a) and isnum(b) then
    if exact(a) and exact(b) then
      local na, pa, qa = parts(a)
      local nb, pb, qb = parts(b)
      return addp(na, pa, qa, nb, pb, qb) or numover("+", a, b)
    end
    return asdouble(a, "+") + asdouble(b, "+")
  end
  local ta, tb = type(a), type(b)
  if ta == "table" then
    local s = OBJ[getmetatable(a)]
    if s and s.add then return s.add(a, b) end
  end
  if tb == "string" and ta ~= "string" and not islist(a) then
    -- Kotlin's rule (a list on the left appends it): text joins only with a string on the left
    fail("'+' cannot join " .. kind(a) .. " and a string; "
      .. (a == nil and "to show the word null write x.toString() + s, if nothing is meant (x ?: \"\") + s"
        or "to join in this order write x.toString() + s" .. (M.finite(a) and " or \"$x$s\"" or "")
          .. (function()
            if not isnum(a) then return "" end
            local v, big = M.parse(b)
            if v ~= nil then return "; for the sum, if it fits, write x + " .. NT.textnum(b, v) end
            if big and not b:find("/", 1, true) then
              return "; for an approximate sum write x + s.toDouble()"
            end
            return ""
          end)()))
  end
  if ta == "string" then
    -- text that reads as a number, plus a number: a command's "8" + 1 would be "81" quietly; a string literal too
    -- ("10" + 5), so that naming the text changes nothing
    local v, big
    if isnum(b) then v, big = M.parse(a) end
    if v ~= nil or big then
      local t = #a > 40 and a:sub(1, 37) .. "..." or a
      -- (a fraction with no decimal form is not joined either: NT.join refuses it)
      fail("'+' "
        .. (M.finite(b) and "joins the text \"" .. t .. "\" with " .. str(b) .. ", giving \"" .. t .. str(b) .. "\"; "
          or "between the text \"" .. t .. "\" and " .. str(b) .. ", a fraction with no decimal form: ")
        .. NT.plusway(a, b, v))
    end
    return NT.join(a, b)
  end
  if islist(a) then
    local o = newlist(a.n)
    for i = 1, a.n do o[i] = a[i] end
    if islist(b) then
      for i = 1, b.n do o[o.n + i] = b[i] end
      o.n = o.n + b.n
    else
      o.n = o.n + 1
      o[o.n] = b
    end
    return o
  end
  if ismap(a) and ismap(b) then
    local o = newmap()
    for _, k in ipairs(a.k) do put(o, k, a.v[k]) end
    for _, k in ipairs(b.k) do put(o, k, b.v[k]) end
    return o
  end
  fail("'+' cannot join " .. kind(a) .. " and " .. kind(b)
    .. ((a == nil or b == nil) and "; a missing map key reads null: m[k] = (m[k] ?: 0) + 1, or m.getOrDefault(k, 0)"
      or ""))
end
function D.sub(a, b)
  if mtype(a) == "integer" and mtype(b) == "integer" then
    local r = a - b
    if (a ~ b) & (a ~ r) >= 0 then return r end
    return numover("-", a, b)
  end
  -- a registered type's own '-' (a DateTime: dt - seconds, dt - dt2)
  if type(a) == "table" then
    local s = OBJ[getmetatable(a)]
    if s and s.sub then return s.sub(a, b) end
  end
  num(a, "-")
  num(b, "-")
  if exact(a) and exact(b) then
    local na, pa, qa = parts(a)
    local nb, pb, qb = parts(b)
    return addp(na, pa, qa, not nb, pb, qb) or numover("-", a, b)
  end
  return asdouble(a, "-") - asdouble(b, "-")
end
function D.mul(a, b)
  if mtype(a) == "integer" and mtype(b) == "integer" then
    local r = a * b
    -- r // a is exact when nothing wrapped; -1 * -2^63 wraps to itself, and so does that test
    if a == 0 or (r // a == b and (a ~= -1 or b ~= MININT)) then return r end
    return numover("*", a, b)
  end
  num(a, "*")
  num(b, "*")
  if exact(a) and exact(b) then return mulx(a, b) or numover("*", a, b) end
  return asdouble(a, "*") * asdouble(b, "*")
end
-- '/' is exact: 7 / 2 is 7/2, 6 / 3 is 2 (floorDiv for Kotlin's integer division)
function D.div(a, b)
  if type(a) == "table" then
    local s = OBJ[getmetatable(a)]
    if s and s.div then return s.div(a, b) end
  end
  if type(a) == "string" and type(b) == "string" then
    fail("'/' on two strings; paths join as File(\"" .. a .. "\") / \"" .. b .. "\"")
  end
  num(a, "/")
  num(b, "/")
  if exact(a) and exact(b) then
    if b == 0 then fail("division by zero") end
    if mtype(a) == "integer" and mtype(b) == "integer" then
      if a % b == 0 then
        if b == -1 and a == MININT then return numover("/", a, b) end
        return a // b
      end
      -- -2^63 has no magnitude: halved with the other while both are even; an odd partner leaves 2^63 in the result
      while a == MININT or b == MININT do
        if (a | b) & 1 == 1 then return numover("/", a, b, true) end
        a, b = a // 2, b // 2
      end
      return ratio((a < 0) ~= (b < 0), a < 0 and -a or a, b < 0 and -b or b)
    end
    return mulx(a, b, true) or numover("/", a, b)
  end
  return asdouble(a, "/") / asdouble(b, "/")
end
-- '%' is Kotlin's rem, on integers (and Doubles); x.mod(y) and x.floorDiv(y) are floored and take rationals too
-- a fraction is an error also beside a Double: the rule for '%' comes before the Double's (1.5 % 1.0 as 1.5 % 1)
function D.mod(a, b)
  -- two Ints, b not 0: the integer case first, as D.modk
  if mtype(a) == "integer" and mtype(b) == "integer" and b ~= 0 then return math.fmod(a, b) end
  num(a, "%")
  num(b, "%")
  if exact(a) and exact(b) or israt(a) or israt(b) then
    if not (isint(a) and isint(b)) then
      fail("'%' takes integers (it is Kotlin's rem), not " .. numstr(israt(a) and a or b)
        .. "; '/' is exact in dialectsh script: if that came from a division, write a.floorDiv(b) there; for the floored remainder of a fraction, a.mod(b)")
    end
    if b == 0 then fail("division by zero") end
    return math.fmod(a, b)
  end
  return math.fmod(asdouble(a, "%"), asdouble(b, "%"))
end
local function floorof(x)
  if mtype(x) == "float" then return math.floor(x) end
  if mtype(x) == "integer" then return x end
  local neg, p, q = parts(x)
  if neg then return -((p - 1) // q + 1) end
  return p // q
end
M.floorof = floorof
function D.floordiv(a, b)
  num(a, "floorDiv")
  num(b, "floorDiv")
  if isint(a) and isint(b) then
    if b == 0 then fail("division by zero") end
    if b == -1 and a == MININT then numover("floorDiv", a, b) end
    return a // b
  end
  if not (exact(a) and exact(b)) then
    -- beside a Double: still an Int, in range
    local r = math.floor(asdouble(a) / asdouble(b))
    if mtype(r) ~= "integer" then numover("floorDiv", 0) end
    return r
  end
  if b == 0 then fail("division by zero") end
  local r = a ~= MININT and b ~= MININT and mulx(a, b, true)
  if r then return floorof(r) end
  -- a / b does not fit, its floor may: (pa qb) // (qa pb) in wide numbers (-2^63 as its magnitude: big() reads the
  -- word unsigned)
  local na, pa, qa = uparts(a)
  local nb, pb, qb = uparts(b)
  local Q, Rm = bdivw(bmul(big(pa), big(qb)), bmul(big(qa), big(pb)))
  local v = bint(Q)
  if na ~= nb then
    if not v then
      if bcmp(Q, big(MININT)) == 0 and #btrim(Rm) == 1 and Rm[1] == 0 then return MININT end
      numover("floorDiv", 0)
    end
    -- -(2^63 - 1) - 1 is -2^63 (the wrap of the last step is that value)
    if not (#Rm == 1 and Rm[1] == 0) then v = v + 1 end
    return -v
  end
  if not v then numover("floorDiv", 0) end
  return v
end
-- a div b: integer division toward zero, as Kotlin's Int / Int, Groovy's intdiv and sh's $(( ))
function D.idiv(a, b)
  num(a, "div")
  num(b, "div")
  if not (isint(a) and isint(b)) then
    fail("div takes integers, not " .. numstr(isint(a) and b or a)
      .. "; for the exact quotient write a / b, rounded down a.floorDiv(b), or round first: x.roundToInt()")
  end
  if b == 0 then fail("division by zero") end
  if b == -1 and a == MININT then numover("div", a, b) end
  local r = a // b
  if r < 0 and r * b ~= a then r = r + 1 end
  return r
end
function D.fmod(a, b)
  num(a, "mod")
  num(b, "mod")
  if isint(a) and isint(b) then
    if b == 0 then fail("division by zero") end
    return a % b
  end
  if not (exact(a) and exact(b)) then return asdouble(a, "mod") % asdouble(b, "mod") end
  if b == 0 then fail("division by zero") end
  if a == 0 then return 0 end
  local na, pa, qa = uparts(a)
  local nb, pb, qb = uparts(b)
  -- over the denominator ua*qb: x = pa*ub, y = pb*ua; Kotlin's mod has the sign of b. The remainder is prime to ua
  -- (it is -pa*ub mod ua), so gcd(R, ua*qb) = gcd(R, qb), which fits 64 bits
  local g = gcd(qa, qb)
  local ua, ub = qa // g, qb // g
  local x, y, h, R
  if a ~= MININT and b ~= MININT then x, y = umul(pa, ub), umul(pb, ua) end
  if x and y then
    R = x % y
    if R ~= 0 and na ~= nb then R = y - R end
    if R == 0 then return 0 end
    h = gcd(R, qb)
    R = R // h
  else
    local X, Y = bmul(big(pa), big(ub)), bmul(big(pb), big(ua))
    local _, Rm = bdivw(X, Y)
    if #btrim(Rm) == 1 and Rm[1] == 0 then return 0 end
    if na ~= nb then Rm = bsub(Y, Rm) end
    local _, rr = bdiv(Rm, qb)
    h = gcd(rr, qb)
    R = bint((bdiv(Rm, h)))
  end
  local q = umul(ua, qb // h)
  local v = R and q and R <= MAXI and ratio(nb, R, q)
  if not v then numover("mod", a, b) end
  return v
end
-- with a positive integer literal k (the compiler's fast path): the integer case first
function D.addk(a, k)
  if mtype(a) == "integer" then
    local r = a + k
    if r > a then return r end
  end
  return D.add(a, k)
end
function D.subk(a, k)
  if mtype(a) == "integer" then
    local r = a - k
    if r < a then return r end
  end
  return D.sub(a, k)
end
function D.modk(a, k)
  if mtype(a) == "integer" then return math.fmod(a, k) end
  return D.mod(a, k)
end
D.mtype = mtype
function D.Q(p, q, neg) return ratio(neg == true, p, q) end
-- a fraction literal, made once per chunk (the compiler's exactnum)
function D.neg(a)
  num(a, "-")
  if mtype(a) == "integer" then
    if a == MININT then numover("-", a) end
    return -a
  end
  if type(a) == "table" then return pack(not a[1], a[2], a[3]) end
  return -a
end
function D.cmp(op, a, b)
  -- two Ints: Lua's comparison, as ncmp
  if mtype(a) == "integer" and mtype(b) == "integer" then
    if op == "<" then
      return a < b
    elseif op == ">" then
      return a > b
    elseif op == "<=" then
      return a <= b
    else
      return a >= b
    end
  end
  local ta, tb = type(a), type(b)
  if (ta == "number" or getmetatable(a) == BOX) and (tb == "number" or getmetatable(b) == BOX) then
    local c = ncmp(a, b)
    if c == nil then return false end
    if op == "<" then
      return c < 0
    elseif op == ">" then
      return c > 0
    elseif op == "<=" then
      return c <= 0
    else
      return c >= 0
    end
  end
  -- a registered type's own order (a DateTime: by the instant): s.cmp(a, b, op) -> -1, 0, 1
  if ta == "table" then
    local s = OBJ[getmetatable(a)]
    if s and s.cmp then
      local c = s.cmp(a, b, op)
      if op == "<" then
        return c < 0
      elseif op == ">" then
        return c > 0
      elseif op == "<=" then
        return c <= 0
      else
        return c >= 0
      end
    end
  end
  if not (ta == "string" and tb == "string") then
    fail("'" .. op .. "' compares two numbers or two strings, not " .. kind(a) .. " and " .. kind(b))
  end
  if op == "<" then
    return a < b
  elseif op == ">" then
    return a > b
  elseif op == "<=" then
    return a <= b
  else
    return a >= b
  end
end
local function eq(a, b)
  if rawequal(a, b) and mtype(a) == mtype(b) then return true end
  -- (Lua's raw == takes 1 and 1.0 as equal)
  local ta, tb = type(a), type(b)
  if ta ~= tb then
    if (mtype(a) == "float" and getmetatable(b) == BOX) or (mtype(b) == "float" and getmetatable(a) == BOX) then
      return ncmp(a, b) == 0
    end
    return false
  end
  if ta == "number" and (mtype(a) == "float" or mtype(b) == "float") then return ncmp(a, b) == 0 end
  if ta ~= "table" then return a == b end
  local ma, mb = getmetatable(a), getmetatable(b)
  if ma ~= mb then return false end
  if ma == LIST then
    if a.n ~= b.n then return false end
    for i = 1, a.n do
      if not eq(a[i], b[i]) then return false end
    end
    return true
  end
  if ma == MAP then
    if a.cid ~= b.cid or #a.k ~= #b.k then return false end
    for _, k in ipairs(a.k) do
      if b.i[k] == nil or not eq(a.v[k], b.v[k]) then return false end
    end
    return true
  end
  if ma == RANGE then return a.a == b.a and a.b == b.b and a.incl == b.incl and (a.s or 1) == (b.s or 1) end
  local s = ma ~= nil and OBJ[ma]
  if s and s.eq then return s.eq(a, b) end
  return a == b
end
-- text against a number is false, as Kotlin's equals; but where the text reads as that number ("0" == 0: a CSV cell,
-- a command's output) a numeric reading would answer true, so dsh refuses rather than answer false quietly (Kotlin
-- refuses the comparison at compile time). Only at the top: [1] == ["1"] stays false. -> false, or raises
-- strict (==, !=, when): text that reads as a number against any number
-- is refused, equal or not, so the mistake shows on the common path; other text is unequal quietly ("auto" == 4);
-- 'in' and indexOf refuse only where the two read the same
local function mixed(a, b, how, strict)
  local s, n = a, b
  if type(s) ~= "string" then s, n = b, a end
  if type(s) ~= "string" or not isnum(n) then return false end
  local t = #s > 40 and s:sub(1, 37) .. "..." or s
  local v, big = M.parse(s)
  if strict and (v ~= nil or big) then
    fail((how or "'=='") .. " compares the text \"" .. t .. "\" with the number " .. str(n)
      .. ", which are never equal in dialectsh script (text is not read as a number): "
      .. (v ~= nil and "for the number write s.toInt() or s.toRational(), "
        or not s:find("/", 1, true) and "for the number write s.toDouble() (approximate), " or "")
      .. "for the text n.toString()")
  end
  if v == nil or not eq(v, n) then return false end
  fail((how or "'=='") .. " compares the text \"" .. t .. "\" with the number " .. str(n)
    .. ", which differ in dialectsh script (text is not read as a number); for the number write s.toInt() or s.toRational(), for the text s == \""
    .. t .. "\"")
end
-- the compiler's fast path, when a raw == said no
function D.eqs(a, b, how) return mixed(a, b, how, true) end
M.eqv = eq
function D.eq(a, b, how)
  if eq(a, b) then return true end
  if type(a) == "string" or type(b) == "string" then mixed(a, b, how, true) end
  return false
end
-- a when (s) branch: equality, and a regex branch matches the whole subject (Groovy's switch, sh's case; spec/10 when)
function D.weq(a, b, how)
  if eq(a, b) then return true end
  if type(b) ~= "string" and kind(b) == "a regex" then
    if a == nil then return false end
    if type(a) ~= "string" then
      fail((how or "a when branch") .. " is a regex, which matches text, but the subject is " .. kind(a)
        .. "; write when (x.toString())")
    end
    return D.m(b, "matches", a) == true
  end
  if type(a) == "string" or type(b) == "string" then mixed(a, b, how, true) end
  return false
end
function D.eqn(a, n, how)
  if a == n and mtype(a) == mtype(n) then return true end
  if type(a) == "string" then mixed(a, n, how, true) end
  return eq(a, n)
end
D.ltype = type
function D.itarg(...)
  if select("#", ...) == 0 then
    fail(
      "this lambda uses it, but was called with no argument (a function's f(), getOrPut, ifEmpty … pass none), so it would be null; to use an outer lambda's it, name that parameter (forEach { x -> … x … }); to pass null, call f(null); or give the lambda a parameter { x -> … }"
    )
  end
  return (...)
end
function D.has(c, x, what)
  -- what: the name for a mixed-kinds error (distinct() asks too)
  local m = getmetatable(c)
  -- an Int or a string: eq is Lua's == here (a Double element compares exactly with an Int, as ncmp; a table never
  -- equals
  -- them), so one plain pass; the text check below runs only where it can raise
  if m == LIST and (type(x) == "string" or isint(x)) then
    local n = c.n
    for i = 1, n do
      if c[i] == x then return true end
    end
    if type(x) == "string" then
      if M.parse(x) == nil then return false end
      for i = 1, n do mixed(c[i], x, what or "'in'") end
      return false
    end
    for i = 1, n do
      if type(c[i]) == "string" then mixed(c[i], x, what or "'in'") end
    end
    return false
  end
  if m == LIST then
    for i = 1, c.n do
      if eq(c[i], x) then return true end
    end
    if type(x) == "string" or isnum(x) then
      for i = 1, c.n do mixed(c[i], x, what or "'in'") end
    end
    return false
  end
  if m == MAP then
    if type(x) ~= "string" and mtype(x) ~= "integer" then
      x = keyof(x, "has")
    elseif c.fold and type(x) == "string" then
      x = x:lower()
    end
    if x ~= NOKEY then twin(c, x) end
    return c.i[x] ~= nil
  end
  if m == RANGE then
    if x == nil then return false end
    -- a range holds integers: text or a fraction in it is an error, not false
    if type(x) == "string" then
      fail("'in' a range: a range holds integers, not a string; read the number first: x.toInt()")
    end
    if not isnum(x) then return false end
    local w = x
    if mtype(x) == "float" and x == math.floor(x) then x = math.tointeger(x) or x end
    if not isint(x) then
      fail("'in' a range: " .. str(w)
        .. " is not an integer, and a range holds integers only; compare the bounds (x >= a && x <= b), or round first: x.roundToInt()")
    end
    local a, z, s = rb(c)
    if (s > 0 and (x < a or x > z)) or (s < 0 and (x > a or x < z)) then return false end
    return select(2, rsteps(a, x, s)) == 0
  end
  if type(c) == "string" then
    if type(x) ~= "string" then fail("'in' on a string needs a string") end
    return cfind(c, x) >= 0
  end
  local so = getmetatable(c) ~= nil and spec(c, getmetatable(c))
  if so and so.has then return so.has(c, x) end
  fail("'in' needs a list, map, range or string, not " .. kind(c))
end
return {uparts = uparts, eq = eq, mixed = mixed}
end
