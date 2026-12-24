-- SPDX-License-Identifier: MIT
-- Python imports signal for signal constants and handler management.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local S = P.shell
  local numbers = {SIGHUP=1, SIGINT=2, SIGQUIT=3, SIGILL=4, SIGTRAP=5, SIGABRT=6, SIGBUS=7, SIGFPE=8,
    SIGKILL=9, SIGUSR1=10, SIGSEGV=11, SIGUSR2=12, SIGPIPE=13, SIGALRM=14, SIGTERM=15, SIGCHLD=17,
    SIGCONT=18, SIGSTOP=19, SIGTSTP=20, SIGTTIN=21, SIGTTOU=22, SIGWINCH=28}
  for name,n in pairs(numbers) do G[name] = n end
  G.SIGIOT = 6
  G.SIG_DFL,G.SIG_IGN = 0,1
  G.default_int_handler = P.native(function() P.fail("KeyboardInterrupt") end)
  local handlers,saved = {[2]=G.default_int_handler,[14]=0,[15]=0},{}
  local function number(value)
    local n = P.index(value)
    if not handlers[n] then P.fail("ValueError","signal number out of range") end
    return n
  end
  local function install(n,handler)
    if not saved[n] then saved[n] = {trap=S.traps[n]} end
    local previous = handlers[n]
    handlers[n] = handler
    if handler == 0 then S.traps[n] = nil
    elseif handler == 1 then S.traps[n] = ""
    else S.traps[n] = ":" end
    if R.needsrealtrap(S,n) then vp.realtrap(n,"h") end
    return previous
  end
  G.getsignal = P.native(function(a) return handlers[number(a[1])] end)
  G.signal = P.native(function(a)
    if P.interpreter_id then P.fail("ValueError","signal only works in main thread of the main interpreter") end
    local n,h = number(a[1]),a[2]
    if h ~= 0 and h ~= 1 and not H.call(B.callable,h) then
      P.fail("TypeError", "signal handler must be signal.SIG_IGN, signal.SIG_DFL, or a callable object")
    end
    return install(n,h)
  end)
  G.raise_signal = P.native(function(a)
    __onsignal(number(a[1]))
    P.check_signals(P.current_frame())
    return N
  end)
  function P.restore_signals()
    for n,old in pairs(saved) do
      S.traps[n] = old.trap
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
    local h = handlers[n]
    if h == 0 or h == 1 then return end
    busy = true
    local ok,err = pcall(H.call,h,n,frame)
    busy = false
    if not ok then error(err,0) end
  end
  function P.check_signals(frame)
    if busy or (P.scheduler and P.scheduler.current) then return end
    if P.alarm_at and vp.now()>=P.alarm_at then
      local at = P.alarm_at
      P.alarm_at = interval>0 and at+(1+math.floor((vp.now()-at)/interval))*interval or nil
      if handlers[14]==0 then P.raise(P.make_exception(B.SystemExit,{142})) end
      deliver(14,frame)
    end
    if not S.trapq then return end
    for i,n in ipairs(S.trapq) do
      if saved[n] then
        table.remove(S.trapq,i)
        if #S.trapq == 0 then S.trapq = nil end
        deliver(n,frame)
        return
      end
    end
  end
  if not P.interpreter_id then install(2,G.default_int_handler) end
end
return M
