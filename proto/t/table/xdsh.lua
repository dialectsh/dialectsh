-- SPDX-License-Identifier: MIT
-- t/table/run.sh: dsh's table values crossing a strand: a Table (tstore.Table) and a Row (dtable.Row)
-- are copied there and back with their metatables, the dsh methods work on the copies, the original is untouched; a
-- TableStream is refused, naming toTable(). Run as dsh --dialect lua xdsh.lua, on a thread strand and with
-- DSH_NOUNSHARE=1 (a process strand). Prints one "ok NAME" or "BAD NAME: why" per check. MIT
local function ok(n, c, why) print((c and "ok " or "BAD ") .. n .. (c and "" or ": " .. tostring(why))) end
local D = R.need("dsh")
local TB = D.ext("dtable")
local S = R.pure("tstore")

local s = S.schema({"name", "size"}, {"string", "int"})
local t = S.fromrows(s, {{"a", 1}, {"b", 2}, {"c", 3}})
local W = R.worker[[local S, a = ... local t = a.t
  local n = 0 for _, c in ipairs(t.chunks) do n = n + c.n end
  a.t.chunks[1][1][1] = "changed"
  return {t = a.t, n = n, mt = getmetatable(a.t) ~= nil, row = a.row}]]
local r0 = TB.ROW and setmetatable({c = t.chunks[1], i = 2}, TB.ROW)
local st, r = R.waitfor(R.cur, R.strand(R.cur, W, nil, false, {t = t, row = r0}))
ok("table-there", st == 0 and r.n == 3 and r.mt, st)
ok("table-back", r and TB.istable(r.t) and r.t ~= t and r.t.n == 3, r and tostring(getmetatable(r.t)))
ok("table-original", t.chunks[1][1][1] == "a", t.chunks[1][1][1])
ok("table-copy-changed", r and r.t.chunks[1][1][1] == "changed", "copy")
ok("row-back", r and getmetatable(r.row) == TB.ROW and r.row.c[2][1] == "b", r and tostring(getmetatable(r.row)))
-- the dsh side reads the copies: a column of the Table, a cell of the Row
local good, e = pcall(function() return TB.take(r.t).nx(10) end)
ok("table-reads", good and e and e.n == 3, e)
-- a stream is refused at the launch, naming toTable() (run.sh checks what it says, with XC=launch)
if os.getenv("XC") == "launch" then R.waitfor(R.cur, R.strand(R.cur, R.worker[[return 1]], nil, false, {s = TB.take(t)})) end
