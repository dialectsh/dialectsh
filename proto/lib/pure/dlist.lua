-- SPDX-License-Identifier: MIT
-- pure/dlist.lua: the members of lists of dialectsh script (spec/10 "Member access", spec/16 §6): size and isEmpty,
-- first and last, add and remove, map, filter and the other lambdas, sum, joinToString, sorting, random. A part of
-- lib/rt/dshcore.lua, which loads it at once, where this code was (part("dlist", I)); I holds the locals
-- of dshcore.lua it uses. Returns grew and count, which the rest of dshcore.lua uses too.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable, rawequal, rawget, concat, mtype, fmt = type, select, tostring, getmetatable, setmetatable, rawequal, rawget, table.concat, math.type, string.format
local D, NT, LM, LIST, MAP, RANGE, MININT = I.D, I.NT, I.LM, I.LIST, I.MAP, I.RANGE, I.MININT
local fail, fn, idx0, isint, islist, isnum, kind, numstr, str, room, fracway = I.fail, I.fn, I.idx0, I.isint, I.islist, I.isnum, I.kind, I.numstr, I.str, I.room, I.fracway
local L, mget, newlist, newmap, put, tolist, num, mixed, eq, pack, uparts, gcd = I.L, I.mget, I.newlist, I.newmap, I.put, I.tolist, I.num, I.mixed, I.eq, I.pack, I.uparts, I.gcd
local badd, bcmp, bdiv, bdivw, big, bint, bmul, bsub, btrim = I.badd, I.bcmp, I.bdiv, I.bdivw, I.big, I.bint, I.bmul, I.bsub, I.btrim
function LM.isEmpty(l) return l.n == 0 end
-- xs.asSequence() (spec/16 L3): lazy, single pass; lib/pure/dseq.lua
function LM.asSequence(l) return M.ext("dseq").oflist(l) end
function LM.isNotEmpty(l) return l.n > 0 end
-- first/last/firstOrNull take a predicate as in Kotlin (first { it > 1 })
function LM.first(l, f)
  if f ~= nil then
    f = NT.watch(l, fn(f, "first"), "first")
    for i = 1, l.n do
      if D.b(f(l[i])) then return l[i] end
    end
    fail("first { }: no element matches")
  end
  if l.n == 0 then fail("first() of an empty list") end
  return l[1]
end
function LM.last(l, f)
  if f ~= nil then
    f = NT.watch(l, fn(f, "last"), "last")
    for i = l.n, 1, -1 do
      if D.b(f(l[i])) then return l[i] end
    end
    fail("last { }: no element matches")
  end
  if l.n == 0 then fail("last() of an empty list") end
  return l[l.n]
end
-- Kotlin's lastOrNull(), lastOrNull { }: the last element (that matches), or null
function LM.lastOrNull(l, f)
  if l.rows then M.nodup(l, "lastOrNull()") end
  if f ~= nil then
    f = NT.watch(l, fn(f, "lastOrNull"), "lastOrNull")
    for i = l.n, 1, -1 do
      if D.b(f(l[i])) then return l[i] end
    end
    return nil
  end
  return l[l.n]
end
-- A result with duplicate columns has a size but no row slots. Guard each read here, including reads
-- by list operations and nested serializers. Ordinary lists can still have null elements.
function M.dupcol(name, what)
  return "sql: " .. what .. ": the query gives more than one column named \"" .. name
    .. "\", and a row holds one value per name; name them apart with AS (select a.id as a_id, b.id as b_id …)"
end
function M.nodup(l, what)
  if l.dup ~= nil then fail(M.dupcol(l.dup, what)) end
end
function LIST.__index(l, i)
  if type(i) == "number" and rawget(l, "dup") and i >= 1 and i <= l.n then
    fail(M.dupcol(l.dup, "reading a row"))
  end
  return nil
end
function LM.firstOrNull(l, f)
  if l.rows then M.nodup(l, "firstOrNull()") end
  if f ~= nil then
    f = NT.watch(l, fn(f, "firstOrNull"), "firstOrNull")
    for i = 1, l.n do
      if D.b(f(l[i])) then return l[i] end
    end
    return nil
  end
  return l[1]
end
function LM.get(l, i) return l[idx0(i, l.n)] end
-- the rows of a sql { } expression (l.rows): one() the only row, scalar() the only value of the only row (spec/16 §6.7)
do
  local function onerow(l, what)
    if not l.rows then
      fail(what .. "() is a method of a sql { } result; for a list: first(), after assert(xs.size == 1)")
    end
    if l.n ~= 1 then
      fail("sql: " .. what .. "() needs exactly one row, and the query gave " .. (l.n == 0 and "none" or l.n)
        .. (l.n == 0 and "; for a row or null: firstOrNull()" or ""))
    end
    if what == "scalar" and l.dup then return l.columns end
    return l[1]
  end
  function LM.one(l)
    M.nodup(l, "one()")
    return onerow(l, "one")
  end
  function LM.scalar(l)
    local r = onerow(l, "scalar")
    if getmetatable(r) ~= MAP then
      fail("sql: scalar() needs a row, and the list holds " .. kind(r) .. " (it was changed after the query)")
    end
    -- n: the query's columns, more than the row's names when some share one; a row changed after the query (a key
    -- added or removed) is told so, and a key that is not text is shown as its text
    local n, c = mtype(l.rows) == "integer" and l.rows or #r.k, #r.k
    if n ~= 1 or c ~= 1 then
      local ks = {}
      for i, k in ipairs(r.k) do ks[i] = str(k) end
      local has
      if n > c and n > 1 then
        has = n .. ", some with the same name (" .. concat(ks, ", ") .. ")"
      else
        has = (c == 0 and "none" or c .. " (" .. concat(ks, ", ") .. ")")
          .. (n ~= c and " (it was changed after the query)" or "")
      end
      fail("sql: scalar() needs exactly one column, and the row has " .. has .. "; select one value, or use one()")
    end
    return r.v[r.k[1]]
  end
end
-- add(x), or add(i, x) as in Kotlin: x goes in at index i (0 .. size)
local function at0(l, i, what)
  i = NT.wholeidx(i)
  if not isint(i) or i < 0 or i > l.n then
    fail(what .. ": index " .. str(i) .. " is out of range (0 to " .. l.n .. ")")
  end
  return i + 1
end
function LM.add(l, ...)
  if select("#", ...) >= 2 then
    local i, x = ...
    local p = at0(l, i, "add")
    for j = l.n, p, -1 do l[j + 1] = l[j] end
    l[p] = x
    l.n = l.n + 1
    return nil
  end
  local x = ...
  l.n = l.n + 1
  l[l.n] = x
  return true
end
function LM.addAll(l, ...)
  local two, i, x = select("#", ...) >= 2, nil, nil
  if two then
    i, x = ...
  else
    x = ...
  end
  x = tolist(x)
  if x == l then x = LM.toList(l) end
  if not two then
    for k = 1, x.n do l[l.n + k] = x[k] end
    l.n = l.n + x.n
    return x.n > 0
  end
  local p = at0(l, i, "addAll")
  for j = l.n, p, -1 do l[j + x.n] = l[j] end
  for k = 1, x.n do l[p + k - 1] = x[k] end
  l.n = l.n + x.n
  return x.n > 0
end
-- remove(x): the first x, true when there was one; removeAll / retainAll / removeIf: by a predicate or the elements of
-- a list
function LM.remove(l, x)
  local i = LM.indexOf(l, x)
  if i < 0 then return false end
  LM.removeAt(l, i)
  return true
end
-- a list or map that a lambda changed while a method went through it (another name for it: xs.map { xs.clear(); it }):
-- an error at once, as Kotlin's ConcurrentModificationException, never a skipped element, a null or a lost one. The
-- size alone misses a removal and an insertion together, so the removal count too (M.removed)
function NT.moved(o, n, removals) return o.removals ~= removals or (o.n or #o.k) ~= n end
local function grew(o, n, removals, what)
  if NT.moved(o, n, removals) then
    fail(
      ("the %s changed size inside a loop over it, so an element would be skipped or seen twice (Kotlin throws); loop over a copy: %s"):format(what, what
            == "list"
          and "l.toList().forEach { }"
        or "m.keys.forEach { }")
    )
  end
end
-- f as method calls it on the elements of o: checked after each call
function NT.movedfail(o, method)
  fail(method .. ": the lambda added or removed elements of the " .. (o.n and "list" or "map") .. " while " .. method
    .. " went through it; change a copy, or collect the changes and apply them after")
end
function NT.watch(o, f, method)
  local n, removals = o.n or #o.k, o.removals
  return function(...)
    local r = f(...)
    if NT.moved(o, n, removals) then NT.movedfail(o, method) end
    return r
  end
end
M.moved = NT.moved
local function keepif(l, f, keep, what)
  local test
  if type(f) == "function" then
    local g = NT.watch(l, M.cmdcheck(f, what), what)
    test = function(x) return D.b(g(x)) end
  else
    local m = tolist(f)
    if not islist(m) then fail(what .. " needs a function { } or a list, not " .. kind(f)) end
    local S = M.newset()
    for i = 1, m.n do M.setadd(S, m[i]) end
    test = function(x) return M.sethas(S, x) end
  end
  -- every decision first, so a predicate that throws leaves the list as it was; d: one bit an element (kept)
  local n0 = l.n
  local d = {}
  for i = 1, n0 do
    local w = (i - 1) >> 6
    if test(l[i]) == keep then d[w] = (d[w] or 0) | (1 << ((i - 1) & 63)) end
  end
  local j = 0
  for i = 1, n0 do
    if (d[(i - 1) >> 6] or 0) & (1 << ((i - 1) & 63)) ~= 0 then
      j = j + 1
      l[j] = l[i]
    end
  end
  for i = j + 1, l.n do l[i] = nil end
  if j < l.n then M.removed(l) end
  l.n = j
  return j ~= n0
end
function LM.removeAll(l, f) return keepif(l, f, false, "removeAll") end
function LM.removeIf(l, f)
  fn(f, "removeIf")
  return keepif(l, f, false, "removeIf")
end
function LM.retainAll(l, f) return keepif(l, f, true, "retainAll") end
function LM.slice(l, r)
  local ix = tolist(r)
  if not islist(ix) then fail("slice needs a range or a list of indexes, not " .. kind(r)) end
  local o = newlist(ix.n)
  for k = 1, ix.n do o[k] = l[idx0(ix[k], l.n)] end
  return o
end
function LM.plus(l, x) return D.add(l, x) end
function LM.minus(l, x)
  local o = LM.toList(l)
  if islist(x) or getmetatable(x) == RANGE then
    keepif(o, x, false, "minus")
  else
    LM.remove(o, x)
  end
  return o
end
function LM.removeAt(l, i)
  local p = idx0(i, l.n)
  local v = l[p]
  for j = p, l.n - 1 do l[j] = l[j + 1] end
  l[l.n] = nil
  M.removed(l)
  l.n = l.n - 1
  return v
end
function LM.removeLast(l) return LM.removeAt(l, l.n - 1) end
function LM.clear(l)
  if l.n > 0 then M.removed(l) end
  for i = 1, l.n do l[i] = nil end
  l.n = 0
end
function LM.contains(l, x) return D.has(l, x, "contains()") end
function LM.indexOf(l, x)
  for i = 1, l.n do
    if eq(l[i], x) then return i - 1 end
  end
  if type(x) == "string" or isnum(x) then
    for i = 1, l.n do mixed(l[i], x, "indexOf") end
  end
  return -1
end
function LM.map(l, f)
  f = NT.watch(l, fn(f, "map"), "map")
  local o = newlist(l.n)
  for i = 1, l.n do o[i] = f(l[i]) end
  return o
end
function LM.mapIndexed(l, f)
  f = NT.watch(l, fn(f, "mapIndexed"), "mapIndexed")
  local o = newlist(l.n)
  for i = 1, l.n do o[i] = f(i - 1, l[i]) end
  return o
end
function LM.filter(l, f)
  f = NT.watch(l, fn(f, "filter"), "filter")
  local o = newlist()
  for i = 1, l.n do
    if D.b(f(l[i])) then
      o.n = o.n + 1
      o[o.n] = l[i]
    end
  end
  return o
end
function LM.forEach(l, f)
  fn(f, "forEach")
  local n, removals = l.n, l.removals
  for i = 1, n do
    grew(l, n, removals, "list")
    f(l[i])
  end
  grew(l, n, removals, "list")
end
function LM.forEachIndexed(l, f)
  fn(f, "forEachIndexed")
  local n, removals = l.n, l.removals
  for i = 1, n do
    grew(l, n, removals, "list")
    f(i - 1, l[i])
  end
  grew(l, n, removals, "list")
end
function LM.any(l, f)
  if f ~= nil and type(f) ~= "function" then
    fail("any needs a function { … }: for an element write any { it == " .. str(f) .. " }, or x in xs")
  end
  if f then f = NT.watch(l, M.cmdcheck(f, "any"), "any") end
  for i = 1, l.n do
    if f == nil or D.b(f(l[i])) then return true end
  end
  return false
end
function LM.all(l, f)
  f = NT.watch(l, fn(f, "all"), "all")
  for i = 1, l.n do
    if not D.b(f(l[i])) then return false end
  end
  return true
end
function LM.count(l, f)
  if f == nil then return l.n end
  if type(f) ~= "function" then
    fail("count needs a function { … }: for how many are " .. str(f) .. " write count { it == " .. str(f) .. " }")
  end
  f = NT.watch(l, M.cmdcheck(f, "count"), "count")
  local c = 0
  for i = 1, l.n do
    if D.b(f(l[i])) then c = c + 1 end
  end
  return c
end
function LM.find(l, f)
  f = NT.watch(l, fn(f, "find"), "find")
  for i = 1, l.n do
    if D.b(f(l[i])) then return l[i] end
  end
  return nil
end
-- sum, sumOf, average: exact terms add in wide numbers, so only the result must fit ([n, n, -n].sum() and [n,
-- n].average()
-- for n near 2^62 are n); with a Double among the terms, '+' in order, as Kotlin sums. -> the sum, or with div the sum
-- / div
do
  local function bgcd(a, b)
    -- a, b > 0 (wide): binary gcd
    local function shr1(x)
      local r, c = {}, 0
      for i = #x, 1, -1 do
        local v = x[i]
        r[i] = (v >> 1) | (c << 23)
        c = v & 1
      end
      return btrim(r)
    end
    local k = 0
    while a[1] & 1 == 0 and b[1] & 1 == 0 do
      a, b, k = shr1(a), shr1(b), k + 1
    end
    while a[1] & 1 == 0 do
      a = shr1(a)
    end
    repeat
      while b[1] & 1 == 0 do
        b = shr1(b)
      end
      if bcmp(a, b) > 0 then a, b = b, a end
      b = bsub(b, a)
    until #b == 1 and b[1] == 0
    for _ = 1, k do a = bmul(a, {2}) end
    return a
  end
  -- NT.sumacc(what) -> add(x), result(div): a running exact sum, so a Sequence is summed as it comes and only the final
  -- result must fit; from the first Double on, '+' in order (the exact sum so far, then each term)
  function NT.sumacc(what)
    local s0, wide, neg, N, Q, flt = 0, false
    local function over(q)
      fail((q == 1 and "integer" or "number") .. " overflow: the exact " .. what
        .. " does not fit (dialectsh keeps an integer in 64 bits, a numerator and a denominator of 64 bits each); for an approximate value convert the terms first: map { it.toDouble() }")
    end
    local function exact(div)
      if not wide then
        if div then return D.div(s0, div) end
        return s0
      end
      local n1, q1 = N, Q
      if div then q1 = bmul(q1, big(div)) end
      if #n1 == 1 and n1[1] == 0 then return 0 end
      local g = bgcd(n1, q1)
      if not (#g == 1 and g[1] == 1) then n1, q1 = bdivw(n1, g), bdivw(q1, g) end
      local p, q = bint(n1), bint(q1)
      if not p and neg and q == 1 and bcmp(n1, big(MININT)) == 0 then return MININT end
      -- -2^63: an Int, no |p|
      local r = p and q and pack(neg, p, q)
      if not r then over(q) end
      return r
    end
    local function add(x)
      if flt ~= nil then
        flt = D.add(flt, x)
        return
      end
      if mtype(x) == "float" then
        flt = D.add(exact(), x)
        return
      end
      if not wide then
        if isint(x) then
          local r = s0 + x
          if (s0 ~ r) & (x ~ r) >= 0 then
            s0 = r
            return
          end
        end
        -- (-(-2^63) is the word itself, which big() reads unsigned: 2^63)
        wide, neg, N, Q = true, s0 < 0, big(s0 < 0 and -s0 or s0), {1}
      end
      local nt, pt, qt = uparts(x)
      if pt ~= 0 then
        local Qg, u = Q, 1
        if qt ~= 1 then
          local _, r = bdiv(Q, qt)
          local g = gcd(r, qt)
          u = qt // g
          if g ~= 1 then Qg = bdiv(Q, g) end
        end
        local T = bmul(big(pt), Qg)
        if u ~= 1 then N, Q = bmul(N, big(u)), bmul(Q, big(u)) end
        if neg == nt then
          N = badd(N, T)
        elseif bcmp(N, T) >= 0 then
          N = bsub(N, T)
        else
          N, neg = bsub(T, N), nt
        end
        if #Q > 64 then over() end
      end
    end
    local function result(div)
      if flt ~= nil then
        if div then return D.div(flt, div) end
        return flt
      end
      return exact(div)
    end
    return add, result
  end
  function NT.widesum(t, n, what, div)
    for i = 1, n do
      if mtype(t[i]) == "float" then
        local s = 0
        for j = 1, n do s = D.add(s, t[j]) end
        if div then return D.div(s, div) end
        return s
      end
    end
    local add, result = NT.sumacc(what)
    for i = 1, n do add(t[i]) end
    return result(div)
  end
end
function LM.sumOf(l, f)
  f = NT.watch(l, fn(f, "sumOf"), "sumOf")
  local t = {}
  for i = 1, l.n do t[i] = num(f(l[i]), "sumOf") end
  return NT.widesum(t, l.n, "sumOf")
end
function LM.sum(l)
  local t = {}
  for i = 1, l.n do t[i] = num(l[i], "sum") end
  return NT.widesum(t, l.n, "sum")
end
-- joinToString(sep, prefix, postfix) { transform }, as in Kotlin (the lambda is the last argument); the three also by
-- name: joinToString(prefix = "[", postfix = "]") (spec/16 L1)
-- M.join: the elements from pull() -> true, x | nil, each transformed as it comes (a Sequence reads them once)
function M.join(pull, ...)
  local a = table.pack(...)
  local f, o
  local function drop()
    local x = a[a.n]
    a[a.n] = nil
    a.n = a.n - 1
    return x
  end
  if a.n > 0 and type(a[a.n]) == "function" then f = drop() end
  if a.n > 0 and getmetatable(a[a.n]) == M.NBOX then o = drop() end
  -- the function may stand before the options: joinToString({ it }, separator = ",")
  if not f and a.n > 0 and type(a[a.n]) == "function" then f = drop() end
  if f then M.cmdcheck(f, "joinToString") end
  if a.n > 3 then fail("joinToString takes a separator, a prefix and a postfix (and a function { })") end
  if o then
    for i, k in ipairs{"separator", "prefix", "postfix"} do
      if o[k] ~= nil then
        if a[i] ~= nil then fail("joinToString: '" .. k .. "' is given twice, in order and by name") end
        a[i] = o[k]
        if i > a.n then a.n = i end
      end
    end
  end
  local sep, pre, post = a[1] == nil and ", " or str(a[1]), a[2] == nil and "" or str(a[2]), a[3] == nil and ""
    or str(a[3])
  -- the size is kept as the pieces come, so a text past MAXSTR is refused before it is built
  local t, i, size = {}, 0, #pre + #post - #sep
  while true do
    local ok, x = pull()
    if not ok then break end
    if f then x = f(x) end
    i = i + 1
    local s = str(x)
    t[i] = s
    size = size + #s + #sep
    room(size, "joinToString")
  end
  return pre .. concat(t, sep) .. post
end
-- (the transform may not change l: checked before each element and at the end, as NT.watch checks)
function LM.joinToString(l, ...)
  local i, n, removals = 0, l.n, l.removals
  return M.join(
    function()
      if NT.moved(l, n, removals) then NT.movedfail(l, "joinToString") end
      if i < n then
        i = i + 1
        return true, l[i]
      end
    end,
    ...
  )
end
-- M.sumpull: sumOf over pull(), a running exact sum (NT.sumacc), so a long Sequence is not kept
function M.sumpull(pull, f, what)
  fn(f, what)
  local add, result = NT.sumacc(what)
  while true do
    local ok, x = pull()
    if not ok then break end
    add(num(f(x), what))
  end
  return result()
end
function LM.reversed(l)
  local o = newlist(l.n)
  for i = 1, l.n do o[i] = l[l.n + 1 - i] end
  return o
end
local function lt(a, b) return D.cmp("<", a, b) end
local function count(n, what)
  if not isint(n) or n < 0 then
    fail(what .. " needs a count (an integer, 0 or more), not " .. str(n) .. fracway(n))
  end
  return n
end
-- repeat(3) { println(it) }
D["repeat"] = function(n, f)
  count(n, "repeat")
  fn(f, "repeat")
  for i = 0, n - 1 do f(i) end
end
-- a sort key: a number or a string, or a list of them compared in turn (sortedBy { [it.dept, it.name] }: several keys).
-- NaN sorts after every other number, as in Kotlin's sorted(): '<' is false both ways and would leave the order broken
local function keylt(a, b)
  if getmetatable(a) == LIST and getmetatable(b) == LIST then
    for i = 1, math.min(a.n, b.n) do
      if keylt(a[i], b[i]) then
        return true
      elseif keylt(b[i], a[i]) then
        return false
      end
    end
    return a.n < b.n
  end
  if a ~= a and mtype(a) == "float" then
    if not isnum(b) then lt(a, b) end
    return false
  end
  if b ~= b and mtype(b) == "float" then
    if not isnum(a) then lt(a, b) end
    return true
  end
  return lt(a, b)
end
-- max/min: as sortedBy compares (a list key compares its parts in turn)
function M.nullkey(what)
  fail(what
    .. " { }: the selector gave null, and a key is a number, a string or a list of them; give a key for every element (it.x ?: 0), or filter first")
end
local function extreme(l, op, what, f)
  if l.n == 0 then fail(what .. " of an empty list; check isEmpty() first") end
  -- a selector's answer is the key, never the element; null is no key
  local function key(x)
    if not f then return x end
    local k = f(x)
    if k == nil then M.nullkey(what) end
    return k
  end
  local best, bk = l[1], key(l[1])
  for i = 2, l.n do
    local k = key(l[i])
    if (op == ">" and keylt(bk, k)) or (op == "<" and keylt(k, bk)) then best, bk = l[i], k end
  end
  -- max() and min() with NaN are NaN, as Kotlin's (NaN sorts last, so max() finds it already)
  if not f and op == "<" then
    for i = 1, l.n do
      local x = l[i]
      if mtype(x) == "float" and x ~= x then return x end
    end
  end
  return best
end
M.keylt = keylt
function LM.max(l) return extreme(l, ">", "max") end
function LM.min(l) return extreme(l, "<", "min") end
function LM.maxBy(l, f) return extreme(l, ">", "maxBy", NT.watch(l, fn(f, "maxBy"), "maxBy")) end
function LM.minBy(l, f) return extreme(l, "<", "minBy", NT.watch(l, fn(f, "minBy"), "minBy")) end
-- sorting (spec/16 §6.6): a stable merge sort of the indexes 1..n; before(i, j): element i goes before element j.
-- A tie keeps the left run's element first, so equal keys keep their order
function M.msort(n, before)
  local a, b = {}, {}
  for i = 1, n do a[i] = i end
  local w = 1
  while w < n do
    local lo = 1
    while lo <= n do
      local mid, hi = lo + w, math.min(lo + 2 * w - 1, n)
      if mid > n then
        for i = lo, n do b[i] = a[i] end
      else
        local i, j, o = lo, mid, lo
        while i < mid and j <= hi do
          if before(a[j], a[i]) then
            b[o] = a[j]
            j = j + 1
          else
            b[o] = a[i]
            i = i + 1
          end
          o = o + 1
        end
        while i < mid do
          b[o] = a[i]
          i = i + 1
          o = o + 1
        end
        while j <= hi do
          b[o] = a[j]
          j = j + 1
          o = o + 1
        end
      end
      lo = lo + 2 * w
    end
    a, b = b, a
    w = w * 2
  end
  return a
end
-- the order of the keys k[1..n]: core/mod_sort.c when every key is an Int, every one a finite Double or every one a
-- string (M.sortperm, trusted only), else the merge sort with keylt; desc: largest first, equal ones in their order
M.sortperm = nil
function M.keyorder(k, n, desc)
  local p = M.sortperm and M.sortperm(k, desc, n)
  if p then return p end
  if desc then return M.msort(n, function(i, j) return keylt(k[j], k[i]) end) end
  return M.msort(n, function(i, j) return keylt(k[i], k[j]) end)
end
-- the elements of l in a fixed snapshot: a selector or comparator may change l, the sort does not see it
function M.snap(l)
  local t = {n = l.n, removals = l.removals}
  for i = 1, l.n do t[i] = l[i] end
  return t
end
-- the snapshot s in the order p -> a new list, or back into l for the in-place sorts; a lambda that added or removed
-- elements of l while it was being sorted is an error (Kotlin's ConcurrentModificationException), not a mixed list
function M.permute(s, p, into, what)
  if into then
    if NT.moved(into, s.n, s.removals) then
      fail(what
        .. ": the lambda added or removed elements of the list while it was being sorted; sort a copy (sortedBy, sortedWith)")
    end
    for i = 1, s.n do into[i] = s[p[i]] end
    return into
  end
  local o = newlist(s.n)
  for i = 1, s.n do o[i] = s[p[i]] end
  return o
end
local function sortcopy(l, key, desc, into, what)
  local s = M.snap(l)
  local k = {}
  if key then
    for i = 1, s.n do k[i] = key(s[i]) end
  else
    for i = 1, s.n do k[i] = s[i] end
  end
  for i = 1, s.n do
    if k[i] == nil then
      fail(what .. ": " .. (key and "the selector gives null" or "the element is null") .. " at index " .. (i - 1)
        .. "; null has no order: filterNotNull() first, or a key with a value for it (it ?: 0)")
    end
  end
  if s.n < 2 then return M.permute(s, {1}, into, what) end
  return M.permute(s, M.keyorder(k, s.n, desc), into, what)
end
-- sortedWith { a, b -> Int } (Kotlin's Comparator): negative when a goes first, 0 for a tie (the order stays), positive
-- after
function M.cmpsort(l, f, what, into)
  fn(f, what)
  local s = M.snap(l)
  local function before(i, j)
    local c = f(s[i], s[j])
    if not isint(c) then
      fail(what .. ": the lambda gives an Int (negative: a first, 0: equal, positive: b first), not " .. kind(c)
        .. (isnum(c) and " (" .. numstr(c) .. ")" or "") .. "; for a key write sortedBy { … }")
    end
    return c < 0
  end
  if s.n < 2 then return M.permute(s, {1}, into, what) end
  return M.permute(s, M.msort(s.n, before), into, what)
end
function LM.sortedWith(l, f) return M.cmpsort(l, f, "sortedWith") end
-- in place (Kotlin's sort, sortBy, sortDescending, sortWith): the list itself changes, the value is null
function LM.sort(l) sortcopy(l, nil, false, l, "sort") end
function LM.sortBy(l, f) sortcopy(l, fn(f, "sortBy"), false, l, "sortBy") end
function LM.sortDescending(l) sortcopy(l, nil, true, l, "sortDescending") end
function LM.sortWith(l, f) M.cmpsort(l, f, "sortWith", l) end
function LM.sorted(l) return sortcopy(l, nil, false, nil, "sorted") end
-- random(), shuffled(), shuffle() (spec/16 §6.1): the system's source, or a Random given (Random(seed): reproducible)
function LM.random(l, r) return M.ext("drandom").random(l, r) end
function LM.shuffled(l, r)
  local o = newlist(l.n)
  for i = 1, l.n do o[i] = l[i] end
  return M.ext("drandom").shuffle(o, r)
end
function LM.shuffle(l, r) M.ext("drandom").shuffle(l, r) end
-- more of Kotlin's list functions, the ones scripts reach for
function LM.sortedDescending(l) return sortcopy(l, nil, true, nil, "sortedDescending") end
function LM.sortedByDescending(l, f)
  return sortcopy(l, fn(f, "sortedByDescending"), true, nil, "sortedByDescending")
end
function LM.groupBy(l, f)
  f = NT.watch(l, fn(f, "groupBy"), "groupBy")
  local o = newmap()
  for i = 1, l.n do
    local k = f(l[i])
    local g = mget(o, k)
    if g == nil then
      g = newlist()
      put(o, k, g)
    end
    g.n = g.n + 1
    g[g.n] = l[i]
  end
  return o
end
function LM.associateBy(l, f)
  f = NT.watch(l, fn(f, "associateBy"), "associateBy")
  local o = newmap()
  for i = 1, l.n do put(o, f(l[i]), l[i]) end
  return o
end
function LM.associateWith(l, f)
  f = NT.watch(l, fn(f, "associateWith"), "associateWith")
  local o = newmap()
  for i = 1, l.n do put(o, l[i], f(l[i])) end
  return o
end
function LM.fold(l, init, f)
  f = NT.watch(l, fn(f, "fold"), "fold")
  local a = init
  for i = 1, l.n do a = f(a, l[i]) end
  return a
end
function LM.reduce(l, f)
  f = NT.watch(l, fn(f, "reduce"), "reduce")
  if l.n == 0 then fail("reduce of an empty list; use fold(start) { … }") end
  local a = l[1]
  for i = 2, l.n do a = f(a, l[i]) end
  return a
end
local function addall(o, x, what)
  if getmetatable(x) == RANGE then x = tolist(x) end
  if not islist(x) then fail(what .. " needs lists, not " .. kind(x)) end
  for j = 1, x.n do
    o.n = o.n + 1
    o[o.n] = x[j]
  end
end
function LM.flatMap(l, f)
  f = NT.watch(l, fn(f, "flatMap"), "flatMap")
  local o = newlist()
  for i = 1, l.n do addall(o, f(l[i]), "flatMap") end
  return o
end
function LM.flatten(l)
  local o = newlist()
  for i = 1, l.n do addall(o, l[i], "flatten") end
  return o
end
function LM.zip(l, m)
  m = tolist(m)
  if not islist(m) then fail("zip needs a list, not " .. kind(m)) end
  local n = math.min(l.n, m.n)
  local o = newlist(n)
  for i = 1, n do o[i] = L(l[i], m[i]) end
  return o
end
function LM.none(l, f)
  if f ~= nil then f = NT.watch(l, fn(f, "none"), "none") end
  for i = 1, l.n do
    if f == nil or D.b(f(l[i])) then return false end
  end
  return true
end
function LM.partition(l, f)
  f = NT.watch(l, fn(f, "partition"), "partition")
  local y, n = newlist(), newlist()
  for i = 1, l.n do
    local t = D.b(f(l[i])) and y or n
    t.n = t.n + 1
    t[t.n] = l[i]
  end
  return L(y, n)
end
function LM.chunked(l, k)
  count(k, "chunked")
  if k == 0 then fail("chunked needs a size of 1 or more") end
  local o, c = newlist(), nil
  for i = 1, l.n do
    if not c or c.n == k then
      c = newlist()
      o.n = o.n + 1
      o[o.n] = c
    end
    c.n = c.n + 1
    c[c.n] = l[i]
  end
  return o
end
function LM.mapNotNull(l, f)
  f = NT.watch(l, fn(f, "mapNotNull"), "mapNotNull")
  local o = newlist()
  for i = 1, l.n do
    local v = f(l[i])
    if v ~= nil then
      o.n = o.n + 1
      o[o.n] = v
    end
  end
  return o
end
-- Kotlin's filterNotNull(): the elements that are not null
function LM.filterNotNull(l)
  local o = newlist()
  for i = 1, l.n do
    local v = l[i]
    if v ~= nil then
      o.n = o.n + 1
      o[o.n] = v
    end
  end
  return o
end
function LM.filterNot(l, f)
  f = NT.watch(l, fn(f, "filterNot"), "filterNot")
  local o = newlist()
  for i = 1, l.n do
    if not D.b(f(l[i])) then
      o.n = o.n + 1
      o[o.n] = l[i]
    end
  end
  return o
end
function LM.sortedBy(l, f) return sortcopy(l, fn(f, "sortedBy"), false, nil, "sortedBy") end
function LM.take(l, n)
  count(n, "take")
  local o = newlist()
  for i = 1, math.min(n, l.n) do
    o.n = i
    o[i] = l[i]
  end
  return o
end
function LM.drop(l, n)
  count(n, "drop")
  local o = newlist()
  for i = math.min(n, l.n) + 1, l.n do
    o.n = o.n + 1
    o[o.n] = l[i]
  end
  return o
end
function LM.withIndex(l)
  local o = newlist(l.n)
  for i = 1, l.n do o[i] = L(i - 1, l[i]) end
  return o
end
function LM.toList(l) return LM.take(l, l.n) end
-- every list can be changed; Kotlin code says it anyway
LM.toMutableList = LM.toList
function LM.takeLast(l, n)
  count(n, "takeLast")
  return LM.drop(l, math.max(l.n - n, 0))
end
function LM.dropLast(l, n)
  count(n, "dropLast")
  return LM.take(l, math.max(l.n - n, 0))
end
function LM.getOrNull(l, i)
  i = NT.wholeidx(i)
  if not isint(i) then fail("getOrNull needs an integer index, not " .. kind(i)) end
  if i < 0 or i >= l.n then return nil end
  return l[i + 1]
end
function LM.subList(l, a, b)
  a, b = NT.wholeidx(a), NT.wholeidx(b)
  if not isint(a) or not isint(b) or a < 0 or b > l.n or a > b then
    fail("subList(" .. str(a) .. ", " .. str(b) .. ") is out of range (size " .. l.n .. ")")
  end
  local o = newlist()
  for i = a + 1, b do
    o.n = o.n + 1
    o[o.n] = l[i]
  end
  return o
end
function LM.windowed(l, k, step, partial)
  count(k, "windowed")
  step = step == nil and 1 or step
  count(step, "windowed")
  if k == 0 or step == 0 then fail("windowed needs a size and a step of 1 or more") end
  if partial ~= nil and type(partial) ~= "boolean" then
    fail("windowed: the third argument (partial windows) is true or false, not " .. kind(partial))
  end
  local o = newlist()
  for i = 1, partial and l.n or l.n - k + 1, step do
    local w = newlist()
    for j = i, k > l.n - i and l.n or i + k - 1 do
      w.n = w.n + 1
      w[w.n] = l[j]
    end
    o.n = o.n + 1
    o[o.n] = w
  end
  return o
end
-- associate { [k, v] } (Kotlin's associate { k to v }: dsh has no pairs, so the lambda gives a list of two)
function LM.associate(l, f)
  f = NT.watch(l, fn(f, "associate"), "associate")
  local o = newmap()
  for i = 1, l.n do
    local p = f(l[i])
    if not islist(p) or p.n ~= 2 then
      fail("associate { } gives a list of two, [key, value], not " .. kind(p))
    end
    put(o, p[1], p[2])
  end
  return o
end
function LM.distinctBy(l, f)
  f = NT.watch(l, fn(f, "distinctBy"), "distinctBy")
  local seen, o = M.newset(), newlist()
  for i = 1, l.n do
    local k = f(l[i])
    if not M.sethas(seen, k, "distinctBy { }") then
      M.setadd(seen, k)
      o.n = o.n + 1
      o[o.n] = l[i]
    end
  end
  return o
end
function LM.average(l)
  if l.n == 0 then fail("average of an empty list; check isEmpty() first") end
  local t = {}
  for i = 1, l.n do t[i] = num(l[i], "average") end
  return NT.widesum(t, l.n, "average", l.n)
end
function LM.maxOrNull(l)
  if l.n == 0 then return nil end
  return LM.max(l)
end
function LM.minOrNull(l)
  if l.n == 0 then return nil end
  return LM.min(l)
end
function LM.maxByOrNull(l, f)
  if l.n == 0 then return nil end
  return LM.maxBy(l, f)
end
function LM.minByOrNull(l, f)
  if l.n == 0 then return nil end
  return LM.minBy(l, f)
end
function LM.isNullOrEmpty(l) return l.n == 0 end
function LM.ifEmpty(l, f)
  fn(f, "ifEmpty")
  if l.n == 0 then return f() end
  return l
end
function LM.distinct(l)
  local S, o = M.newset(), newlist()
  for i = 1, l.n do
    local x = l[i]
    if not M.sethas(S, x, "distinct()") then
      M.setadd(S, x)
      o.n = o.n + 1
      o[o.n] = x
    end
  end
  return o
end
return {grew = grew, count = count}
end
