-- SPDX-License-Identifier: MIT
-- rt/jobs.lua: traps and signals (trap, kill, the ignores a shell started with, the EXIT trap on a fatal signal) and
-- the job table (its numbers, %specs, current and previous jobs; wait, jobs, fg, bg). lib/runtime.lua loads it at
-- start, where this code was, so every state has these builtins and R functions.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local B = R.builtin
local say, checksig, SIG, SIGN = R.say, R.checksig, R.SIG, R.SIGN
-- A non-interactive shell cannot change an ignore inherited at shell startup.
function R.startign(S, n)
  if S.startign then return S.startign[n] end
  return vp.startign(n)
end
-- A job launched as a process may also have inherited a later ignore as SIG_IGN.
-- Only its main strand can change that process disposition.
function R.needsrealtrap(S, n)
  if not S.sub then return true end
  if not vp.startign(n) then return false end
  local _, pid, _, shown = vp.self()
  return shown == pid
end
local function signum(s)
  if s:upper() == "EXIT" or s == "0" then return 0 end
  if s == "ERR" then return "ERR" end
  local n = s:match("^%d+$") and tonumber(s)
  if n then return n > 0 and n <= 64 and n or nil end
  return SIG[(s:upper():gsub("^SIG", ""))]
end
B.trap = function(S, a)
  local i = 2
  if a[i] == "--" then
    i = i + 1
  elseif a[i] and a[i]:match("^%-.") and a[i] ~= "-" and a[i] ~= "-l" and a[i] ~= "-p" then
    say(S, "trap: Illegal option " .. a[i]:sub(1, 2))
    error({k = "exit", n = 2, err = true}, 0)
  end
  if not a[i] then
    local T = S.ptraps or S.traps
    local k = {}
    for n in pairs(T) do k[#k + 1] = n end
    table.sort(k, function(x, y) return (tonumber(x) or 99) < (tonumber(y) or 99) end)
    for _, n in ipairs(k) do
      R.out("trap -- " .. R.quote(T[n]) .. " " .. (n == 0 and "EXIT" or SIGN[n] or n) .. "\n")
    end
    return 0
  end
  local act = a[i]
  if act ~= "" and act ~= "-" and i < #a then R.trapparser(S) end
  S.ptraps = nil
  if act == "-" or act:match("^%d+$") and (i == #a or not S.bash) or i == #a and not S.bash then
    for j = (act == "-" and i + 1 or i), #a do
      local n = signum(a[j])
      if not n then
        say(S, "trap: " .. a[j] .. ": bad trap")
        return 1
      end
      if not S.zsh and tonumber(n) and R.startign(S, n) then
        if S.inter then
          S.traps[n] = nil
          vp.trapmask(n, true, true)
          if R.needsrealtrap(S, n) then vp.realtrap(n, "i") end
        end
        goto next
      end
      if n == 0 then R.exitroom(false) end
      S.traps[n] = nil
      if tonumber(n) then vp.trapmask(n, false) end
      if n ~= "ERR" and n > 0 and R.needsrealtrap(S, n) then
        if R.drops(S, n) then
          R.drop(n)
        elseif n == 2 and S.inter and not S.bash and not S.sub then
          -- (sh at its prompt: Ctrl-C ends the line, as before the trap)
          vp.realtrap(2, "h")
        else
          vp.realtrap(n, "d")
        end
      end
      ::next::
    end
    return 0
  end
  vp.plain(false)
  local status = 0
  for j = i + 1, #a do
    local n = signum(a[j])
    if not n then
      say(S, "trap: " .. a[j] .. ": bad trap")
      if S.bash then return 1 end
      status = 1
      goto skip
    end
    if not S.zsh and tonumber(n) and not S.inter and R.startign(S, n) then goto skip end
    if tonumber(n) then vp.trapmask(n, true, act == "") end
    if n == 9 or n == 19 then
      if S.bash then S.traps[n] = act end
      goto skip
    end
    -- (one set while the EXIT trap runs is not run: it takes no room)
    if n == 0 then R.exitroom(act ~= "" and not S.intrap) end
    if n == 17 and S.bash and not S.traps[17] then R.chldold(S) end
    S.traps[n] = act
    if n ~= "ERR" and n > 0 and R.needsrealtrap(S, n) then vp.realtrap(n, act == "" and "i" or "h") end
    ::skip::
  end
  return status
end
-- R.drops(S,n): the main shell catches and drops n while it has no trap (SIGQUIT; SIGTERM too when interactive)
function R.drops(S, n)
  return S.bash and not S.sub and (n == 3 and S.qign or n == 15 and S.inter and S.isig or n == 2 and S.intline)
end
-- ... from now on. One of the first two that a program sends counts as the group's (vp.realtrap's "g"), which ends the
-- command that runs: without a trap there is no witness to tell (rt/apart.lua)
function R.drop(n)
  vp.trapmask(n, true, false)
  vp.realtrap(n, n == 2 and "h" or "g")
end
-- what ends a strand that is not wanted any more
function R.endsig(S) return R.hungup and 1 or S.traps[15] == "" and 9 or 15 end
-- a pipeline's last stage that ran in the shell itself raised e: the others, ids, are waited for. A signal ends the shell,
-- and with it them: they have it too (it may have come for the shell alone), or one would start its next command while the
-- trap on EXIT runs
function R.unstage(S, ids, e)
  local sig = type(e) == "table" and e.k == "sig"
  for i = #ids, 1, -1 do
    if sig then vp.passon(ids[i], e.n) else pcall(R.waitfor, S, ids[i]) end
  end
end
-- a signal ends the shell: the traps that wait run before the one on EXIT, as in bash, also those of signals that came at
-- the same time (the one that ends is taken first)
function R.waiting(S)
  for n = 1, 64 do
    local t = n ~= 17 and S.traps[n]
    if t and t ~= "" and vp.pending(n) ~= 0 then __onsignal(n) end
  end
  if S.trapq then R.runtraps(S) end
end
-- the shell's last command, or the only one of a utility's strand (S.becomes): what a program makes of the group's signal is
-- the status, as bash would have made an exec of it. Also behind a utility that only starts another.
local STARTS = {bash = true, env = true, nice = true, nohup = true, sh = true, stdbuf = true, timeout = true}
function R.becomes(S, kind, name, job)
  vp.became((kind == "external" or kind == "lua" and STARTS[name]) and (S.execreal or S.becomes
    or not (S.trapq or S.inlast or R.trapset(S, job) or not S.sub and R.jobrunning(S))))
  S.timedfrom = S.becomes ~= true and S.becomes or S.timedfrom
  S.becomes = nil
end
-- timeout's strand, where that is a process (S.becomes was the time when it began): signal sg that ended its command is
-- timeout's, as this process had it too. Nobody reports that death
function R.timedout(S, sg) return S.timedfrom and vp.inttime(sg) >= S.timedfrom end
-- a utility in the shell's own strand, where that is a bash that never minds QUIT (nor TERM at a prompt): a program would
-- end of the group's, so the utility does and the shell goes on. Also when it saw the end of its input first, because
-- what fed it died. (whole: rt/exec.lua's)
function R.inown(S, whole, f, argv)
  if R.inplace or S.sub or not (S.qign or S.isig) then return whole(S, f, argv) end
  local u, t = {}, vp.now()
  R.inplace = u
  local ok, st, e = whole(S, f, argv)
  R.inplace = nil
  for _, n in ipairs {3, 15} do
    if ok and st == 0 and not u.sig and vp.inttime(n) >= t and R.drops(S, n) and not S.traps[n] then
      vp.settle()
      if select(3, vp.inttime(n)) >= t then u.sig = n end
    end
  end
  if not u.sig then return ok, st, e end
  R.bx.sigreport(S, S.pid, u.sig, nil, S.bashcmd or table.concat(argv, " "))
  return true, 128 + u.sig
end
-- bash: a fatal signal the main shell does not trap still runs its EXIT trap (then it dies of the signal), so while
-- one is set the shell catches the signals whose default is to end it; __onsignal runs the trap and rethrows
local EXITSIGS = {1, 2, 3, 10, 12, 13, 14, 15}
function R.exitsigs(S)
  if not S.bash or S.sub or S.inter then return end
  local id, pid, _, shown = vp.self()
  if shown ~= pid then return end
  local on = S.traps[0] and S.traps[0] ~= ""
  for _, n in ipairs(EXITSIGS) do
    if S.traps[n] == nil and not R.startign(S, n) and not R.drops(S, n) then
      vp.realtrap(n, on and "h" or "d")
    end
  end
end
-- bash: 0 if any was signalled; a trap for a signal sent to the shell runs after, with that status
B.kill = function(S, a)
  local i, sig = 2, 15
  if a[2] == "-l" then
    if a[3] then
      local st = 0
      for j = 3, #a do
        local x = a[j]
        local n = x:match("^%d+$") and tonumber(x)
        local o
        if n then
          n = n > 128 and n - 128 or n
          o = n == 0 and "EXIT" or SIGN[n]
        else
          n = signum(x)
          o = math.type(n) == "integer" and tostring(n)
        end
        if o then
          R.out(o .. "\n")
        else
          say(S, S.bash and "kill: " .. x .. ": invalid signal specification"
            or "kill: invalid signal number or name: " .. x)
          st = S.bash and 1 or 2
        end
      end
      return st
    else
      local k = {}
      for n in pairs(SIGN) do k[#k + 1] = n end
      table.sort(k)
      for _, n in ipairs(k) do R.out(SIGN[n] .. "\n") end
    end
    return 0
  end
  local sn
  if a[2] == "-s" then
    sn = a[3] or ""
    sig = signum(sn)
    i = 4
  elseif a[2] and a[2]:match("^%-.") and a[2] ~= "--" then
    sn = a[2]:sub(2)
    sig = signum(sn)
    i = 3
  end
  if a[i] == "--" then i = i + 1 end
  if math.type(sig) ~= "integer" then sig = nil end
  if not sig then
    say(S, S.bash and "kill: " .. sn .. ": invalid signal specification"
      or "kill: invalid signal number or name: " .. sn)
    return S.bash and 1 or 2
  end
  local st = 0
  local sent
  -- a job that ended but is still in the table is a zombie: a signal to it is no error (bash: by its job spec only;
  -- sh as dash: it was reaped, so kill fails). bash continues a stopped job only after TERM or HUP sent by its job
  -- spec; to a pid, or another signal, the job stays stopped with the signal pending (kill -INT %1 is 130 after a CONT)
  local j = i
  while j <= #a do
    local id = a[j]
    local jn = id:match("^%%")
    local amb
    if jn then
      local jb
      jb, amb = R.jobspec(S, id, (#S.jobs > 0 or not S.pjobs) and S.jobs or S.pjobs, "kill")
      id = jb and jb.id
    else
      id = id:match("^%s*[-+]?%d+%s*$") and tonumber(id)
      if id and (math.type(id) ~= "integer" or id > 2147483647 or id < -2147483648) then id = nil end
    end
    local grp
    if id and id < 0 and -id >= 8388608 then
      id = -id
      for _, j in ipairs(S.jobs) do
        if j.id == id and j.pg then grp = true end
      end
      if not grp then id = -id end
    end
    if not id then
      if not S.bash then
        say(S, "kill: illegal pid")
        st = 2
      elseif jn then
        if not amb then say(S, "kill: " .. a[j] .. ": no such job") end
        st = S.zsh and st + 1 or 1
      else
        say(S, "kill: `" .. a[j] .. "': not a pid or valid job spec")
        st = S.zsh and st + 1 or 1
      end
    else
      local ended
      for _, x in ipairs(S.jobs) do
        if x.id == math.abs(id) and jn and S.bash and R.jpoll(S, x) then ended = true end
      end
      local ok, e = true
      if not ended then
        local more
        if id >= 8388608 and S.bash and not jn and sig ~= 0 and a[j + 1] then
          more = {}
          for k = j + 1, math.min(j + 32, #a) do
            local pid = a[k]:match("^%d+$") and tonumber(a[k])
            if not pid or pid < 8388608 or pid > 2147483647 then break end
            more[#more + 1] = pid
          end
        end
        ok, e = vp.kill(id, sig, grp, S.bash, S.bash and (jn and 2 or 1) or nil, more)
        if more and ok then j = j + ok end
      end
      if not ok then
        say(S, S.bash and "kill: (" .. a[j] .. ") - " .. e or "kill: " .. e)
        st = S.zsh and st + 1 or 1
      else
        sent = true
      end
    end
    j = j + 1
  end
  local r = S.bash and not S.zsh and sent and 0 or st
  S.st = r
  -- (a signal to the shell itself is taken here, before the next command; under redirections its trap runs when the
  -- command is done and they are undone: simpledone in rt/exec.lua)
  local td = S.trapdefer
  S.trapdefer = td or S.rdu and #S.rdu > 0
  local ok, e = pcall(checksig, S)
  S.trapdefer = td
  if not ok then error(e, 0) end
  return r
end
-- the job table: S.jobs in the order started; j.n is the job's number: one more than the highest in the table (bash).
-- A job leaves the table when it was waited for or reported done; the status of a pid stays for `wait PID` (S.bgst)
-- S.jcur, S.jprev: the current (%+) and previous (%-) jobs. A new job becomes current; the one it replaces becomes
-- previous only while it still runs (bash)
local function injobs(S, j)
  if j then
    for _, x in ipairs(S.jobs) do
      if x == j then return true end
    end
  end
  return false
end
local jpoll
local function jfix(S)
  -- a job gone from the table is replaced by the newest one still running (a stopped one first); one that has ended
  -- keeps its mark but never takes one
  local function pick(not1)
    local run
    for k = #S.jobs, 1, -1 do
      local j = S.jobs[k]
      if j ~= not1 and not jpoll(S, j) then
        if vp.stopped(j.id) then return j end
        run = run or j
      end
    end
    return run
  end
  if not injobs(S, S.jcur) then
    S.jcur = injobs(S, S.jprev) and S.jprev or nil
    S.jprev = nil
  end
  if not S.jcur then S.jcur = pick() end
  -- A background reader can stop again between two polls. Use the reaper's stop order, independent of job numbers.
  local sj, latest = nil, 0
  for _, j in ipairs(S.jobs) do
    if not jpoll(S, j) then
      local stopped, seq = vp.stopped(j.id)
      if stopped and seq > latest then sj, latest = j, seq end
    end
  end
  if sj and S.jcur ~= sj then
    S.jprev = S.jcur
    S.jcur = sj
    S.jstopcur = sj
  elseif not sj and S.jstopcur then
    if S.jcur == S.jstopcur then
      S.jcur = pick()
      S.jprev = nil
    end
    S.jstopcur = nil
  end
  if not injobs(S, S.jprev) or S.jprev == S.jcur then S.jprev = pick(S.jcur) end
end
function R.addjob(S, j)
  local n = 0
  for _, x in ipairs(S.jobs) do
    if x.n > n then n = x.n end
  end
  j.n = n + 1
  if S.chldq then j.chld = true end
  local c = injobs(S, S.jcur) and S.jcur
  S.jobs[#S.jobs + 1] = j
  if c and not jpoll(S, c) then S.jprev = c end
  S.jcur = j
  jfix(S)
  return j.n
end
function R.dropjob(S, j)
  for i, x in ipairs(S.jobs) do
    if x == j then
      table.remove(S.jobs, i)
      break
    end
  end
  jfix(S)
  R.chldjob(S, j)
  -- S.bgst: pid -> status; S.bgsto: those pids, oldest first, at most 1024. Two tables: a pid is an integer, and
  -- once pids wrapped to small numbers one kept as a key overwrote the list's own entries (a long-running shell
  -- with many jobs died with "table index is nil")
  if j.st then
    local b, o = S.bgst, S.bgsto
    if not b then
      b, o = {}, {}
      S.bgst, S.bgsto = b, o
    end
    if not b[j.id] then
      o[#o + 1] = j.id
      if #o > 1024 then b[table.remove(o, 1)] = nil end
    end
    b[j.id] = j.st
  end
end
-- a job spec: %N %% %+ %- %name %?text (list: the table looked in)
function R.jobspec(S, spec, list)
  list = list or S.jobs
  local n = #list
  if spec == "%%" or spec == "%+" or spec == "%" or spec == "%-" then
    local c, p = R.curjobs(S, list)
    if spec == "%-" then return p or c end
    return c
  end
  local num = tonumber(spec:match("^%%(%d+)$"))
  if num then
    for _, j in ipairs(list) do
      if j.n == num then return j end
    end
    return nil
  end
  local q, t = spec:match("^%%(%??)(.+)$")
  if not t then return nil end
  local hit
  for _, j in ipairs(list) do
    local x = j.text or ""
    if (q == "?" and x:find(t, 1, true)) or (q == "" and x:sub(1, #t) == t) then
      if hit then return nil, "ambiguous", t end
      hit = j
    end
  end
  return hit
end
-- (who: the builtin that says an ambiguous spec)
do
  local js = R.jobspec
  R.jobspec = function(S, spec, list, who)
    local j, e, t = js(S, spec, list)
    if e and who and S.bash then say(S, who .. ": " .. t .. ": ambiguous job spec") end
    return j, e, t
  end
end
-- the current and previous jobs of a table (the parent's, as a copy sees it: its own marks)
function R.curjobs(S, list)
  if list == S.jobs then
    jfix(S)
    return S.jcur, S.jprev
  end
  local c, p = S.pjcur, S.pjprev
  local function same(j)
    if not j then return nil end
    for _, x in ipairs(list) do
      if x == j or x.n == j.n then return x end
    end
  end
  -- the parent's list may be a copy: by number
  if c then c = same(c) end
  if p then p = same(p) end
  return c or list[#list], p or (list[#list - 1])
end
function R.jpoll(S, j) return jpoll(S, j) end
function jpoll(S, j)
  if not j.st then
    local st, _, sg = vp.wait(j.id, true)
    if st then j.st, j.sig = st, sg end
  end
  return j.st
end
-- a job of the table still running (not one that ended, nor one disowned)
function R.jobrunning(S)
  for _, j in ipairs(S.jobs or {}) do
    if not jpoll(S, j) then return true end
  end
  return false
end
local SIGDESC = {
  [1] = "Hangup", [2] = "Interrupt", [3] = "Quit", [4] = "Illegal instruction", [6] = "Aborted", [7] = "Bus error",
  [8] = "Floating point exception", [9] = "Killed", [10] = "User defined signal 1", [11] = "Segmentation fault",
  [12] = "User defined signal 2", [13] = "Broken pipe", [14] = "Alarm clock", [15] = "Terminated",
  [5] = "Trace/breakpoint trap", [16] = "Stack fault", [24] = "CPU time limit exceeded",
  [25] = "File size limit exceeded", [26] = "Virtual timer expired", [27] = "Profiling timer expired",
  [29] = "I/O possible", [30] = "Power failure", [31] = "Bad system call"
}
for n = 34, 64 do SIGDESC[n] = "Real-time signal " .. (n - 34) end
-- (glibc's names, as bash shows them)
R.sigdesc = function(n) return SIGDESC[n] or "Signal " .. n end
-- bash at its prompt: the jobs that ended since are told of, in the form of its jobs list, and leave the table
function R.tellended(S)
  local cur, prev = R.curjobs(S, S.jobs)
  local ended = {}
  for _, j in ipairs(S.jobs) do
    if not j.told and jpoll(S, j) then
      local m = j == cur and "+" or j == prev and "-" or " "
      local state = j.sig and (SIGDESC[j.sig] or "Signal " .. j.sig) or j.st == 0 and "Done" or "Exit " .. j.st
      vp.write(2, "[" .. j.n .. "]" .. m .. "  " .. string.format("%-27s", state) .. (j.text or "") .. "\n")
      ended[#ended + 1] = j
    end
  end
  for _, j in ipairs(ended) do R.dropjob(S, j) end
end
-- a signal that interrupts wait is no status of the job: it can be waited for again
-- bash: after waiting for all, no pid is known (and the job kept has no mark)
B.wait = function(S, a)
  local fstop
  -- wait for job j; a trapped signal that came meanwhile ends the wait with 128+n, even when the job ended at the same
  -- time (bash takes the signal first): its status stays with the job for the next wait
  -- (bash: a CHLD trap runs and the wait goes on). True and the signal's number when the wait ends: the last one queued
  -- that is not CHLD (S.lasttrap can be CHLD, and so can what vp.pending() gave)
  local function traps()
    if not S.trapq then return false end
    local c, sg = true
    for _, n in ipairs(S.trapq) do
      if n ~= 17 then
        c = false
        sg = n
      end
    end
    local o = S.st
    if sg and S.bash then
      S.st = 128 + sg
      -- wait may be blocked on one job while another dies by signal.
      -- Bash reports those deaths at trap entry (line 1), even when
      -- the trap exits. Leave the statuses available for a later wait.
      R.bgtake(S)
      local frame = S.frameline
      S.frameline = 1
      R.bx.bgnote(S)
      S.frameline = frame
    end
    R.runtraps(S)
    S.st = o
    return not c, sg
  end
  -- bash: a job that a signal killed is reported by the wait that takes its end, as a killed foreground command is
  -- (not TERM); one whose end was taken before (between commands, as bash's SIGCHLD handler does) is not
  -- (at wait's own line, not its frame's)
  local function bgrep(j, sg, co)
    if S.bash and sg and sg > 0 and j.st == 128 + sg and sg ~= 15 then
      local fl = S.frameline
      S.frameline = nil
      R.bx.sigreport(S, j.id, sg, co, ((j.text or ""):gsub("%s*&$", "")))
      S.frameline = fl
    end
  end
  -- a job has just been seen to end. A signal sent before that (by the job itself, say) goes first, as in bash and by
  -- POSIX: it may still be in the wakeup thread, or a Lua hook between vp.wait and here has already queued its trap,
  -- so that nothing is pending any more. True and the signal's number when it ends the wait
  local function overtaken()
    vp.settle()
    local n = vp.pending()
    while n ~= 0 do
      __onsignal(n)
      n = vp.pending()
    end
    return traps()
  end
  local function completed(j, st, sg, co)
    j.st, j.sig = st, sg
    bgrep(j, sg, co)
    local caught, sig = overtaken()
    if caught then return nil, 128 + sig end
    return st, nil, sg
  end
  local function w(j)
    do
      local st, _, sg, co = vp.wait(j.id, true)
      if st then return completed(j, st, sg, co) end
    end
    while true do
      local caught, sig = traps()
      if caught then return nil, 128 + sig end
      local st, e, sg, co = vp.wait(j.id)
      if st then return completed(j, st, sg, co) end
      if e == -1 then return 127 end
      if e == -4 and not fstop then return 128 + (vp.stopped(j.id) or 20) end
      local n = vp.pending()
      if n ~= 0 then
        __onsignal(n)
        caught, sig = traps()
        if caught then return nil, 128 + sig end
      end
    end
  end
  local i, anyn, pv, pi = 2
  -- (bash: options as getopt reads them: -npid, -fp var)
  if S.bash then
    local opts, j = R.bx.getopt(S, a, 2, "fnp:", "wait [-fn] [-p var] [id ...]")
    if not opts then return j end
    for _, p in ipairs(opts) do
      if p[1] == "n" then
        anyn = true
      elseif p[1] == "f" then
        fstop = true
      else
        pv, pi = p[2], p[3]
      end
    end
    i = j
  elseif a[i] == "--" then
    i = i + 1
  end
  -- -p: the variable is unset first; it is set only to the id of a job whose end wait takes
  if pv and S.bash and not R.bx.lvname(S, pv, a, pi) then
    say(S, "wait: `" .. pv .. "': not a valid identifier")
    return 1
  end
  if pv then
    local r = S.vars[pv]
    if r and r.ro then
      say(S, "wait: " .. pv .. ": cannot unset: readonly variable")
      return 1
    end
    if not pv:find("[", 1, true) then R.bx.waitname(S, pv) end
  end
  local function setp(id)
    local en, ex
    if pv then en, ex = pv:match("^([%a_][%w_]*)%[(.*)%]$") end
    if en and id then
      R.bx.waitset(S, en, ex, tostring(id))
    elseif pv and id then
      R.bx.assign(S, pv, nil, false, tostring(id))
    elseif pv and not en then
      R.bx.BB.unset(S, {"unset", "-v", pv})
    end
  end
  -- (each operand: its id, or none)
  -- the jobs named (none: all of them)
  local sel, st = {}, 127
  local named = a[i] ~= nil
  for k = i, #a do
    local x = a[k]
    local j
    if x:match("^%%") then
      local amb, at
      j, amb, at = R.jobspec(S, x, nil, anyn and "wait")
      if not j then
        if S.bash and anyn then
          say(S, "wait: " .. x .. ": no such job")
        elseif S.bash or S.dialect == "sh" then
          -- Keep the error in operand order so the last argument determines
          -- the status. In sh a bad job spec differs from an unknown PID.
          local why = amb and at .. ": ambiguous job spec" or x .. ": no such job"
          j = {msg = "wait: " .. why, st = S.bash and 127 or 2}
        end
        st = 127
      end
    else
      local id = x:match("^%-?%d+$") and tonumber(x)
      if S.bash then
        local d = x:match("^(%d+)%s*$")
        id = d and math.tointeger(tonumber(d))
        if id and id > 2147483647 then id = nil end
      end
      -- (bash: digits, blanks after them, a C int)
      if not id and S.bash and anyn then
        say(S, "wait: warning: " .. x .. ": job specification requires leading `%'")
        say(S, "wait: `" .. x .. "': not a pid or valid job spec")
      elseif not id and S.bash then
        j = {msg = "wait: `" .. x .. "': not a pid or valid job spec", st = 1}
      elseif not id then
        say(S, "wait: " .. x .. ": bad pid")
        return 2
      end
      if id then
        for _, y in ipairs(S.jobs) do
          if y.id == id then
            j = y
            break
          end
        end
        if not j and S.psubj then j = S.psubj[id] end
        -- bash: a process substitution can be waited for (its status stays)
        if not j then
          if S.bgst and S.bgst[id] then
            j = {id = id, st = S.bgst[id], gone = true}
          else
            j = {id = id, stray = true}
            if S.bash and anyn then say(S, "wait: `" .. x .. "': not a pid or valid job spec") end
          end
        end
      end
    end
    if j then sel[#sel + 1] = j end
  end
  if anyn then
    -- the next job to end (of those named, or of all): its status
    if not named then
      sel = {}
      for _, j in ipairs(S.jobs) do sel[#sel + 1] = j end
      if S.psublast and not S.psublast.st then sel[#sel + 1] = S.psublast end
    end
    local live = {}
    for _, j in ipairs(sel) do
      if not j.gone and not j.stray and not j.msg and not (not j.st and vp.stopped(j.id)) then
        live[#live + 1] = j
      end
    end
    -- a stopped job is not waited for
    -- (none running, a pid named whose status was saved: the one saved first, bash)
    if named and #live == 0 and S.bgst then
      local g = {}
      for _, j in ipairs(sel) do
        if j.gone then g[j.id] = j end
      end
      for _, id in ipairs(S.bgsto) do
        local j = g[id]
        if j then
          if S.bash and S.opts.posix then S.bgst[j.id] = nil end
          setp(j.id)
          return j.st
        end
      end
    end
    -- (bash: while another job of the table runs, a stopped one named may be continued meanwhile: the wait goes on
    -- until one named ends, or none named runs once no job of the table does)
    local function others()
      local o = {}
      if named and S.bash then
        for _, j in ipairs(S.jobs) do
          if not jpoll(S, j) and not vp.stopped(j.id) then o[#o + 1] = j end
        end
      end
      return o
    end
    local oth = others()
    if #live == 0 and #oth == 0 then
      setp(nil)
      return 127
    end
    while true do
      for _, j in ipairs(live) do
        if not j.st then
          local st, _, sg, co = vp.wait(j.id, true)
          if st then
            j.st, j.sig = st, sg
            bgrep(j, sg, co)
          end
        end
        if j.st then
          local caught, sig = overtaken()
          if caught then return 128 + sig end
          R.dropjob(S, j)
          if S.bash and S.opts.posix and S.bgst then S.bgst[j.id] = nil end
          setp(j.id)
          return j.st
        end
      end
      local ids, seen = {}, {}
      for _, j in ipairs(live) do
        ids[#ids + 1] = j.id
        seen[j.id] = true
      end
      for _, j in ipairs(oth) do
        if not seen[j.id] then ids[#ids + 1] = j.id end
      end
      local k = vp.waitany(ids)
      if not k then
        local n = vp.pending()
        if n ~= 0 then __onsignal(n) end
        local caught, sig = traps()
        if caught then return 128 + sig end
      end
      if #oth > 0 then
        live = {}
        for _, j in ipairs(sel) do
          if not j.gone and not j.stray and not j.msg and (j.st or not vp.stopped(j.id)) then
            live[#live + 1] = j
          end
        end
        oth = others()
        if #live == 0 and #oth == 0 then
          setp(nil)
          return 127
        end
      end
    end
  end
  if named then
    for _, j in ipairs(sel) do
      if j.msg then
        say(S, j.msg)
        st = j.st
      elseif j.stray and S.disowned and S.disowned[j.id] then
        st = 0
      elseif j.stray then
        if S.bash then say(S, "wait: pid " .. j.id .. " is not a child of this shell") end
        st = 127
      elseif j.gone then
        st = j.st
        if S.bash and S.opts.posix and S.bgst then S.bgst[j.id] = nil end
      else
        local e
        if not j.st then
          st, e = w(j)
          if not st then return e end
        elseif j.untold then
          j.untold = nil
          bgrep(j, j.sig)
        end
        if j.st then
          st = j.st
          R.dropjob(S, j)
          if S.bash and S.opts.posix and S.bgst then S.bgst[j.id] = nil end
          if j.psub and S.bash and S.opts.posix and S.psubj then S.psubj[j.id] = nil end
        end
      end
      -- stopped (128+its signal): still a job
      setp(not j.msg and not j.stray and j.id)
    end
    return st
  end
  -- bash keeps the job of $! when it had ended before the wait: it is reported (jobs) once
  local keep
  for _, j in ipairs(S.jobs) do
    local was = j.st
    if j.id == S.bang and jpoll(S, j) and S.bash then
      keep = j
      if not was then bgrep(j, j.sig) end
    end
  end
  -- (taken here: wait reports it)
  local k = 1
  while S.jobs[k] do
    local j = S.jobs[k]
    if j == keep then
      k = k + 1
    else
      if not j.st then
        local st, e = w(j)
        if not st then return e end
      end
      if j.st then
        R.dropjob(S, j)
      else
        if S.bash then say(S, "wait: warning: job " .. j.n .. "[" .. j.id .. "] stopped") end
        k = k + 1
      end
    end
  end
  -- stopped: it stays a job
  if S.psublast and not S.psublast.st and S.bang == S.psublast.id then
    local st, e = w(S.psublast)
    if not st then return e end
  end
  -- bash: and the last process substitution, while $! is it
  -- (and process substitutions that have ended are forgotten: waited for by pid then, none is a child, bash)
  if S.bash and S.psubj then
    for k, j in pairs(S.psubj) do
      if not j.st then
        local st, _, sg = vp.wait(k, true)
        if st then j.st, j.sig = st, sg end
      end
      if j.st then
        S.psubj[k] = nil
        if S.psublast == j then S.psublast = nil end
      end
    end
  end
  S.bgst, S.bgsto = nil, nil
  if keep then
    S.jcur = nil
    S.jprev = nil
  end
  return 0
end
do
  local w0 = B.wait
  B.wait = function(S, a)
    local r = w0(S, a)
    if S.coprocs then R.bx.coprocnote(S) end
    R.chldpoll(S)
    -- A job reaped by wait can queue CHLD just as wait finishes. Run it with
    -- the same status as during the wait, before simpledone applies any !.
    if S.bash and S.trapq then
      for _, sig in ipairs(S.trapq) do
        if sig ~= SIG.CHLD then return r end
      end
      R.runtraps(S)
    end
    return r
  end
end
-- (bash: an exit right after jobs ends the shell with jobs stopped, they have been seen: S.jobwarn)
B.jobs = function(S, a)
  a = a or {}
  if S.bash then S.jobwarn = 2 end
  local o, i, rc = {}, 2, 0
  if S.coprocs then R.bx.coprocnote(S) end
  if S.bash and a[2] == "-x" then
    if not a[3] then
      say(S, "jobs: -x: option requires an argument")
      return 2
    end
    local argv = {}
    for k = 3, #a do
      local x = a[k]
      if x:match("^%%") then
        local j = R.jobspec(S, x)
        if j then x = tostring(j.id) end
      end
      argv[#argv + 1] = x
    end
    return R.exec(S, argv)
  end
  while a[i] and a[i]:match("^%-.") and a[i] ~= "--" do
    for c in a[i]:sub(2):gmatch(".") do
      if ("lprsn"):find(c, 1, true) then
        o[c] = true
        if c == "l" then
          o.p = nil
        elseif c == "p" then
          o.l = nil
        end
      else
        say(S, "jobs: -" .. c .. ": invalid option")
        return 2
      end
    end
    i = i + 1
  end
  if a[i] == "--" then i = i + 1 end
  local own = #S.jobs > 0 or not S.pjobs
  local list = own and S.jobs or S.pjobs
  local sel = list
  if a[i] then
    sel = {}
    for k = i, #a do
      local x = a[k]
      if S.bash and not x:match("^%%") then
        say(S, "jobs: warning: " .. x .. ": job specification requires leading `%'")
        x = "%" .. x
      end
      local j
      if S.dialect == "sh" and x:match("^%d+$") then
        -- A bare process ID (often $!) is distinct from a %job number.
        local pid = tonumber(x)
        for _, job in ipairs(list) do
          if job.id == pid then
            j = job
            break
          end
        end
      else
        j = R.jobspec(S, x, list, "jobs")
      end
      if j then
        sel[#sel + 1] = j
      else
        say(S, "jobs: " .. a[k] .. ": no such job")
        rc = 1
      end
    end
  end
  local cur, prev = R.curjobs(S, list)
  local told = {}
  for _, j in ipairs(sel) do
    if own then jpoll(S, j) end
    local stopped = not j.st and (own and vp.stopped(j.id) or not own and j.pstop)
    -- bash: the stop signal in the long form
    local stopd = stopped and o.l
        and ({[19] = "Stopped (signal)", [21] = "Stopped (tty input)", [22] = "Stopped (tty output)"})[stopped]
      or "Stopped"
    local state = j.st and (j.sig and (SIGDESC[j.sig] or "Signal " .. j.sig) or j.st == 0 and "Done" or "Exit " .. j.st)
      or stopped and stopd or "Running"
    if (o.r and (j.st or stopped)) or (o.s and not stopped) or (o.n and j.shown == state) then goto next end
    j.shown = state
    if o.p then
      R.out(j.id .. "\n")
    else
      local m = j == cur and "+" or j == prev and "-" or " "
      R.out("[" .. j.n .. "]" .. m .. " " .. (o.l and string.format(S.bash and "%5d " or "%d ", j.id) or " ")
        .. string.format("%-27s", state) .. (j.text or "") .. ((not j.st and not stopped and j.text) and " &" or "")
        .. "\n")
    end
    -- (-p: only pids, the jobs stay, bash)
    if j.st and own and not o.p then told[#told + 1] = j end
    ::next::
  end
  for _, j in ipairs(told) do R.dropjob(S, j) end
  return rc
end
local function pickjob(S, a)
  if a[2] then return R.jobspec(S, a[2]:match("^%%") and a[2] or "%" .. a[2]) end
  local function ok(j) return (j.fg or j.pg) and not j.st end
  local cur = R.curjobs(S, S.jobs)
  if cur and ok(cur) then return cur end
  -- The current job can keep its mark until its end is reported.
  for i = #S.jobs, 1, -1 do
    if ok(S.jobs[i]) then return S.jobs[i] end
  end
end
-- with a terminal (a prompt), or monitor mode on (jobs in groups of their own, as bash allows in a script)
local function jobcmd(S, a)
  if not ((S.prompt and vp.jobctl()) or (S.bash and S.opts.monitor)) then
    say(S, a[1] .. ": no job control")
    return nil
  end
  local j = pickjob(S, a)
  if not j or j.st then
    say(S, a[1] .. ": " .. (S.bash and (a[2] or "current") .. ": " or "") .. "no such job")
    return nil
  end
  if not (j.fg or j.pg) then
    say(S, a[1] .. ": not a job with a terminal")
    return nil
  end
  return j
end
-- (bash's, for sh too: dash has none, but a script that ends with a job it does not wait for needs a way to say so)
B.disown = function(S, a) return R.need("disown").run(S, a, say) end
B.fg = function(S, a)
  local j = jobcmd(S, a)
  if not j then return 1 end
  R.out(j.text .. "\n")
  if not vp.termfg(j.id, true) then
    vp.kill(j.id, 18)
    j.st = R.waitfor(S, j.id)
    if S.wstop then j.st = nil end
    return j.st or 128 + (vp.stopped(j.id) or 20)
  end
  return R.fgwait(S, j.id, nil, j)
end
-- each job named (none: the current one)
B.bg = function(S, a)
  local rc = 0
  for k = 2, math.max(#a, 2) do
    local j = jobcmd(S, {a[1], a[k]})
    if not j then
      rc = 1
    elseif S.bash and not vp.stopped(j.id) then
      say(S, "bg: job " .. j.n .. " already in background")
    else
      vp.kill(j.id, 18)
      S.bang = j.id
      local cur, prev = R.curjobs(S, S.jobs)
      R.out("[" .. j.n .. "]" .. (j == cur and "+" or j == prev and "-" or " ") .. " " .. j.text .. " &\n")
    end
  end
  return rc
end
