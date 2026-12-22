-- SPDX-License-Identifier: MIT
-- Sequence (spec/16 L3): lazy and single pass. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dseq")). A Sequence pulls its elements from a source one at a
-- time; each operation takes the Sequence it is called on (a second use of that one is an error naming toList()).
-- A source with a close is an owned object of the script (M.own): it is closed when it ends, when a terminal operation
-- ends (or fails), when a for loop leaves early, and at the script's end (M.drain). A list or range source is memory only.
local type, getmetatable, setmetatable, pcall, error = type, getmetatable, setmetatable, pcall, error
return function(M)
  local fail, str, isint = M.fail, M.str, M.isint
  local SEQ = {__name = "Sequence"}
  -- a source: {pull = f() -> true, v | nil, reg = the registry that owns it, when it has a close}
  local function shut(src) local r = src.reg if r then src.reg = nil local c = M.disown(r, src) if c then c() end end end
  local function source(pull, close) local src = {pull = pull} if close then src.reg = M.own(src, close) end return src end
  local function seq(src, pull) return setmetatable({src = src, pull = pull or src.pull}, SEQ) end
  -- take the Sequence for one use: its pull, or an error for a second use
  local function take(s, what)
    if s.used then fail("a Sequence is read once, and this one was read already (by " .. s.used .. "); keep its elements with toList() to read them again") end
    s.used = what return s.pull end
  local function fn(f, what) if type(f) ~= "function" then fail(what .. " needs a function { … }") end return M.cmdcheck(f, what) end
  local function opt(f, what) if f ~= nil then fn(f, what) end return f end
  local function count(n, what) if not isint(n) or n < 0 then fail(what .. " needs a count (an integer, 0 or more), not " .. str(n)) end return n end
  -- a terminal operation: run body(pull); the source is closed however it ends, and the body's error comes first
  local function terminal(s, what, body)
    local pull = take(s, what)
    local ok, a = M.tpcall(body, pull)
    local okc, ec = pcall(shut, s.src)
    if not ok then error(a, 0) end
    if not okc then error(ec, 0) end
    return a end
  local m = {}
  -- lazy operations: make(args) checks them and gives function(pull) -> the new pull; then the Sequence is taken
  local function lazy(name, make) m[name] = function(s, ...) local step = make(...) local pull = take(s, name) return seq(s.src, step(pull)) end end
  lazy("map", function(f) fn(f, "map") return function(pull) return function() local ok, v = pull() if ok then return true, f(v) end end end end)
  lazy("filter", function(f)
    fn(f, "filter") return function(pull)
      return function()
        while true do
          local ok, v = pull() if not ok then
            return nil
          end if M.D.b(f(v)) then
            return true, v
          end
        end
      end
    end
  end)
  lazy("filterNot", function(f)
    fn(f, "filterNot") return function(pull)
      return function()
        while true do
          local ok, v = pull() if not ok then
            return nil
          end if not M.D.b(f(v)) then
            return true, v
          end
        end
      end
    end
  end)
  lazy("mapNotNull", function(f)
    fn(f, "mapNotNull") return function(pull)
      return function()
        while true do
          local ok, v = pull() if not ok then
            return nil
          end local r = f(v) if r ~= nil then
            return true, r
          end
        end
      end
    end
  end)
  lazy("onEach", function(f) fn(f, "onEach") return function(pull) return function() local ok, v = pull() if ok then f(v) return true, v end end end end)
  lazy("take", function(n)
    count(n, "take") return function(pull)
      local k = 0 return function()
        if k >= n then
          return nil
        end k = k + 1 return pull()
      end
    end
  end)
  lazy("drop", function(n)
    count(n, "drop") return function(pull)
      local k = n return function()
        while k > 0 do
          k = k - 1 if not pull() then
            return nil
          end
        end return pull()
      end
    end
  end)
  lazy("takeWhile", function(f) fn(f, "takeWhile") return function(pull) local done = false
    return function() if done then return nil end local ok, v = pull() if ok and M.D.b(f(v)) then return true, v end done = true end end end)
  lazy("dropWhile", function(f) fn(f, "dropWhile") return function(pull) local dropping = true
    return function() while true do local ok, v = pull() if not ok then return nil end if not dropping then return true, v end
      if not M.D.b(f(v)) then dropping = false return true, v end end end end end)
  lazy("chunked", function(n) if not isint(n) or n < 1 then fail("chunked needs a size of 1 or more, not " .. str(n)) end
    -- done: the source ended inside the last chunk, and is not pulled again (a zip would read on past its end)
    return function(pull) local done = false return function() if done then return nil end local o = M.newlist()
      for _ = 1, n do local ok, v = pull() if not ok then done = true break end o.n = o.n + 1 o[o.n] = v end if o.n > 0 then return true, o end end end end)
  lazy("mapIndexed", function(f)
    fn(f, "mapIndexed") return function(pull)
      local i = -1 return function()
        local ok, v = pull() if ok then
          i = i + 1 return true, f(i, v)
        end
      end
    end
  end)
  lazy("filterIndexed", function(f) fn(f, "filterIndexed") return function(pull) local i = -1
    return function() while true do local ok, v = pull() if not ok then return nil end i = i + 1 if M.D.b(f(i, v)) then return true, v end end end end end)
  lazy("withIndex", function()
    return function(pull)
      local i = -1 return function()
        local ok, v = pull() if ok then
          i = i + 1 local p = M.newlist() p.n = 2 p[1], p[2] = i, v return true, p
        end
      end
    end
  end)
  -- xs.asSequence(): a list's elements; the list's elements when the first is read must stay (as a for loop over
  -- it): no element added or removed, also one of each (M.moved)
  local function listpull(l)
    local i, n, removals = 0, nil, nil
    return function()
      if n == nil then
        n, removals = l.n, l.removals
      elseif M.moved(l, n, removals) then
        fail("the list changed while a Sequence over it was read (an element added or removed), so an element would be skipped or seen twice; read a copy: l.toList().asSequence()")
      end
      if i >= n then return nil end i = i + 1 return true, l[i] end end
  local function rangepull(r)
    -- e: the last element, so x + st past it is never taken (it could wrap at the Int bounds)
    local a, z, st = M.rb(r) local q = M.rsteps(a, z, st) local e, x = q and a + q * st, nil
    return function() if not q or x == e then return nil end if x == nil then x = a else x = x + st end return true, x end end
  -- Pull a list or range lazily even when it is nested inside a Sequence.
  local function elements(x)
    if getmetatable(x) == M.RANGE then return rangepull(x) end
    if M.islist(x) then return listpull(x) end
  end
  lazy("flatMap", function(f)
    fn(f, "flatMap")
    return function(pull)
      local inner
      return function()
        while true do
          if inner then
            local ok, v = inner()
            if ok then return true, v end
          end
          local ok, v = pull()
          if not ok then return nil end
          local x = f(v)
          inner = elements(x)
          if not inner then fail("flatMap needs lists, not " .. M.kind(x)) end
        end
      end
    end
  end)
  -- distinct: the elements seen so far are kept (memory grows with the distinct ones, not with the Sequence)
  lazy("distinct", function() return function(pull) local seen = M.newset()
    return function() while true do local ok, v = pull() if not ok then return nil end
      if not M.sethas(seen, v, "distinct()") then M.setadd(seen, v) return true, v end end end end end)
  -- zip with a list or another Sequence; it ends with the shorter. With a Sequence the result owns both sources, so
  -- both are closed when it ends, fails or a loop leaves early; a used receiver is refused before
  -- the argument Sequence is taken, so that one stays unread
  function m.zip(s, o) local other, osrc
    if s.used then take(s, "zip") end
    if getmetatable(o) == SEQ then other = take(o, "zip") osrc = o.src
    else
      other = elements(o)
      if not other then fail("zip needs a list or a Sequence, not " .. M.kind(o)) end
    end
    local pull, src = take(s, "zip"), s.src
    if osrc and osrc.reg then local a = src
      src = source(nil, function() local ok, e = pcall(shut, a) local ok2, e2 = pcall(shut, osrc)
        if not ok then error(e, 0) end if not ok2 then error(e2, 0) end end) end
    return seq(src, function()
      local ok, v = pull() if not ok then
        return nil
      end local ok2, w = other() if not ok2 then
        return nil
      end local p = M.newlist() p.n = 2 p[1], p[2] = v, w return true, p
    end)
  end
  -- terminal operations: each element is handled as it is pulled
  local function collect(pull) local o = M.newlist() while true do local ok, v = pull() if not ok then return o end o.n = o.n + 1 o[o.n] = v end end
  function m.toList(s) return terminal(s, "toList", collect) end
  function m.forEach(s, f) fn(f, "forEach") terminal(s, "forEach", function(pull) while true do local ok, v = pull() if not ok then return end f(v) end end) end
  function m.first(s, f) opt(f, "first") return terminal(s, "first", function(pull) while true do local ok, v = pull()
      if not ok then fail(f and "first: no element of the Sequence matches" or "first: the Sequence is empty; firstOrNull() gives null") end
      if not f or M.D.b(f(v)) then return v end end end) end
  function m.firstOrNull(s, f)
    opt(f, "firstOrNull")
    return terminal(s, "firstOrNull", function(pull)
      while true do
        local ok, v = pull() if not ok then
          return nil
        end if not f or M.D.b(f(v)) then
          return v
        end
      end
    end)
  end
  function m.find(s, f)
    fn(f, "find")
    return terminal(s, "find", function(pull)
      while true do
        local ok, v = pull() if not ok then
          return nil
        end if M.D.b(f(v)) then
          return v
        end
      end
    end)
  end
  function m.any(s, f)
    opt(f, "any")
    return terminal(s, "any", function(pull)
      while true do
        local ok, v = pull() if not ok then
          return false
        end if not f or M.D.b(f(v)) then
          return true
        end
      end
    end)
  end
  function m.all(s, f)
    fn(f, "all")
    return terminal(s, "all", function(pull)
      while true do
        local ok, v = pull() if not ok then
          return true
        end if not M.D.b(f(v)) then
          return false
        end
      end
    end)
  end
  function m.none(s, f)
    opt(f, "none")
    return terminal(s, "none", function(pull)
      while true do
        local ok, v = pull() if not ok then
          return true
        end if not f or M.D.b(f(v)) then
          return false
        end
      end
    end)
  end
  function m.count(s, f)
    opt(f, "count")
    return terminal(s, "count", function(pull)
      local k = 0 while true do
        local ok, v = pull() if not ok then
          return k
        end if not f or M.D.b(f(v)) then
          k = k + 1
        end
      end
    end)
  end
  function m.sumOf(s, f) fn(f, "sumOf") return terminal(s, "sumOf", function(pull) return M.sumpull(pull, f, "sumOf") end) end
  -- joinToString checks its arguments on no elements first, so a bad one leaves the Sequence unread (spec/10)
  function m.joinToString(s, ...)
    local a = table.pack(...) M.join(function()
      return nil
    end, ...)
    return terminal(s, "joinToString", function(pull)
      return M.join(pull, table.unpack(a, 1, a.n))
    end)
  end
  function m.fold(s, init, f)
    fn(f, "fold")
    return terminal(s, "fold", function(pull)
      local a = init while true do
        local ok, v = pull() if not ok then
          return a
        end a = f(a, v)
      end
    end)
  end
  function m.reduce(s, f) fn(f, "reduce") return terminal(s, "reduce", function(pull) local ok, a = pull()
      if not ok then fail("reduce of an empty Sequence; use fold(start) { … }") end
      while true do local ok2, v = pull() if not ok2 then return a end a = f(a, v) end end) end
  function m.sum(s) return terminal(s, "sum", function(pull) return M.sumpull(pull, function(x) return x end, "sum") end) end
  function m.last(s, f) opt(f, "last") return terminal(s, "last", function(pull) local found, r = false, nil
      while true do local ok, v = pull() if not ok then break end if not f or M.D.b(f(v)) then found, r = true, v end end
      if not found then fail(f and "last { }: no element of the Sequence matches" or "last: the Sequence is empty") end return r end) end
  -- max, min, maxBy, minBy: as a list's (sortedBy's order; NaN is the min and the max of numbers with NaN)
  local function extreme(s, op, what, f)
    return terminal(s, what, function(pull)
      local ok, best = pull() if not ok then fail(what .. " of an empty Sequence") end
      local function key(x) if not f then return x end local k = f(x) if k == nil then M.nullkey(what) end return k end
      local bk = key(best) local nan = not f and best ~= best
      while true do local ok2, v = pull() if not ok2 then break end
        if not f and v ~= v then nan = true end
        local k = key(v)
        if (op == ">" and M.keylt(bk, k)) or (op == "<" and M.keylt(k, bk)) then best, bk = v, k end end
      if nan and op == "<" then return 0 / 0 end
      return best end) end
  function m.max(s) return extreme(s, ">", "max") end
  function m.min(s) return extreme(s, "<", "min") end
  function m.maxBy(s, f) fn(f, "maxBy") return extreme(s, ">", "maxBy", f) end
  function m.minBy(s, f) fn(f, "minBy") return extreme(s, "<", "minBy", f) end
  function m.groupBy(s, f) fn(f, "groupBy") return terminal(s, "groupBy", function(pull) local o = M.newmap()
      while true do local ok, v = pull() if not ok then return o end local k = f(v) local g = M.mget(o, k)
        if g == nil then g = M.newlist() M.put(o, k, g) end g.n = g.n + 1 g[g.n] = v end end) end
  -- for (x in s): the loop's closing value ends the source on break, return or an error
  local CLOSER = {__close = function(c) shut(c.src) end}
  local function each(s)
    local pull = take(s, "a for loop")
    local src, i = s.src, 0
    return function() local ok, v = pull() if not ok then shut(src) return nil end i = i + 1 return i, v end, nil, nil, setmetatable({src = src}, CLOSER) end
  -- list methods a Sequence lacks: the way through toList()
  local LISTWAY = {sorted = 1, sortedBy = 1, sortedDescending = 1, sortedByDescending = 1, reversed = 1, shuffled = 1, size = 1, get = 1, indexOf = 1,
      contains = 1, associateBy = 1, partition = 1, windowed = 1}
  -- tables (spec/16 §15.3): a Sequence of lines read as CSV, TSV or JSON lines (lib/pure/dtable.lua)
  for _, k in ipairs({"csvStream", "tsvStream", "jsonLinesStream"}) do m[k] = function(s, ...) return M.ext("dtable").SEQM[k](s, ...) end end
  M.register(SEQ, {name = "Sequence", m = m, each = each, opts = {joinToString = {"separator", "prefix", "postfix"}, csvStream = {"sep", "header",
      "columns", "types"}, tsvStream = {"header", "columns", "types"}, jsonLinesStream = {"columns"}},
    arity = {map = 1, filter = 1, filterNot = 1, mapNotNull = 1, onEach = 1, take = 1, drop = 1, takeWhile = 1, dropWhile = 1, chunked = 1,
        mapIndexed = 1, filterIndexed = 1, withIndex = 0, flatMap = 1, distinct = 0, zip = 1, fold = 2, reduce = 1, sum = 0, last = 1, max = 0, min = 0,
        maxBy = 1, minBy = 1, groupBy = 1, toList = 0, forEach = 1, first = 1, firstOrNull = 1, find = 1, any = 1, all = 1, none = 1, count = 1, sumOf = 1},
    str = function(s) return "Sequence" .. (s.used and " (read)" or "") end,
    hint = function(n)
      if LISTWAY[n] then
        return "; it needs every element at once: s.toList()." .. n .. (n == "size" and "" or "(…)") .. " (toList() reads the whole Sequence into memory)"
      end
      return ""
    end,
    noarg = "a Sequence is not a command argument; write s.toList()",
    json = "; write s.toList().toJson()"})
  local function oflist(l) return seq(source(listpull(l))) end
  local function ofrange(r) return seq(source(rangepull(r))) end
  return {SEQ = SEQ, oflist = oflist, ofrange = ofrange, source = source, seq = seq, each = each}
end
