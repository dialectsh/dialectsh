-- SPDX-License-Identifier: MIT
-- t/table/own.lua: the store test set, part 2: the store's own rules (design v2/v3: the pull protocol, ownership and
-- close, memory charges and pins, caps, codecs, the join cursor, paging, MISSING, a Table crossing a strand). Run as
-- dsh --dialect lua own.lua (run.sh runs it on a thread strand and with DSH_NOUNSHARE=1). One "ok NAME" or
-- "BAD NAME: why" a check. MIT
local function ok(n, c, why) print((c and "ok " or "BAD ") .. n .. (c and "" or ": " .. tostring(why))) end
local function raises(f, pat)
  local good, e = pcall(f)
  if good then return false, "no error" end
  local m = type(e) == "table" and e.msg or tostring(e)
  if pat and not m:find(pat) then return false, m end
  return true, m
end
local S = R.pure("tstore")
local T = S.all(R.pure)
local P, O, C, F = T.stream, T.ops, T.codec, T.fmt
local M = S.MISSING
local function gen(n, count)
  local i = 0
  return P.generate(S.schema({"i", "k"}, {"int", "string"}), function()
    if i >= n then return nil end
    i = i + 1 if count then count[1] = count[1] + 1 end
    return {i, "k" .. (i % 10)} end)
end

-- the pull protocol ------------------------------------------------------------------------------------------------
do
  local s = gen(1000)
  local c = s.nx(10)
  ok("nx-want", c.n == 10 and c[1][1] == 1 and c[10][1] == 10, c and c.n)
  local t = P.of(S.fromrows(S.schema({"a"}), (function() local r = {} for i = 1, 5000 do r[i] = {i} end return r end)()))
  local c1 = t.nx(3) local c2 = t.nx(5000)
  ok("nx-slices", c1.n == 3 and c2.n == 4093 and c2[1][1] == 4, c2 and c2.n)
  local n, chunks = 0, 0
  for _ = 1, 10 do local c = s.nx(7) if c then n = n + c.n chunks = chunks + 1 assert(c.n >= 1 and c.n <= 7) end end
  ok("nx-bounded", n == 70 and chunks == 10, n)
  while s.nx(256) do end
  ok("nx-end", s.nx(5) == nil and s.nx(1) == nil and s.cl() == nil and s.cl() == nil, "after the end")
  local cnt = {0}
  local t5 = O.take(gen(100000, cnt), 5)
  local tot = 0 while true do local c = t5.nx(256) if not c then break end tot = tot + c.n end
  ok("take-no-overpull", tot == 5 and cnt[1] == 5, cnt[1])
  cnt = {0}
  local f = O.filter(gen(100000, cnt), function(c, i) return c[i][1] % 1000 == 0 end)
  local c3 = f.nx(1)
  ok("filter-ramp", c3 and c3.n == 1 and c3[1][1] == 1000 and cnt[1] <= 1000 + 256, cnt[1])
  f.cl()
  ok("filter-closed", f.nx(1) == nil, "after close")
end
-- an error in a source closes the stream and every source under it, once
do
  local closed = 0
  local i = 0
  local src = P.generate(S.schema({"a"}), function() i = i + 1 if i == 5 then error("boom", 0) end return {i} end, function() closed = closed + 1 end)
  local f = O.filter(src, function() return true end)
  local good, e = pcall(function() while f.nx(2) do end end)
  ok("error-closes", not good and e == "boom" and closed == 1 and f.nx(1) == nil and f.cl() == nil and closed == 1, tostring(e) .. " " .. closed)
  local cl2 = 0
  local s2 = P.generate(S.schema({"a"}), function() return {1} end, function() cl2 = cl2 + 1 error("close failed", 0) end)
  local e1, e2 = s2.cl(), s2.cl()
  ok("close-error", e1 == "close failed" and e2 == "close failed" and cl2 == 1, tostring(e1))
end
-- ownership: 2,000 streams over open descriptors, dropped unread or half read; the collector
-- closes them (run.sh runs this with 256 descriptors at most)
do
  local path = os.tmpname()
  local fh = io.open(path, "w") for i = 1, 300 do fh:write(i, ",x", i, "\n") end fh:close()
  local opened, closed = 0, 0
  local function open()
    local fd = assert(P.openfd(vp.open, path, "r")) opened = opened + 1
    return C.csv(function()
      local b = vp.read(fd, 1024) if b == "" then
        return nil
      end return b
    end, function()
      closed = closed + 1 vp.close(fd)
    end, {header = false})
  end
  local good, e = pcall(function() for i = 1, 2000 do local s = open() if i % 2 == 0 then s.nx(3) end end end)
  collectgarbage() collectgarbage()
  ok("dropped-streams", good and opened == 2000 and closed == 2000, tostring(e) .. " opened " .. opened .. " closed " .. closed)
  -- a registry that keeps closers: the run's end closes what is left, the streams still collect
  local reg = setmetatable({}, {__mode = "k"})
  local keep = {}
  for _ = 1, 10 do local s = open() keep[#keep + 1] = s.closer reg[s] = true end
  collectgarbage() collectgarbage()
  local left = 0 for _ in pairs(reg) do left = left + 1 end
  local n0 = closed
  for _, c in ipairs(keep) do c:close() end
  ok("closer-not-stream", left == 0 and closed == n0, left)
  os.remove(path)
end

-- memory: charges, pins ----------------------------------------------------------------
do
  local total, tokens = 0, 0
  local saved = S.budget
  S.budget = function(n)
    tokens = tokens + 1 total = total + (n or 0)
    return {add = function(_, k)
      total = total + k return true
    end, release = function()
    end}
  end
  local rows = {} for i = 1, 10000 do rows[i] = {i, string.rep("x", 100)} end
  local t = S.fromrows(S.schema({"a", "b"}), rows)
  local full = total
  ok("charge-table", full == S.bytesof(t) and full > 10000 * 100, full)
  local f = P.collect(O.filter(t, function(c, i) return c[i][1] % 2 == 0 end))
  local add = total - full
  ok("charge-view-array", f.n == 5000 and add < 5000 * 16 + 1000, add)
  local wk = setmetatable({t.chunks[1]}, {__mode = "v"})
  t = nil
  collectgarbage() collectgarbage()
  ok("pin-keeps-parent", wk[1] ~= nil and S.PIN[f.chunks[1]] ~= nil, "parent collected while a view holds its rows")
  f = nil
  collectgarbage() collectgarbage()
  ok("pin-released", wk[1] == nil, "parent kept after the view went")
  -- a sorted Table pins what it sorted; a stream read from a codec is charged in full
  total = 0
  local t2 = S.fromrows(S.schema({"a"}), {{3}, {1}, {2}})
  local b0 = total
  local srt = O.sort(t2, {{"a"}})
  ok("charge-sort-array", srt.chunks[1][1][1] == 1 and total - b0 == 8 * 3 + 40, total - b0)
  total = 0
  local csvt = C.fromtext("csv", "a,b\n1,2\n3,4\n")
  ok("charge-codec", total == S.bytesof(csvt) and total > 0, total)
  S.budget = saved
end

-- caps --------------------------------------------------------------------------------------------------------------
do
  local cols = {} for i = 1, 2001 do cols[i] = "c" .. i end
  ok("cap-cols", raises(function() S.schema(cols) end, "at most 2000"))
  ok("cap-empty-name", raises(function() S.schema({""}) end, "empty"))
  ok("cap-nul-name", raises(function() S.schema({"a\0b"}) end, "NUL"))
  ok("cap-long-name", raises(function() S.schema({string.rep("n", 1025)}) end, "longer than 1024"))
  ok("cap-dup-name", raises(function() S.schema({"a", "a"}) end, "named twice"))
  local deep = {t = "list", n = 1} local d = deep for _ = 1, 45 do local x = {t = "list", n = 1} d[1] = x d = x end
  ok("cap-depth", raises(function() S.fromrows(S.schema({"a"}), {{deep}}, true) end))
  ok("cap-type", raises(function() S.fromrows(S.schema({"a"}, {"int"}), {{"x"}}, true) end))
  local rows = {} for i = 1, 10000 do rows[i] = {i} end
  local t = S.fromrows(S.schema({"a"}), rows)
  ok("cap-rows", #t.chunks == 3 and t.chunks[1].n == 4096 and t.chunks[3].n == 10000 - 8192, #t.chunks)
  local big = {} for i = 1, 10 do big[i] = {string.rep("y", 300000)} end
  local tb = S.fromrows(S.schema({"a"}), big)
  ok("cap-bytes", #tb.chunks == 4 and tb.chunks[1].n == 3, #tb.chunks)
  local c, k = S.locate(t, 5000)
  ok("locate", c == t.chunks[2] and c[k][1] == 5000 and S.locate(t, 10001) == nil, k)
end

-- codecs -----------------------------------------------------------------------------------------------------------
do
  -- blocks of one byte: quoted fields, newlines in quotes, CRLF
  local text = 'a,b\r\n"x,1","l1\nl2"\r\n"q""q",\r\nplain,last'
  local i = 0
  local s = C.csv(function() i = i + 1 if i > #text then return nil end return text:sub(i, i) end)
  local t = P.collect(s)
  ok("csv-blocks", t.n == 3 and t.chunks[1][1][1] == "x,1" and t.chunks[1][1][2] == "l1\nl2" and t.chunks[1][2][1] == 'q"q' and t.chunks[1][2][2] == ""
      and t.chunks[1][3][2] == "last", t.n)
  ok("csv-fields", raises(function() C.fromtext("csv", "a,b\n1,2\n3\n") end, "line 3 has 1 fields"))
  ok("csv-quote-line", raises(function() C.fromtext("csv", 'a,b\n1,"x\ny"\n2\n') end, "line 4 has 1"))
  local ty = C.fromtext("csv", "a,b,c\n1,2.5,true\n,x,false\n", {types = {a = "int", c = "bool"}})
  local r = ty.chunks[1]
  ok("csv-types", r[1][1] == 1 and math.type(r[1][1]) == "integer" and r[2][1] == nil and r[1][3] == true and r[2][2] == "x"
      and ty.schema.types[1] == "int", ty.schema.types[1])
  ok("csv-type-bad", raises(function() C.fromtext("csv", "a\nzz\n", {types = {a = "int"}}) end, "line 2, column a: 'zz' is not an int"))
  local cols = C.fromtext("csv", "1,2\n3,4\n", {header = false})
  ok("csv-header-check", raises(function() C.fromtext("csv", "a,b\n1,2\n", {columns = {"a", "c"}}) end, "not the columns given"))
  ok("csv-header-same", C.fromtext("csv", "a,b\n1,2\n", {columns = {"a", "b"}}).n == 1, "columns = the header")
  ok("csv-noheader", cols.schema.cols[1] == "column0" and cols.n == 2, cols.schema.cols[1])
  local rt = C.text("csv", C.fromtext("csv", 'a,b\n"x,y","q""z"\n,s\n'))
  ok("csv-roundtrip", rt == 'a,b\n"x,y","q""z"\n,s\n', rt)
  local tsv = C.fromtext("tsv", "a\tb\n1\tx y\n")
  ok("tsv", tsv.chunks[1][1][2] == "x y", tsv.n)
  -- streaming: a pull parses only what it wants
  local reads = 0
  local lines = {} for k = 1, 10000 do lines[k] = k .. ",v" end
  local whole = "n,v\n" .. table.concat(lines, "\n") .. "\n"
  local pos = 1
  local st = C.csv(function() if pos > #whole then return nil end reads = reads + 1 local b = whole:sub(pos, pos + 1023) pos = pos + 1024 return b end)
  local c1 = st.nx(5)
  ok("csv-lazy", c1.n == 5 and reads <= 2, reads)
  st.cl()
  -- JSON Lines (D12)
  local j = C.fromtext("jsonl", '{"a": 1, "b": "x"}\n\n{"b": "y"}\n{"a": 2.5, "b": null}\n')
  local jr = j.chunks[1]
  ok("jsonl", j.n == 3 and jr[2][1] == M and jr[3][1] == 2.5 and jr[3][2] == nil and jr[1][2] == "x", j.n)
  ok("jsonl-newkey", raises(function() C.fromtext("jsonl", '{"a": 1}\n{"a": 2, "c": 3}\n') end, "columns ="))
  ok("jsonl-notobj", raises(function() C.fromtext("jsonl", '{"a": 1}\n[1]\n') end, "line 2 is not a JSON object"))
  ok("jsonl-cols", C.fromtext("jsonl", '{"a": 1}\n{"c": 3}\n', {columns = {"a", "c"}}).n == 2, "columns =")
  local jt = C.text("jsonl", j)
  ok("jsonl-write", jt == '{"a":1,"b":"x"}\n{"b":"y"}\n{"a":2.5,"b":null}\n', jt)
  ok("jsonl-nan", raises(function() C.text("jsonl", S.fromrows(S.schema({"a"}), {{0.0 / 0.0}})) end, "NaN"))
  -- the line cap
  local saved = S.MAXSTR
  S.MAXSTR = 2000
  local long = "a\n" .. string.rep("z", 5000) .. "\n"
  local p2 = 1
  ok("cap-line", raises(function()
    P.collect(C.csv(function()
      if p2 > #long then
        return nil
      end local b = long:sub(p2, p2 + 999) p2 = p2 + 1000 return b
    end))
  end, "longer than 2000"))
  S.MAXSTR = saved
  ok("text-cap", raises(function() C.text("csv", S.fromrows(S.schema({"a"}), {{string.rep("w", 100)}}), nil, 50) end, "longer than 50"))
end

-- operators --------------------------------------------------------------------------------------------------------
do
  -- the join cursor: one key matched by 10,000 rows, pulled 7 at a time
  local rows = {} for i = 1, 10000 do rows[i] = {1, i} end
  local right = S.fromrows(S.schema({"k", "v"}), rows)
  local left = S.fromrows(S.schema({"k", "w"}), {{1, "a"}, {2, "b"}})
  local j = O.join(P.of(left), right, "k")
  local n, maxn = 0, 0
  while true do local c = j.nx(7) if not c then break end n = n + c.n if c.n > maxn then maxn = c.n end end
  ok("join-cursor", n == 10000 and maxn == 7, n .. " " .. maxn)
  local lj = P.collect(O.join(left, right, "k", nil, "left"))
  ok("join-left", lj.n == 10001 and lj.schema.cols[3] == "v", lj.n)
  local nl, nr = S.fromrows(S.schema({"k"}), {{nil}, {M}}), S.fromrows(S.schema({"k", "b"}), {{nil, 1}})
  local nj = P.collect(O.join(nl, nr, "k"))
  ok("join-nulls-default", nj.n == 0, nj.n)
  local nn = P.collect(O.join(nl, nr, "k", nil, "inner", {nulls = true}))
  ok("join-nulls-nu", nn.n == 2, nn.n)
  ok("join-clash", raises(function()
    O.join(S.fromrows(S.schema({"k", "a"}), {}), S.fromrows(S.schema({"k", "a"}), {}), "k")
  end, "both tables have a column 'a'"))
  local cl = P.collect(O.join(S.fromrows(S.schema({"k", "a", "a_"}), {{1, 2, 3}}), S.fromrows(S.schema({"k", "a"}), {{1, 9}}), "k", nil, "inner",
      {clash = "suffix"}))
  ok("join-clash-nu", cl.schema.cols[4] == "a__" and cl.chunks[1][1][4] == 9, cl.schema.cols[4])
  -- a schema of 0 columns is legal (map over an empty input, whose schema is marked unknown)
  local z = P.collect(O.map(S.fromrows(S.schema({"a"}), {}), function() return P.rec({"b"}, {b = 1}) end))
  ok("zero-columns", z.schema.n == 0 and z.n == 0 and S.schema({}).n == 0 and z.schema.unknown == "map", z.schema.n)
  ok("zero-columns-hint", raises(function() O.select(z, {"b"}) end, "map%(columns = "))
  -- map with its columns given: over no rows they are the schema, and fn is never called
  local calls = 0
  local zb = P.collect(O.map(S.fromrows(S.schema({"a"}), {}), function() calls = calls + 1 return P.rec({"b"}, {b = 1}) end, {"b"}))
  ok("map-cols-empty", zb.schema.n == 1 and zb.schema.cols[1] == "b" and calls == 0 and not zb.schema.unknown, zb.schema.n)
  -- a pending stream: made, it calls nothing; its schema resolves once (one row read and kept)
  local cnt = {0}
  local ps = O.map(gen(5, cnt), function(c, i) calls = calls + 1 return P.rec({"x"}, {x = c[i][1]}) end)
  ok("pending-made", P.pending(ps) and calls == 0 and cnt[1] == 0, calls)
  ok("pending-schema", ps.schema.cols[1] == "x" and calls == 1 and not P.pending(ps), calls)
  local _ = ps.schema
  local pt = P.collect(ps)
  ok("pending-read", calls == 5 and pt.n == 5 and pt.chunks[1][1][1] == 1, calls)
  -- a failing resolve raises again on schema and on nx, never reads as empty
  local fs = O.map(gen(3), function() error({tstore = "x", msg = "boom"}, 0) end)
  ok("pending-fail", raises(function() return fs.schema end, "boom"))
  ok("pending-fail-schema", raises(function() return fs.schema end, "boom"))
  ok("pending-fail-nx", raises(function() return fs.nx(1) end, "boom"))
  -- closing an unresolved stream closes its source and calls nothing
  local closed = false
  local src = P.new(S.schema({"a"}), function() return S.mkchunk(S.schema({"a"}), {{1}}, 1) end, function() closed = true end)
  local cs = O.map(src, function() calls = calls + 1 return P.rec({"y"}, {y = 1}) end)
  local c0 = calls
  cs.cl()
  ok("pending-close", closed and calls == c0, closed)
  -- an operator that keeps the schema is pending through it; take(0) reads nothing
  local c1 = calls
  local tk = O.take(O.filter(O.map(gen(3), function(c, i) calls = calls + 1 return P.rec({"x"}, {x = 1}) end), function() return true end), 0)
  ok("pending-take0", P.pending(tk) and tk.nx(10) == nil and calls == c1, calls - c1)
  -- P.defer: build runs at the first read
  local built = 0
  local df = P.defer(function() built = built + 1 return gen(2) end, {})
  ok("defer", built == 0 and df.schema.cols[1] == "i" and built == 1 and P.collect(df).n == 2 and built == 1, built)
  -- group, distinct, transpose, map, setcol, explode, takeWhile, drop, dropColumns
  local g = S.fromrows(S.schema({"a", "b"}), {{"x", 1}, {"y", 2}, {"x", 3}})
  local keys, groups = O.group(g, "a")
  ok("group", #keys == 2 and keys[1] == "x" and groups.x.n == 2 and groups.y.n == 1, #keys)
  local d = O.distinct(S.fromrows(S.schema({"a"}), {{1}, {1.0}, {"1"}, {1}, {0.0 / 0.0}, {0.0 / 0.0}, {nil}, {nil}}))
  ok("distinct", d.n == 5, d.n)
  local tr = O.transpose(g)
  ok("transpose", tr.n == 2 and tr.schema.cols[4] == "column3" and tr.chunks[1][1][1] == "a", tr.n)
  local mp = P.collect(O.map(g, function(c, i) return P.rec({"b2"}, {b2 = c[i][2] * 2}) end))
  ok("map", mp.n == 3 and mp.chunks[1][3][1] == 6, mp.n)
  ok("map-keys", raises(function()
    P.collect(O.map(g, function(c, i)
      return i == 1 and P.rec({"a"}, {a = 1}) or P.rec({"z"}, {z = 1})
    end))
  end, "first result"))
  local up = P.collect(O.setcol(g, "b", function(old) return old + 100 end, "update", true))
  ok("update", up.chunks[1][1][2] == 101 and g.chunks[1][1][2] == 1, up.chunks[1][1][2])
  local ins = P.collect(O.setcol(g, "c", 0, "insert"))
  ok("insert", ins.schema.n == 3 and ins.chunks[1][2][3] == 0, ins.schema.n)
  ok("insert-exists", raises(function() O.setcol(g, "a", 0, "insert") end, "exists"))
  local ex = P.collect(O.explode(S.fromrows(S.schema({"a", "l"}), {{1, {t = "list", n = 2, "p", "q"}}, {2, {t = "list", n = 0}}, {3, "r"}}), "l"))
  ok("explode", ex.n == 3 and ex.chunks[1][2][2] == "q" and ex.chunks[1][3][2] == "r", ex.n)
  local tw = P.collect(O.takeWhile(gen(100), function(c, i) return c[i][1] < 4 end))
  ok("takeWhile", tw.n == 3, tw.n)
  local dr = P.collect(O.drop(gen(10), 7))
  ok("drop", dr.n == 3 and dr.chunks[1][1][1] == 8, dr.n)
  local dc = O.dropColumns(g, {"a"})
  ok("dropColumns", dc.schema.n == 1 and dc.schema.cols[1] == "b", dc.schema.n)
  ok("nocol", raises(function() O.select(g, {"zz"}) end, "no column 'zz'"))
  -- sort: stable on equal keys, two keys, descending
  local st = O.sort(S.fromrows(S.schema({"a", "b"}), {{2, "x"}, {1, "y"}, {2, "a"}, {1, "b"}}), {{"a", desc = true}, {"b"}})
  local c = st.chunks[1]
  ok("sort-keys", c[1][2] == "a" and c[2][2] == "x" and c[3][2] == "b" and c[4][2] == "y", c[1][2])
  -- the one-key fast path gives cmp's order: numbers with NaN and nulls, strings with nulls, both directions
  local seed = 7
  local function rnd(n) seed = (seed * 1103515245 + 12345) % 2147483648 return seed % n end
  for _, kind in ipairs({"num", "str"}) do
    local rs = {}
    for i = 1, 3000 do
      local x = rnd(20)
      local v = x == 0 and nil or x == 1 and M or (kind == "num" and (x == 2 and 0.0 / 0.0 or x == 3 and math.huge or (x % 2 == 0 and rnd(50)
          or rnd(50) + 0.0)) or "s" .. rnd(40))
      rs[i] = {v, i}
    end
    local tt = S.fromrows(S.schema({"v", "i"}), rs)
    for _, desc in ipairs({false, true}) do
      local fast = O.sort(tt, {{"v", desc = desc}})
      local slow = O.sort(tt, {{"v", desc = desc}}, {cmp = O.cmp})
      local same = true
      for q = 1, 3000 do local ca, ia = S.locate(fast, q) local cb, ib = S.locate(slow, q) if ca[ia][2] ~= cb[ib][2] then same = false break end end
      ok("sort-fast-" .. kind .. (desc and "-desc" or ""), same, "differs from cmp")
    end
  end
end

-- rendering, paging, MISSING ---------------------------------------------------------------------------------------
do
  local rows = {} for i = 1, 5000 do rows[i] = {i} end
  local t = S.fromrows(S.schema({"a"}), rows)
  local txt, info = F.render(t, {from = 20, rows = 10})
  local first = txt:match("\n│ (%d+) │")
  ok("page", info.shown == 10 and info.more and first == "20", tostring(first))
  local cnt = {0}
  local s = gen(1000000, cnt)
  local _, i2 = F.render(s, {rows = 5})
  ok("page-stream", i2.shown == 5 and i2.more and cnt[1] <= 6, cnt[1])
  local c = s.nx(1)
  ok("page-stream-continues", c and c[1][1] == 6, c and c[1][1])
  s.cl()
  local cut = F.render(S.fromrows(S.schema({"a"}), {{string.rep("w", 50)}}), {cellmax = 10})
  ok("cap-cell", cut:find("wwwwwwwww…", 1, true) ~= nil, cut)
  local wide = {} for j = 1, 30 do wide[j] = "column" .. j end
  local wt = S.fromrows(S.schema(wide), {wide})
  local wtxt = F.render(wt, {width = 80})
  local maxw = 0 for l in wtxt:gmatch("[^\n]+") do local w = F.width(l) if w > maxw then maxw = w end end
  ok("cap-width", maxw <= 80 and wtxt:find("…", 1, true) ~= nil, maxw)
  local mt = P.fromrecords({t = "list", n = 2, P.rec({"a"}, {a = 1}), P.rec({"b"}, {b = 2})})
  ok("missing", mt.chunks[1][1][2] == M and mt.chunks[1][2][1] == M, "cells")
  local back = P.torecords(mt)
  ok("missing-record", #back[1].k == 1 and back[1].k[1] == "a" and #back[2].k == 1, #back[1].k)
end

-- a Table crossing a strand comes back a Table; a stream is refused --------------------------------------------------
do
  local t = S.fromrows(S.schema({"a", "b"}), {{1, M}, {2, "x"}})
  local W = R.worker[[local St, a = ... local S = R.pure("tstore") local t = a.t
    return {istable = S.istable(t), n = t.n, miss = t.chunks[1][1][2] == vp.MISSING, t = t}]]
  local st, r = R.waitfor(R.cur, R.strand(R.cur, W, nil, false, {t = t}))
  ok("table-there", st == 0 and r.istable and r.n == 2 and r.miss, st)
  ok("table-back", r and S.istable(r.t) and r.t ~= t and r.t.chunks[1][2][2] == "x" and r.t.chunks[1][1][2] == M, r and tostring(getmetatable(r.t)))
end

-- a closed or exhausted stream lets go of its source: P.of's Table can be collected while the stream is still held

do
  local function weakof(finish)
    local w = setmetatable({}, {__mode = "v"})
    local t = S.fromrows(S.schema({"a"}), {{1}, {2}, {3}})
    w[1] = t.chunks
    local s = P.of(t) t = nil
    finish(s)
    collectgarbage() collectgarbage()
    return w[1] == nil, s
  end
  local gone, s1 = weakof(function(s) while s.nx() do end end)
  ok("stream-eof-drops-source", gone and s1 ~= nil)
  local gone2, s2 = weakof(function(s) s.nx(1) s.cl() end)
  ok("stream-close-drops-source", gone2 and s2 ~= nil)
end
