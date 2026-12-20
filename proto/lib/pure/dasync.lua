-- SPDX-License-Identifier: MIT
-- async tasks of dialectsh script (spec/16 8): async, Deferred (await, cancel, isDone), awaitAll, scope, withTimeout,
-- mapAsync, over the scheduler of lib/pure/dsched.lua. Pure: it runs in the script's own state at level 3. The host
-- gives M.hostschedio() (the wait, the clock, how to end jobs) and M.hostasyncok() (nil, or why async is refused here).
-- MIT
return function(M)
  local fail, kind, newlist, put = M.fail, M.kind, M.newlist, M.put
  local DS = M.dschedlib()
  local io = M.hostschedio()
  io.where = function() local ok, e = pcall(fail, "") if type(e) == "string" then return e:match("^(.-:%d+): $") end end
  local S = DS.new(io)
  M.SCHED = S
  if M.onsched then M.onsched(S) end
  local DEF = {__name = "Deferred"}
  local function line()
    local ok, e = pcall(fail, "")
    if type(e) == "string" then
      local f, l = e:match("^(.-):(%d+): $")
      return f, l and math.tointeger(tonumber(l))
    end
  end
  local function isdef(x) return getmetatable(x) == DEF end
  -- call traces across await (spec/10 "Call traces"): M.taskerr is the error raised last for a task's failure (by an
  -- await, awaitAll, scope, withTimeout or the script's end) and M.taskof that task (dsched f); a task that fails with
  -- that error links to it (f.from), so the trace goes through every task on the way (dshcore M.traced). A trace taken
  -- in the task's own code (M.pendtr) is its part only: here the error is new to the trace
  local function rethrow(f, e, never) M.taskerr, M.taskof, M.tasknever, M.pendtr = e, f, never, nil error(e, 0) end
  S.onfail = function(f, e, kid) if kid then f.from = kid kid.lost = true elseif M.taskof ~= nil and rawequal(M.taskerr, e) then f.from = M.taskof end end
  local function fn(f, what) if type(f) ~= "function" then fail(what .. " takes a block: " .. what .. " { … }") end end
  -- the task's error, raised where it is awaited; a message names the line of its async
  local function raise(f)
    local e = f.val
    -- another task's cancellation: a Cancelled that a catch may take (the caller's own cannot be caught); uncaught, it
    -- cancels the caller, as kotlinx's CancellationException
    if DS.iscancel(e) then
      local w = io.where()
      local c = DS.cancelled((w and w .. ": " or "") .. "the task started on line " .. tostring(f.line)
          .. " was cancelled (t.join() waits for a task without its result)") c.foreign = true error(c, 0)
    end
    if type(e) == "string" and f.line and not e:find(" (in the task started on line", 1, true) then
      e = e .. " (in the task started on line " .. f.line .. ")"
    end
    rethrow(f, e) end
  local function what(f) return function() local sc = f.scope
      return "an await of the task started on line " .. tostring(f.line) .. (f.state == "queued" and " (queued behind its scope's limit of "
          .. tostring(sc.limit) .. ")" or "")
    end
  end
  local function waitdone(f)
    if f.state == "done" then return end
    S.wait{test = function() return f.state == "done" end, what = what(f)} end
  local function await(d)
    local f = d.f
    if f.state ~= "done" then
      if S.current() and not coroutine.isyieldable() then
        fail("await() cannot suspend here: this callback runs inside the runtime (a sort comparator, a task body, a callable of level 3); await before it, or outside")
      end
      waitdone(f) end
    -- observed only when the answer is delivered: an await abandoned (its caller cancelled) leaves a failure to its scope
    f.awaited = true
    if f.ok then return f.val end
    raise(f) end
  -- join(): waits for the end; no value, and neither the task's failure nor its cancellation is raised (a failure
  -- seen only so is still reported by its scope); cancelAndJoin(): cancel(), then join()
  local function join(d)
    local f = d.f
    if f.state ~= "done" then
      if S.current() and not coroutine.isyieldable() then
        fail("join() cannot suspend here: this callback runs inside the runtime; join before it, or outside")
      end
      waitdone(f) end end
  local function cancelandjoin(d) if d.f.state ~= "done" then S.cancel({d.f}) end join(d) end
  M.register(DEF, {name = "Deferred", m = {await = await, join = join, cancelAndJoin = cancelandjoin, isDone = function(d)
    return d.f.state == "done"
  end, isCancelled = function(d)
    local f = d.f return f.cancelreq == true or (f.state == "done" and DS.iscancel(f.val))
  end, cancel = function(d)
    if d.f.state ~= "done" then
      S.cancel({d.f})
    end
  end},
    arity = {await = 0, join = 0, cancelAndJoin = 0, isDone = 0, isCancelled = 0, cancel = 0}, str = function(d)
      return "Deferred(" .. (d.f.state == "done" and (d.f.ok and "done" or DS.iscancel(d.f.val) and "cancelled" or "failed") or "running") .. ")"
    end,
    any = function(_, n)
      fail("a Deferred has no property '" .. tostring(n) .. "'"
          .. ((n == "isCompleted" or n == "isActive") and "; dialectsh script says t.isDone() (a call; isActive is !t.isDone())" or n == "isCancelled"
          and "; it is a call: t.isCancelled()" or ""))
    end,
    hint = function(n)
      return (n == "get" or n == "wait" or n == "result")
          and "; a task's verbs are await(), join(), cancel(), cancelAndJoin(), isDone(); wait() and kill() are a job's (run { … }.start())"
          or (n == "isCompleted" or n == "isActive") and "; dialectsh script says t.isDone() (a call; isActive is !t.isDone())" or n == "getCompleted"
          and "; dialectsh script says t.await() once t.isDone()" or ""
    end})
  local A = {DEF = DEF, S = S, MAPLIMIT = 16}
  function A.async(body, ...)
    if select("#", ...) > 0 then fail("async takes one block: async { … }") end
    fn(body, "async")
    local why = M.hostasyncok and M.hostasyncok() if why then fail(why) end
    local file, l = line()
    local f = S.spawn(function() return body() end, {line = l, file = file})
    return setmetatable({f = f}, DEF) end
  -- the values of the tasks, in order; on the first failure the rest are cancelled and its error raised
  local function all(l)
    local fs = {}
    for i = 1, l.n do
      if not isdef(l[i]) then
        fail("awaitAll: element " .. (i - 1) .. " is " .. kind(l[i]) .. ", not a task (val t = async { … })")
      end fs[i] = l[i].f
    end
    local function failed()
      local first
      for _, f in ipairs(fs) do
        if f.state == "done" and not f.ok and (not first or (f.failseq or math.maxinteger) < (first.failseq or math.maxinteger)) then
          first = f
        end
      end
      return first
    end
    local function over() if failed() then return true end for _, f in ipairs(fs) do if f.state ~= "done" then return false end end return true end
    if not over() then S.wait{test = over, what = "awaitAll of " .. #fs .. " tasks"} end
    local bad = failed()
    if bad then local rest = {} for _, f in ipairs(fs) do if f.state ~= "done" then rest[#rest + 1] = f end end
      if #rest > 0 then S.cancel(rest)
        S.wait{test = function() for _, f in ipairs(rest) do if f.state ~= "done" then return false end end return true end} end
      for _, f in ipairs(fs) do if f.state == "done" then f.awaited = true end end raise(bad) end
    local o = newlist(#fs) for i, f in ipairs(fs) do f.awaited = true o[i] = f.val end return o end
  function A.awaitAll(...)
    local n = select("#", ...)
    local a = ...
    if n == 1 and M.islist(a) then return all(a) end
    local l = newlist(n) for i = 1, n do l[i] = (select(i, ...)) end return all(l) end
  local function limitof(b, what)
    if b == nil then return nil end
    if getmetatable(b) ~= M.NBOX then fail(what .. " takes options only: " .. what .. "(limit = 4) { … }") end
    for k in pairs(b) do if k ~= "limit" then fail(what .. " has no option '" .. tostring(k) .. "'; its options are limit") end end
    local n = b.limit
    if n ~= nil and (not M.isint(n) or n < 1) then fail(what .. ": limit must be an Int of at least 1, not " .. (M.isnum(n) and M.numstr(n) or kind(n))) end
    return n end
  -- scope(limit = n) { … }: ends when every task started in it has ended; a failure cancels the rest and is raised here
  function A.scope(a, b, ...)
    if select("#", ...) > 0 then fail("scope takes options and a block: scope(limit = 4) { … }") end
    local box, body if b == nil then body = a else box, body = a, b end
    fn(body, "scope")
    local lim = limitof(box, "scope")
    local sc = S.openscope(lim, true) sc.what = "the end of the scope"
    local ok, v = M.tpcall(body)
    local e = S.closescope(sc, not ok)
    -- the body cancelled because a task failed (or by awaiting a sibling that failure cancelled): the task's error
    if not ok and e and DS.iscancel(v) and not (S.current() and S.current().cancelreq) then e.awaited = true raise(e) end
    if not ok then error(v, 0) end
    if e then e.awaited = true raise(e) end
    return v end
  -- withTimeout(s) { … }: the block runs as a task; when the time is up it is cancelled and Timeout raised
  function A.withTimeout(s, body, ...)
    if select("#", ...) > 0 then fail("withTimeout takes seconds and a block: withTimeout(5) { … }") end
    fn(body, "withTimeout")
    -- null is no limit, as timeout = null for http and .timeout(null) for a command
    if s == nil then return body() end
    if not M.isnum(s) then fail("withTimeout needs seconds (a number, or null for no limit), not " .. kind(s)) end
    local sec = M.todouble(s)
    if sec ~= sec or sec < 0 then fail("withTimeout needs seconds of at least 0") end
    local file, l = line()
    -- 0 is a time already up (as kotlinx and http's timeout = 0): Timeout at once, the block does not run
    local function timedout() local _, t = pcall(fail, "withTimeout: timed out after " .. M.numstr(s) .. " s")
      local r = M.errval(t, "timeout") r.cls = "Timeout" M.put(r, "why", "timeout") error(setmetatable({value = r}, M.THROWN), 0) end
    if sec == 0 then timedout() end
    local sc = S.openscope(nil, true)
    -- the block is the one task here: its failure is raised below, the caller's wait is not cancelled for it
    sc.closing = true
    local f = S.spawn(function() return body() end, {line = l, file = file}, sc)
    local isdone = function() return f.state == "done" end
    local ok, e = true, nil
    if not isdone() then ok, e = pcall(S.wait, {test = isdone, ms = sec * 1000, what = "withTimeout on line " .. tostring(l)}) end
    local late = ok and not isdone()
    if not ok or late then S.cancel({f}) end
    S.closescope(sc)
    if not ok then error(e, 0) end
    f.awaited = true
    if late then timedout() end
    if f.ok then return f.val end
    if DS.iscancel(f.val) then error(f.val, 0) end
    rethrow(f, f.val) end
  -- xs.mapAsync(limit = n) { x -> … }: the values in order, at most n at a time
  function A.mapAsync(l, b, body)
    if body == nil then body, b = b, nil end
    fn(body, "mapAsync")
    local lim = limitof(b, "mapAsync")
    -- at most 16 at a time unless limit says otherwise; limit = null is no limit (spec/16 §8.1)
    if lim == nil and not (b and M.NNULL[b] and M.NNULL[b].limit) then lim = A.MAPLIMIT end
    l = M.tolist(l)
    return A.scope(lim and M.D.N("limit", lim) or nil, function()
      local ds = newlist(l.n)
      for i = 1, l.n do local x = l[i] ds[i] = A.async(function() return body(x) end) end
      return all(ds) end) end
  A.iscancel = DS.iscancel
  -- the script's end: the main body waits for the tasks nobody awaited (runBlocking); -> the first failure, as an error
  function A.drain()
    if S.nlive == 0 and not S.root.fails then return end
    local ok, e = pcall(S.closescope, S.root)
    if not ok then return e end
    if e then e.awaited = true local v = e.val
      if type(v) == "string" and e.line then v = v .. " (in the task started on line " .. e.line .. ", never awaited)" end
      M.taskerr, M.taskof, M.tasknever, M.pendtr = v, e, true, nil
      return v end end
  -- an end that is not the body's: every task is cancelled, their jobs end at once
  function A.cancelall()
    if S.nlive == 0 then return end
    local l = {} for f in pairs(S.root.members) do l[#l + 1] = f end
    for _, sc in ipairs(S.ctx().stack) do for f in pairs(sc.members) do l[#l + 1] = f end end
    S.cancel(l)
    pcall(S.wait, {test = function() return S.nlive == 0 end, ms = 5000}) end
  return A
end
