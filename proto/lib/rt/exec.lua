-- SPDX-License-Identifier: MIT
-- rt/exec.lua: running a command: R.say, functions (R.callfn), shebang lines, launching a utility or a program
-- (R.launch, R.fgwait), SHLVL, R.exec, R.simple and R.defun. lib/runtime.lua
-- loads it at start, where this code was, so every state has these R functions.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local throw, environ, utilenv, checksig = R.throw, R.environ, R.utilenv, R.checksig
local POL = R.need("policy")
local hooks, hook, fbenv, undoall, redirect, rdpop = POL.hooks, POL.hook, POL.fbenv, POL.undoall, POL.redirect, POL.rdpop
local ttyreader = R.need("resolve").ttyreader
local shfast = R.need("shfast")
-- (loaded when a shell needs a process: every strand loads this file)
local function shellenv(...) return R.need("nestedshell").env(...) end
-- bash's exec names a relative path that fails as a whole one, made from where the shell is (cd /; exec ../x: /../x)
local function wholepath(S, p)
  if p:sub(1, 1) == "/" then return p end
  local c = S.cwd or vp.getcwd()
  return (c == "/" and "" or c) .. "/" .. p:gsub("^%./", "")
end
local function say(S, m)
  if S.bash then return R.bx.say(S, m) end
  vp.write(2, R.shpfx(S) .. m .. "\n")
end
R.say = say
-- a command could not be launched: a message, or (the sh library) a record for the parent, which raises
local function lfail(S, n, m)
  S.execmiss = true
  if S.lsh then
    S.lsh.fail = m
  else
    if S.zsh and n and m then
      say(S, (m == "not found" and "command not found" or m:sub(1, 1):lower() .. m:sub(2)) .. ": " .. n)
      return
    end
    if S.bash and m == "not found" then
      m = "command not found"
      if n and not n:find("/") and (n:find("[%c\127]") or n:find("[\128-\255]") and not (R.bx.ismb(S) and utf8.len(n))) then
        n = R.bx.quote(n)
      end
    end
    -- sh: bash's test command named, the way out told
    if n == "[[" and m == "not found" and not S.bash then
      m = m .. " ([[ is bash syntax: write [ ... ] in sh, or run the script with bash)"
    end
    say(S, (n and n .. ": " or "") .. m)
  end
end
-- the loaded functions, by code-store handle (R.defun). A session that keeps defining new bodies (eval "f() { echo
-- $i; }" in a loop, a long interactive one) would grow it without end, so past FNMAX entries it starts again empty:
-- a function is then loaded again from the store at its next call
local FNMAX, fnn = 512, 0
R.fncache = {}
function R.fnload(f)
  local fn = R.fncache[f]
  if not fn then
    fn = load(vp.code(f), "=fn", "b", R.genv)
    if fnn >= FNMAX then
      R.fncache, fnn = {}, 0
    end
    fnn = fnn + 1
    R.fncache[f] = fn
  end
  return fn
end
function R.callfn(S, f, argv)
  if S.bash then return R.bx.callfn(S, f, argv) end
  S.depth = S.depth + 1
  local cc, cmax = vp.ccalls()
  if S.depth > 1000 or cc > cmax - 250 then
    S.depth = 0
    R.die(S, "function nesting too deep", 2)
  end
  local fn = R.fnload(f)
  local sp = S.pos
  S.pos = table.move(argv, 2, #argv, 1, {})
  S.frames[#S.frames + 1] = {}
  -- In sh a helper function can break or continue the caller's loop.
  -- Unwind its local frame and positional arguments before propagating it.
  local l = S.loops
  if S.dialect ~= "sh" then S.loops = 0 end
  local callerline, arg0 = S.line, S.arg0
  local ok, e = pcall(fn, S)
  S.line, S.arg0 = callerline, arg0
  local fr = table.remove(S.frames)
  for k, v in pairs(fr) do S.vars[k] = v or nil end
  S.pos = sp
  S.depth = S.depth - 1
  S.loops = l
  if not ok then
    if type(e) == "table" and e.k == "ret" then
      S.st = e.n
      return e.n
    end
    error(e, 0)
  end
  return S.st
end
R.need("shebang")
local shebang = R.shebang
-- (what the hooks see of a file, and hold: loaded when there are hooks)
function R.launchrecord(...) return R.need("launchrecord").record(...) end
function R.scriptrefused(...) return R.need("launchrecord").refused(...) end
-- a utility as a process of our own binary
-- tail: the strand's last command or an exec: a signal that kills it kills the strand (whose death is reported),
-- as for an external
-- fg: a foreground command of a prompt with job control: its own group and the terminal, and Ctrl-Z makes it a job, as
-- an external command's (R.fgwait)
-- whole: with its file in lib/cmd/, as it runs in a process of its own where strands are threads too
-- (S.luaproc: it is the utility written in Lua that shall run. Else, where strands are processes, it is the C one, also
-- when there is one in Lua under its name, which may be what asks for it)
function R.appletproc(S, argv, envx, rdl, tail, fg, whole)
  local c = vp.nounshare() and not fg and not whole and not S.luaproc
  S.luaproc = nil
  local av = {"dsh", c and "--applet-c" or "--applet", table.unpack(argv)}
  local ev = utilenv(S, argv[1], envx)
  local pid, e = vp.spawn("/proc/self/exe", av, ev, nil, fg and S.inter, true)
  if not pid then
    lfail(S, nil, e)
    return 126
  end
  if S.lsh then S.lsh.ran, S.lsh.util = true, pid end   -- (util: M.stage in lib/rt/sh.lua, after a hangup)
  if rdl and not rdl.done then
    rdl.done = true
    undoall(rdl.u, true)
    for k = #rdl.u, 1, -1 do rdl.u[k] = nil end
  end
  if fg then
    S.extat = vp.now()
    return R.fgwait(S, pid, argv, nil, rdl)
  end
  local st = R.waitfor(S, pid, S.bash
    and function(st, sg, co)
      if sg > 0 and st == 128 + sg and not tail then
        R.bx.sigreport(S, pid, sg, co, S.bashcmd or concat(argv, " "))
      end
    end)
  local sg = S.wsig
  if tail and sg and sg > 0 and st == 128 + sg then error({k = "sig", n = sg}, 0) end
  return st
end
-- run a resolved external/applet in this strand's fd table; wait
-- A command's redirections belong to the child, as after fork: once it is launched (it owns its copy of the descriptor
-- table when vp.applet/vp.spawn/R.strand return) the shell's own table is put back, so while it runs the shell holds
-- no saved copies (ls /proc/$BASHPID/fd >file lists what the shell has open)
-- launched(l, id): the child id waits (hold) until the shell's table is back, then runs (vp.go). The undo list is
-- emptied in place, so S.rdu (R.exitundo) holds nothing stale while the child runs
local function launched(l, id)
  if l and not l.done then
    l.done = true
    local m = vp.mask(1)
    local ok, e = pcall(undoall, l.u, true)
    vp.mask(m)
    for k = #l.u, 1, -1 do l.u[k] = nil end
    if id then vp.go(id) end
    if not ok then error(e, 0) end
  elseif id then
    vp.go(id)
  end
end
-- signals wait until the table is back
-- a held launch: no signal is taken between the launch and launched(), so the child is always let go
local function held(rdl, f)
  if not rdl or rdl.done then return f() end
  local m = vp.mask(1)
  local ok, a, b = pcall(f)
  if ok and a then pcall(launched, rdl, a) end
  vp.mask(m)
  if not ok then error(a, 0) end
  return a, b
end
-- is a the command this process was started as (rt/entry.lua)? Then nothing of the process is left to do after what it
-- starts, and it becomes that
function R.isown(a) return a == R.ownargv end
-- A job still collecting pipeline statuses uses the same fallback as a busy process. S.execreturns: the shell goes on when
-- this fails (B.exec), so the limits of ulimit must not stay on it: vp.execve tries the program in a child first
local function tryexec(S, path, argv, env, fd, inter, applet)
  if S.jobpipefail then return end
  local _, _, _, lost = vp.execve(path, argv, env, fd, inter, applet, S.execreturns)
  if lost and S.execreturns then say(S, "exec: it failed, and the limits of ulimit are now the shell's own") end
end
-- Give a shell reading the terminal the same process group and stop handling as an external command.
local function fgshell(S, av, envx, rdl, argv)
  local pid, e = vp.spawn("/proc/self/exe", av, shellenv(S, environ(S, envx), av[1]:match("[^/]*$"), true), nil, S.inter)
  if not pid then
    lfail(S, argv[1], e)
    return 126
  end
  launched(rdl)
  S.extat = vp.now()
  return R.fgwait(S, pid, argv, nil, rdl)
end
-- Leave diagnostics on the shell's stderr only for commands that
-- inherited it. In particular, keep a child's 2>/dev/null quiet.
local function shreport(S, rdl)
  if S.inter or S.lsh or S.quietsig or S.bgign then return end
  if rdl then
    for _, saved in ipairs(rdl.u) do
      if saved[1] == 2 then return end
    end
  end
  return true
end
-- Keep ordinary pipeline closes and interrupts quiet.
local function shsignal(S)
  return function(st, sg)
    if sg > 0 and st == 128 + sg and sg ~= 2 and sg ~= 13 and not R.timedout(S, sg) then
      vp.write(2, R.sigdesc(sg) .. "\n")
    end
  end
end
function R.launch(S, kind, impl, argv, envx, direct, rec)
  local last = S.last
  S.last = nil
  local rdl = S.rdnow
  S.rdnow = nil
  local lp = S.limitproc
  S.limitproc = nil
  -- (lp: the limits of ulimit, or "own" for one that always is a process of its own, R.ownproc)
  local apart = lp == "own" or R.utilname ~= argv[1] and (not R.inproc(argv[1]) or R.isoall or lp)
  apart = apart and not direct
  if kind == "applet" and (apart or vp.nounshare()) then
    return R.appletproc(S, argv, envx, rdl, S.bash and (last or S.execreal), nil, apart)
  end
  -- a utility in the foreground of a prompt with job control and terminal input: a child process
  -- as an external command is (a thread cannot be stopped: Ctrl-Z would do nothing while it runs)
  if kind == "applet" and not direct and not last and not S.execreal and R.utilname ~= argv[1] and S.prompt
        and vp.jobctl() and vp.isatty(0) then
    return R.appletproc(S, argv, envx, rdl, nil, true)
  end
  if kind == "applet" then
    local id, e = held(rdl, function()
      return vp.applet(argv[1], argv, utilenv(S, argv[1], envx), rdl ~= nil and not rdl.done, last and S.bash)
    end)
    if not id and vp.nounshare() then return R.appletproc(S, argv, envx, rdl) end
    if not id then
      if S.lsh then
        S.lsh.fail = tostring(e)
        return 126
      end
      R.die(S, argv[1] .. ": " .. tostring(e), 126)
    end
    if S.lsh then S.lsh.ran = true end
    launched(rdl, id)
    if last then vp.dropstd() end
    local st = R.waitfor(S, id, S.bash and not last
      and function(st, sg, co)
        if sg > 0 and st == 128 + sg then R.bx.sigreport(S, id, sg, co, S.bashcmd or concat(argv, " ")) end
      end)
    local sg = S.wsig
    if last and sg and sg > 0 and st == 128 + sg then error({k = "sig", n = sg}, 0) end
    -- as for a process killed (below)
    return st
  end
  -- GNU ls exits 2 for a missing operand
  if kind == "external" then
    local head
    if rec then
      if rec.type ~= "f" or not rec.x then
        rec.close()
        lfail(S, argv[1], "Permission denied")
        return 126
      end
    else
      local st0 = vp.stat(impl)
      if not st0 and S.bash then
        lfail(S, impl, "No such file or directory")
        return 127
      end
      local runnable = vp.access(impl, "x")
      if not runnable and st0 and #hooks == 0 then head = R.need("noexec").script(impl, st0) end
      if (st0 and st0.type ~= "f") or not (runnable or head) then
        local n = S.bash and impl or argv[1]
        if S.execreal and S.bash and impl:find("/", 1, true) then n = wholepath(S, impl) end
        lfail(S, n, (st0 and st0.type == "d") and "Is a directory" or "Permission denied")
        return 126
      end
    end
    local k, so, lead
    if rec and rec.unread then
      k = "elf"
    else
      k, so, lead = shebang(impl, head or rec and rec.head, S)
    end
    if head and k == "other" then
      local lookup = envx and envx.PATH and R.envstate(S, envx) or S
      local ip, av = R.need("noexec").interpreter(lookup, impl, argv, head)
      if not ip then
        lfail(S, argv[1], av)
        return 126
      end
      impl, argv = ip, av
    end
    local as_sh = k == "sh" and R.bashsh(S)
    -- A held script stays on the descriptor-backed path below.
    if not rec and (k == "sh" or k == "text" or k == "bash")
          and (S.execreal or last or S.prompt and vp.isatty(0) and vp.jobctl()) then
      local sn = (k == "bash" or k == "text" and S.bash) and "bash" or "sh"
      local av = {sn}
      if so then av[2] = so end
      local fg = not (S.execreal or last)
      if fg then
        if so == "-" or so == "--" then
          av[2] = nil
        elseif so and k == "bash" and R.bx.badshebang(so) then
          say(S, so .. ": shebang option not supported")
          return 2
        end
        if impl:match("^[-+]") then av[#av + 1] = "--" end
      end
      av[#av + 1] = impl
      table.move(argv, 2, #argv, #av + 1, av)
      if fg then return fgshell(S, av, envx, rdl, argv) end
      S.execreal = nil
      tryexec(S, "/proc/self/exe", av, shellenv(S, environ(S, envx), sn))
    end
    local N = (k == "sh" or k == "text" or k == "bash") and R.envstate(S, envx)
    if N and N.vars.DSH_UNTRUSTED and R.need("nestedshell").asks(N) then
      local id = held(rdl, function() return R.need("nestedshell").script(S, impl, argv, k, so, envx) end)
      if rec then rec.close() end
      if not id then return 126 end
      if S.lsh then S.lsh.ran = true end
      launched(rdl, id)
      return R.need("nestedshell").wait(S, id, argv, R.waitfor)
    end
    if as_sh or k == "bash" or (k == "text" and S.bash) then
      -- a bash script: a strand with a fresh bash state
      R.startvars(N, S.cwd)
      N.arg0 = impl
      N.pos = table.move(argv, 2, #argv, 1, {})
      N.argv0pos = table.move(argv, 2, #argv, 1, {})
      N.pid = S.pid
      N.file = impl
      N.as_sh = as_sh
      if as_sh or k == "bash" then N.sbopt = so end
      N.ppid = R.bx.bashpid(S)
      N.lead = lead
      if rec then
        local f = vp.reopen(rec.fd)
        rec.close()
        if not f then
          lfail(S, argv[1], "cannot open")
          return 126
        end
        N.scripttext = R.readfd(f)
      end
      local id = held(rdl, function()
        return R.strand(N, R.worker'local S=... R.bx.newpid(S,{[0]=S.lead or "bash",S.arg0,table.unpack(S.pos)}) S.lead=nil S.st=R.bx.runfile(S)', nil, nil, nil, rdl
          ~= nil)
      end)
      if S.lsh then S.lsh.ran = true end
      launched(rdl, id)
      return R.waitfor(S, id)
    end
    if k == "sh" or k == "text" then
      -- scripts run as a strand with a fresh state: no child
      R.shstart(N, (select(4, vp.self())))
      N.arg0 = impl
      N.pos = table.move(argv, 2, #argv, 1, {})
      N.pid = S.pid
      N.script = impl
      N.shopts = so
      N.lead = lead or "/bin/sh"
      if rec then
        local f = vp.reopen(rec.fd)
        rec.close()
        if not f then
          lfail(S, argv[1], "cannot open")
          return 126
        end
        N.scripttext = R.readfd(f)
      end
      local id = held(rdl, function()
        return R.strand(N, R.worker('local S=... S.pid=select(4,vp.self()) vp.setname(table.concat({S.lead,S.arg0,table.unpack(S.pos)}," ")) '
          .. 'S.lead=nil local t=S.scripttext or R.source(S,S.script) S.scripttext=nil '
          .. 'if not t then return R.die(S,S.script..": cannot open",126) end '
          .. 'if S.shopts then R.builtin.set(S,{"set",S.shopts}) end R.eval(S,t,"sh",S.script)', {
          "fe:sh"
        }), nil, nil, nil, rdl ~= nil)
      end)
      if S.lsh then S.lsh.ran = true end
      launched(rdl, id)
      return R.waitfor(S, id)
    end
    local xo = S.execopt
    local env = rec and rec.env or R.execenv(S, envx)
    S.execopt = nil
    if xo and xo.a0 then
      argv = table.move(argv, 2, #argv, 2, {xo.a0})
      -- exec -a NAME on this program by a path (dialectsh-sh): argv[0] no longer says which frontend, DSH_AS does
      if R.isself(impl) then env[#env + 1] = "DSH_AS=" .. impl:match("[^/]*$") end
    end
    local wasexec = S.execreal
    local why = rec and R.scriptrefused(impl, rec)
    if why then
      rec.close()
      lfail(S, argv[1], why)
      return 126
    end
    if last and not S.execreal and not xo then
      -- the last thing a job process does: become the command (busy elsewhere: no-op)
      if rec then
        tryexec(S, rec.ipath or impl, rec.iargv and rec.iargv(argv) or argv, env, rec.ifd or rec.fd)
      else
        tryexec(S, impl, argv, env)
      end
    end
    if S.execreal then
      -- the main shell becomes the command; returns only when it cannot
      S.execreal = nil
      if rec then
        tryexec(S, rec.ipath or impl, rec.iargv and rec.iargv(argv) or argv, env, rec.ifd or rec.fd)
      else
        tryexec(S, impl, argv, env)
      end
    end
    if S.lsh and S.traps[2] ~= "" then vp.trapmask(2, true, false) end
    -- bash's monitor mode without a prompt: a foreground command has its own group too, and its stop makes it a job
    local mpg = S.bash and S.opts.monitor and not S.prompt and not last and not S.injob or nil
    local pid, e, no
    if rec then
      pid, e, no = vp.spawn(
        rec.ipath or impl,
        rec.iargv and rec.iargv(argv) or argv,
        env,
        rec.ifd or rec.fd,
        S.inter,
        nil,
        mpg
      )
      rec.close()
    else
      pid, e, no = vp.spawn(impl, argv, env, nil, S.inter, nil, mpg)
    end
    if not pid then S.execmiss = true end -- (exec goes on after it in an interactive shell and under execfail)
    -- (bash: a script whose interpreter is missing is named with it, as the child that tried says it: no line)
    if not pid and no == 2 and S.bash and not S.lsh then
      local h = R.bx.headline(impl)
      local ip = h and h:match("^#![ \t]*([^ \t\n]+)")
      if ip then
        local n = S.arg0 or "bash"
        if S.inter then
          n = n:match("[^/]*$")
        elseif S.srcfile and S.srcfile ~= "main" then
          n = S.srcfile
        end
        vp.write(2, n .. ": " .. argv[1] .. ": " .. ip .. ": bad interpreter: " .. e .. "\n")
        return 126
      end
    end
    -- (sh: the same cause named; found but not runnable is 126, POSIX and bash)
    if not pid and no == 2 and not S.bash and not S.lsh and vp.stat(impl) then
      local h = R.bx.headline(impl)
      local ip = h and h:match("^#![ \t]*([^ \t\n]+)")
      if ip then
        lfail(S, argv[1], ip .. ": bad interpreter: " .. e)
        return 126
      end
    end
    if not pid then
      lfail(S, argv[1], e)
      return no == 2 and 127 or 126
    end
    if S.lsh then S.lsh.ran = true end
    local report = S.dialect == "sh" and not (last or wasexec) and shreport(S, rdl)
    launched(rdl)
    if S.lsh then
      S.lsh.at = vp.now()
      if S.traps[2] ~= "" and vp.pending(2) ~= 0 then vp.kill(pid, 2) end
      S.lsh.pid = pid
    end
    if last then vp.dropstd() end
    S.extat = vp.now()
    if S.prompt and vp.jobctl() then return R.fgwait(S, pid, argv, nil, rdl) end
    -- killed: the last command of a subshell (or a relayed exec) takes the (sub)shell with it, as bash's exec'd
    -- process would; any other is reported by bash (non-interactive)
    local st, e = R.waitfor(S, pid, S.bash
      and function(st, sg, co)
        if not (sg > 0 and st == 128 + sg and (last or wasexec)) then
          R.bx.sigreport(S, pid, sg, co, S.bashcmd or concat(argv, " "))
        end
      end or report and shsignal(S))
    local sg = S.wsig
    if S.wstop then
      S.wstop = nil
      if mpg then
        R.addjob(S, {id = pid, pg = true, text = S.bashcmd or concat(argv, " ")})
        return st, e
      end
    end
    if sg and sg > 0 and st == 128 + sg and (last or wasexec) then error({k = "sig", n = sg}, 0) end
    return st, e
  end
end
-- the command that Ctrl-Z stopped is a job, and the prompt says so (bash: in the form of its jobs list, the current one)
function R.stoppedjob(S, job)
  if job.n then
    R.curjobs(S, S.jobs)
  else
    R.addjob(S, job)
  end
  vp.write(2, "\n[" .. job.n .. (S.bash and "]+  " .. string.format("%-27s", "Stopped") or "] stopped  ") .. (job.text or "") .. "\n")
end
-- the prompt waits for a command that has the terminal; a stopped one becomes a job
function R.fgwait(S, pid, argv, job, rdl)
  local ok, st = pcall(R.waitfor, S, pid)
  local stopped = S.wstop
  S.wstop = nil
  vp.termfg(pid)
  -- (the terminal is the shell's again: the traps that came meanwhile run now, with the command's status)
  if ok and S.trapq and not S.trapdefer then
    local o = S.st
    S.st = st
    R.runtraps(S)
    S.st = o
  end
  -- (a job that died of Ctrl-C was reaped before the error: it leaves the table as one that ended does)
  if not ok then
    if job and not stopped and type(st) == "table" and st.k == "sig" then
      job.told = true
      R.dropjob(S, job)
    end
    error(st, 0)
  end
  if not stopped then
    if job then
      job.st = st
      job.told = true
      R.dropjob(S, job)
    end
    return st
  end
  job = job or {id = pid, text = rdl and rdl.jobtext or argv.jobtext or concat(argv, " "), fg = true}
  local u = R.apart
  if u and not job.n then
    -- (what a utility in a strand of its own started: the shell's job, once that strand is done, rt/apart.lua)
    u.stopped = u.stopped or {}
    u.stopped[#u.stopped + 1] = job
  else
    R.stoppedjob(S, job)
  end
  return 148
end
-- force: {kind, impl}: what runs was chosen already (a utility that hands over to an applet or the system's program,
-- `builtin NAME`); it is authorized as what it is, with the held record of a file, like any other command
-- (forced: not traced again; the command that chose it was)
-- SHLVL as bash passes it to a command it execs in its own place (exported only)
-- SHLVL moved by d as bash does: a decimal number (else 0) taken as a C int, negative as 0; 1000 or more is too
-- high, and 1 (warn: how that is told)
function R.shlvl(v, d, warn)
  local n = type(v) == "string" and v:match("^%s*[-+]?%d+%s*$") and math.tointeger(tonumber(v)) or 0
  n = (n + d) & 0xffffffff
  if n >= 0x80000000 then n = n - 0x100000000 end
  if n < 0 then n = 0 end
  if n >= 1000 then
    if warn then warn("warning: shell level (" .. n .. ") too high, resetting to 1") end
    n = 1
  end
  return tostring(n)
end
function R.shlvlexec(S)
  local v = S.vars.SHLVL
  if v and v.x then return R.shlvl(v.v, -1, function(m) say(S, m) end) end
end
-- Keep insertion flags on the argument list they describe. A policy rewrite supplies a fresh list.
function R.subargv(a, i)
  local cmd = table.move(a, i, #a, 1, {})
  if a.ins then cmd.ins = table.move(a.ins, i, #a, 1, {}) end
  return cmd
end
local function shtrace(S, argv)
  local o = {}
  for i = 1, #argv do
    local w = argv[i]
    o[i] = w:match("^[%w%%+,%-%./:=@_]+$") and w or R.bx.quote(w)
  end
  local ps = R.get(S, "PS4") or "+ "
  if ps:find("[$`]") then
    S.opts.xtrace = nil
    local ok, f = pcall(R.word, S, ps)
    S.opts.xtrace = true
    if ok then ps = f else R.nomem(f) end
  end
  vp.write(2, ps .. concat(o, " ") .. "\n")
end
-- f(S, ...) runs a utility or a program for the shell. The trap of a signal that comes meanwhile waits for the end of
-- the whole command, as in bash: for the utilities that run others or themselves again (grep, env, xargs), for the
-- `command` before it, and until its redirections are undone, or the trap would write into the command's file. Whoever
-- ran the simple command takes the trap then (simpledone). What a function or eval runs are commands of their own
local function whole(S, f, ...)
  local td = S.trapdefer
  S.trapdefer = true
  local ok, st, e = pcall(f, S, ...)
  S.trapdefer = td
  return ok, st, e
end
-- Keep error handling and caller state identical for direct and resolved calls.
local function invoke(S, argv, kind, impl, nofunc, last, rdl)
  local name = argv[1]
  if last and kind == "lua" and S.bash then vp.setname(concat(argv, " ")) end
  -- the strand's last command: bash would have exec'd it (ps shows it so)
  local ox, ol = S.asexec, S.aslast
  S.asexec = last and kind == "lua" and S.bash or nil
  -- (and its children see the strand's parent as theirs)
  S.aslast = last and kind == "lua" or nil
  -- _ for a utility of ours (bash): its path; one started by another utility of ours keeps that one's (as it would
  -- inherit it from a separate utility's environment); exec passes the inherited one while no command has completed
  -- (R.launch)
  local ocp = S.cmdpath
  if kind == "lua" and S.bash then
    if S.execreal then
      S.cmdpath = S.inhunder
    else
      S.cmdpath = S.cmdpath or R.which(S, argv[1]) or argv[1]
    end
  elseif kind == "function" then
    S.cmdpath = nil
  end
  -- (exec, and this process could not become the utility: the exec is the utility's, not that of a command it starts)
  local became = kind == "lua" and S.execreal
  if became then S.execreal, S.execopt = nil, nil end
  local oiu = S.inutil
  if kind == "lua" and S.bash then S.inutil = true end
  -- A utility such as grep can dispatch the same arguments again. Keep the job text with them.
  if kind == "lua" and rdl and rdl.jobtext then argv.jobtext = rdl.jobtext end
  if last and S.sub and S.bash and name == "command" and kind == "builtin" then argv.jobtail = true end
  local wb = S.bash and (kind == "builtin" or kind == "special")
  if wb then
    S.wfail = nil
    S.pfatal = nil
  end
  local ws = not S.bash and S.dialect == "sh" and kind == "builtin"
  if ws then S.wfail = nil end
  local ob, obk = S.bltn, S.bltnk
  -- (the builtin running: an assignment it makes reports under its name; a crash names it too, core/vp_crash.c)
  S.bltn = kind ~= "function" and name or nil
  S.bltnk = kind == "lua" and "u" or "b"
  vp.crashtag(S.bltn, S.bltnk)
  local ok, r
  if kind == "function" then
    ok, r = pcall(R.callfn, S, impl, argv)
  elseif kind == "lua" then
    if next(S.traps) and R.need("apart").needed(S, name, argv) then
      ok, r = whole(S, R.need("apart").run, name, argv)
    else
      ok, r = R.inown(S, whole, impl, argv)
    end
  else
    ok, r = pcall(impl, S, argv)
  end
  S.bltn, S.bltnk = ob, obk
  vp.crashtag(ob, obk)
  -- (a command it could not start is its own failure: the exec has worked)
  if became then S.execmiss = nil end
  S.asexec = ox
  S.aslast = ol
  S.cmdpath = ocp
  S.inutil = oiu
  if wb and S.wfail then
    local w = S.wfail
    S.wfail = nil
    if ok then r = R.bx.wfail(S, name, w[1], w[2]) end
  end
  if ws and S.wfail then
    if ok then
      r = R.shwfail(S, name)
    else
      S.wfail = nil
    end
  end
  -- (bash: an assignment a builtin makes to a readonly variable, or with a bad subscript, fails that builtin; the
  -- line goes on)
  if wb and not ok and type(r) == "table" and r.k == "abort" and (r.ro or r.badix or r.badnm) and R.bx.ROSOFT[name] then
    ok, r = true, 1
    if R.bx.PSPECIAL[name] then S.pfatal = S.pfatal or 1 end
  end
  if wb and S.pfatal then
    local pfl = S.pfatal
    S.pfatal = nil
    if ok and S.opts.posix and not S.inter and R.bx.PSPECIAL[name] and not nofunc
          and (pfl == 2 or (S.noerr or 0) == 0) and not (pfl ~= 2 and S.bash and S.traps.ERR and S.traps.ERR ~= "") then
      error({k = "exit", n = r or 1, err = true}, 0)
    end
  end
  if kind == "lua" and ok then
    -- (in the order of R.waitfor: a job that ends between the two is noticed)
    R.bgtake(S)
    R.chld(S)
    R.chldpoll(S)
  end
  return ok, r
end
R.invoke = invoke -- (the bash short cut in rt/bash_simple.lua)

-- Install temporary bindings and apply the builtin's persistence rules on return.
local function assigned(S, argv, assigns, kind, impl, nofunc, last, rdl)
  local name = argv[1]
  local sv = {}
  local lay = S.bash and {sv = sv, fn = kind == "function", depth = S.depth, cmd = name} or nil
  for i = 1, #assigns do
    local n = assigns[i][1]
    if sv[n] == nil then
      local o = S.vars[n]
      sv[n] = o or false
      if o and o.ro then R.die(S, n .. ": is read only", 2) end
    end
    S.vars[n] = {v = assigns[i][2], x = true, tmp = lay}
  end
  -- (posix mode follows POSIXLY_CORRECT, also one for the command only, bash)
  if S.bash and sv.POSIXLY_CORRECT ~= nil then
    lay.aliases = S.shopt.expand_aliases
    R.bx.posixsync(S)
  end
  local ok, r = invoke(S, argv, kind, impl, nofunc, last, rdl)
  -- (bash: export and readonly of a name assigned before them make it stay, x=v export x)
  -- (through builtin and command too: builtin export x)
  -- (declare and typeset too when they give an attribute; export -n only a name it assigns; export -f none)
  local en, ei = name, 2
  while S.bash and (en == "builtin" or en == "command") and argv[ei] do
    if en == "command" and (argv[ei] == "-p" or argv[ei] == "--") then
      ei = ei + 1
    elseif argv[ei]:find("^%-") then
      break
    else
      en = argv[ei]
      ei = ei + 1
    end
  end
  if ok and S.bash and (en == "export" or en == "readonly" or en == "declare" or en == "typeset") then
    local fl = ""
    for i = ei, #argv do
      if argv[i] == "--" then break end
      if argv[i]:find("^%-.") then fl = fl .. argv[i]:sub(2) end
    end
    local attr = (en ~= "declare" and en ~= "typeset") or fl:find("[^pfFgI]")
    local only = en == "export" and fl:find("n")
    if attr and not fl:find("[fF]") then
      for i = ei, #argv do
        local nm = not argv[i]:find("^[-+]") and argv[i]:match("^([%a_][%w_]*)")
        if nm and sv[nm] ~= nil and (not only or argv[i]:find("=")) then sv[nm] = nil end
      end
    end
  end
  -- (posix mode on since, bash keeps a special builtin's assignments as posix mode does)
  if S.bash and S.opts.posix and R.bx.PSPECIAL[name] then sv = nil end
  -- (bash: what printf -v, getopts and let assign to a variable given for the command only goes on to the variable
  -- itself, through its attributes: x=1 printf -v x 2 leaves x=2)
  local prop
  if sv and ok and S.bash
        and (en == "printf" or en == "getopts" or en == "let" or en == "cd" or en == "pushd" or en == "popd") then
    for k in pairs(sv) do
      local c = S.vars[k]
      if c and c.tw and c.v ~= nil and not c.a and not c.A then
        prop = prop or {}
        prop[k] = c.v
      end
    end
  end
  if sv then
    for k, v in pairs(sv) do S.vars[k] = v or nil end
    if S.bash and sv.POSIXLY_CORRECT ~= nil then
      R.bx.posixsync(S)
      S.shopt.expand_aliases = lay.aliases
    end
  end
  if prop then
    for k, v in pairs(prop) do R.bx.assign(S, k, nil, false, v) end
  end
  if not ok then error(r, 0) end
  return r or 0
end

function R.exec(S, argv, assigns, nofunc, force, lookup)
  lookup = lookup or S
  local name = argv[1]
  local direct = R.direct
  -- direct: this process is that utility
  R.direct = nil
  local one = S.oneshot
  -- bash: the last command, which bash execs without a fork (fe_bash)
  S.oneshot = nil
  local rdl = S.rdl
  -- redirections R.simple made for this command: undone once its child is launched
  S.rdl = nil
  local xd = S.xtdone
  S.xtdone = nil
  if S.stagefn then R.bx.stagebump(S) end
  if force or xd then
  elseif S.opts.xtrace and S.bash then
    R.bx.xtcmd(S, argv, assigns)
  elseif S.opts.xtrace then
    shtrace(S, argv)
  end
  if S.restricted then
    if name:find("/", 1, true) then
      lfail(S, name, "restricted: cannot specify `/' in command names")
      return 1
    end
    if name == "cd" or name == "exec" or name == "pushd" or name == "popd"
        or (name == "." or name == "source") and argv[2] and argv[2]:find("/", 1, true) then
      lfail(S, name, "restricted")
      return 1
    end
  end
  -- bash: an assignment before a command to a name reference is one to the variable it names
  if S.bash and assigns then
    local c
    for i = 1, #assigns do
      local x = S.vars[assigns[i][1]]
      if x and x.n then
        local d, dix = R.bx.deref(S, assigns[i][1])
        if d and d ~= "\0" and not dix then
          c = c or table.move(assigns, 1, #assigns, 1, {})
          c[i] = {d, assigns[i][2]}
        end
      end
    end
    assigns = c or assigns
  end
  -- bash: an assignment to a readonly variable before a command is reported and dropped (the command runs, the
  -- variable keeps its value, in its environment too); in posix mode the shell exits
  if S.bash and assigns then
    local keep
    for i = 1, #assigns do
      if R.bx.isro(S, assigns[i][1]) then
        say(S, assigns[i][1] .. ": readonly variable")
        keep = keep or table.move(assigns, 1, i - 1, 1, {})
      elseif keep then
        keep[#keep + 1] = assigns[i]
      end
    end
    if keep then
      if S.opts.errexit then error({k = "exit", n = 1, err = true}, 0) end
      if S.opts.posix then
        if R.bx.PSPECIAL[argv[1]] and not S.inter then error({k = "exit", n = 1, err = true}, 0) end
        error({k = "abort", n = 1, soft = true}, 0)
      end
      assigns = #keep > 0 and keep or nil
    end
  end
  -- (bash: PATH assigned for the command empties the hash table, as any assignment to it does)
  local pp
  if assigns then
    for i = 1, #assigns do
      if assigns[i][1] == "PATH" then
        if pp == nil then pp = S.vars.PATH or false end
        S.vars.PATH = {v = assigns[i][2], x = true}
        if S.bash then S.hashed = nil end
      end
    end
  end
  local kind, impl, rec, eenv, level, fgreader, ownproc, lua
  local argv0 = argv
  -- fb: for the event; handed: the host's program of a bundled utility's name runs in its place
  local fb, handed, termshell
  local last, mainc, job
  local em, emwhy
  if #hooks > 0 then em, emwhy = R.eventmode("exec") end
  for try = 1, 5 do
    name = argv[1]
    fb = force and argv == argv0 and force.fallback or nil
    handed = fb or force and argv == argv0 and force.handed
    if force and argv == argv0 then
      kind, impl = force[1], force[2]
    else
      local fc
      -- In native zsh exec may call a function or builtin. Its body runs normally
      -- before exec exits the shell, so nested commands must not replace the process.
      if S.zsh and S.execreal and nofunc == "exec" and not R.bx.Z.opt(S, "posixbuiltins") then
        nofunc = nil
      end
      kind, impl, fc = R.resolve(lookup, name, nofunc, assigns)
      if S.zsh and S.execreal and (kind == "function" or kind == "builtin" or kind == "special") then
        S.execreal, S.execopt = nil, nil
      end
      -- Ordinary bash calls need neither launch preparation nor command rewriting.
      -- Keep the shared invocation below for temporary variables, errors and trap handling.
      if (kind == "builtin" or kind == "function" or kind == "special") and #hooks == 0
            and S.bash and not S.opts.posix and pp == nil and not S.lsh and not one and not S.tail then
        goto invoke
      end
      if fc then fb, handed = #hooks > 0 or nil, true end
      -- (bash: a utility of ours compares bytes; under another collation the host's runs, which the gate refuses)
      if fc == "collate" and R.nohost(S, name, argv, "collation", assigns) then
        if pp ~= nil then S.vars.PATH = pp or nil end
        return 2
      end
    end
    -- force[3]: the file found for it (command -p). A command a utility starts is not the shell's to remember
    if S.bash and pp == nil and nofunc ~= "util" and not (S.vars.PATH and S.vars.PATH.tmp)
          and (kind == "external" or kind == "lua" or kind == "applet") and try == 1 then
      R.bx.hashuse(S, name, kind == "external" and impl or force and force[3] or nil)
    end
    -- a call ours does not support goes to another program of that name (force.check: one chosen already, as by
    -- command -p or a link to this program, is checked too); with none, ours refuses rather than differ quietly
    if not (force and argv == argv0 and not force.check)
          and (kind == "applet" or (kind == "lua" and rawget(R.accepts, name)))
          and not (kind == "applet" and name == "toybox" and argv[2] and vp.tbopts(argv[2]))
          and not (R.helpcall(argv) and vp.isapplet(name) or kind == "lua" and R.helpcall(argv))
          and not R.accepts[name](argv, assigns) then
      local p = force and argv == argv0 and force[3]
      if p and R.isself(p) then p = nil end
      p = p or R.which(lookup, name, true)
      if p and R.nohost(S, name, argv, nil, assigns) then
        if pp ~= nil then S.vars.PATH = pp or nil end
        return 2
      end
      if p then
        kind, impl, fb, handed = "external", p, true, true
      elseif kind == "applet" and R.ownok[name] and R.ownok[name](argv, assigns) then
        -- (another program is preferred for this call, but with none ours runs it: sort -S)
      elseif kind == "applet" then
        if pp ~= nil then S.vars.PATH = pp or nil end
        vp.write(2, R.need("hints_util").call(S, name, argv, R.need("fallback").why(name, argv, assigns), "none"))
        return 2
      end
    end
    -- Each rewrite has its own command environment. The hook and launch share its overrides.
    eenv, level = nil, nil
    fgreader = kind == "lua" and S.prompt and ttyreader[name] and DSH_CHILD and not direct and not S.sub
      and not S.execreal and vp.isatty(0) and vp.jobctl() and ttyreader[name](argv)
    -- A shell started with flags alone needs the terminal startup path. Keep -c and script operands on strands.
    termshell = kind == "lua" and (name == "sh" or name == "bash") and S.prompt and not S.sub and not direct
      and not S.execreal and vp.isatty(0) and vp.isatty(name == "bash" and 2 or 1) and vp.jobctl()
    if termshell then
      local i = 2
      while argv[i] do
        local x = argv[i]
        if x == "--" or x == "-" then
          termshell = not argv[i + 1]
          break
        end
        if not x:match("^[-+]") or x:match("^[-+][^-]*c") then
          termshell = false
          break
        end
        if x == "--rcfile" or x == "--init-file" or x:match("^[-+][^-]*[oO]") then i = i + 1 end
        i = i + 1
      end
    end
    -- (what a utility does to its whole process, as nohup's ignored HUP, needs one: R.ownproc)
    ownproc = (kind == "lua" or kind == "applet") and R.ownproc[name] and DSH_CHILD and not direct
      and R.ownproc[name](S, assigns)
    local child = kind == "external" or kind == "applet"
      or kind == "lua" and (fgreader or termshell or R.isoall or ownproc or vp.limited())
    if assigns and (#hooks > 0 or child) then
      eenv = {}
      for i = 1, #assigns do eenv[assigns[i][1]] = assigns[i][2] end
    end
    if S.bash and (kind == "external" or kind == "lua" or kind == "applet") then
      -- Bash lowers SHLVL for exec outside parentheses and for a final command it can exec in place.
      if S.execreal and not S.inparen or not S.execreal and one and not (S.trapq or R.trapset(S) or R.jobrunning(S)) then
        level = R.shlvlexec(S)
      end
      if child or #hooks > 0 then
        eenv = eenv or {}
        if level then eenv.SHLVL = level end
        -- A utility's children inherit its path. Explicit exec keeps only an inherited underscore.
        if not S.execreal and not S.nounder then
          eenv._ = S.cmdpath or kind == "external" and impl or R.which(S, name) or name
        elseif S.inhunder and not eenv._ then
          eenv._ = S.inhunder
        end
      end
    end
    if handed and vp.untrusted() then eenv = R.need("hostenv")(S, eenv) end
    -- rules match ev.name (what runs, without directory), ev.real (the file) and ev.interp, never only argv[1]
    if #hooks == 0 or em == "allow" then break end
    if em == "deny" then
      if pp ~= nil then S.vars.PATH = pp or nil end
      lfail(S, name, emwhy)
      return 126
    end
    -- (the hook saw this utility where this process was started; one chosen here instead of it is asked about)
    if force and force.asked and argv == argv0 and kind == force[1] then break end
    rec = kind == "external" and R.launchrecord(impl, S) or nil
    local d = hook(
      S,
      {
        kind = "exec", argv = argv, cmd = kind, path = kind == "external" and impl or nil, real = rec and rec.real,
        interp = rec and rec.interp, fallback = fb, ins = argv.ins
      },
      eenv,
      nil,
      rec
    )
    if not d and kind == "external" and not (rec and not rec.bad) then
      d = {deny = true, why = rec and rec.bad or "the file cannot be held"}
      if not vp.stat(impl) then
        d = {status = 127}
        lfail(S, name, "not found")
      end
    end
    if d then
      if rec then rec.close() end
      rec = nil
    end
    if not d then break end
    if d.deny or d.status then
      if pp ~= nil then S.vars.PATH = pp or nil end
      if d.status and not d.deny then return d.status end
      lfail(S, name, "denied by policy" .. (d.why and (": " .. d.why) or ""))
      return 126
    end
    if try == 5 then
      if pp ~= nil then S.vars.PATH = pp or nil end
      lfail(S, name, "denied by policy: rewritten too often")
      return 126
    end
    local own = R.isown(argv)
    argv = table.move(d.argv, 1, #d.argv, 1, {})
    if own then R.ownargv = argv end
  end
  -- what a hook writes is resolved and shown again
  if pp ~= nil then S.vars.PATH = pp or nil end
  -- the toybox multiplexer runs toybox's NAME: it is run as that applet, asked again under NAME, so a rule on rm
  -- holds for toybox rm (also for a link named toybox to this program, which runs this as its command); its options
  -- are that applet's, checked by it (toybox's own are not asked about above)
  if kind == "applet" and name == "toybox" and argv[2] and vp.tbopts(argv[2]) then
    return R.exec(S, R.subargv(argv, 2), assigns, nofunc, {"applet"})
  end
  -- Restore the prompt's descriptors before reporting a stopped terminal reader.
  if termshell then
    S.tail = nil
    return fgshell(S, argv, eenv, rdl, argv)
  end
  if fgreader then
    S.tail = nil
    return R.appletproc(S, argv, eenv, rdl, nil, true)
  end
  -- Child mode covers Lua utilities. Shell evaluators stay in process.
  lua = kind == "lua"
  if lua and R.isoall and not direct and name ~= "sh" and name ~= "bash" then kind = "applet" end
  -- limits set by ulimit apply to processes: a utility of ours runs as one then (our shells stay strands; their
  -- children get the limits)
  if (kind == "lua" or kind == "applet") and not direct and name ~= "sh" and name ~= "bash"
        and (ownproc or vp.limited()) then
    kind = "applet"
    S.limitproc = ownproc and "own" or true
  end
  S.luaproc = lua and kind == "applet" or nil
  -- a pipeline stage's command that runs here, in place: the strand slot and charge kept for a launch go
  if S.lsh and kind ~= "applet" and kind ~= "external" then
    vp.unreserve()
    S.lsh.ran = true
  end
  if not kind then
    S.execmiss = true
    if impl then
      lfail(S, name, impl)
      return 126
    end
    if S.execreal and S.bash and name:find("/", 1, true) then
      local p = wholepath(S, name)
      local _, e, no = vp.stat(name)
      say(S, p .. ": " .. (e or "No such file or directory"))
      return (no and no ~= 2) and 126 or 127
    end
    if S.execreal and S.bash then
      say(S, "exec: " .. name .. ": not found")
      S.execmiss = "nf"
      return 127
    end
    if S.bash and name:find("/", 1, true) then
      local _, e, no = vp.stat(name)
      lfail(S, name, e or "No such file or directory")
      return (no and no ~= 2) and 126 or 127
    end
    -- a path: why it is not there
    if S.bash and R.get(S, "PATH") == nil then
      local st, e, no = vp.stat("./" .. name)
      if st then
        lfail(S, name, st.type == "d" and "Is a directory" or "Permission denied")
        return 126
      end
      lfail(S, name, e or "No such file or directory")
      return (no and no ~= 2) and 126 or 127
    end
    -- (bash without PATH: the name is a file here)
    -- bash: command_not_found_handle, when defined, runs in a subshell with the command and its arguments; its status
    -- is the command's
    -- (zsh names it command_not_found_handler)
    local cnf = S.zsh and "command_not_found_handler" or "command_not_found_handle"
    if S.bash and not S.execreal and S.funcs[cnf] then
      -- (a strand body takes no upvalues: a worker, the arguments in the state it copies)
      -- (called through R.exec: the policy is asked for the handler as for any function)
      S.cnfargs = {cnf, table.unpack(argv)}
      -- (it runs where the command would have: BASH_SUBSHELL as here, the command's assignments its exported variables,
      -- bash)
      S.cnfas = {sd = S.subdepth or 0, as = assigns}
      local ok, st = pcall(
        R.bx.subshell,
        S,
        R.worker(
          "local S=... local a,c=S.cnfargs,S.cnfas S.cnfargs=nil S.cnfas=nil S.subdepth=c.sd for _,p in ipairs(c.as or {}) do S.vars[p[1]]={v=p[2],x=true} end S.st=R.exec(S,a)"
        )
      )
      S.cnfargs = nil
      S.cnfas = nil
      if not ok then error(st, 0) end
      return st
    end
    lfail(S, name, "not found")
    return 127
  end
  if level then
    local a = {}
    if assigns then table.move(assigns, 1, #assigns, 1, a) end
    a[#a + 1] = {"SHLVL", level}
    assigns = a
  end
  if one and kind == "builtin" and name == "command" then S.oneshot = true end
  -- `command env` last: env is it
  last = S.tail
  S.tail = nil
  -- bash -c: the last command of the string, a simple one without redirections, becomes the shell (exec) when no
  -- trap is set and no job is running
  -- Keep the session and its stderr until the dispatch counts have been printed.
  mainc = last and one and S.bash and not S.sub and S.cname and not S.inter
    and not (S.trapq or R.trapset(S) or S.inlast or os.getenv("DSH_STATS"))
  if mainc then
    for _, j in ipairs(S.jobs or {}) do
      if not j.st then
        mainc = false
        break
      end
    end
  end
  -- A simple asynchronous external replaces its job process even under errtrace.
  job = S.simplejob and kind == "external"
  if last or S.execreal or S.becomes then R.becomes(S, lua and "lua" or kind, name, job) end
  if last and not mainc and (not S.sub or S.trapq or R.trapset(S, job) or S.inlast) then last = nil end
  -- inlast: a lastpipe stage run by this shell, which goes on
  -- bash: our bash as the last command of a process (a job's, or the -c string's) is that process, as bash execs
  -- it: a signal sent to it reaches the nested shell and its traps. A real execve; in a strand it stays a fresh state
  if (last or mainc) and S.bash and kind == "lua" and name == "bash" and not S.execreal then
    local _, pid, _, shown = vp.self()
    if shown == pid then S.execreal = true end
  end
  if S.execreal and kind == "lua" and (name == "sh" or name == "bash") then
    -- our own shell: this process becomes a fresh one
    S.execreal = nil
    -- argv[0] is what exec -a / -l asked for; which of our shells it is goes in DSH_AS (scripts cannot set DSH_*)
    local ex
    if assigns then
      ex = {}
      for i = 1, #assigns do ex[assigns[i][1]] = assigns[i][2] end
    end
    local xo = S.execopt
    local env = R.execenv(S, ex)
    shellenv(S, env, name)
    tryexec(S, "/proc/self/exe", table.move(argv, 2, #argv, 2, {xo and xo.a0 or name}), env)
  end
  -- the ps front (for strands) as the last command or exec: no strand is left to show, so the system's ps it stands
  -- for is what the shell becomes (busy: no-op, run here). Under the gate (DSH_NOFALLBACK) ours answers unless the
  -- allowlist names "ps (exec)"
  if (mainc or S.execreal) and (kind == "lua" or kind == "applet") and name == "ps" and #hooks == 0 then
    local p = R.which(S, "ps")
    if p
          and (not (fbenv("DSH_NOFALLBACK") or fbenv("DSH_FALLBACK_LOG"))
            or R.need("fallback").allows("ps", "(exec)", argv)) then
      local ex = {}
      for i = 1, #(assigns or {}) do ex[assigns[i][1]] = assigns[i][2] end
      if S.bash and not S.execreal then ex._ = p end
      if vp.untrusted() then ex = R.need("hostenv")(S, ex) end
      tryexec(S, p, argv, environ(S, ex))
    end
  end
  -- (not a dsh sh { } block: that shell is part of the script and keeps its $$ and $PPID)
  -- exec of a utility of ours: this process becomes it, as for an external: with the shell go its traps and its variables,
  -- and what the utility starts (xargs, time, sdiff's editor) is its child (busy: it runs here, or as a child, below)
  -- (nor a shell in a stage of the dsh library's commands, S.lsh: ending the stage ends what its shell has started,
  -- which a signal to a program of its own would not; and make learns from it which signal ended a line, S.mkjob)
  if last and not S.execreal and not S.shblock and (DSH_CHILD or mainc)
          and not (S.lsh and (name == "sh" or name == "bash"))
          and (kind == "applet" or kind == "lua" and R.luacmd[name] and (name ~= "ps" or impl == R.luacmd.ps))
        or S.execreal and (kind == "applet" or kind == "lua" and R.luacmd[name]) and not S.shblock then
    -- the last thing a job process does is a utility or a shell of ours: become it, by name (ps and /proc show
    -- `sleep 3`, as for bash's exec'd child; a shell gets its own signals and traps); a utility is authorized
    -- already. Busy (a thread, or other strands live): no-op, run it here
    local ex = {}
    for i = 1, #(assigns or {}) do ex[assigns[i][1]] = assigns[i][2] end
    if S.bash and S.execreal then
      ex._ = S.inhunder
    elseif S.bash then
      ex._ = S.cmdpath or R.which(S, name) or name
    end
    local env = utilenv(S, name, ex)
    local shell = name == "sh" or name == "bash"
    if shell then shellenv(S, env, name) end
    tryexec(S, "/proc/self/exe", table.move(argv, 2, #argv, 2, {name}), env, nil, nil, not shell)
  end
  -- In sh a prefix on local assigns in the current scope before the
  -- declaration saves it. A temporary binding here would restore the
  -- outer value inside the function and the prefix on return.
  if assigns and name == "local" and kind == "builtin" and S.dialect == "sh" and #S.frames > 0 then
    R.setall(S, assigns)
    assigns = nil
  end
  -- a special builtin's assignments stay (POSIX); bash's are exported then, and outside posix mode they last only
  -- for the command, as a builtin's do (`x=1 exec env` passes x)
  if (kind == "special" or kind == "builtin" and S.bash and (R.special[name] or name == "source"))
        and not (S.bash and not S.opts.posix) then
    if assigns then
      local export = S.bash or S.dialect == "sh" and name == "exec" and #argv > (argv[2] == "--" and 2 or 1)
      for i = 1, #assigns do
        local n = assigns[i][1]
        R.set(S, n, assigns[i][2])
        if S.bash and S.vars[n] then
          local layer = S.vars[n].tmp
          if layer and layer.fn then
            layer.sv[n] = nil
            S.vars[n].tmp = nil
          end
        end
        if export and S.vars[n] then S.vars[n].x = true end
      end
    end
    if not S.bash then
      S.wfail = nil
      local r = impl(S, argv) or 0
      if S.wfail then r = R.shwfail(S, name) end
      return r
    end
    -- (bash, posix mode: the assignments stay, and while the builtin runs they are its temporary ones too: a local
    -- made under eval starts with the value)
    local lay, recs
    if assigns then
      lay = {sv = {}, depth = S.depth, keep = true}
      recs = {}
      for i = 1, #assigns do
        local n = assigns[i][1]
        local x = S.vars[n]
        if x and not x.tmp then
          lay.sv[n] = false
          x.tmp = lay
          recs[#recs + 1] = x
        end
      end
    end
    S.wfail = nil
    S.pfatal = nil
    local okb, r = pcall(impl, S, argv)
    if recs then
      for _, x in ipairs(recs) do
        if x.tmp == lay then x.tmp = nil end
      end
    end
    -- (posix mode, bash: export's readonly variable ends the shell even where tested; through command, status 1)
    if not okb and S.bash and type(r) == "table" and r.k == "abort" and (r.ro or r.badix) and R.bx.ROSOFT[name] then
      if nofunc or S.inter then
        okb, r = true, 1
      else
        error({k = "exit", n = 1, err = true}, 0)
      end
    end
    if not okb then error(r, 0) end
    if S.wfail then
      local w = S.wfail
      S.wfail = nil
      r = R.bx.wfail(S, name, w[1], w[2])
    end
    if S.pfatal then
      local pfl = S.pfatal
      S.pfatal = nil
      if S.opts.posix and not S.inter and R.bx.PSPECIAL[name] and not nofunc and (pfl == 2 or (S.noerr or 0) == 0)
            and not (pfl ~= 2 and S.bash and S.traps.ERR and S.traps.ERR ~= "") then
        error({k = "exit", n = r or 1, err = true}, 0)
      end
    end
    -- (posix mode)
    return r or 0
  end
  ::invoke::
  -- Zsh keeps assignments on special builtins without making them exported.
  -- With a command to run, exec still needs the temporary environment.
  if assigns and S.zsh and (kind == "builtin" or kind == "special") and R.bx.PSPECIAL[name]
      and R.bx.Z.opt(S, "posixbuiltins") and (name ~= "exec" or not argv[2]) then
    for _, pair in ipairs(assigns) do R.set(S, pair[1], pair[2]) end
    assigns = nil
  end
  if kind == "function" or kind == "builtin" or kind == "lua" or kind == "special" then
    if assigns then return assigned(S, argv, assigns, kind, impl, nofunc, last, rdl) end
    local ok, r = invoke(S, argv, kind, impl, nofunc, last, rdl)
    if not ok then error(r, 0) end
    return r or 0
  end
  S.last = last
  S.rdnow = rdl
  local ok, st, e = whole(S, R.launch, kind, impl, argv, eenv, direct, rec)
  if not ok then error(st, 0) end
  return st, e
end
-- A Bash CHLD trap sees the pipeline result before errexit. For !, keep the
-- original status in PIPESTATUS and let the enclosing pipeline negate it once.
local function simpledone(S, st, neg)
  S.st = st
  if neg and S.bash then
    S.pipestatus = {st}
    S.st = st == 0 and 1 or 0
  end
  checksig(S)
  return R.status(S, st)
end
-- R.exec under a command's redirections; sh's short cut takes a builtin or function (S.rdl is only for a launch)
local function rdexec(S, argv, assigns)
  if not assigns and not S.bash and S.dialect == "sh" then
    local l = S.rdl
    S.rdl = nil
    local st = shfast(S, argv, invoke)
    if st then return st end
    S.rdl = l
  end
  if not assigns and S.bash and argv[1] then
    local st = R.bx.rdexec(S, argv)
    if st then return st end
  end
  return R.exec(S, argv, assigns)
end
local simple
local function trapsimple(S, ...) return R.need("apart").command(S, simple, ...) end
function R.simple(S, argv, assigns, rd, line, neg)
  S.line = line
  if #argv == 0 then
    -- (bash: the assignments are made first, and stay when a redirection fails, as with no words at all)
    if rd and assigns and S.bash then
      R.setall(S, assigns)
      assigns = nil
    end
    if rd then
      local u = {}
      local okp, ok = pcall(R.redirs, S, rd, u)
      if okp and ok and assigns then
        local e
        okp, e = pcall(R.setall, S, assigns)
        if not okp then ok = e end
      end
      undoall(u)
      if not okp then error(ok, 0) end
      if not ok then return R.status(S, R.rdfail(S, assigns ~= nil)) end
    elseif assigns then
      R.setall(S, assigns)
    end
    -- (bash: a redirection of descriptor 0, or one naming a {var}, leaves status 0, not the substitution's)
    if rd and S.bash then
      if rd.fdv then S.csubst = nil end
      for i = 1, #rd do
        if rd[i][1] == 0 then S.csubst = nil end
      end
    end
    local st = S.csubst or 0
    S.csubst = nil
    return R.status(S, st)
  end
  local f = next(S.traps) and trapsimple or simple
  return f(S, argv, assigns, rd, neg)
end
function simple(S, argv, assigns, rd, neg)
  S.csubst = nil
  if next(S.traps) and not S.funcs[argv[1]] then
    local st = R.need("apart").load(S, argv[1])
    if st then return simpledone(S, st, neg) end
  end
  -- A background command expands its prefix assignments on the inherited input too.
  local bgnull = S.bgnull
  if bgnull then S.bgnull = nil end
  if assigns and (S.bash or not rd) then assigns = R.assigns(S, assigns) end
  if bgnull then
    local n = vp.open("/dev/null", "r")
    if n then
      vp.dup2(n, 0)
      vp.close(n)
    end
  end
  if not rd then
    -- In ordinary bash lookup a function wins, then an enabled bash builtin.
    -- Leave tracing, hooks and launch state to R.exec.
    if S.bash and not S.restricted and not S.zsh and not S.opts.posix and not S.opts.xtrace
          and #hooks == 0 and not S.lsh and not S.stagefn and not S.tail and not S.oneshot
          and not R.direct and not S.rdl and not S.xtdone then
      local name = argv[1]
      local fn = S.funcs[name]
      local impl = fn or not (S.bdisabled and S.bdisabled[name]) and R.bx.BB[name]
      if impl and not name:find("\0", 1, true) then
        local kind = fn and "function" or "builtin"
        if assigns then
          -- A single ordinary prefix (often IFS= read) has no PATH, readonly
          -- or nameref processing before the temporary binding is installed.
          local n = assigns[1] and assigns[1][1]
          if #assigns == 1 and n ~= "PATH" and not (S.vars[n] and S.vars[n].n) and not R.bx.isro(S, n) then
            return simpledone(S, assigned(S, argv, assigns, kind, impl), neg)
          end
          return simpledone(S, R.exec(S, argv, assigns), neg)
        end
        local ok, st = invoke(S, argv, kind, impl)
        if not ok then error(st, 0) end
        return simpledone(S, st or 0, neg)
      end
    end
    if not assigns and not S.bash and S.dialect == "sh" then
      local st = shfast(S, argv, invoke)
      if st then return simpledone(S, st, neg) end
    end
    return simpledone(S, R.exec(S, argv, assigns), neg)
  end
  -- A simple command's trace goes to the enclosing stderr. A group's
  -- redirections are already active, the command's own are still pending.
  if S.opts.xtrace then
    if S.bash then R.bx.xtcmd(S, argv, assigns) else shtrace(S, argv) end
    S.xtdone = true
  end
  if (argv[1] == "exec" and not (S.bash and S.funcs.exec and not S.opts.posix))
        or (S.bash and argv[1] == "command" and not S.funcs.command
          and (function()
            -- command [-p] [--] ... exec: exec's redirections stay
            -- (a failed redirection undoes those before it, as bash does)
            local i = 1
            while argv[i] == "command" do
              i = i + 1
              while argv[i] and argv[i]:match("^%-.") and not argv[i]:match("[vV]") and argv[i] ~= "--" do
                i = i + 1
              end
              if argv[i] == "--" then i = i + 1 end
            end
            return argv[i] == "exec"
          end)()) then
    local u = {}
    local k = redirect(S, rd, u)
    if not k then
      if S.bash and not S.opts.posix then return R.status(S, R.rdfail(S)) end
      throw("exit", R.rdfail(S, true))
    end
    -- (exec's stay: no exit undoes them)
    S.rdu[k].d = -1
    if assigns then
      local oka, v = pcall(R.assigns, S, assigns)
      if not oka then
        rdpop(S, k)
        undoall(u)
        error(v, 0)
      end
      assigns = v
    end
    -- (a command exec could not run, the shell going on (execfail): its redirections were the command's, undone, bash)
    S.execback = nil
    local okx, st = pcall(R.exec, S, argv, assigns)
    rdpop(S, k)
    if not okx then
      for k = 1, #u do
        if u[k][2] then vp.close(u[k][2]) end
      end
      error(st, 0)
    end
    if S.execback then
      S.execback = nil
      undoall(u)
    else
      for k = 1, #u do
        if u[k][2] then vp.close(u[k][2]) end
      end
    end
    return R.status(S, st)
  end
  -- (loaded before its files are made: whoever is killed meanwhile leaves no empty one behind)
  local later = S.bash and R.bx.later[argv[1]]
  if later then
    R.need(later)
    R.bx.later[argv[1]] = nil
  end
  local u = {}
  local k = redirect(S, rd, u, true)
  if not k then
    if (R.special[argv[1]] or S.bash and argv[1] == "source") and not (S.bash and not S.opts.posix) then
      error({k = "exit", n = S.bash and 1 or 2, err = true}, 0)
    end
    return R.status(S, R.rdfail(S))
  end
  -- bash: fatal only in posix mode
  local ok, r = true, nil
  if assigns then
    ok, r = pcall(R.assigns, S, assigns)
    if ok then assigns = r end
  end
  if ok then
    local l = {u = u, jobtext = S.prompt and (rd.jobtext or S.bashcmd)}
    S.rdl = l
    ok, r = pcall(rdexec, S, argv, assigns)
    S.rdl = nil
    -- Early undo clears the numbered entries. Wait for multios after the child has run.
  end
  rdpop(S, k)
  undoall(u)
  if not ok then error(r, 0) end
  return simpledone(S, r, neg)
end
-- after a tail the strand does nothing but wait, so undoing redirections is pointless and harmless
function R.defun(S, n, fn)
  if not S.bash and R.special[n] then R.die(S, n .. ": bad function name", 2) end
  S.funcs[n] = vp.intern(string.dump(fn))
  S.st = 0
end
