-- SPDX-License-Identifier: MIT
-- t/usand.sh: the trusted side, shaped like lib/rt/dsh3.lua (dispatch = guard(pcall(O[op], ...)), the run inside a pcall),
-- and the scripts of the untrusted side. One scenario per process: usand driver.lua NAME. It prints "ok NAME" or "BAD NAME: why";
-- a crash or a hang is a failure too. Scenarios cover handles, a signal
-- near the trusted state's cap and a sweep over out-of-memory points.
local US, probe = require("usand"), require("probe")
local scenario = arg[1]
local CAP = 8 << 20
local ERRMT, OBJMT, OBJMTX = {}, {}, {}
local CLASSES = {[OBJMTX] = "obj"}
local function say(...) io.stderr:write(table.concat({...}, ""), "\n") end
local O, NOTES, BAD = {}, {}, {}
local function guard(ok, ...) if ok then return ... end error((...), 0) end
local function dispatch(op, ...) local f = O[op] if not f then error("no such call " .. tostring(op), 0) end return guard(pcall(f, ...)) end
function O.log(s) say("  [U] ", tostring(s)) end
function O.note(k, v) NOTES[k] = v end
function O.noop() return true end
-- a callback's argument crosses T -> U as ucall's
function O.call(f, size) return f(string.rep("x", size)) end
-- a bridge result crosses T -> U as bridge's
function O.big(size) return string.rep("z", size) end
-- two callbacks in one op, as finish, test and watch do
function O.call2(f1, f2)
  local a = f1()
  if scenario:find("where") then NOTES.where = tostring(US.where()) end
  local b, c = f2() return c end
KEEP = {c = false}
local function chain() local n = KEEP.c while true do n = {n} KEEP.c = n end end
-- T's growth for the script, up to its cap
function O.fill() pcall(chain) return true end
function O.unfill() KEEP.c = false collectgarbage() return true end
-- T runs out of memory in an op: its error is Lua's own text, emptied again before it goes out
function O.hog() local ok, e = pcall(chain) KEEP.c = false collectgarbage() error(e, 0) end
function O.callfill(f) pcall(chain) local ok, e = pcall(f) KEEP.c = false collectgarbage() NOTES.callfill = tostring(ok) .. " " .. tostring(e) return e end
-- a callback's results do not fit in T (full), then the same callback again with T emptied
function O.callfill2(f) pcall(chain) local a1, b1, c1 = pcall(f) KEEP.c = false collectgarbage() local a2, b2, c2 = pcall(f)
  local function v(x) return type(x) == "string" and #x > 100 and #x or tostring(x) end
  NOTES.callfill2 = v(a1) .. "," .. v(b1) .. "," .. v(c1) .. " " .. v(a2) .. "," .. v(b2) .. "," .. v(c2) return true end
-- a signal arrives while T is full and a callback runs
function O.sigfill(f) pcall(chain) probe.sig(true) local ok, e = pcall(f) KEEP.c = false collectgarbage() return ok, e end
local POOL = {}
function O.prep(n) for i = 1, n do POOL[i] = setmetatable({i = i}, OBJMTX) end return true end
function O.mk(i) return POOL[i] end
function O.mkmany(n) local t = {} for i = 1, n do t[i] = {POOL[(i - 1) % #POOL + 1], s = "v" .. i} end return t end
function O.same(h, i) return rawequal(h, POOL[i]) end
function O.callobj(f, i) return f(POOL[i], {POOL[i], POOL[i]}) end
function O.calln(f, k) local r for i = 1, k do r = f(i) end return r end
-- an error whose __index raises (always, or from its second read on)
local MM = 0
function O.throwmm(mode) error(setmetatable({}, {__index = function(t, k) MM = MM + 1 if mode == "always" or MM > 1 then error("boom from __index", 0) end return nil end}), 0) end
-- crossings whose pass 2 fails, each with a fresh object in it
local DEEP = {} for i = 1, 60 do DEEP = {DEEP} end
function O.freshdeep() return {setmetatable({}, OBJMTX), DEEP} end
function O.throwfn() error(function() end, 0) end
function O.callfresh(f) return f(setmetatable({}, OBJMTX), DEEP) end
function O.freshbig(n) return setmetatable({}, OBJMTX), string.rep("b", n) end
local OBJS = {[0] = 0}
function O.nobjs() local n = 0 for _ in pairs(OBJS) do n = n + 1 end return n end
local prelude = [[
local bridge, stopping, release, H, EM, args, here, mark, left, trace, isstop, MISSING = ...
H.__gc = function(h) local id = rawget(h, 1) if math.type(id) == "integer" and id > 0 then release(id) end end
local function call(...) local r = table.pack(bridge(...)) if not r[1] then error(r[2], 0) end return table.unpack(r, 2, r.n) end
return setmetatable({bridge = bridge, call = call, mark = mark, left = left, isstop = isstop, MISSING = MISSING}, {__index = _G}) ]]
local CODE, WANT = {}, {}
local function fine(r) return r[1] == true end
local function fails(msg) return function(r) return r[1] == false and r[2] == msg end end
-- hole 1: a callback's argument does not fit in U (ucall's out)
CODE.hole1 = [[
local cb = mark(function(s) return #s end)
local hog = {} while left() > 1500000 do hog[#hog + 1] = string.rep("y", 200000) end
local ok, a, b = pcall(call, "call", cb, 3000000)
call("note", "call", tostring(ok) .. " " .. tostring(a) .. " " .. tostring(b))
hog = nil
error("the script fails afterwards", 0) ]]
WANT.hole1 = function(r) return fails("the script fails afterwards")(r) and NOTES.call and not NOTES.call:find("3000000") end
-- hole 2: a fiber's bridge result does not fit (bridge's out); later callbacks still run
CODE.hole2 = [[
local hog = {} while left() > 1500000 do hog[#hog + 1] = string.rep("y", 200000) end
local cb1 = mark(function()
  local co = coroutine.create(function() return call("big", 3000000) end) local ok, e = coroutine.resume(co)
  call("note", "fiber", tostring(ok) .. " " .. tostring(e) .. " " .. coroutine.status(co))
  hog = nil collectgarbage() collectgarbage() return "cb1 done" end)
local cb2 = mark(function() return "cb2 ran" end)
call("note", "call2", tostring((call("call2", cb1, cb2)))) ]]
WANT.hole2 = function(r) return fine(r) and NOTES.call2 == "cb2 ran" and NOTES.fiber == "false not enough memory dead" end
-- 06's use after free: a fiber's bridge fails on a too deep argument, the fiber dies, the next callback runs
CODE.ce = [[
local deep = {} for i = 1, 60 do deep = {deep} end
local cb1 = mark(function()
  local co = coroutine.create(function() return call("noop", deep) end) local ok, e = coroutine.resume(co)
  call("note", "fiber", tostring(ok) .. " " .. tostring(e) .. " " .. coroutine.status(co))
  co = nil collectgarbage() collectgarbage() return "cb1 done" end)
local cb2 = mark(function() return "cb2 ran" end)
call("note", "call2", tostring((call("call2", cb1, cb2)))) ]]
WANT.ce = function(r) return fine(r) and NOTES.call2 == "cb2 ran" and NOTES.fiber:find("^false .*too large or too deep for a command dead$") end
CODE["ce-where"] = CODE.ce
WANT["ce-where"] = function(r) return WANT.ce(r) and NOTES.where == "probe:7" end
CODE.ce_nogc = CODE.ce:gsub("collectgarbage%(%) collectgarbage%(%) ", "")
WANT.ce_nogc = WANT.ce
CODE.ce_main = [[
local deep = {} for i = 1, 60 do deep = {deep} end
local cb1 = mark(function() local ok, e = pcall(call, "noop", deep) collectgarbage() return "cb1: " .. tostring(e) end)
local cb2 = mark(function() return "cb2 ran" end)
call("note", "call2", tostring((call("call2", cb1, cb2)))) ]]
WANT.ce_main = function(r) return fine(r) and NOTES.call2 == "cb2 ran" end
-- T at its cap while new handles go out (the closure and the ids were allocated where T could not raise)
CODE.hole4top_stale = [[
local deep = {} for i = 1, 60 do deep = {deep} end
call("prep", 400)
local ok, e = pcall(call, "noop", deep)
local hs, bad = {}, 0 for i = 1, 400 do call("fill") local ok, h = pcall(call, "mk", i) if ok then hs[#hs + 1] = {h, i} else bad = bad + 1 end end
call("unfill") local same = 0 for _, p in ipairs(hs) do if call("same", p[1], p[2]) then same = same + 1 end end
call("note", "tries", #hs + bad) call("note", "same", same == #hs) ]]
WANT.hole4top_stale = function(r) return fine(r) and NOTES.tries == 400 and NOTES.same == true end
CODE.hole4top_nostale = CODE.hole4top_stale:gsub("local ok, e = pcall%(call, \"noop\", deep%)\n", "")
WANT.hole4top_nostale = WANT.hole4top_stale
CODE.hole4nested = [[
local cb = mark(function() local r for i = 1, 400 do local ok, e = pcall(call, "noop") r = e end return "cb done: " .. tostring(r) end)
call("callfill", cb)
call("note", "after", tostring(select(2, pcall(error, "caught", 0))))
error("the script fails afterwards", 0) ]]
WANT.hole4nested = function(r) return fails("the script fails afterwards")(r) and NOTES.after == "caught" end
-- a signal while T is at its cap and the script runs in a callback: it must still stop the script
CODE.sigcb = [[
local cb = mark(function() local n = 0 while true do n = n + 1 end end)
call("sigfill", cb) call("note", "notstopped", true) ]]
WANT.sigcb = function(r) return r[1] == false and type(r[2]) == "table" and r[2].k == "sig" and not NOTES.notstopped end
-- handles: one per object while it lives, a collected handle's id is not released under a newer handle
CODE.handles = [[
call("prep", 50)
local h1, h2 = call("mk", 1), call("mk", 1) local same = rawequal(h1, h2) and call("same", h1, 1)
h1, h2 = nil, nil collectgarbage() collectgarbage()
local h3 = call("mk", 1) same = same and call("same", h3, 1)
for i = 1, 3000 do local k = i % 50 + 1 local h = call("mk", k) if not call("same", h, k) then same = false end
  if i % 7 == 0 then h = nil collectgarbage("step", 4) end if i % 101 == 0 then collectgarbage() end end
local t = call("mkmany", 200) for i = 1, 200 do if not call("same", t[i][1], (i - 1) % 50 + 1) then same = false end end
local cb = mark(function(o, l) return rawequal(o, l[1]) and rawequal(o, l[2]) and o end)
local ok, o = call("callobj", cb, 7) same = same and ok and call("same", o, 7)
call("note", "same", same) ]]
WANT.handles = function(r) return fine(r) and NOTES.same == true end
-- the error of a call has an __index that raises; control is classified with raw reads, in a callback too
CODE.mm = [[
local ok, e = pcall(call, "throwmm", "second")
call("note", "mm", tostring(ok) .. " " .. tostring(e))
error("the script fails afterwards", 0) ]]
WANT.mm = function(r) return fails("the script fails afterwards")(r) and NOTES.mm and NOTES.mm:find("^false ") end
CODE.mm_cb = [[
local cb = mark(function() local ok, e = pcall(call, "throwmm", "always") return tostring(e) end)
local ok, e = pcall(call, "calln", cb, 2)
call("note", "mm", tostring(ok) .. " " .. tostring(e))
error("the script fails afterwards", 0) ]]
WANT.mm_cb = function(r) return fails("the script fails afterwards")(r) and NOTES.mm == "true true" end
-- the results of a callback raise in T (out of memory); the crossing is undone all the same (U's stack: the second
-- call needs the memory the first one's result held)
CODE.resoom = [[
local s = string.rep("r", 3000000)
local cb = mark(function() return s .. "x" end)
call("callfill2", cb) ]]
WANT.resoom = function(r) say("  resoom: ", tostring(NOTES.callfill2)) return fine(r) and NOTES.callfill2 == "false,not enough memory,nil true,true,3000001" end
-- code that is not a string is refused before the state starts, a number is taken as its string
CODE.argnil = false
WANT.argnil = function(r) return r[1] == "raised" and tostring(r[2]):find("bad argument #7") end
-- T's "not enough memory" reaches the script naming T's limit, not the script's own
CODE.tmem = [[
local ok, e = pcall(call, "hog")
call("note", "tmem", tostring(ok) .. " " .. tostring(e)) ]]
WANT.tmem = function(r) return fine(r) and tostring(NOTES.tmem):find("^false not enough memory on the runtime's side of the script: ") end
CODE.argnum = 42
WANT.argnum = function(r) return r[1] == false and tostring(r[2]):find("probe:1:") end
-- crossings whose second pass fails leave no ids behind
CODE.idleak = [[
call("prep", 4)
local cb = mark(function(o, d) return o end)
local n0 = call("nobjs")
for i = 1, 300 do pcall(call, "freshdeep") pcall(call, "throwfn") pcall(call, "callfresh", cb) end
local hog = {} while left() > 300000 do hog[#hog + 1] = string.rep("y", 50000) .. #hog end
for i = 1, 100 do pcall(call, "freshbig", 1000000) end
hog = nil collectgarbage()
call("note", "grew", call("nobjs") - n0) ]]
WANT.idleak = function(r) say("  idleak: grew ", tostring(NOTES.grew)) return fine(r) and NOTES.grew and NOTES.grew <= 8 end
-- every out-of-memory point: U at many fill levels, each crossing kind, in fibers and callbacks, T full or not
CODE.oomsweep = [[
call("prep", 64)
local deep = {} for i = 1, 60 do deep = {deep} end
local cb = mark(function(s, t) local x = {} for i = 1, #s // 64 do x[i] = i end return s, t, x end)
local runs = 0
local function try(n, tfull)
  if tfull then call("fill") end
  pcall(call, "big", n) pcall(call, "mkmany", n // 64) pcall(call, "call", cb, n) pcall(call, "noop", deep)
  pcall(call, "noop", string.rep("a", n)) pcall(call, "callobj", cb, 3)
  local co = coroutine.wrap(function() pcall(call, "big", n) pcall(call, "call", cb, n) pcall(call, "noop", deep) return call("mk", 2) end)
  pcall(co)
  if tfull then call("unfill") end runs = runs + 1 end
for _, want in ipairs({3000000, 1000000, 400000, 150000, 60000, 20000, 6000, 2000, 500}) do
  local hog = {} local ok = pcall(function() while left() > want do hog[#hog + 1] = string.rep("h", math.min(100000, math.max(16, (left() - want) // 2)) + #hog) end end)
  for _, n in ipairs({100, 5000, 60000, 500000, 2500000}) do pcall(try, n, false) pcall(try, n, true) end
  hog = nil collectgarbage() end
call("note", "runs", runs) ]]
WANT.oomsweep = function(r) return fine(r) and (NOTES.runs or 0) > 0 end
-- vp.MISSING crosses both ways as itself: as a result, inside a table, as an argument, and through a callback
function O.miss() return probe.missing(), {probe.missing(), 1} end
function O.ismiss(x, t) NOTES.miss = x == probe.missing() and t[1] == probe.missing() return true end
function O.callmiss(f) local ok, a, t = f(probe.missing(), {probe.missing()}) NOTES.cbmiss = ok == true and a == probe.missing() and t[1] == probe.missing() return true end
CODE.missing = [[
local m, t = call("miss")
call("note", "u", tostring(type(m) == "userdata" and m == t[1] and t[2] == 1))
call("ismiss", m, t)
call("callmiss", mark(function(a, t) return a, t end))
-- the prelude's MISSING is the bridge's; thrown, it is an ordinary error, not the runtime's stop
call("note", "pre", tostring(m == MISSING))
local ok, e = pcall(error, MISSING)
call("note", "thrown", tostring(not ok and e == MISSING and not isstop(e) and not isstop({}) and not isstop("x")))
local ok2, e2 = pcall(call, "throwmiss")
call("note", "fromt", tostring(not ok2 and e2 ~= MISSING and not isstop(e2))) ]]
function O.throwmiss() error(probe.missing(), 0) end
WANT.missing = function(r) return fine(r) and NOTES.u == "true" and NOTES.miss == true and NOTES.cbmiss == true and NOTES.pre == "true" and NOTES.thrown == "true" and NOTES.fromt == "true" end
-- a handle whose object has __release is collected in a callback while T is full: the release waits in the pending
-- table (made before the run) and runs at the outermost bridge's end; nothing is allocated on T under its cap
local RPOOL, RELEASED = {}, 0
local OBJMTR = {__release = function(o) RELEASED = RELEASED + 1 end}
CLASSES[OBJMTR] = "robj"
function O.prepr(n) for i = 1, n do RPOOL[i] = setmetatable({i = i}, OBJMTR) end return true end
function O.mkr(i) return RPOOL[i] end
function O.dropr() RPOOL = {} collectgarbage() return true end
function O.fillcall(f) local ok, e = pcall(f) KEEP.c = false collectgarbage() NOTES.fillcall = tostring(ok) .. " " .. tostring(e) return true end
function O.nrel() return RELEASED end
CODE.relfull = [[
call("prepr", 300)
local hs = {} for i = 1, 300 do hs[i] = call("mkr", i) end
call("dropr")
local cb = mark(function() call("fill") hs = nil collectgarbage() collectgarbage() pcall(call, "unfill") return "cb" end)
call("fillcall", cb)
call("note", "rel", call("nrel")) ]]
CODE.reltop = [[
call("prepr", 300)
local hs = {} for i = 1, 300 do hs[i] = call("mkr", i) end
call("dropr")
call("note", "t", type(hs[1]))
hs = nil collectgarbage() collectgarbage() call("noop")
call("note", "rel", call("nrel")) ]]
WANT.reltop = function(r) say("  reltop: ", tostring(NOTES.rel), " ", tostring(NOTES.t)) return fine(r) and NOTES.rel == 300 end
WANT.relfull = function(r) say("  relfull: ", tostring(NOTES.rel), " ", tostring(NOTES.fillcall)) return fine(r) and NOTES.rel == 300 and NOTES.fillcall == "true true" end
if CODE[scenario] == nil then say("usand: no scenario ", tostring(scenario)) os.exit(2) end
local f0, ud0 = probe.allocf()
local e0 = probe.errjmp()
local ok, err = pcall(function()
  local e1, c1 = probe.errjmp(), probe.nccalls()
  local code = CODE[scenario] if code == false then code = nil end
  local r = table.pack(pcall(US.run, dispatch, OBJS, CLASSES, ERRMT, OBJMT, prelude, code, {}, "=probe", CAP, 0))
  if r[1] then table.remove(r, 1) r.n = r.n - 1 else r = {"raised", r[2]} end
  local e2, c2 = probe.errjmp(), probe.nccalls()
  local f1, ud1 = probe.allocf()
  say("[T] run -> ", tostring(r[1]), ", ", tostring(r[2]))
  if e1 ~= e2 then BAD[#BAD + 1] = "T's errorJmp changed" end
  if c1 ~= c2 then BAD[#BAD + 1] = "T's nCcalls changed" end
  if f1 ~= f0 or ud1 ~= ud0 then BAD[#BAD + 1] = "T's allocator not restored" end
  -- the account took T on for the run only: all it was charged is given back
  if os.getenv("USAND_ACCT") and probe.acct() ~= 0 then BAD[#BAD + 1] = "the account holds " .. probe.acct() .. " bytes after the run" end
  if not WANT[scenario](r) then local n = {} for k, v in pairs(NOTES) do n[#n + 1] = k .. "=" .. tostring(v) end table.sort(n)
    BAD[#BAD + 1] = "unexpected result " .. tostring(r[1]) .. ", " .. tostring(r[2]) .. " (" .. table.concat(n, "; ") .. ")" end
  error("an error raised in T after the run", 0) end)
if ok or err ~= "an error raised in T after the run" then BAD[#BAD + 1] = "driver pcall: " .. tostring(err) end
if probe.errjmp() ~= e0 then BAD[#BAD + 1] = "T's errorJmp differs at top" end
-- reuse the C stack and allocate: a dangling allocator or handler would show here
local function deepf(n) if n == 0 then local t = {} for i = 1, 1000 do t[i] = string.rep("q", i) end return #t end return select(2, pcall(deepf, n - 1)) end
if deepf(60) ~= 1000 then BAD[#BAD + 1] = "stack reuse" end
KEEP = nil collectgarbage()
if #BAD == 0 then print("ok " .. scenario) else print("BAD " .. scenario .. ": " .. table.concat(BAD, "; ")) end
