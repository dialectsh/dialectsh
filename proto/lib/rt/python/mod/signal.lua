-- SPDX-License-Identifier: MIT
-- Python imports signal for signal constants and handler management.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local S = P.shell
  for name,n in pairs(R.SIG) do G["SIG"..name] = n end
  G.SIGIOT,G.SIGCLD,G.SIGPOLL = 6,17,29
  G.SIG_DFL,G.SIG_IGN = 0,1
  G.default_int_handler = P.native(function() P.fail("KeyboardInterrupt") end)
  local PIPE,CHLD,LAST = 13,17,64
  -- Signals whose default is not to end the process: "stop" or nothing
  local harmless = {[CHLD]="",[18]="",[23]="",[28]="",[19]="stop",[20]="stop",[21]="stop",[22]="stop"}
  local forbidden = {[9]=true,[19]=true} -- KILL and STOP
  -- handlers: what the program set; saved: the trap and the ignore that were there before
  local handlers,saved = {},{}
  local function ignored(n)
    for _,k in ipairs(vp.ignored()) do
      if k == n then return true end
    end
    return false
  end
  local function current(n)
    if handlers[n] == nil then return ignored(n) and 1 or 0 end
    return handlers[n]
  end
  local function number(value)
    local n = P.index(value)
    if math.type(n) ~= "integer" or n < 1 or n > LAST then P.fail("ValueError","signal number out of range") end
    return n
  end
  -- The runtime keeps one real-time signal for itself: a mask that cannot be set tells which
  local function own_signal(n)
    if n >= LAST or forbidden[n] or ignored(n) then return false end
    vp.trapmask(n,true,true)
    local taken = not ignored(n)
    vp.trapmask(n,false,false)
    return taken
  end
  local function refuse(n)
    if forbidden[n] then P.raise(P.make_exception(B.OSError,{22,vp.strerror(22)})) end
    if handlers[n] == nil and own_signal(n) then
      P.fail("ValueError","signal "..n.." is not supported: dialectsh uses it itself")
    end
  end
  local function queued(n)
    for _,k in ipairs(S.trapq or {}) do
      if k == n then return true end
    end
    return false
  end
  -- What came before the change belongs to the old handler: a signal that came for it does not end the program
  local function take_pending()
    vp.settle()
    local n = vp.pending()
    while n ~= 0 do
      __onsignal(n)
      n = vp.pending()
    end
  end
  local function install(n,handler)
    if not saved[n] then saved[n] = {trap=S.traps[n],ignored=ignored(n)} end
    local previous = current(n)
    if handlers[n] ~= nil then take_pending() end
    if R.needsrealtrap(S,n) then
      local done,msg,num = vp.realtrap(n,handler == 0 and "d" or handler == 1 and "i" or "h")
      if not done then P.raise(P.make_exception(B.OSError,{num,msg})) end
    end
    -- (a trapped signal does not interrupt a write that waits, as in a shell; a handler of Python's must. Only those
    -- that do nothing by default have to be marked, or they would not be told at all)
    vp.trapmask(n,handler == 1 or handler ~= 0 and harmless[n] ~= nil,handler == 1)
    handlers[n] = handler
    if handler == 0 then S.traps[n] = nil
    elseif handler == 1 then S.traps[n] = ""
    else S.traps[n] = ":" end
    return previous
  end
  G.getsignal = P.native(function(a) return current(number(a[1])) end)
  G.signal = P.native(function(a)
    local job = P.scheduler and P.scheduler.current
    if P.interpreter_id or job and job.thread then P.fail("ValueError","signal only works in main thread of the main interpreter") end
    local n,h = number(a[1]),a[2]
    if h ~= 0 and h ~= 1 and not H.call(B.callable,h) then
      P.fail("TypeError", "signal handler must be signal.SIG_IGN, signal.SIG_DFL, or a callable object")
    end
    refuse(n)
    return install(n,h)
  end)
  G.raise_signal = P.native(function(a)
    local n = number(a[1])
    local h = current(n)
    if h == 1 or h == 0 and harmless[n] == "" then return N end
    if h == 0 and harmless[n] then
      vp.kill((select(2,vp.self())),n)
      return N
    end
    __onsignal(n)
    P.check_signals(P.current_frame())
    return N
  end)
  -- A write to a pipe without a reader: what the program set for SIGPIPE happens before the error is raised
  function P.broken_pipe()
    local h = current(PIPE)
    if h == 1 then return end
    take_pending()
    if h == 0 or not queued(PIPE) then __onsignal(PIPE) end
    P.check_signals(P.current_frame())
  end
  -- While a program starts, the core gives it a signal that waits here and has no trap. One with a handler is not for it
  function P.hold_handlers()
    local held = {}
    for n,h in pairs(handlers) do
      if h ~= 0 and h ~= 1 and not harmless[n] then
        held[#held+1] = n
        vp.trapmask(n,true,false)
      end
    end
    return setmetatable({},{__close=function()
      for _,n in ipairs(held) do vp.trapmask(n,false,false) end
    end})
  end
  function P.restore_signals()
    for n,old in pairs(saved) do
      S.traps[n] = old.trap
      vp.trapmask(n,old.trap ~= nil or old.ignored,old.trap == "" or old.ignored)
      if R.needsrealtrap(S,n) then
        local mode = (old.trap == "" or R.startign(S,n)) and "i" or old.trap and "h" or "d"
        vp.realtrap(n,mode)
      end
    end
  end
  -- Per-interpreter wall timer. Never arm a process-wide alarm in a shared VM.
  G.ITIMER_REAL = 0
  G.ItimerError = P.class("ItimerError",{B.OSError},{__module__="signal"})
  local interval = 0.0
  local function which(a,k,min,max)
    if #k>0 or #a<min or #a>max then P.bad_call(a,k,min,max) end
    if P.index(a[1]) ~= 0 then P.raise(P.make_exception(G.ItimerError,{22,vp.strerror(22)})) end
  end
  local function state()
    local left = P.alarm_at and math.max(0.0,P.alarm_at-vp.now()) or 0.0
    return P.tuple({left,interval})
  end
  local function seconds(t)
    if type(t)=="boolean" then return t and 1.0 or 0.0 end
    if type(t)~="number" then t=P.index(t) end
    if t~=t then P.fail("ValueError", "Invalid value NaN (not a number)") end
    if t>9223372036 or t< -9223372036 then
      P.fail("OverflowError", "timestamp out of range for platform time_t")
    end
    if t<0 then P.raise(P.make_exception(G.ItimerError,{22,vp.strerror(22)})) end
    return math.ceil(t*1e6)/1e6
  end
  G.getitimer = P.native(function(a,k)
    which(a,k,1,1)
    return state()
  end)
  G.setitimer = P.native(function(a,k)
    which(a,k,2,3)
    local delay,period = seconds(a[2]),seconds(a[3] or 0)
    local old = state()
    P.alarm_at = delay>0 and vp.now()+delay or nil
    interval = P.alarm_at and period or 0.0
    return old
  end)
  local busy = false
  function P.alarm_deadline()
    if not busy and not (P.scheduler and P.scheduler.current) then return P.alarm_at end
  end
  local function deliver(n,frame)
    local h = current(n)
    if h == 0 or h == 1 then return end
    busy = true
    local ok,err = pcall(H.call,h,n,frame)
    busy = false
    if not ok then
      P.signal_error = err
      error(err,0)
    end
  end
  function P.check_signals(frame)
    if busy or (P.scheduler and P.scheduler.current) then return end
    if P.alarm_at and vp.now()>=P.alarm_at then
      local at = P.alarm_at
      P.alarm_at = interval>0 and at+(1+math.floor((vp.now()-at)/interval))*interval or nil
      if current(14)==0 then __onsignal(14) end
      deliver(14,frame)
    end
    if not S.trapq then return end
    for i,n in ipairs(S.trapq) do
      if saved[n] then
        table.remove(S.trapq,i)
        if #S.trapq == 0 then S.trapq = nil end
        deliver(n,frame)
        return P.check_signals(frame)
      end
    end
  end
  -- (a program started with SIGINT ignored, as a job of a script is, goes on ignoring it)
  if R.oninterrupt then R.oninterrupt[S] = nil end
  if not P.interpreter_id and not ignored(2) then install(2,G.default_int_handler) end
end
return M
