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
  local handlers,saved = {[2]=G.default_int_handler,[15]=0},{}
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
    local n,h = number(a[1]),a[2]
    if h ~= 0 and h ~= 1 and not H.call(B.callable,h) then P.fail("TypeError") end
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
  local busy = false
  function P.check_signals(frame)
    if busy or not S.trapq then return end
    for i,n in ipairs(S.trapq) do
      if saved[n] then
        table.remove(S.trapq,i)
        if #S.trapq == 0 then S.trapq = nil end
        local h = handlers[n]
        if h ~= 0 and h ~= 1 then
          busy = true
          local ok,err = pcall(H.call,h,n,frame)
          busy = false
          if not ok then error(err,0) end
        end
        return
      end
    end
  end
  install(2,G.default_int_handler)
end
return M
