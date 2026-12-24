-- SPDX-License-Identifier: MIT
-- Provisional scheduler for threads and asyncio. Each scan skips blocked
-- jobs and resumes the first eligible job in queue order.
return function(P)
  if P.scheduler then return P.scheduler end
  local S, jobs = {}, {}
  P.scheduler = S
  local N = P.none

  local fill_keywords = P.fill_keywords
  function S.args(args, kw, names, required, max_positional)
    local values, indexes = {}, {}
    for i, name in ipairs(names) do indexes[name] = i end
    if #args > (max_positional or #names) then P.too_many(#args, required or 0, max_positional or #names) end
    for i, v in ipairs(args) do values[i] = v end
    fill_keywords(values, kw, function(name) return indexes[name] end)
    for i = 1, required or 0 do
      if values[i] == nil then P.missing_arguments(values, names, required) end
    end
    return table.unpack(values, 1, #names)
  end

  function S.unary(body)
    return P.native_method(function(args, kw)
      if #args ~= 1 or #kw ~= 0 then P.bad_call(args, kw, 1, 1) end
      return body(args)
    end)
  end

  function S.deadline(seconds)
    if seconds == nil or seconds == N then return math.huge end
    if type(seconds) ~= "number" then
      P.fail("TypeError", "unsupported operand type(s) for +: 'float' and '" .. P.type_name(seconds) .. "'")
    end
    if seconds ~= seconds then P.fail("ValueError", "Invalid delay: NaN (not a number)") end
    return vp.now()+seconds
  end

  function S.spawn(fn,thread,task)
    local job = {co=coroutine.create(fn),thread=thread,task=task}
    jobs[#jobs+1] = job
    return job
  end

  -- shared(): whether other threads could run while the caller waits. A task of asyncio stops its loop, as in CPython
  function S.shared()
    if S.current then return not S.current.task end
    for _,job in ipairs(jobs) do
      if not job.task then return true end
    end
    return false
  end

  -- fdready(fds): one of fds ({{fd =, r =, w =}...}) is ready now; vp.waitset with no wait
  local function fdready(fds)
    local ready = vp.waitset{fds=fds,ms=0}
    return next(ready) ~= nil
  end

  -- step(deadline, own): run the first runnable job; with none, wait until the earliest deadline or until a
  -- descriptor a waiting job (or the caller, own) waits for is ready, in one vp.waitset, so a socket wakes at once
  local function step(deadline,own)
    local wake, fds = deadline, {}
    for _,f in ipairs(own or {}) do fds[#fds+1] = f end
    for i,job in ipairs(jobs) do
      if not job.ready or job.ready() or vp.now() >= job.until_time then
        table.remove(jobs,i)
        local old = S.current
        S.current = job
        local ok,err = coroutine.resume(job.co)
        S.current = old
        if not ok then
          coroutine.close(job.co)
          error(err,0)
        end
        if coroutine.status(job.co) ~= "dead" then jobs[#jobs+1] = job end
        return
      end
      wake = math.min(wake,job.until_time)
      for _,f in ipairs(job.fds or {}) do fds[#fds+1] = f end
    end
    if wake == math.huge and #fds == 0 then P.fail("RuntimeError","cooperative deadlock") end
    local left = wake-vp.now()
    if #fds > 0 then
      vp.waitset{fds=fds,ms=wake < math.huge and math.max(0,left*1000) or nil}
    elseif left > 0 then
      vp.sleep(left)
    end
  end

  -- pause(ready, deadline, fds): let the others run until ready() holds or the deadline passes; fds, the
  -- descriptors ready() looks at, let an idle scheduler wait for them instead of sleeping
  function S.pause(ready,deadline,fds)
    local job = S.current
    if job and job.co == coroutine.running() and coroutine.isyieldable() then
      job.ready,job.until_time,job.fds = ready,deadline,fds
      coroutine.yield()
    else
      -- Nested generators and non-yieldable callers cannot yield the job.
      -- Run one step inline, restoring the caller as S.current on return.
      step(deadline,fds)
    end
  end

  -- wait_until(ready, deadline, fds, signals): true once ready() holds, false at the deadline. With signals, a
  -- signal taken while the main thread waits runs its Python handler at once (KeyboardInterrupt ends a blocked
  -- recv or sleep, as in CPython); other green threads never take signals
  local function wait_until(ready,deadline,fds,signals)
    while not ready() do
      if vp.now() >= deadline then return false end
      local wake = signals and not S.current and P.alarm_deadline and P.alarm_deadline()
      S.pause(ready,wake and math.min(deadline,wake) or deadline,fds)
      if signals and S.current == nil and P.check_signals then P.check_signals(P.current_frame()) end
    end
    return true
  end

  function S.wait(ready,seconds,fds)
    return wait_until(ready,S.deadline(seconds),fds,true)
  end

  -- waitfds(fds, seconds): true once one of fds is ready (r: to read, w: to write); false when seconds pass
  -- (nil or None: no limit). The other green threads run meanwhile
  function S.waitfds(fds,seconds)
    local function ready() return fdready(fds) end
    return S.wait(ready,seconds,fds)
  end

  function S.sleep(seconds)
    if seconds == 0 then
      if S.current then
        S.pause(nil, 0)
      else
        for i = 1, #jobs do
          step(0)
        end
      end
    else
      S.wait(function() return false end,seconds)
    end
  end

  function S.finish()
    wait_until(function()
      for _,j in ipairs(jobs) do
        if not j.task and j.thread and not P.truth(j.thread.attrs.daemon) then return false end
      end
      return true
    end,math.huge)
  end
  return S
end
