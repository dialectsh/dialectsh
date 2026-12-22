-- SPDX-License-Identifier: MIT
-- pure/dops.lua: more operators of dialectsh script: sets of values under its equality (distinct, minus), ranges and
-- steps, string templates, destructuring, 'is', tables, declared types and CMDT, abs, min, max, pow and ln, assert.
-- A part of lib/rt/dshcore.lua, which loads it at once, where this code was (part("dops", I)); I holds
-- the locals of dshcore.lua it uses. Returns CMDT, which the rest of dshcore.lua uses too.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable = type, select, tostring, getmetatable, setmetatable
local rawequal, rawget, concat, mtype, fmt = rawequal, rawget, table.concat, math.type, string.format
local where, control, spec, D, LM = I.where, I.control, I.spec, I.D, I.LM
local BOX, LIST, MAP, RANGE, THROWN = I.BOX, I.LIST, I.MAP, I.RANGE, I.THROWN
local MININT, fail, numover, isexact, isint, israt, isnum, islist, kind = I.MININT, I.fail, I.numover, I.isexact, I.isint, I.israt, I.isnum, I.islist, I.kind
local numstr, str, fracway, num, ratio, asdouble, todouble, ncmp = I.numstr, I.str, I.fracway, I.num, I.ratio, I.asdouble, I.todouble, I.ncmp
local rb, rsteps, eq, mixed = I.rb, I.rsteps, I.eq, I.mixed
-- a set of values under dsh's equality, for distinct(), distinctBy, minus, removeAll and retainAll:
-- numbers by value whatever their form (1 and 1.0, 0.5 and 1/2), lists and maps by structure. A string, Boolean, null
-- or number has one canonical key; a list, map, range or object goes into a bucket by a structural hash, and eq
-- decides inside the bucket. Text that reads as a number in the set (or a number that a text in it reads as) is refused
-- as D.has refuses it. A Decimal (spec/18 16.9: equal by value whatever the scale) would key by its exact value too
do
  local NILK, floor, tointeger = {}, math.floor, math.tointeger
  -- a finite Double with a fraction part -> the equal exact number, or nil when no exact number equals it
  local function exactof(x)
    local m, k = x < 0 and -x or x, 0
    while m ~= floor(m) do
      if k == 62 then return nil end
      m, k = m * 2, k + 1
    end
    return ratio(x < 0, tointeger(m), 1 << k)
  end
  -- a primitive -> its table ("p": exact keys, text, Booleans, null; "d": Doubles no exact number equals) and key;
  -- nil for NaN, which equals nothing
  local function pkey(x)
    if x == nil then return "p", NILK end
    if mtype(x) ~= "float" then return "p", x end
    if x ~= x then return nil end
    if x == floor(x) then
      if x >= -2.0 ^ 63 and x < 2.0 ^ 63 then return "p", tointeger(x) end
      return "d", x
    end
    if x == math.huge or x == -math.huge then return "d", x end
    local e = exactof(x)
    if e ~= nil then return "p", e end
    return "d", x
  end
  local function isprim(x)
    local t = type(x)
    return (t ~= "table" and t ~= "userdata") or getmetatable(x) == BOX
  end
  local function id(S, k)
    local i = S.ids[k]
    if not i then
      i = S.nid + 1
      S.nid = i
      S.ids[k] = i
    end
    return i
  end
  -- a hash that equal values share (a map's entries in any order)
  local function hash(S, x)
    if isprim(x) then
      local t, k = pkey(x)
      if not t then return 0 end
      return id(S, k)
    end
    local m = getmetatable(x)
    if m == LIST then
      local h = x.n
      for i = 1, x.n do h = h * 31 + hash(S, x[i]) end
      return h
    end
    if m == MAP then
      local h = id(S, x.cid or NILK) * 7 + #x.k
      for _, k in ipairs(x.k) do h = h + ((id(S, k) * 1000003) ~ hash(S, x.v[k])) end
      return h
    end
    if m == RANGE then
      local a, z, s = rb(x)
      return id(S, a) * 961 + id(S, z) * 31 + id(S, s)
    end
    return id(S, m or x)
  end
  -- the number a text reads as -> the first such text in the set (built when a number is first asked about)
  local function texts(S)
    if not S.txt then
      S.txt = {}
      for _, s in ipairs(S.strs) do
        local v = M.parse(s)
        if v ~= nil and S.txt[v] == nil then S.txt[v] = s end
      end
    end
    return S.txt
  end
  function M.newset() return {p = {}, d = {}, c = {}, ids = {}, nid = 0, nums = {}, strs = {}} end
  function M.setadd(S, x)
    if not isprim(x) then
      local h = hash(S, x)
      local b = S.c[h]
      if not b then
        b = {}
        S.c[h] = b
      end
      b[#b + 1] = x
      return
    end
    local t, k = pkey(x)
    if not t or S[t][k] then return end
    S[t][k] = true
    if type(x) == "string" then
      if S.txt then
        local v = M.parse(x)
        if v ~= nil and S.txt[v] == nil then S.txt[v] = x end
      else
        S.strs[#S.strs + 1] = x
      end
    elseif t == "p" and isnum(x) then
      S.nums[k] = x
    end
  end
  -- is x in the set? what: the name for a mixed-kinds error, as D.has
  function M.sethas(S, x, what)
    if not isprim(x) then
      local b = S.c[hash(S, x)]
      if b then
        for i = 1, #b do
          if eq(b[i], x) then return true end
        end
      end
      return false
    end
    local t, k = pkey(x)
    if not t then return false end
    if S[t][k] then return true end
    if type(x) == "string" then
      if next(S.nums) ~= nil then
        local v = M.parse(x)
        local n = v ~= nil and S.nums[v]
        if n then mixed(x, n, what or "'in'") end
      end
    elseif t == "p" and isnum(x) and (S.txt or #S.strs > 0) then
      local s = texts(S)[k]
      if s then mixed(s, x, what or "'in'") end
    end
    return false
  end
end
function D.range(a, b, incl, s)
  if not isint(a) or not isint(b) then
    fail("a range needs two integers, not " .. kind(a) .. " and " .. kind(b) .. fracway(isint(a) and b or a))
  end
  return setmetatable({a = a, b = b, incl = incl, s = s}, RANGE)
end
-- r step k (k > 0), a downTo b
function D.step(r, k)
  if getmetatable(r) ~= RANGE then fail("step follows a range (a..b step k), not " .. kind(r)) end
  if not isint(k) or k <= 0 then fail("step needs a positive integer, not " .. str(k) .. fracway(k)) end
  -- a progression stepped again keeps its own last element, as Kotlin's (0..1 step 2 step 1 is [0])
  local b, incl = r.b, r.incl
  -- (its last by rsteps: hi - a can pass 63 bits; an empty one stays as it is)
  if r.s and r.s ~= 1 and r.s ~= -1 then
    local a, z, s = rb(r)
    local n = rsteps(a, z, s)
    if n then b, incl = a + n * s, true end
  end
  return setmetatable({a = r.a, b = b, incl = incl, s = (r.s or 1) < 0 and -k or k}, RANGE)
end
function D.ri(x)
  if not isint(x) then fail("a range needs two integers, not " .. kind(x) .. fracway(x)) end
  return x
end
-- an end of a loop's inline range
-- the end of a loop's inline a until b: b - 1, or below every Int for b = -2^63 (Lua's for takes a Double limit as it
-- is)
function D.ru(x)
  D.ri(x)
  if x == MININT then return -math.huge end
  return x - 1
end
-- a value in glob("$d/*"): its own characters, literally; null stays null for the template's check
function D.globq(x)
  if x == nil then return nil end
  return (D.cat(x):gsub("[%*%?%[%]\\]", "\\%0"))
end
function D.elv(a, f)
  if a == nil then return f() end
  return a
end
function D.nn(a)
  if a == nil then fail("null where a value is needed (!!)") end
  return a
end
-- a number in text (a template, println): a fraction with no decimal form would show as p/q, which no reader takes for
-- the quotient a script meant; x.toString() shows it on purpose
function M.shown(x)
  if israt(x) and not M.finite(x) then
    fail(numstr(x)
      .. " is a fraction with no decimal form, so it is not put into text quietly ('/' is exact): for integer division write a div b, for a decimal x.decimal(2) or \"%.2f\".format(x), for the fraction itself x.toString()")
  end
  return str(x)
end

-- a template: NAMES holds the source of each hole (empty for literal text), split by \1; a null hole is an error that
-- names it, as '+' refuses null; println(null) and x.toString() still show null
function D.tcat(names, ...)
  local n = select("#", ...)
  local o = {...}
  for i = 1, n do
    local x = o[i]
    -- text as it is, an Int as its digits (numstr's first case); the rest through shown
    if type(x) == "string" then
    elseif mtype(x) == "integer" then
      o[i] = tostring(x)
    elseif x == nil then
      local k = 0
      local nm
      for s in (names .. "\1"):gmatch("([^\1]*)\1") do
        k = k + 1
        if k == i then
          nm = s
          break
        end
      end
      nm = (nm and nm ~= "") and nm or "a value"
      fail("${" .. nm .. "} is null, and a template does not turn null into the text null; if nothing is meant write ${"
        .. nm .. " ?: \"\"}, to show the word ${" .. nm .. ".toString()}")
    else
      o[i] = M.shown(x)
    end
  end
  return concat(o)
end
-- ${m.key} in a template: a key the map does not have is the cause to name, with the keys it has
function D.tget(o, k, nm)
  local v = D.get(o, k)
  if v == nil and getmetatable(o) == MAP and not o.cls and o.i[k] == nil then
    local ks = {}
    for i = 1, math.min(#o.k, 8) do ks[i] = str(o.k[i]) end
    fail("${" .. nm .. "} is null: the map has no key '" .. k .. "' ("
      .. (#o.k == 0 and "it is empty" or "it has " .. concat(ks, ", ") .. (#o.k > 8 and ", …" or ""))
      .. "); if nothing is meant write ${" .. nm .. " ?: \"\"}, to show the word ${" .. nm .. ".toString()}")
  end
  return v
end
-- "$x.w": whether a built-in object x has the member w: "" a property, "()" a method (named as a call), nil none.
-- A registered type answers by its spec: its own member(o, w) where get and m do not tell (env, the lazy prelude
-- objects), else get and m
function M.member(v, w)
  local mt = getmetatable(v)
  if mt == nil or mt == BOX then return nil end
  if mt == RANGE then
    if w == "first" or w == "size" or w == "last" then return "" end
    if LM[w] or w == "contains" or w == "asSequence" then return "()" end
    return nil
  end
  if mt == THROWN then
    if w == "message" then return "" end
    return M.member(v.value, w)
  end
  local s = spec(v, mt)
  if not s then return nil end
  if s.member then return s.member(v, w) end
  if s.get and s.get[w] then return "" end
  if s.m and s.m[w] then return "()" end
  return nil
end
-- "$m.key" in a template: $m, then the text ".key" (Kotlin's rule). When m is a map (a data class value and an Error
-- too) or a list, or a built-in object that has a member key ("$f.name", "$r.status", "$env.HOME", "$math.PI"),
-- ${m.key} was meant: an error that names both forms.
-- Text, numbers and an object without that member keep the rule ("$name.txt", "$f.tmp")
function D.tdot(v, w, nm)
  local mt = getmetatable(v)
  if mt == nil or mt == BOX then return v end
  local call = (mt == MAP or mt == LIST) and "" or M.member(v, w)
  -- a method is named as a call: ${f.size()}
  if call then
    fail("\"$" .. nm .. "." .. w .. "\" shows all of " .. nm .. " (" .. kind(v) .. "), then the text \"." .. w
      .. "\"; for the member write ${" .. nm .. "." .. w .. call .. "}, for the text after the value ${" .. nm .. "}."
      .. w)
  end
  return v
end
function D.cat(...)
  local n = select("#", ...)
  local o = {}
  for i = 1, n do o[i] = M.shown((select(i, ...))) end
  return concat(o)
end
-- val (a, b) = x: a list's first elements, an entry's key and value, a data class value's fields in their order
-- (Kotlin's componentN)
do
  local function parts(n, x, what)
    if islist(x) then
      if x.n < n then fail("cannot take " .. n .. " values from a list of " .. x.n) end
      return table.unpack(x, 1, n)
    end
    if getmetatable(x) == MAP and (x.entry or x.cls) then
      local k = x.k
      if #k < n then
        fail("cannot take " .. n .. " values from " .. kind(x) .. ", which has " .. #k .. (x.entry and "" or " fields"))
      end
      local o = {}
      for i = 1, n do o[i] = x.v[k[i]] end
      return table.unpack(o, 1, n)
    end
    fail(what .. " needs a list, an entry or a data class value, not " .. kind(x)
      .. (getmetatable(x) == MAP and "; a map's keys and values: for ((k, v) in m), or e.key and e.value of an entry"
        or ""))
  end
  function D.unpack(n, x) return parts(n, x, "destructuring") end
  M.parts = parts
end
-- x is T (spec/10 "is"): a built-in kind or a data class's declaration; nullable: T? takes null too
-- e.line on a caught "boom": a thrown value is caught as it is
function M.thrownway(n)
  if n == "kind" or n == "line" or n == "file" or n == "message" then
    return "; if this is a caught value: what a script throws (throw \"x\") is caught as it is, and only an error dialectsh raises is a record with message, file, line and kind (e.message works on a thrown string too)"
  end
  return ""
end
local ISK = {
  String = function(x) return type(x) == "string" end,
  Int = isint,
  Rational = isexact,
  Double = function(x)
    if israt(x) then
      fail(numstr(x)
        .. " is an exact number (a Rational: decimal literals and '/' are exact), not a Double, so 'is Double' would be false; test 'is Rational', or 'is Number' for any number (a Double comes from toDouble() and math functions)")
    end
    return mtype(x) == "float"
  end,
  Number = isnum,
  Boolean = function(x) return type(x) == "boolean" end,
  List = function(x) return getmetatable(x) == LIST end,
  Map = function(x) return getmetatable(x) == MAP and not x.cid end,
  Range = function(x) return getmetatable(x) == RANGE end,
  Function = function(x) return type(x) == "function" end,
  Error = function(x) return getmetatable(x) == MAP and x.cid == "error" end,
  CommandFailure = function(x)
    local m = getmetatable(x)
    local s = m ~= nil and spec(x, m)
    return s and s.name == "command failure" or false
  end,
  Bytes = function(x)
    local e = M.EXT.dbytes
    return e ~= nil and getmetatable(x) == e.BYTES
  end,
  Sequence = function(x)
    local e = M.EXT.dseq
    return e ~= nil and getmetatable(x) == e.SEQ
  end,
  File = function(x)
    local e = M.EXT.dfile
    return e ~= nil and getmetatable(x) == e.FILE
  end,
  ParseFailure = function(x) return getmetatable(x) == MAP and x.cid == "error" and x.v.kind == "parse" end,
  IOFailure = function(x) return getmetatable(x) == MAP and x.cid == "error" and x.v.kind == "io" end,
  HttpFailure = function(x) return getmetatable(x) == MAP and x.cid == "error" and x.v.kind == "http" end,
  Timeout = function(x)
    -- every "it took too long": withTimeout's, a request's own timeout (HttpFailure why "timeout") and a command's
    -- .timeout(s) (a command failure, why "timeout"); each keeps its kind (spec/16 §8.3)
    local m = getmetatable(x)
    if m == MAP and x.cid == "error" then
      return x.v.kind == "timeout" or x.v.kind == "http" and x.v.why == "timeout"
    end
    local s = m ~= nil and spec(x, m)
    if s and s.name == "command failure" then
      local ok, w = pcall(D.get, x, "why")
      return ok and w == "timeout"
    end
    return false
  end,
  Cancelled = function(x) return getmetatable(x) == MAP and x.cid == "error" and x.v.kind == "cancelled" end,
  Any = function(x) return x ~= nil end
}
ISK.XmlNode = function(x)
  local e = M.EXT.ddoc
  return e ~= nil and getmetatable(x) == e.XN
end
ISK.DateTime = function(x)
  local e = M.EXT.ddoc
  return e ~= nil and getmetatable(x) == e.DTM
end
-- tables (spec/16 §15): lib/pure/dtable.lua
for _, k in ipairs({"Table", "TableStream", "Row"}) do
  ISK[k] = function(x)
    local e = M.EXT.dtable
    return e ~= nil and e.is(x, k)
  end
end
ISK.Deferred = function(x)
  local e = M.EXT.dasync
  return e ~= nil and getmetatable(x) == e.DEF
end
ISK.Response = function(x)
  local e = M.EXT.dnet
  return e ~= nil and getmetatable(x) == e.RESP
end
ISK.Query = function(x)
  local e = M.EXT.dsel
  return e ~= nil and getmetatable(x) == e.QV
end
-- a prompt line's data class constructor -> its declaration
local CTOR = setmetatable({}, {__mode = "k"})
function D.ctor(cid, f)
  CTOR[f] = cid
  return f
end
function D.cidof(f) return CTOR[f] or false end
function D.is(x, k, rec, nullable)
  if x == nil then return nullable == true end
  if rec then return getmetatable(x) == MAP and x.cid == k end
  return ISK[k](x)
end
-- a declared type: __d.ty(v, spec, what) gives v, or fails naming the declaration.
-- spec is the compiler's text: a kind, =cid|Name for a data class, <…> for a list's or map's elements, ? for null
-- CMDT: a lambda whose normal exit can end in a bare command block (run { … } alone on its last line), registered by
-- the compiler when it is made (D.cmdtail, the block's name); a method that uses the lambda's value refuses it before
-- the first call, with D29's text, as the compiler does for one written inline (spec/10 "Transparent grouping"); a
-- declared
-- function type that needs a value refuses it when the value meets the type
local CMDT = setmetatable({}, {__mode = "k"})
function D.cmdtail(f, name)
  CMDT[f] = name
  return f
end
-- a lambda that ends in a try where one body gives a value and the other none (D28 where it is written at a method
-- that uses its value): registered the same way, as {yes, no}, the bodies' names ("the try", "the catch")
function D.mixtry(f, yes, no)
  if not CMDT[f] then CMDT[f] = {yes, no} end
  return f
end
do
  local cache = {}
  local function parse(s)
    local i = 1
    local function one()
      local start = i
      local n = s:match("^[%w_:=|]+", i)
      i = i + #n
      local t = {k = n}
      if s:sub(i, i) == "<" then
        i = i + 1
        t.a = {}
        repeat
          t.a[#t.a + 1] = one()
          local c = s:sub(i, i)
          i = i + 1
        until c == ">"
      end
      if s:sub(i, i) == "?" then
        t.null = true
        i = i + 1
      end
      if t.a then
        if n == "Function" then
          t.wrap = s:sub(start, i - 1)
        else
          local elem = t.a[n == "Map" and 2 or 1]
          t.wrap = elem and elem.wrap
        end
      end
      return t
    end
    return one()
  end
  local function ok(v, t)
    -- Unit is no value: a function that returns nothing, or return without a value
    if t.k == "Unit" then return v == nil end
    if v == nil then return t.null == true end
    local k = t.k
    if k:sub(1, 1) == "=" then return getmetatable(v) == MAP and v.cid == k:match("^=([^|]*)") end
    if k == "Double" then return mtype(v) == "float" end
    if not ISK[k](v) then return false end
    if t.a and k == "Function" then return true end
    if t.a and k == "List" then
      for i = 1, v.n do
        if not ok(v[i], t.a[1]) then return false, "element " .. (i - 1), v[i] end
      end
    end
    if t.a and k == "Map" then
      for _, key in ipairs(v.k) do
        if not ok(key, t.a[1]) then return false, "the key " .. str(key), key end
        if t.a[2] and not ok(v.v[key], t.a[2]) then
          return false, "the value of key " .. str(key), v.v[key]
        end
      end
    end
    return true
  end
  local function tname(t)
    if t.k == "Function" and t.a then
      local a = {}
      for i = 1, #t.a - 1 do a[i] = tname(t.a[i]) end
      return (t.null and "((" or "(") .. concat(a, ", ") .. ") -> " .. tname(t.a[#t.a]) .. (t.null and ")?" or "")
    end
    local n = t.k:gsub("^=[^|]*|", "")
    if t.a then
      local a = {}
      for i, x in ipairs(t.a) do a[i] = tname(x) end
      n = n .. "<" .. concat(a, ", ") .. ">"
    end
    return n .. (t.null and "?" or "")
  end
  -- a value of a function type (A) -> R: its arguments and its value are checked at each call; a Unit result is no
  -- value (the lambda's last expression is dropped, as in Kotlin)
  -- an argument or the result of a function type is wrapped in turn: ((Int) -> Int) -> Int checks the callback too
  -- Validate the whole value before replacing callbacks in a shared collection. Rebinding it to the same
  -- type reuses the whole chain even if another signature was added since the last binding.
  local checked = setmetatable({}, {__mode = "k"})
  local function wrap(f, t, what, element)
    if f == nil then return f end
    if t.k == "List" then
      for i = 1, f.n do f[i] = wrap(f[i], t.a[1], "element " .. (i - 1) .. " of " .. what, true) end
      return f
    end
    if t.k == "Map" then
      for _, k in ipairs(f.k) do
        f.v[k] = wrap(f.v[k], t.a[2], "the value of key " .. str(k) .. " of " .. what, true)
      end
      return f
    end
    if element then
      local check = checked[f]
      while check do
        if check.signature == t.wrap then return f end
        check = check.previous
      end
    end
    local np, rt = #t.a - 1, t.a[#t.a]
    -- a lambda with more parameters than the type: a call would leave the last ones null, a map's method would give
    -- it the entry and a null
    local need = type(f) == "function" and M.needs(f)
    if need and need > np then
      fail(what .. " is declared " .. tname(t) .. ", but its value is a function of "
        .. (need == 1 and "one parameter" or need .. " parameters") .. ", and the type gives "
        .. (np == 0 and "none" or np == 1 and "one" or np) .. "; declare the type with "
        .. (need == 1 and "one" or need) .. ", or give the function "
        .. (np == 0 and "none: { … }" or np == 1 and "one: { x -> … }" or np))
    end
    local cb = CMDT[f]
    if type(cb) == "string" and rt.k ~= "Unit" and not ok(nil, rt) then
      fail(what .. " is declared " .. tname(t) .. ", but the lambda ends in " .. cb
        .. " { }, which runs the command and gives null; write " .. cb
        .. " { … }.text() for the output, .ok() for a test, .status() for the exit status")
    end
    local wrapa
    for i = 1, np do
      if t.a[i].wrap then wrapa = true end
    end
    local function call(...)
      local args = wrapa and table.pack(...)
      for i = 1, np do
        local a = select(i, ...)
        local good, part, x = ok(a, t.a[i])
        if not good then
          fail(what .. " is declared " .. tname(t) .. ", and its argument " .. i .. " is "
            .. (part and kind(a) .. " whose " .. part .. " is " .. kind(x) or kind(a)) .. ", not " .. tname(t.a[i]))
        end
      end
      if wrapa then
        for i = 1, np do
          if t.a[i].wrap then args[i] = wrap(args[i], t.a[i], "argument " .. i .. " of " .. what) end
        end
      end
      local r
      if wrapa then
        r = f(table.unpack(args, 1, args.n))
      else
        r = f(...)
      end
      if rt.k == "Unit" then return nil end
      local good, part, x = ok(r, rt)
      if not good then
        fail(what .. " is declared " .. tname(t) .. ", but it gave "
          .. (part and kind(r) .. " whose " .. part .. " is " .. kind(x) or kind(r)) .. ", not " .. tname(rt))
      end
      if rt.wrap then return wrap(r, rt, "the result of " .. what) end
      return r
    end
    if element then checked[call] = {signature = t.wrap, previous = checked[f]} end
    return M.fnlike(call, f, np)
  end
  -- (dflt: the parameter has a default, which a given null does not select)
  function D.ty(v, s, what, dflt)
    local t = cache[s]
    if not t then
      t = parse(s)
      cache[s] = t
    end
    local good, part, x = ok(v, t)
    if good then
      if t.wrap then return wrap(v, t, what) end
      return v
    end
    local shown = s:gsub("=[^|]*|", "")
    fail(what .. " is declared " .. shown .. ", but "
      .. (part and part .. " of its value is " .. kind(x)
        or "its value is " .. kind(v) .. (isnum(v) and " (" .. numstr(v) .. ")" or ""))
      .. ((not part and israt(v) and t.k == "Double")
          and "; a decimal is exact in dialectsh script (a Rational): declare it Number or Rational, or convert: x.toDouble()"
        or (not part and israt(v) and t.k == "Int")
          and "; '/' is exact: for integer division write a div b, or round: x.roundToInt()"
        or (not part and v == nil)
          and "; declare it " .. shown .. "? if null is meant"
            .. (dflt and ", or omit the argument for the default" or "")
        or ""))
  end
end
function D.throw(x)
  -- a caught error again: the same record (its kind, its fields, its own place, not this line's)
  if getmetatable(x) == MAP and x.cid == "error" then error(setmetatable({value = x}, THROWN), 0) end
  do
    local m = getmetatable(x)
    local s = m ~= nil and spec(x, m)
    if s and s.name == "command failure" then error(x, 0) end
  end
  local s, l = where()
  error(setmetatable({value = x, where = s and s .. ":" .. l}, THROWN), 0)
end
-- abs, min, max, pow: integers stay integers, and overflow is an error as in '+'
function D.abs(x)
  num(x, "abs")
  if mtype(x) == "integer" and x == MININT then numover("abs", x) end
  if ncmp(x, 0) == -1 then return D.neg(x) end
  -- (-0.0: its sign goes too, as Kotlin's abs)
  if x == 0 and mtype(x) == "float" then return 0.0 end
  return x
end
-- min and max with NaN are NaN, as Kotlin's (a failed calculation is not hidden)
function D.min(a, b, ...)
  num(a, "min")
  num(b, "min")
  if select("#", ...) > 0 then fail("min takes two numbers; for a list write xs.min()") end
  if a ~= a then
    return a
  elseif b ~= b then
    return b
  end
  if D.cmp("<", b, a) then return b end
  return a
end
function D.max(a, b, ...)
  num(a, "max")
  num(b, "max")
  if select("#", ...) > 0 then fail("max takes two numbers; for a list write xs.max()") end
  if a ~= a then
    return a
  elseif b ~= b then
    return b
  end
  if D.cmp(">", b, a) then return b end
  return a
end
-- ln: the natural logarithm, a Double; exp is pow(e, x), log10 ln(x) / ln(10)
function D.ln(x)
  num(x, "ln")
  local d = todouble(x)
  if not (d > 0) then fail("ln(" .. numstr(x) .. ") has no value: ln takes a number above 0") end
  return math.log(d)
end
function D.pow(a, b)
  num(a, "pow")
  num(b, "pow")
  -- a negative Double to an Int power: the sign from the Int's parity, which its Double (past 2^53) may have lost
  if mtype(a) == "float" then
    if mtype(b) == "integer" and (a < 0 or 1 / a < 0) then
      local r = (-a) ^ todouble(b)
      if b & 1 == 1 then return -r end
      return r
    end
    return a ^ todouble(b)
  end
  if mtype(b) == "float" then return asdouble(a, "pow") ^ b end
  if not isint(b) then
    fail("pow of an exact number needs an integer exponent, not " .. numstr(b)
      .. "; for a root write pow(x.toDouble(), " .. numstr(b) .. ")")
  end
  if b < 0 and a == 0 then fail("division by zero") end
  -- by squaring, at most 64 steps; a negative power of
  local r, x, e = 1, b < 0 and D.div(1, a) or a, b < 0 and -b or b
  -- the reciprocal, so pow(2, -62) is 1/2^62 although 2^62 is past the integers; e is read unsigned (-(-2^63) is 2^63)
  local ok, er = pcall(function()
    while e ~= 0 do
      if e & 1 == 1 then r = D.mul(r, x) end
      e = e >> 1
      if e ~= 0 then x = D.mul(x, x) end
    end
  end)
  if not ok then
    if control(er) then error(er, 0) end
    fail("pow(" .. numstr(a) .. ", " .. numstr(b) .. ") is too large to keep exactly; for an approximate value: pow("
      .. (isint(a) and numstr(a) or "x") .. ".toDouble(), " .. numstr(b) .. ")")
  end
  return r
end
function D.assert(c, msg)
  if c ~= true then
    if type(msg) == "function" then msg = msg() end
    fail("assertion failed"
      .. (msg ~= nil and ": " .. str(msg) or (c == false and "" or " (" .. kind(c) .. ", not true)")))
  end
end
THROWN.__tostring = function(e) return (e.where and e.where .. ": " or "") .. str(e.value) end

return {CMDT = CMDT}
end
