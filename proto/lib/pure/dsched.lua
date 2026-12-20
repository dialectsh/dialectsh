-- SPDX-License-Identifier: MIT
-- The scheduler of dialectsh script's async tasks (spec/16 8): fibers (Lua coroutines) on the script's one thread, a
-- run queue, timers, wait sets, scopes with a limit, cancellation and deadlock detection. Pure Lua: the wait and the
-- clock come from outside (vp at level 2, bridge operations at level 3). MIT
--   new{waitset = f, now = f, onsignal = f, reap = f, control = f, max = n} -> sched
--     waitset(cond) -> ready, ended, why   as vp.waitset
--     now() -> seconds (monotonic)         as vp.now
--     onsignal() (optional)                acts on a pending signal: raises (the signal ends the script) or returns
--                                          (a trap was queued); returning true ends the wait with why "signal"
--     reap(ids) (optional)                 ends these jobs at once: one signal to all, one grace, then KILL
--     control(e) (optional)                true for an error no fiber keeps (exit, a signal): it leaves at once
--     mask(n) -> old (optional)           as vp.mask: n > 0 holds signals back (a signal is raised between any two
--                                          instructions); the resume of a fiber and its bookkeeping are held so
--     max                                  the most live fibers (default 10,000)
--   sched.wait(cond) -> ready, ended, why
--     cond: {fds = {{fd = n, w = bool, r = bool}...}, jobs = {id...}, ms = n, test = f, what = text}. Waits until a
--     descriptor is ready, a job has ended (one that is not ours, or is reaped already, counts as ended), ms
--     milliseconds have passed (absent or negative: no limit) or test() is true. ready: {[i] = revents}; ended:
--     {[i] = true}; why: "ready" or "timeout". In a fiber it suspends the fiber; in main code with live fibers it runs
--     the loop until its own wait is over; else it blocks as before WP4. A signal the strand acts on is handed to
--     onsignal and the wait goes on with the time left; without onsignal the wait ends with why "signal". Jobs are not
--     reaped. A cancelled fiber's wait raises Cancelled (M.cancelled) once.
--   sched.spawn(fn, info) -> fiber      starts fn as a fiber in the current scope, at once below the scope's limit
--   sched.cancel({fiber...})            cancels them and the fibers they started; their jobs end at once
--   sched.openscope(limit, strict) -> scope; sched.closescope(scope, failed) -> the first failure kept, or nil
--   sched.own(close)                    a close function run when the current fiber is cancelled (a started job)
local M = {}
local type, error, pairs, ipairs, setmetatable, next = type, error, pairs, ipairs, setmetatable, next
local cocreate, coresume, costatus, corunning, coyield, coisyieldable = coroutine.create, coroutine.resume, coroutine.status, coroutine.running,
    coroutine.yield, coroutine.isyieldable
local pack, unpack = table.pack, table.unpack
-- Cancelled (spec/16 8.3): no catch takes it, finally runs. A deadlock is one too, with its message
local CMT = {__name = "Cancelled"}
CMT.__tostring = function(e) return e.msg end
M.CMT = CMT
function M.cancelled(msg, deadlock) return setmetatable({k = "cancel", msg = msg or "cancelled", deadlock = deadlock}, CMT) end
function M.iscancel(e) return type(e) == "table" and getmetatable(e) == CMT end
local CANCEL, SCANCEL = {}, {}

function M.new(io)
  assert(type(io) == "table" and type(io.waitset) == "function" and type(io.now) == "function", "dsched.new: waitset and now are required")
  local waitset, now, onsignal, reap = io.waitset, io.now, io.onsignal, io.reap
  local control = io.control or function() return false end
  local mask = io.mask or function() return 0 end
  -- held(fn, ...): fn runs with signals held back (the scheduler's own bookkeeping: a signal raised between two of
  -- its instructions would lose a fiber); BASE is the level the fibers' own code runs at
  local BASE = 0
  local function held(fn, ...)
    local m0 = mask(1) if m0 > 0 then mask(m0 + 1) end
    local b0 = BASE BASE = m0
    local r = pack(pcall(fn, ...))
    BASE = b0 mask(m0)
    if not r[1] then error(r[2], 0) end
    return unpack(r, 2, r.n) end
  local MAX = io.max or 10000
  local sched = {nlive = 0, wakes = 0}
  local FIB = setmetatable({}, {__mode = "k"})
  -- the fibers being resumed, innermost last; fiber -> true while it waits; fibers to resume (or start), oldest
  -- first; the order of failures
  local cur = {}
  local waiting = {}
  local runq, rqi = {}, 1
  local seq = 0
  local MAIN = {main = true, stack = {}}
  local function newscope(owner, limit, strict) return {owner = owner, members = {}, n = 0, running = 0, limit = limit, queue = {}, qi = 1, strict = strict} end
  MAIN.kids = newscope(MAIN)
  sched.root = MAIN.kids

  -- the plain blocking wait (as before WP4)
  local function block(cond)
    local ms = cond.ms
    local t0 = ms and ms >= 0 and now()
    local c = {fds = cond.fds, jobs = cond.jobs, ms = ms}
    while true do
      local ready, ended, why = waitset(c)
      if why ~= "signal" or not onsignal or onsignal() == true then return ready, ended, why end
      if t0 then
        local left = ms - (now() - t0) * 1000
        if left <= 0 then
          if next(ready) or next(ended) then return ready, ended, "ready" end
          return ready, ended, "timeout"
        end
        c.ms = left
      end
    end
  end

  local function ctx() return cur[#cur] or MAIN end
  sched.ctx = ctx
  function sched.current() return cur[#cur] end
  -- true when a wait here suspends a fiber or runs the loop
  function sched.active() return sched.nlive > 0 or cur[1] ~= nil end
  local function curscope(c) c = c or ctx() return c.stack[#c.stack] or c.kids end
  local function push(f, ...) f.wake = pack(...) f.state = "wake" waiting[f] = nil runq[#runq + 1] = f end

  local done
  -- resume f with the values in f.wake (a fiber that waits), or start it
  -- (signals are held from here until the fiber runs its own code, and from its yield or end until the bookkeeping
  -- is over: one raised in between would leave the fiber marked running)
  local function step(f)
    f.m0 = BASE
    local w = f.wake f.wake = nil
    f.state = "run" cur[#cur + 1] = f
    local r
    if w then r = pack(coresume(f.co, unpack(w, 1, w.n))) else r = pack(coresume(f.co)) end
    cur[#cur] = nil
    if costatus(f.co) == "dead" then
      local ctl
      if r[1] then done(f, true, r[2])
      else local e = r[2]
        if control(e) then ctl = true end
        done(f, false, e, ctl) end
      if ctl then error(r[2], 0) end
      return end
    local cond = r[2]
    f.state = "wait" f.cond = cond waiting[f] = true
    local ms = cond.ms f.deadline = ms and ms >= 0 and now() + ms / 1000 or nil
    if f.cancelreq and not f.cancelled then f.cancelled = true push(f, CANCEL) end
  end
  local function start(f) local sc = f.scope sc.running = sc.running + 1 f.started = true step(f) end
  -- start queued fibers of sc while it is below its limit (by the loop, not nested here); a fiber cancelled while
  -- queued is done already and is skipped here, so cancelling is O(1)
  local function unqueue(sc)
    while sc.qi <= #sc.queue and (not sc.limit or sc.running < sc.limit) do
      local f = sc.queue[sc.qi] sc.qi = sc.qi + 1
      if f.state == "queued" then sc.running = sc.running + 1 f.started = true f.state = "wake" runq[#runq + 1] = f end end
    if sc.qi > #sc.queue and sc.qi > 1 then sc.queue, sc.qi = {}, 1 end end
  local cancel, scopecancel, below
  function done(f, ok, v, ctl)
    if f.state == "done" then return end
    f.state = "done" waiting[f] = nil f.cond = nil
    sched.nlive = sched.nlive - 1
    f.ok, f.val = ok, v
    local sc = f.scope
    sc.members[f] = nil sc.n = sc.n - 1
    if f.started then sc.running = sc.running - 1 end
    -- jobs a task started and did not wait for belong to its scope's owner from now on: cancelling that owner ends
    -- them (a task that only started a job has returned by then)
    if f.owned then
      local o = sc.owner
      if o and not o.main and o.state ~= "done" then
        o.kept = o.kept or {}
        for _, c in ipairs(f.owned) do
          o.kept[#o.kept + 1] = c
        end
      end f.owned = nil
    end
    if f.kept then
      local o = sc.owner
      if o and not o.main and o.state ~= "done" then
        o.kept = o.kept or {}
        for _, c in ipairs(f.kept) do
          o.kept[#o.kept + 1] = c
        end
      end f.kept = nil
    end
    if not ok and not ctl and not M.iscancel(v) then seq = seq + 1 f.failseq = seq sc.fails = sc.fails or {} sc.fails[#sc.fails + 1] = f
      if sc.strict and not sc.failed then sc.failed = f local l = {} for g in pairs(sc.members) do l[#l + 1] = g end if #l > 0 then cancel(l) end
        -- the scope's body is cancelled too, at its current or next suspension point (Kotlin's coroutineScope)
        if not sc.closing then sc.cancelling = true local o = sc.ctx if o and not o.main and o.state == "wait" then push(o, SCANCEL) end end end end
    unqueue(sc)
    if f.onend then f.onend(f) end
  end

  -- fn runs in a coroutine of its own, whose waits pass through the fiber's: one that fails stays dead with its stack
  -- (f.eco), read only when the error ends the script (a call trace across await), so a failure costs no trace here
  local function inner(f, fn)
    local co = cocreate(fn)
    FIB[co] = f
    local r = pack(coresume(co))
    while costatus(co) ~= "dead" do r = pack(coresume(co, coyield(unpack(r, 2, r.n)))) end
    if not r[1] then f.eco = co end
    return r[1], r[2] end
  -- sched.onfail(f, e, kid) (optional): f failed with e, raised in its own code or (kid) by a fiber it started
  -- the fiber's body: its own value, after every fiber it started has ended
  local closescope
  function sched.spawn(fn, info, scope)
    if sched.nlive >= MAX then error("async: more than " .. MAX .. " live tasks", 0) end
    local c = ctx()
    local sc = scope or curscope(c)
    local f = {stack = {}, scope = sc, line = info and info.line, file = info and info.file, state = "queued"}
    -- a scope whose child failed starts no more tasks: a new one is cancelled before it runs
    if sc.cancelling then f.kids = newscope(f) f.state = "done" f.ok, f.val = false, M.cancelled() return f end
    f.kids = newscope(f)
    f.co = cocreate(function()
      mask(f.m0)
      local ok, v = inner(f, fn)
      if not ok and sched.onfail then sched.onfail(f, v) end
      -- exit or a signal leaves at once; the tasks this one started are cancelled first, so none is orphaned
      if not ok and control(v) then mask(f.m0 + 1) local l = below({f}) table.remove(l, 1) if #l > 0 then cancel(l) end error(v, 0) end
      local ke = closescope(f.kids, not ok)
      if not ok then mask(f.m0 + 1) error(v, 0) end
      if ke then ke.awaited = true if sched.onfail then sched.onfail(f, ke.val, ke) end mask(f.m0 + 1) error(ke.val, 0) end
      mask(f.m0 + 1)
      return v end)
    FIB[f.co] = f
    sched.nlive = sched.nlive + 1
    sc.members[f] = true sc.n = sc.n + 1
    if sc.limit and sc.running >= sc.limit then sc.queue[#sc.queue + 1] = f
    else held(start, f) end
    return f end

  -- every live fiber below these (the fibers they started, in their scopes), the list itself first
  function below(list)
    local seen, out = {}, {}
    local function add(f) if seen[f] or f.state == "done" then return end seen[f] = true out[#out + 1] = f
      for g in pairs(f.kids.members) do add(g) end
      for _, sc in ipairs(f.stack) do for g in pairs(sc.members) do add(g) end end end
    for _, f in ipairs(list) do add(f) end
    return out end
  function cancel(list)
    local all = below(list)
    local ids = {}
    -- (a wait with keep, j.wait() of a job someone else started, leaves the job to its owner)
    for _, f in ipairs(all) do if f.state == "wait" and f.cond.jobs and not f.cond.keep then for _, id in ipairs(f.cond.jobs) do ids[#ids + 1] = id end end end
    if #ids > 0 and reap then reap(ids) end
    for _, f in ipairs(all) do
      if f.owned then local o = f.owned f.owned = nil for i = #o, 1, -1 do pcall(o[i]) end end
      if f.kept then local o = f.kept f.kept = nil for i = #o, 1, -1 do pcall(o[i]) end end
      f.cancelreq = true
      if f.state == "queued" then done(f, false, M.cancelled())
      elseif f.state == "wait" and not f.cancelled then f.cancelled = true push(f, CANCEL)
      elseif f.state == "wake" then
        if not f.wake then done(f, false, M.cancelled())
        elseif not f.cancelled then f.cancelled = true f.wake = pack(CANCEL) end end end end
  sched.cancel = function(list) return held(cancel, list) end
  function sched.own(close) local f = cur[#cur] if not f then return end f.owned = f.owned or {} f.owned[#f.owned + 1] = close return true end

  -- the loop, run by main code: until main's own wait (mw) is over
  local function what(c) local w = c and c.what if type(w) == "function" then w = w() end return w end
  local function deadlock(cond)
    local l = {}
    local w = what(cond) if w then l[1] = w end
    for f in pairs(waiting) do w = what(f.cond) if w then l[#l + 1] = w end end
    table.sort(l)
    local at = io.where and io.where()
    return M.cancelled((at and at .. ": " or "") .. "deadlock: nothing can wake the script" .. (#l > 0 and "; waiting: " .. table.concat(l, "; ") or ""), true)
  end
  local function loop(cond)
    local mw = {cond = cond, deadline = cond.ms and cond.ms >= 0 and now() + cond.ms / 1000 or nil}
    while true do
      while rqi <= #runq do local f = runq[rqi] rqi = rqi + 1
        if f.state == "wake" then if f.started then step(f) else start(f) end end end
      runq, rqi = {}, 1
      if mw.res then return unpack(mw.res, 1, 3) end
      local se = scopecancel(MAIN) if se then error(se, 0) end
      local t = now()
      for f in pairs(waiting) do local c = f.cond
        if c.test and c.test() then push(f, {}, {}, "ready")
        elseif f.deadline and f.deadline <= t then push(f, {}, {}, "timeout") end end
      if cond.test and cond.test() then return {}, {}, "ready" end
      if mw.deadline and mw.deadline <= t then return {}, {}, "timeout" end
      -- with fibers ready to run, the descriptors and jobs are still polled (ms 0), so a fiber that sleeps 0 in a loop
      -- does not starve the others' I/O
      local busy = #runq > 0
      if busy then local any = false for f in pairs(waiting) do if f.cond.fds or f.cond.jobs then any = true break end end busy = any and "poll" or false end
      if #runq == 0 or busy then
        -- own[k]: the waits that asked for pollfd k, as {wait, its index}...; one pollfd per descriptor and direction,
        -- so N tasks waiting on one shared set (http's multi) poll it once, not N times
        local fds, jobs, own, ms, at = {}, {}, {}, nil, {}
        local function add(w, c, dl)
          if c.fds then for i, x in ipairs(c.fds) do
            local key = (x.w and "w" or "") .. ((x.r or not x.w) and "r" or "") .. x.fd local k = at[key]
            if not k then k = #fds + 1 fds[k] = x at[key] = k own[k] = {} end
            own[k][#own[k] + 1] = {w, i} end end
          if c.jobs then for i, x in ipairs(c.jobs) do jobs[#jobs + 1] = x own[-#jobs] = {{w, i}} end end
          if dl then local m = (dl - t) * 1000 if m < 0 then m = 0 end if not ms or m < ms then ms = m end end end
        for f in pairs(waiting) do add(f, f.cond, f.deadline) end
        add(mw, cond, mw.deadline)
        if busy then ms = 0 end
        if #fds == 0 and #jobs == 0 and not ms then error(deadlock(cond), 0) end
        local mb = mask(BASE)
        local ready, ended, why = waitset{fds = fds, jobs = jobs, ms = ms or -1}
        if why == "signal" and onsignal then onsignal() end
        mask(mb)
        sched.wakes = sched.wakes + 1
        local got = {}
        for i in pairs(ready) do for _, o in ipairs(own[i]) do local g = got[o[1]] or {{}, {}} got[o[1]] = g g[1][o[2]] = ready[i] end end
        for i in pairs(ended) do local o = own[-i][1] local g = got[o[1]] or {{}, {}} got[o[1]] = g g[2][o[2]] = true end
        for w, g in pairs(got) do
          if w == mw then mw.res = {g[1], g[2], "ready"}
          elseif w.state == "wait" then push(w, g[1], g[2], "ready") end end
      end
    end
  end

  -- a scope of c whose child failed and whose body has not been told: told now (once)
  function scopecancel(c)
    for i = #c.stack, 1, -1 do local sc = c.stack[i]
      if sc.cancelling and not sc.told and not sc.closing then
        sc.told = true
        local e = M.cancelled("cancelled: a task of its scope failed") e.scope = sc
        return e
      end
    end
  end
  sched.scopecancel = scopecancel
  function sched.wait(cond)
    if type(cond) ~= "table" then error("sched.wait: a wait set (a table) is required", 2) end
    local ms = cond.ms
    if ms ~= nil and type(ms) ~= "number" then error("sched.wait: ms must be a number", 2) end
    local co = corunning()
    local f = FIB[co]
    if f and f == cur[#cur] and coisyieldable() then
      if f.cancelreq and not f.cancelled then f.cancelled = true error(M.cancelled(), 0) end
      local se = scopecancel(f) if se then error(se, 0) end
      if cond.test and cond.test() then return {}, {}, "ready" end
      mask(f.m0 + 1)
      local a, b, c = coyield(cond)
      mask(f.m0)
      if a == CANCEL then error(M.cancelled(), 0) end
      if a == SCANCEL then se = scopecancel(f) if se then error(se, 0) end return {}, {}, "ready" end
      return a, b, c end
    if cond.test then
      if cond.test() then return {}, {}, "ready" end
      if cur[1] then error("this wait cannot suspend here (a callback that runs inside the runtime, not in the task's own code)", 0) end
      if sched.nlive == 0 and not cond.fds and not cond.jobs and not (ms and ms >= 0) then error(deadlock(cond), 0) end end
    if not cur[1] then local se = scopecancel(MAIN) if se then error(se, 0) end end
    if cur[1] or sched.nlive == 0 then return block(cond) end
    return held(loop, cond) end

  -- a scope of the current fiber (or main): async inside it starts its fibers there
  function sched.openscope(limit, strict) local c = ctx() local sc = newscope(c, limit, strict) c.stack[#c.stack + 1] = sc sc.ctx = c return sc end
  -- waits for every fiber of sc; failed: the body failed, so they are cancelled first. -> the failure that ends the
  -- scope (the first one of a strict scope; else the first nobody awaited), or nil
  function closescope(sc, failed)
    sc.closing = true
    local function members() local l = {} for g in pairs(sc.members) do l[#l + 1] = g end return l end
    if failed and sc.n > 0 then cancel(members()) end
    local test = function() return sc.n == 0 end
    local ok, e = pcall(sched.wait, {test = test, what = sc.what or "the end of a scope"})
    if not ok then
      cancel(members())
      -- a signal or exit raised while the cancelled fibers finish wins over the body's error: it was taken already, and
      -- would be lost
      while sc.n > 0 do local ok2, e2 = pcall(sched.wait, {test = test})
        if not ok2 then if (M.iscancel(e2) and e2.deadlock) or (control(e2) and not control(e)) then e = e2 end break end end end
    if sc.ctx then local st = sc.ctx.stack for i = #st, 1, -1 do if st[i] == sc then table.remove(st, i) break end end end
    if not ok then error(e, 0) end
    if sc.strict then return sc.failed end
    return sched.unawaited(sc.fails or {}) end
  sched.closescope = closescope
  -- the first failure in sc's fibers that nobody awaited (the fibers keep their scope: f.scope)
  function sched.unawaited(list)
    local first
    for _, f in ipairs(list) do
      if f.state == "done" and not f.ok and f.failseq and not f.awaited and (not first or f.failseq < first.failseq) then
        first = f
      end
    end
    return first
  end
  return sched
end

return M
