-- SPDX-License-Identifier: MIT
-- t/table/run.sh: values of tables crossing strands (core/vp.c): vp.MISSING as itself, a registered type rebuilt with its
-- metatable on the far side, a refused type naming why. Run as dsh --dialect lua xcross.lua, on a thread strand and
-- with DSH_NOUNSHARE=1 (a process strand). Prints one "ok NAME" or "BAD NAME: why" per check. MIT
local function ok(n, c, why) print((c and "ok " or "BAD ") .. n .. (c and "" or ": " .. tostring(why))) end
local M = vp.MISSING
ok("missing-type", type(M) == "userdata" and M == vp.MISSING, type(M))

-- MISSING out and back, inside tables and as the value itself
local W = R.worker[[local S, a = ... return {a[1] == vp.MISSING, a.m == vp.MISSING, vp.MISSING, {vp.MISSING}}]]
local st, r = R.waitfor(R.cur, R.strand(R.cur, W, nil, false, {M, m = M}))
ok("missing-there", st == 0 and r[1] == true and r[2] == true, st)
ok("missing-back", r and r[3] == M and r[4][1] == M, r and tostring(r[3]))

-- a registered type: crosses as a copy of its contents, and comes back with its metatable (a stand-in carries the
-- name where the type is not loaded); sharing inside the value is kept
local REBUILT = 0
local MT = {__index = {kind = function() return "xt" end}, __xrebuild = function(t) REBUILT = REBUILT + 1 t.rebuilt = true end}
vp.xtype(MT, "xtest.T")
local shared = {1, 2}
local v = setmetatable({a = shared, b = shared, n = 3}, MT)
local W2 = R.worker[[local S, a = ... local m = getmetatable(a.v) return {v = a.v, mt = m ~= nil, same = a.v.a == a.v.b, n = a.v.n, list = {a.v, a.v}}]]
st, r = R.waitfor(R.cur, R.strand(R.cur, W2, nil, false, {v = v}))
ok("xtype-there", st == 0 and r.mt and r.same and r.n == 3, st)
ok("xtype-back", r and getmetatable(r.v) == MT and r.v:kind() == "xt" and r.v ~= v and r.v.a == r.v.b, r and tostring(getmetatable(r.v)))
ok("xtype-back-shared", r and r.list[1] == r.list[2] and getmetatable(r.list[1]) == MT, "sharing")
-- the type's rebuild ran once for the one value that came back (it charges the receiving state's budget)
ok("xtype-rebuild", REBUILT == 1 and r.v.rebuilt == true and v.rebuilt == nil, REBUILT)

-- a refused type: the launch names why (a thread strand on its standard error, status 125; a process strand's launch
-- fails with it), as does a result
local SMT = {}
vp.xtype(SMT, false, "a TableStream cannot cross to a strand: toTable() reads it into a Table first")
local s = setmetatable({}, SMT)
local W3 = R.worker[[local S, a = ... return a]]
-- (the launch: run.sh checks what it says, with XC=launch)
if os.getenv("XC") == "launch" then R.waitfor(R.cur, R.strand(R.cur, W3, nil, false, {s = s})) return end
local W4 = R.worker[[local S, a = ... local m = setmetatable({}, {}) vp.xtype(getmetatable(m), false, "refused: toTable()") return {m}]]
st, r = R.waitfor(R.cur, R.strand(R.cur, W4, nil, false, 1))
ok("refuse-result", type(r) == "table" and tostring(r.__xerr or ""):find("toTable()", 1, true), r and (r.__xerr or r[1]))
