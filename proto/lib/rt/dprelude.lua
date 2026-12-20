-- SPDX-License-Identifier: MIT
-- runs inside the state of an untrusted dsh script (level 3): loads the pure runtime and builds __d and __sh on the bridge. MIT
-- Only text and plain data come in; the runtime's objects are handles {id, class}. Trusted side and value forms: lib/rt/dsh3.lua.
-- isstop(e): the runtime's stop that unwinds the script (never another userdata: vp.MISSING crosses too, as MISSING)
local bridge, _, release, H, _, _, here, mark, left, trace, isstop, MISSING, arity = ...
local setmetatable, getmetatable, rawget, rawset, rawequal, type, tostring, error, pcall, select, next, load, collectgarbage = setmetatable,
    getmetatable, rawget, rawset, rawequal, type, tostring, error, pcall, select, next, load, collectgarbage
local pack, unpack, concat, xpcall = table.pack, table.unpack, table.concat, xpcall
local G = {} for k, v in next, _G do G[k] = v end
string.dump = nil getmetatable("").__metatable = "string"
local DEEP, NODES = 40, 1000000
local dec
local function decerr(e)                          -- an error from the runtime: text, a handle (a command failure), a thrown value
  if type(e) ~= "table" then return e end
  if getmetatable(e) == "handle" then return e end
  if e.T then local ok, v = pcall(dec, e) if ok then return v end end
  return "error" end
local function results(ok, ...) if ok then return ... end error(decerr((...)), 0) end
local function call(op, ...) return results(bridge(op, ...)) end
-- async tasks (spec/16 8): the scheduler runs in this state (lib/pure/dsched.lua). A blocking operation of the
-- runtime, while a task lives, starts in a coroutine on the trusted side (op "y"): it answers at once, or with a token
-- this side waits for (op "wait": the one bridge wait), then takes the answer ("yget"). A cancelled wait ends the
-- token's work ("ycancel": its jobs end at once)
local core
local function ycall(op, ...)
  local S = core.SCHED
  if not (S and S.active()) then return call(op, ...) end
  local r = pack(call("y", S.current() ~= nil, op, ...))
  if r[1] ~= "wait" then return unpack(r, 2, r.n) end
  local tok = r[2]
  local ok, e = pcall(S.wait, {jobs = {tok}})
  if not ok then pcall(call, "ycancel", tok) error(e, 0) end
  r = pack(call("yget", tok)) return unpack(r, 2, r.n) end
-- handles
local function wrapfn(h) return function(...) return call("fn", h, ...) end end
H.__metatable = "handle" H.__name = nil
H.__close = function(h) call("close", h) end
local mtype = math.type
H.__gc = function(h) local id = rawget(h, 1) if mtype(id) == "integer" and id > 0 then release(id) end end
-- the pure runtime, in environments of its own
local function env()
  local e = {}
  for n in ("assert error ipairs pairs next select type tostring tonumber rawget rawset rawequal rawlen setmetatable getmetatable pcall xpcall"):gmatch("%S+") do
    e[n] = G[n]
  end
  for _, n in next, {"string", "table", "math", "utf8", "coroutine"} do local c = {} for k, v in next, G[n] do c[k] = v end e[n] = c end
  -- _G: the environment itself, so a pure module that looks for the runtime (rawget(_G, "vp"), the table store) finds none
  e._G = e return e end
local JT = load(call("lib", "jsontext"), "=jsontext", "t", env())()
local SPEC, STREAMCLOSE
local function hspec(o, m) if m == "handle" then return SPEC[rawget(o, 2)] end end
local function rows(c)                             -- for (row in sql { }): rows one at a time; the handle closes the cursor
  return function() local row = call("step", c) if row == nil then return nil end return true, dec(row) end, nil, nil, c end
local denv, dsqlite, dargs, MEM, NAME = call("init")
local NOMEM = "not enough memory: the script is over its limit of " .. (MEM >> 20) .. " MiB"
local function memory(n) if n > left() then collectgarbage() if n > left() then core.fail(NOMEM) end end end   -- a large string: the line that makes it
local coresrc = call("lib", "dshcore")
core = load(coresrc, "=dshcore", "t", env())({where = here, untrusted = function()
  return true
end, arity = arity, json = function()
  return JT
end, lib = function(n)
  return load(call("lib", n), "=" .. n, "t", env())()
end, numtext = function()
  return load(call("lib", "numtext"), "=numtext", "t", env())()
end, ucase = function()
  return load(call("lib", "ucase"), "=ucase", "t", env())()
end, memory = memory, source = coresrc, trace = function(_, ...)
  local s = trace(...) return s
end,
  libtext = function(n) return call("lib", n) end,
  libchunk = function(n, t) return load(t, "=" .. n, "t", env())() end,
  spec = hspec, iter = function(x, m) if m == "handle" and rawget(x, 2) == "sql cursor" then return rows end end, control = isstop})
local D, LIST, MAP, RANGE, THROWN, PBOX = core.D, core.LIST, core.MAP, core.RANGE, core.THROWN, core.PBOX
STREAMCLOSE = core.STREAMCLOSE
local newlist, newmap, put, str = core.newlist, core.newmap, core.put, core.str
-- values to the runtime: tagged copies; a function becomes a callable that runs here
local WRAP = setmetatable({}, {__mode = "k"})
local enc, encerr
local function cb(f) return function(...) local k = select("#", ...) local a = pack(...) for i = 1, k do a[i] = dec(a[i]) end
    local r = pack(core.tpcall(f, unpack(a, 1, k)))
    if not r[1] then local e = r[2] if isstop(e) then error(e, 0) end error(encerr(e), 0) end
    for i = 2, r.n do r[i] = enc(r[i]) end return unpack(r, 2, r.n) end end
function enc(x, depth, n)
  local t = type(x)
  if t == "function" then local w = WRAP[x] if not w then w = mark(cb(x)) WRAP[x] = w end return w end
  if t ~= "table" then return x end
  local m = getmetatable(x)
  if m == "handle" then return x end
  depth = (depth or 0) + 1 n = n or {0} n[1] = n[1] + 1
  if depth > DEEP or n[1] > NODES then core.fail("a value is too large or too deep to cross to the runtime") end
  if m == LIST then local o = {L = x.n, S = x.rows, U = x.dup} for i = 1, x.n do o[i] = enc(x[i], depth, n) end return o end
  if m == MAP then
    local o = {M = #x.k, K = {}, V = {}, C = x.cls, I = x.cid, W = x.cid and core.classvars(x.cid), S = x.cols, A = x.data}
    for i = 1, #x.k do
      local k = x.k[i] o.K[i] = enc(k, depth, n) o.V[i] = enc(x.v[k], depth, n)
    end
    return o
  end
  if m == RANGE then return {R = true, a = x.a, b = x.b, i = x.incl, s = x.s} end
  if m == THROWN then return {T = true, v = enc(x.value, depth, n), w = x.where} end
  if m == PBOX then return {B = true, v = enc(x[1], depth, n), I = x[2]} end
  -- Bytes: a tagged string
  local so = core.objects[m] if so and so.cross then return so.cross(x) end
  -- named options: the names given as null (core.NNULL) go as Z, since a null value is no entry
  if m == core.NBOX then local o = {N = true, K = {}, V = {}} for k, v in next, x do o.K[#o.K + 1] = k o.V[#o.K] = enc(v, depth, n) end
    local z = core.NNULL[x] if z then o.Z = {} for k in next, z do o.Z[#o.Z + 1] = k end end return o end
  if m == core.BOX then return {Q = true, n = x[1], p = x[2], q = x[3]} end   -- a Rational: rebuilt (interned) on the other side
  core.fail(core.kind(x) .. " cannot cross to the runtime") end
-- a thrown value that crosses as an error and comes back (a task body's, out of finish) is the same value again, so it
-- keeps the call trace taken where it was raised (core.pendtr): it crosses with a number (I) that names it here
local ERRS, nerr = setmetatable({}, {__mode = "v"}), 0
function encerr(e) local t = type(e)
  if t == "string" or t == "number" or t == "boolean" then return e end
  local m = getmetatable(e)
  if m == THROWN then local ok, v = pcall(enc, e) if not ok then return "error" end nerr = nerr + 1 ERRS[nerr] = e v.I = nerr return v end
  if m == "handle" then return e end
  return str(core.caught(e)) end
local function encall(...)
  local k = select("#", ...)
  if k == 0 then
    return
  end
  local r = pack(...)
  for i = 1, k do
    r[i] = enc(r[i])
  end
  return unpack(r, 1, k)
end
function dec(x, depth)
  if type(x) ~= "table" then return x end
  if getmetatable(x) == "handle" then if rawget(x, 2) == "fn" then return wrapfn(x) end return x end
  depth = (depth or 0) + 1 if depth > DEEP then error("a value is too deep", 0) end
  if x.L then local o = newlist(x.L) o.rows = mtype(x.S) == "integer" and x.S or nil
    if type(x.U) == "string" then o.dup = x.U o.columns = dec(x.K, depth) return o end
    for i = 1, x.L do o[i] = dec(x[i], depth) end return o end
  if x.M then
    local o = newmap()
    for i = 1, x.M do
      put(o, dec(x.K[i], depth), dec(x.V[i], depth))
    end o.cls = x.C o.cols = x.S == true or nil o.data = x.A == true or nil
    if x.I then o.cid = x.I core.regclass(x.I, x.W or "") end return o end
  if x.R then return setmetatable({a = x.a, b = x.b, incl = x.i, s = x.s}, RANGE) end
  if x.T then local o = x.I and ERRS[x.I] if o then return o end return setmetatable({value = dec(x.v, depth), where = x.w}, THROWN) end
  -- through this state's constructor: one form per value here too
  if x.Q then return core.ratio(x.n, x.p, x.q) end
  if x.Y then return core.ext("dbytes").new(x.Y) end
  if x.F then return core.ext("dfile").new(x.F) end
  if x.Dt then return core.ext("ddoc").DateTime(x.Dt) end
  error("a value from the runtime has no kind", 0) end
-- registered types of the runtime: members through the bridge, where its allow-list answers (spec/10-dsh.md, level 2's table)
local function generic(c)
  local m = setmetatable({}, {__index = function(t, n) if type(n) ~= "string" then return nil end
    local f = function(o, ...) return dec(call("m", o, n, encall(...))) end rawset(t, n, f) return f end})
  if c == "regex" then   -- replace with a lambda: the matches come from the runtime, the lambda runs here
    local function replace(how, once) return function(r, s, with)
      if type(with) ~= "function" or type(s) ~= "string" then return dec(call("m", r, how, enc(s), enc(with))) end
      core.cmdcheck(with, how)
      local ms
      if once then local f = dec(call("m", r, "find", s)) ms = newlist(0) if f ~= nil then ms.n = 1 ms[1] = f end
      else ms = dec(call("m", r, "findAll", s)) end
      local o, last, size = {}, 1, #s
      -- positions count characters
      for i = 1, ms.n do local mt = ms[i] local a, z = core.cbyte(s, mt.v.start), core.cbyte(s, mt.v["end"]) - 1
        local w = str(with(mt)) size = size + #w - (z - a + 1) core.room(size, how)
        o[#o + 1] = s:sub(last, a - 1) o[#o + 1] = w last = z + 1 end
      o[#o + 1] = s:sub(last) return concat(o) end end
    m.replace = replace("replace") m.replaceFirst = replace("replaceFirst", true) end
  -- db.use { } and db.transaction { }: the block runs here, its statements and the close cross the bridge; the trusted
  -- side owns the database too, so a signal (no finally runs here) still closes it there (spec/16 §6.7)
  if c == "database" then
    local ops = {close = function(o) call("m", o, "close") end, intx = function(o) return call("get", o, "inTransaction") end,
      exec = function(o, line, s) call("sql", o, line or 0, s) end}
    m.use = function(o, f, ...) if select("#", ...) > 0 then core.fail("use takes one block: db.use { db -> … }") end return core.dbuse(o, f, ops) end
    m.transaction = function(o, f, ...)
      if select("#", ...) > 0 then
        core.fail("transaction takes one block: db.transaction { … }")
      end
      return core.dbtx(o, f, ops)
    end
  end
  local s = {name = c, m = m, anyopts = true, any = function(o, n)
    return dec(call("get", o, n))
  end, setany = function(o, n, v)
    call("set", o, n, enc(v))
  end, str = function(o)
    return call("str", o)
  end,
    member = function(o, n) return call("member", o, n) end}
  -- env (spec/16 §6.3): 'in' asks the runtime; a for loop goes over a snapshot (toMap)
  if c == "env" then s.has = function(o, x) return call("has", o, enc(x)) end
    s.each = function(o)
      local mp = dec(call("m", o, "toMap"))
      local i = 0
      return function()
        i = i + 1
        local k = mp.k[i]
        if k ~= nil then
          return i, core.entry(k, mp.v[k])
        end
      end
    end
  end
  return s end
local PLAIN = {fn = true, X = true, W = true, closer = true, self = true}
SPEC = setmetatable({}, {__index = function(t, c) if type(c) ~= "string" or PLAIN[c] then return nil end local s = generic(c) rawset(t, c, s) return s end})
-- methods generated code calls on commands, words and jobs
local function selfh(h, r)
  local a = r[1]
  if r.n >= 1 and type(a) == "table" and getmetatable(a) == "handle" and rawget(a, 2) == "self" then
    return h
  end
  for i = 1, r.n do
    r[i] = dec(r[i])
  end
  return unpack(r, 1, r.n)
end
local CM, WM, JM = {}, {}, {}
for n in ("pipe add cwd env input allow ignore timeout capture run text lines status ok result start"):gmatch("%S+") do
  CM[n] = function(h, ...)
    return selfh(h, pack(call("c", h, n, ...)))
  end
end
for n in ("run text lines status ok result"):gmatch("%S+") do CM[n] = function(h, ...) return selfh(h, pack(ycall("c", h, n, ...))) end end
-- the stream's closer is a handle (its metatable reads as "handle"): its close crosses the bridge, which ends the command
function CM.stream(h, ...)
  local f, close = call("c", h, "stream", ...) f = dec(f) STREAMCLOSE[f] = close and function()
    call("close", close)
  end
  return core.streamseq(f)
end
WM.add = CM.add
for n in ("wait kill detach text lines result isDone"):gmatch("%S+") do JM[n] = function(h, ...) return selfh(h, pack(call("c", h, n, ...))) end end
for n in ("wait text lines result"):gmatch("%S+") do JM[n] = function(h, ...) return selfh(h, pack(ycall("c", h, n, ...))) end end
-- a job's waits called as j.wait() (not only in a command chain) suspend a task too, so withTimeout ends them
for n in ("wait text lines result"):gmatch("%S+") do SPEC.job.m[n] = function(o, ...) return JM[n](o, ...) end end
-- a job started in a task belongs to it (spec/16 §8.3): cancelling the task, or the owner of its scope once it has
-- returned, kills the job unless it was detached (the trusted side keeps that rule for its own tasks, lib/rt/sh.lua)
do local start = CM.start
  function CM.start(h, ...) local j = start(h, ...) local S = core.SCHED
    if S and S.current() then S.own(function() pcall(JM.kill, j) end) end return j end end
H.__index = function(h, k)
  local c = rawget(h, 2)
  if c == "command" then
    return CM[k]
  elseif c == "W" then
    return WM[k]
  elseif c == "job" then
    return JM[k]
  end
end
-- the environment: __d (the pure runtime, and the prelude on the bridge) and __sh (the sh library, as generated code uses it)
local d = {} for k, v in next, D do d[k] = v end
d.env, d.sqlite, d.args = denv, dsqlite, dec(dargs)
function d.println(...)
  local k = select("#", ...)
  local t = {}
  for i = 1, k do
    t[i] = core.shown((select(i, ...)))
  end call("write", concat(t, " ") .. "\n")
end
function d.print(...) local k = select("#", ...) local t = {} for i = 1, k do t[i] = core.shown((select(i, ...))) end call("write", concat(t, " ")) end
function d.eprintln(...)
  local k = select("#", ...)
  local t = {}
  for i = 1, k do
    t[i] = core.shown((select(i, ...)))
  end call("ewrite", concat(t, " ") .. "\n")
end
function d.eprint(...) local k = select("#", ...) local t = {} for i = 1, k do t[i] = core.shown((select(i, ...))) end call("ewrite", concat(t, " ")) end
-- exit() unwinds through finally (M.runsfinally): the control that comes back is opaque here, so it is marked first
function d.exit(n)
  core.exitreq = true
  local ok, e = pcall(call, "exit", enc(n)) core.exitreq = ok and nil or core.exitreq
  if not ok then
    if not isstop(e) then
      core.exitreq = nil
    end error(e, 0)
  end
end
function d.onExit()
  core.fail("onExit is not available to untrusted scripts (level 3): after a signal they get no more time to run; clean up in try { } finally { } (it runs on exit(), not on a signal)")
end
function d.glob(p) return dec(call("glob", enc(p))) end
function d.sleep(s)
  local S = core.SCHED
  if core.isnum(s) then core.finitesecs(core.todouble(s), "sleep") end
  if S and S.active() and core.isnum(s) then local t = core.todouble(s) if t >= 0 then S.wait{ms = t * 1000} return end end
  call("sleep", enc(s)) end
-- the scheduler's wait, clock and job ends are the trusted side's (lib/rt/dsh3.lua O.wait, O.now, O.ycancel)
core.hostschedio = function() return {
  waitset = function(c)
    local j = c.jobs or {}
    local r = pack(call("wait", c.ms or -1, unpack(j, 1, #j)))
    local ended = {}
    for i = 2, r.n do
      ended[r[i]] = true
    end
    return {}, ended, r[1]
  end,
  now = function() return call("now") end,
  reap = function(ids) call("ycancel", unpack(ids, 1, #ids)) end,
  control = isstop} end
-- after a signal this state gets no more calls (GRACE 0): no finally runs on a signal here, in a task or not
core.NOSIGFINALLY = true
core.hostewrite = function(t) call("ewrite", t) end
core.hoststdin = function(op, arg) return ycall("stdin", op, arg) end
function d.waitAny(l)                             -- the first of the jobs to end (lib/rt/dsh.lua has the same)
  if not core.islist(l) or l.n == 0 then core.fail("waitAny takes a list of jobs: waitAny([a, b])") end
  for i = 1, l.n do
    if not (getmetatable(l[i]) == "handle" and rawget(l[i], 2) == "job") then
      core.fail("waitAny: element " .. i .. " is " .. core.kind(l[i]) .. ", not a job (val j = run { … }.start())")
    end
  end
  local step = 0.002
  while true do for i = 1, l.n do if JM.isDone(l[i]) then return l[i] end end d.sleep(step) step = step * 2 if step > 0.05 then step = 0.05 end end end
core.hostwall = function() return call("wall") end
-- the File API's effects run on the trusted side (lib/rt/dsh3.lua O.fs)
core.hostfs = function(op, ...) local r = pack(call("fs", op, encall(...))) for i = 1, r.n do r[i] = dec(r[i]) end return unpack(r, 1, r.n) end
core.hostlocaloff = function(t) return call("localoff", t) end
-- http and the hashes run on the trusted side (lib/rt/dsh3.lua O.http)
core.hosthttp = function(op, ...) local r = pack(ycall("http", op, encall(...))) for i = 1, r.n do r[i] = dec(r[i]) end return unpack(r, 1, r.n) end
core.hostrandom = function(n) return call("rand", n) end
core.hostu7 = function(t, r) return call("u7", t, r) end
core.hosttoascii = function(s, r, m) return call("toascii", s, r, m) end
do local facts core.hostscript = function() facts = facts or call("script") return facts end end
-- x in ($xs): the lists cross the bridge before the runtime sees them, and its C copy counts a node for each index and
-- each value (a million at most), so here the values of a block's IN lists together are held to INMAX3, a count the
-- bridge always carries; the runtime's own bound (1,000,000) is for level 2 (spec/16 §6.7)
local INMAX3 = 100000
local INHINT = "; put them in a table (a temp table) and join it"
local function inlists(line, ...)
  local sum, k = 0, 0
  for i = 1, select("#", ...) do local x = select(i, ...)
    if getmetatable(x) == PBOX and x[2] and core.islist(x[1]) then local n = x[1].n
      if n > INMAX3 then core.failat(line, "sql: a list of " .. n .. " values in IN ( ) is more than " .. INMAX3 .. ", the limit at level 3" .. INHINT) end
      sum, k = sum + n, k + 1 end end
  if sum > INMAX3 then
    core.failat(line, "sql: the " .. k .. " IN ( ) lists of the block hold " .. sum .. " values together, more than " .. INMAX3
        .. ", the limit at level 3" .. INHINT)
  end
end
function d.sql(db, line, ...) inlists(line, ...) return dec(call("sql", enc(db), line, encall(...))) end
function d.sqlrows(db, line, ...) inlists(line, ...) return dec(call("sqlrows", enc(db), line, encall(...))) end
-- tables (spec/16 §15.9): the store and the operators run here (lib/pure/dtable.lua); sources, cursors and sinks are
-- the runtime's, reached in calls of at most 256 rows, 64 KiB and 100,000 nodes (lib/rt/dsh3.lua O.tsrc, tnx, tsink)
core.MISSING = MISSING
core.hostwrite = function(t) call("write", t) end
core.hostsqlsink = function(op, a, ...) if op == "open" then return call("tsink", "open", enc(a), ...) end return call("tsink", op, a, ...) end
local function remote(h, cols, types)
  return core.ext("dtable").remote(h, cols, types, function(hh, want)
    return call("tnx", hh, want)
  end, function(hh)
    call("tclose", hh)
  end)
end
core.hosttsrc = function(kind, o)
  local h, cols, types = call("tsrc", kind, o)
  -- out of descriptors: the handles this state dropped close as they are collected (their release), then once more
  if h == "EMFILE" then
    collectgarbage() collectgarbage() core.ext("dtable").flush() h, cols, types = call("tsrc", kind, o)
    if h == "EMFILE" then
      core.fail(kind .. ": too many open files")
    end
  end
  return remote(h, cols, types) end
function d.sqltable(m, types, db, line, ...)
  inlists(line, ...)
  return core.ext("dtable").sqlresult(m, remote(call("tsql", enc(db), line, enc(types), encall(...))))
end
-- sql(a = t) { }: a fresh in-memory database of the runtime, the tables uploaded in bounded calls, closed at the end
function d.sqlover(names, tables, line, ...)
  inlists(line, ...)
  local TB = core.ext("dtable")
  local db = dec(call("tmemdb"))
  local ok, r = core.tpcall(function(...)
    for i = 1, #names do TB.load(tables[i], names[i], db) end
    return TB.sqlresult("toTable", remote(call("tsql", db, line, nil, encall(...)))) end, ...)
  pcall(call, "m", db, "close")
  if not ok then error(r, 0) end
  return r end
-- a task or test body's value is not used, so it does not cross (a Sequence would not); its error keeps its call trace
local function bodies(...) local r = pack(...) for i = 1, r.n do local f = r[i] if type(f) == "function" then
    r[i] = function(...) d.intask = (d.intask or 0) + 1 local ok, e = core.tpcall(f, ...) d.intask = d.intask - 1 if not ok then error(e, 0) end end end end
  return unpack(r, 1, r.n) end
function d.task(...) call("task", encall(bodies(...))) end
function d.test(...) call("test", encall(bodies(...))) end
function d.watch(...) call("watch", encall(...)) end
function d.finish()
  -- the tasks run now: a trace leaves out the top level's line (spec/10 "Call traces")
  core.infinish = true
  if core.SCHED then local e = core.ext("dasync").drain() if e ~= nil then error(e, 0) end end
  call("finish", d.taskargs and enc(d.taskargs)) end
d.B = setmetatable({}, {__index = function(t, name) local o = setmetatable({}, {__index = function(o, fn)
    local f = function(...) return dec(call("B", name, fn, encall(...))) end rawset(o, fn, f) return f end}) rawset(t, name, o) return o end})
d.try = core.try(pcall)
core.regex = function(s) return d.B.re.from(s) end
-- the script's chunk runs inside this: its last error becomes text, a handle (a command failure) or control. Its first
-- parameter is nil, so the trace (core/mod_usand.c trace()) knows the chunk's frame from a function's
function d.main(f, ...)
  local ok, e = xpcall(f, core.placedt, nil, ...)
  -- an end that is not the body's: the tasks are cancelled (after a signal the bridge is closed: the trusted side ends them)
  if not ok and not isstop(e) and core.SCHED and core.SCHED.nlive > 0 then pcall(core.ext("dasync").cancelall) end
  do local k, ce = core.drain(core.owner) pcall(call, "owned", k) if ok and ce ~= nil then ok, e = false, ce end end
  if ok then return end
  if isstop(e) then error(e, 0) end
  if e == "not enough memory" then collectgarbage() error(NAME .. ": " .. NOMEM, 0) end   -- Lua's own: the stack is gone, so no line
  local m = getmetatable(e)
  if m == "handle" then error(e, 0) end
  if type(e) == "string" then error(core.luaerr(e, NAME), 0) end   -- Lua's own words become dsh's here, where a thrown string is still told apart
  if m == THROWN then error(tostring(e), 0) end
  error(str(core.caught(e)), 0) end
local sh = {}
for n in ("cmd block v w wd pat redir env home maybe opts"):gmatch("%S+") do sh[n] = function(...) return dec(call("p", n, ...)) end end
do local g = _G for k in next, G do g[k] = nil end end
return {__d = d, __sh = sh}
