-- SPDX-License-Identifier: MIT
-- rt/strands.lua: strands (R.strand, R.worker, __strand), the top level of a run, signal delivery (__onsignal,
-- R.checksig, the CHLD trap), waiting and reaping, subshells, pipelines, processes, background jobs
-- and command and process substitutions. lib/runtime.lua loads it at start, where this code was, so every state
-- has these R functions.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local throw, environ, hasbashpath, utilenv = R.throw, R.environ, R.hasbashpath, R.utilenv
local POL = R.need("policy")
local hooks, fbenv, save = POL.hooks, POL.fbenv, POL.save
-- strands ---------------------------------------------------------------------
-- (ptraps: the traps trap -p shows in a subshell until one is set there; a nested one keeps showing the first's)
local function statecopy(S)
  -- what a subshell inherits
  -- (an ignored signal stays ignored; DEBUG, ERR and RETURN are no signals: only errtrace and functrace keep them,
  -- bash)
  local tr = {}
  for k, v in pairs(S.traps) do
    if v == "" and not (S.bash and (k == "ERR" or k == "DEBUG" or k == "RETURN")) then tr[k] = "" end
  end
  if S.opts.errtrace and (S.bash or S.dialect == "sh") then tr.ERR = S.traps.ERR end
  -- zsh keeps its command traps active in subshells and substitutions.
  if S.zsh then tr.ERR, tr.DEBUG = S.traps.ERR, S.traps.DEBUG end
  if S.bash then
    if S.opts.functrace then
      tr.DEBUG = S.traps.DEBUG
      tr.RETURN = S.traps.RETURN
    end
  end
  -- (trap -p there shows the parent's until a trap is set; in a function not traced, without its DEBUG and RETURN,
  -- bash)
  local keep, pt = S.traps, S.ptraps
  local ptab = pt or keep
  -- (what the function sees: X.trapview, a RETURN trap it set itself among them)
  if S.bash and not pt and S.dbgoff and (keep.DEBUG or keep.RETURN) then ptab = R.bx.trapview(S) end
  S.ptraps = not S.noptraps and ptab or nil
  S.noptraps = nil
  S.traps = tr
  local j = S.jobs
  S.jobs = {}
  local tq, td = S.trapq, S.trapdefer
  S.trapq, S.trapdefer = nil, nil
  local pj, nj, pc, pp, jc, jp = S.pjobs, S.nojobs, S.pjcur, S.pjprev, S.jcur, S.jprev
  S.nojobs = nil
  S.jcur = nil
  S.jprev = nil
  local psj, psl, cps, bgs, bgo = S.psubj, S.psublast, S.coprocs, S.bgst, S.bgsto
  S.psubj = nil
  S.psublast = nil
  S.coprocs = nil
  -- the parent's process substitutions, coprocs and ended jobs are not the subshell's children (a coproc's variables
  -- stay)
  S.bgst, S.bgsto = nil, nil
  local da, il = S.darr, S.inlast
  S.darr = nil
  -- the prompt's history list is not copied (every pipeline and $( ) would carry all of it): its file is
  local eh = S.editorhist
  if eh then S.editorhist = {path = eh.path or false} end
  S.inlast = nil
  -- (a ( ) in a trap is no trap's: $BASH_COMMAND is its commands'; a $( )'s stays the trap's, bash)
  local trg = S.trapping
  if S.inparen then S.trapping = nil end
  local itr, its, tb = S.intrap, S.trapst, S.trapbusy
  S.intrap = nil
  -- (a trap running in the parent is not running in the child: the child's own trap for that signal runs)
  S.trapbusy = nil
  if S.droptrapst then S.trapst = nil end
  -- (trapst stays but in ( ): exit there gives the status before the trap, bash) the running command's deferred declare
  -- arguments (closures) stay with it
  S.droptrapst = nil
  if nj then
    S.pjobs = nil
  elseif #j > 0 then
    S.pjobs = j
    S.pjcur = jc
    S.pjprev = jp
    for _, x in ipairs(j) do
      if not x.st then
        local st, _, sg = vp.wait(x.id, true)
        if st then x.st, x.sig = st, sg end
      end
      x.pstop = not x.st and vp.stopped(x.id)
    end
  end
  -- bash: `jobs` in $( ) or a pipe lists the parent's jobs (stopped as they are now)
  return S, function()
    S.traps = keep
    S.ptraps = pt
    S.jobs = j
    S.trapq, S.trapdefer = tq, td
    S.pjobs = pj
    S.pjcur = pc
    S.pjprev = pp
    S.jcur = jc
    S.jprev = jp
    S.darr = da
    S.inlast = il
    S.editorhist = eh
    S.psubj = psj
    S.psublast = psl
    S.coprocs = cps
    S.bgst, S.bgsto = bgs, bgo
    S.intrap = itr
    S.trapst = its
    S.trapbusy = tb
    S.trapping = trg
  end
end
-- strand code is a function (generated or runtime code: dumped, loaded in the generated-code environment) or a
-- runtime worker made by R.worker(text), which runs with the runtime's globals. Plain text is refused: what
-- generated code hands over (a faulty frontend's string) must not run with more than generated code may
-- need: what the worker uses, loaded while the strand sets itself up (no memory for it is a failed launch, not a
-- strand that started and failed): names of runtime libraries (R.need), "fe:NAME" a dialect's frontend, "fe" the
-- frontend of the state's own dialect
local WORKERS = setmetatable({}, {__mode = "k"})
local WTEXT, WNEED = {}, setmetatable({}, {__mode = "k"})
function R.worker(text, need)
  local w = WTEXT[text]
  if not w then
    w = {}
    WORKERS[w] = text
    WTEXT[text] = w
    WNEED[w] = need
  end
  return w
end
-- what a pipeline stage's launch charges for its command (vp.strand): the environment, the number of arguments
local function stagecharge(args)
  return function(S) return environ(S), #args.argv end
end
-- reserve: a pipeline stage (args: rt/sh.lua's); the launch also takes a strand slot for its command and charges what
-- the command's own launch will (the shell's environment, its start with its arguments), so nothing the stage does
-- after can fail the launch (spec/16 S6): a later failure (variables of the command's own, X=$big cmd, that there is
-- no room for) is the stage's outcome, at wait
-- pg: a job of monitor mode, in its own process group; fds: list of {from,to}; code must be upvalue-free; hold: it
-- waits for vp.go(id); box: box.id is the new strand's, also when a signal that waited for the launch is then raised
function R.strand(S, fn, fds, bg, args, hold, pg, reserve, box)
  local code
  if type(fn) == "function" then
    code = string.dump(fn)
  elseif type(fn) == "table" and WORKERS[fn] then
    code = WORKERS[fn]
  else
    error("strand code must be a function or a runtime worker", 2)
  end
  local nup = type(fn) == "function" and debug.getinfo(fn, "u").nups or 0
  if nup > 1 or (nup == 1 and debug.getupvalue(fn, 1) ~= "_ENV") then
    error("strand body captures locals", 2)
  end
  -- statecopy swaps the traps out until restore: a trapped signal taken meanwhile would find none, so signals wait
  -- (KILL excepted) and are taken at the next hook after. What can fail runs before the state is changed, or under
  -- pcall, so an error leaves the caller's traps and mask as they were
  R.chunkflush()
  local m = vp.mask(1)
  -- (S.bgnull: only the job being launched takes it; a strand it starts for an expansion does not)
  local bn = S.bgnull
  S.bgnull = bn == "launch" or nil
  local oks, _, restore = pcall(statecopy, S)
  if not oks then
    S.bgnull = bn
    vp.mask(m)
    error(_, 0)
  end
  -- the strand's own redirections start empty: the copied undo lists name descriptors of the parent's commands
  local rdu = S.rdu
  S.rdu = nil
  S.strandfds = fds
  S.strandneed = WNEED[fn]
  local okc, id, e = pcall(vp.strand, code, S, bg, args, hold, pg, reserve and stagecharge(args) or nil, S.keeploops == "c"
    and not bg)
  S.strandfds = nil
  S.strandneed = nil
  S.rdu = rdu
  restore()
  S.bgnull = bn
  if box then box.id = okc and id or false end -- (not in S: a trap on EXIT that runs now launches strands of its own)
  vp.mask(m)
  if not okc then error(id, 0) end
  -- R.softstrand (the dsh library's commands): no strand is the command's failure, raised to the script (catchable)
  if not id then
    if R.softstrand then error({k = "nostrand", msg = e}, 0) end
    R.die(S, e, 2)
  end
  return id
end
-- a signal that came before the shell began to end (a trap waiting for a command that then failed for good, or under
-- set -e): its trap runs before the EXIT trap, as in bash. The EXIT trap runs after an exit in it too. (bash leaves it
-- out where an expansion ended the shell, ${x?} or set -u, but not under set -e; a clean-up too many does less harm than
-- one too few)
local function trapsfirst(S)
  local ok, e = pcall(R.checksig, S)
  if ok then return end
  -- (sh: `return` in the trap of a shell that ends is its exit)
  if type(e) == "table" and (e.k == "exit" or e.k == "ret") then
    S.st = e.n
  elseif type(e) == "table" and e.k == "err" then
    R.report(S, e)
    S.st = R.errstatus(e)
  else
    error(e, 0)
  end
end
-- (make -f -: its temporary copy of standard input goes however the run ends, a makefile that fails to load too)
function R.runexit(S)
  local mk = S.make
  if mk and mk.owner and mk.tempstdin and mk.owner == R.need("make_cli").me() then
    R.need("make_cli").removeStdin(S, mk)
  end
  if S.traps[0] and S.traps[0] ~= "" and not S.intrap then
    if S.sub then vp.ending(false) end
    trapsfirst(S)
  end
  local t = S.traps[0]
  if t and t ~= "" and not S.intrap then
    R.exitroom(false)
    if not S.bash then S.traps[0] = nil end
    local st, tp, ne, ots = S.st, S.trapping, S.noerr, S.trapst
    S.intrap = st
    S.trapst = {st, S.depth}
    S.noerr = 0
    S.trapping = true
    local ok, e = pcall(R.eval, S, t)
    S.intrap = nil
    S.trapping = tp
    S.noerr = ne
    S.trapst = ots
    if S.bash then S.traps[0] = nil end
    -- bash: an EXIT trap set by the EXIT trap does not run
    if not ok and type(e) == "table" and (e.k == "exit" or (S.bash and e.k == "ret")) then return e.n end
    if not ok and type(e) == "table" and e.k == "sig" then
      vp.died(e.n)
      return 128 + e.n
    end
    -- a signal in the trap: the shell dies of it
    S.st = st
    -- (it could not be read or run for want of memory: said, and the shell fails)
    if not ok and R.isnomem(e) then S.st = R.uncaught(S, e) end
  end
  return S.st
end
-- the text of an error value no handler knows: its message, its __tostring, else its kind or type, never a raw address
local function errtext(e)
  if type(e) == "string" or type(e) == "number" then return tostring(e) end
  if type(e) == "table" and type(e.msg) == "string" then return e.msg end
  local mt = getmetatable(e)
  if type(mt) == "table" and mt.__tostring then
    local ok, t = pcall(tostring, e)
    if ok and type(t) == "string" then return t end
  end
  if type(e) == "table" and type(e.k) == "string" then return e.k end
  return "a " .. type(e) .. " error value"
end
-- an error that is no jump, at the end of what it ended: told; returns the shell's status
function R.uncaught(S, e)
  if R.isnomem(e) then e = "not enough memory" end
  -- (the process itself out of memory, not a run account: status 2, as bash's failed xmalloc; at start-up too,
  -- W7-43)
  local proc
  if e == "not enough memory" then
    collectgarbage()
    local w = vp.memwhy()
    proc = not w
    e = w or "not enough memory: the process may allocate no more (its address space limit, ulimit -v)"
  end
  -- Lua's own "C stack overflow" names no Lua internals to the user: it is a recursion too deep, told where it was
  if type(e) == "string" and e:find("stack overflow", 1, true) and (S.bash or S.dialect == "sh") then
    R.say(S, "function nesting too deep (a function or a source that calls itself without end?)")
  elseif type(e) == "string" and e:find("^not enough memory") and (S.bash or S.dialect == "sh") then
    R.say(S, e)
  else
    vp.write(2, "dialectsh: " .. errtext(e) .. "\n")
  end
  return proc and 2 or 125
end
-- what a strand's traps and its trace need is there before it runs: it is refused, and no trap is lost, where they do
-- not fit
local function inheritedparser(S)
  for _, t in pairs(S.traps) do
    if type(t) == "string" and t ~= "" then return R.trapparser(S) end
  end
  local ps = S.opts.xtrace and S.vars.PS4
  if ps and type(ps.v) == "string" and ps.v:find("[$`]") then R.trapparser(S) end
end
-- whether e is a signal that came between a strand's main part and its trap on EXIT, which has not run yet
local function trapleft(S, e)
  return S.sub and type(e) == "table" and e.k == "sig" and e.n ~= 9 and S.traps[0] and S.traps[0] ~= "" and not S.intrap
end
local function mainpart(S, fn)
  local ok, e = pcall(fn, S)
  if not ok then
    if type(e) == "table" then
      if e.k == "exit" or e.k == "ret" then
        S.st = e.n
      elseif e.k == "sig" then
        S.st = 128 + e.n
        S.diedof = e.n
        vp.died(e.n)
        if e.n == 9 then return S.st end
        -- no trap outlives SIGKILL
      elseif e.k == "err" then
        R.report(S, e)
        S.st = R.errstatus(e)
      elseif e.k == "abort" then
        S.st = e.n or 1
      elseif e.k == "break" or e.k == "cont" then
      else
        S.st = 2
        vp.write(2, errtext(e) .. "\n")
      end
    else
      S.st = R.uncaught(S, e)
    end
  end
  -- a signal that comes once the main part is over (a terminal's SIGHUP just after the input ended) ends the shell
  -- here too: it is noted as what the shell died of, never an internal error
  local ok2, r = pcall(R.runexit, S)
  if ok2 then
    -- At normal shell shutdown the zsh exit hooks follow EXIT. A child
    -- runs them only for an explicit exit, never at the end of a stage.
    if S.zsh and (S.funcs.zshexit or S.vars.zshexit_functions or S.zauto and S.zauto.zshexit)
        and (ok and not S.sub or type(e) == "table" and e.k == "exit" and not e.ee) then
      return R.bx.Z.exithooks(S, r)
    end
    return r
  end
  if type(r) == "table" and r.k == "sig" and not trapleft(S, r) then
    S.diedof = r.n
    vp.died(r.n)
    return 128 + r.n
  end
  error(r, 0)
end
local function toplevel(S, fn)
  local ok, r = pcall(mainpart, S, fn)
  while not ok and trapleft(S, r) do
    local e = r
    ok, r = pcall(mainpart, S, function() error(e, 0) end)
  end
  if not ok then error(r, 0) end
  return r
end
-- the descriptors a strand starts with: from in the place to. One that cannot be put there ends the strand as it begins
-- (what this returns, for its main part): it would read or write something else, or wait for it for ever
local function place(S, from, to, bad, st)
  local ok, why = vp.dup2(from, to)
  if ok or bad then return bad end
  return function() R.die(S, "descriptor " .. to .. " cannot be set: " .. tostring(why), st or 126) end
end
-- a new strand: __strand(code,S,args) sets it up and returns the function that runs it. The set-up (its state, the
-- libraries its code needs, the code itself) runs before its launcher goes on (core/vp.c strand_main): a failure there
-- is the launcher's "cannot create strand", and nothing of the strand has run
function __strand(code, S, args)
  if code == "@sh" then
    local P = S
    S = R.newstate()
    for i = 1, #P.env do
      local k, v = P.env[i]:match("^([^=]*)=(.*)$")
      if k then S.vars[k] = {v = v, x = true} end
    end
    S.pid = select(4, vp.self())
    R.cur = S
    if P.cmd then
      -- a command line runs in a shell that starts as sh -c does: IFS, OPTIND and PPID are not taken from the
      -- environment, PWD only when it names the directory, and PATH has its default when there is none
      R.shstart(S, (select(5, vp.self())))
    else
      S.startign = {}
      for _, n in ipairs(vp.ignored()) do S.startign[n] = true end
    end
    for n in pairs(S.startign) do S.traps[n] = "" end
    vp.plain(true)
    return function()
      local bad
      if P.in_ then
        bad = place(S, P.in_, 0)
        vp.close(P.in_)
      end
      if P.out then
        bad = place(S, P.out, 1, bad)
        vp.close(P.out)
      end
      if not P.argv and P.rep then
        bad = place(S, P.fd, P.rep, bad)
        vp.close(P.fd)
      end
      if bad then return toplevel(S, bad) end
      if P.argv then
        S.bashpath = hasbashpath(P.env)
        return toplevel(S, function(S) S.st = R.exec(S, P.argv, nil, S.bashpath and "util" or true) end)
      end
      return toplevel(S, function(S)
        -- (a utility's own sh -c, awk's system(): the utility's environment decides here too)
        local nested = S.vars.DSH_UNTRUSTED and R.need("nestedshell")
        if not (nested and nested.asks(S)) then return R.eval(S, P.cmd) end
        local id = nested.start(S, "sh", {"sh", "-c", P.cmd})
        S.st = id and R.waitfor(S, id) or 126
        if id and S.wsig and S.wsig > 0 and S.st == 128 + S.wsig then vp.died(S.wsig) end
      end)
    end
  end
  -- (S.forkone: bash's child for one simple command, or for a command substitution: a builtin's usage error there
  -- ends it with status 1, as under -c)
  S.chldq = nil
  S.jobpipefail = nil
  local kl = S.keeploops
  R.cur = S
  S.sub = true
  S.rseed = nil
  if not kl then S.loops = S.bgloops or 0 end
  S.keeploops = nil
  S.bgloops = nil
  S.forkone = kl == "c" and "c" or kl and #S.frames or nil
  -- Substitutions have their own final command, independent of the command being expanded.
  if kl == "c" then
    S.tail = nil
    S.oneshot = nil
  end
  -- (bash: a pipeline stage that is one simple command is no subshell deeper for BASH_SUBSHELL)
  -- (a stage of a pipeline that is a job itself is at the job's depth, whatever it is: S.bgstage, bash)
  if S.bash and kl == true and (S.subdepth or 0) > 0 and not S.bgstage then
    S.subdepth = S.subdepth - 1
    S.stagefn = true
  end
  S.bgstage = nil
  -- (S.simpledepth: the subshell depth of a child made for one simple command, a pipeline stage or one run with &)
  S.simpledepth = ((kl and kl ~= "c") or S.bgsimple) and (S.subdepth or 0) or nil
  S.simplejob = S.bgsimple
  S.bgsimple = nil
  for _, n in ipairs(vp.ignored()) do
    if not (S.bgign and S.bgign[n]) then S.traps[n] = S.traps[n] or "" end
  end
  local fds, need = S.strandfds, S.strandneed
  S.strandfds = nil
  S.strandneed = nil
  local f, e
  if code:byte() == 27 then
    f, e = load(code, "=strand", "b", R.genv)
  else
    f, e = load(code, "=strand", "t")
  end
  if not f then error(e, 0) end
  if need then
    for _, n in ipairs(need) do
      local d = n == "fe" and S.dialect or n:match("^fe:(.*)")
      if n == "fe" or d then
        if d then R.frontend(d) end
      else
        R.need(n)
      end
    end
  end
  inheritedparser(S)
  -- the applet registry, which its first utility asks
  R.inproc("")
  -- bash's runtime, loaded before the job's code runs
  if S.bash then local _ = R.bx.say end
  -- (a shell's: until it sets a trap it owes nothing at its end)
  vp.plain(S.bash or S.zsh or S.dialect == "sh")
  return function()
    local bad
    if fds then
      for i = 1, #fds do bad = place(S, fds[i][1], fds[i][2], bad) end
      for i = 1, #fds do
        if fds[i][1] > 2 and fds[i][3] ~= "keep" then vp.close(fds[i][1]) end
      end
    end
    -- a job's process: its code runs now (the shell's exit no longer waits)
    vp.started()
    local res
    local st = toplevel(S, bad or function(S) res = f(S, args) end)
    return st, res
  end
end
-- bash's CHLD trap runs once for each child the shell had that ended. Ours: once for each launch bash would have
-- forked, as the shell waits for it (R.waitfor, a utility of ours run in place: R.chld) and once for each job and
-- process substitution, when its end is noticed (a real SIGCHLD, wait, jobs: R.chldjob). A ( ) has no trap of its own.
-- (what a utility of ours starts is not counted: bash's child would have been the utility, which counts as one)
-- A CHLD handler's own children do not trigger it. Jobs already running can finish during the handler:
-- append those notifications to the queue being drained so they run after the handler returns.
function R.chld(S, j)
  -- zsh notifies for background jobs, never a foreground command.
  if S.zsh and (not j or j.psub) then return end
  local t = S.bash and not S.inutil and S.traps[17]
  if not t or t == "" then return end
  if S.chldq then
    if j then S.chldq[#S.chldq + 1] = 17 end
    return
  end
  S.trapq = S.trapq or {}
  S.trapq[#S.trapq + 1] = 17
end
-- (one that ends while a utility of ours runs is noticed when that is done: R.chld counts nothing before)
function R.chldjob(S, j)
  if j.st and not j.chld and not S.inutil then
    j.chld = true
    R.chld(S, j)
  end
end
local function chldpoll(S)
  local function one(j)
    if not j.st then
      local st, _, sg = vp.wait(j.id, true)
      if st then j.st, j.sig = st, sg end
    end
    R.chldjob(S, j)
  end
  for _, j in ipairs(S.jobs) do one(j) end
  for _, j in pairs(S.psubj or {}) do one(j) end
end
-- bash takes the end of a background job in its SIGCHLD handler, without a word: after a foreground child, the
-- jobs that ended meanwhile are taken so (wait then reports none of them)
function R.bgtake(S)
  if not S.bash or not S.jobs then return end
  for _, j in ipairs(S.jobs) do
    if not j.st and not j.gone and not j.stray then
      local st, _, sg = vp.wait(j.id, true)
      if st then j.st, j.sig, j.untold = st, sg, true end
    end
  end
end
-- a CHLD trap is set: it is not for the jobs that ended before (the trap builtin, jobs.lua)
function R.chldold(S)
  R.bgtake(S)
  for _, j in ipairs(S.jobs) do j.chld = j.chld or j.st ~= nil end
end
-- (wait for it by name still reports it)
R.chldpoll = function(S)
  if S.bash and S.traps[17] and not S.inutil then chldpoll(S) end
end
-- (a signal while a library's main chunk runs is held, then taken once it is loaded: a pcall there must not catch it)
function __onsignal(n)
  if R.holdsig then
    local h = R.heldsig
    for _, x in ipairs(h) do
      if x == n then return end
    end
    h[#h + 1] = n
    return
  end
  local S = R.cur
  if n == 17 and S and S.bash then
    chldpoll(S)
    return
  end
  -- an interactive shell between two lines (rt/idle.lua)
  if n == 2 and S and S.idle and S.traps[2] == nil then return end
  -- a command of the sh library (dsh): while it runs in the foreground, Ctrl-C is the command's. In-process stages are
  -- told, an external one has it from the terminal
  if n == 2 and S and S.inter and S.traps[2] == nil then
    -- at a prompt: an external command has Ctrl-C from the terminal and may handle it; our own are told
    if S.waitext then
      if vp.inttime() < S.waitext then vp.kill(S.waitpid, 2) end
      return
    end
    vp.cancelkids(2)
    if S.waitkid then
      S.gotint = true
      return
    end
  end
  -- a dialectsh script's foreground command (sh.lua foreground): the group's INT (a terminal's) is the command's too,
  -- bash's
  -- rule there; one sent to the script's process alone (kill -INT pid) is the script's, as TERM: it is cancelled
  -- (spec/10)
  if n == 2 and S and S.lshfg and (S.inter or select(2, vp.inttime())) then
    S.lshint = true
    for _, id in ipairs(S.lshfg) do vp.passon(id, 2) end
    return
  elseif n == 2 and S and S.lsh and S.lsh.pid then
    if vp.inttime() < S.lsh.at then vp.kill(S.lsh.pid, 2) end
    return
  end
  -- it came before the command was there: the terminal could not tell it
  local t = S and S.traps[n]
  if n == 2 and t == nil and R.oninterrupt and R.oninterrupt[S] then
    R.oninterrupt[S]() -- KeyboardInterrupt (lib/rt/python.lua)
    return
  end
  if n == 2 and t == nil and S and S.wcehold then
    S.wceint = true
    return
  end
  -- (held while a command runs: waitfor1)
  -- (an interactive bash ignores them, any main bash SIGQUIT; its children do not)
  if t == nil and (n == 15 or n == 3) and S and S.bash and not S.sub and (S.inter and S.isig or n == 3 and S.qign) then
    -- (a utility in the shell's own strand has it as a program would: R.inown)
    local u = R.inplace
    if u and select(2, vp.inttime(n)) then
      u.sig = n
      throw("sig", n)
    end
    return
  end
  -- (a signal already waiting for its trap is not waiting twice: the system keeps one of each pending, bash)
  if t == nil then
    if S and n ~= 9 and S.traps[0] and S.traps[0] ~= "" and not S.intrap then
      if S.sub then vp.ending(true) end
      if S.bash then
        R.exitundo(S)
        R.waiting(S)
        R.runexit(S)
      end
    end
    -- (from here on what is still running is told of the hangup and left: R.reap)
    if n == 1 then R.hungup = true end
    -- No further signal cuts short: a make's clean-up of its unfinished files, from here to its end; after a hangup
    -- a stage of dialectsh script, which ends its command now (M.stage in lib/rt/sh.lua: the script's own HUP comes too)
    if S and (S.cleansup or n == 1 and S.lsh) then vp.mask(1) end
    -- (a pcall of a utility may take the error for one of its own: rt/apart.lua)
    if R.apart then R.apart.sig = n end
    throw("sig", n)
  elseif t ~= "" then
    S.trapq = S.trapq or {}
    for _, x in ipairs(S.trapq) do
      if x == n then return end
    end
    S.trapq[#S.trapq + 1] = n
  end
end
-- a trap action runs once for each signal taken, never inside itself: one that comes while its own action runs stays
-- pending (once, however many came) and the action runs again at the next point that takes signals (the next
-- command: a flood still lets the script go on), as a C handler blocks its own signal. Another signal's trap may
-- still interrupt it. (bash and dash run it inside itself, and a flood of it ends them with SIGSEGV)
local function again(S, sig)
  local q = S.trapq or {}
  S.trapq = q
  for _, x in ipairs(q) do
    if x == sig then return end
  end
  q[#q + 1] = sig
end
local function runone(S, sig, t, q)
  local st, tp, ots, cq = S.st, S.trapping, S.trapst, S.chldq
  local ps, nost = S.pipestatus, S.nost
  S.trapping = true
  S.trapst = {S.st, S.depth}
  S.xlev = (S.xlev or 0) + 1
  local ne = S.noerr
  if S.bash then S.noerr = 0 end
  if S.bash and sig == 17 then S.chldq = q end
  local busy = S.trapbusy or {}
  S.trapbusy = busy
  busy[sig] = true
  -- (the signal it is for is not that of its own commands)
  local before = vp.witness(0)
  local ok, e = pcall(R.eval, S, t)
  vp.witness(before)
  busy[sig] = nil
  if S.bash and sig == 17 then S.pipestatus, S.nost = ps, nost end
  S.chldq = cq
  S.noerr = ne
  S.xlev = S.xlev - 1
  S.trapping = tp
  S.trapst = ots
  S.st = st
  if not ok then error(e, 0) end
end
function R.runtraps(S)
  local q = S.trapq
  S.trapq = nil
  if not q then return end
  -- trapping: $BASH_COMMAND stays the interrupted command
  S.lasttrap = q[#q]
  local busy = S.trapbusy
  for _, sig in ipairs(q) do
    if busy and busy[sig] then
      again(S, sig)
    else
      local t = S.traps[sig]
      if t and t ~= "" then runone(S, sig, t, q) end
    end
  end
end
-- (trapdefer: a signal taken while a command's words are expanded, by a substitution, or while the command runs (rt/exec.lua
-- whole) waits for the end of the command: its trap runs after it, bash)
local function checksig(S)
  local n = vp.pending()
  while n ~= 0 do
    __onsignal(n)
    n = vp.pending()
  end
  if S.trapq and not S.trapdefer then R.runtraps(S) end
end
-- a signal that ends the shell (no trap) acts before a report of the command it killed too: the shell goes first
-- (bash).
-- A trapped one taken here is queued as usual: its trap runs after the report
local function fatalfirst(S)
  local n = vp.pending()
  if n ~= 0 then __onsignal(n) end
end
R.checksig = checksig
-- rep(st,sig,core): reports a command a signal killed, before any trap runs (bash's order)
local waitfor1
-- (a coproc that ended is noticed where the shell waits, as bash notices it when it reaps)
-- (bash: before it waits for a foreground child, it tells of the killed jobs whose end it had taken silently)
function R.waitfor(S, id, rep)
  if S.bash and S.jobs then R.bx.bgnote(S) end
  local st, e = waitfor1(S, id, rep)
  if S.coprocs then R.bx.coprocnote(S) end
  R.bgtake(S)
  if S.bash and S.traps[17] then
    local j
    for _, x in ipairs(S.jobs) do
      if x.id == id then
        j = x
        break
      end
    end
    j = j or S.psubj and S.psubj[id]
    if j then
      if not j.chld then
        j.chld = true
        R.chld(S, j)
      end
    elseif not S.wstop then
      R.chld(S)
    end
    R.chldpoll(S)
  end
  return st, e
end
function waitfor1(S, id, rep)
  S.wstop = nil
  if S.inter and S.traps[2] == nil then
    -- interactive: Ctrl-C belongs to the command; the line is cancelled when the command died from it
    local ext = id < 8388608
    if ext then
      S.waitext, S.waitpid = S.extat or 0, id
    else
      S.waitkid = true
    end
    vp.trapmask(2, true, false)
    -- (a trapped signal meanwhile is queued: its trap runs once the command is done and the terminal is the shell's
    -- again, as bash; run now, it would find the terminal still the command's)
    local st, e, sg, co
    while true do
      st, e, sg, co = vp.wait(id)
      if e == -4 then S.wstop = true end
      if st or (e ~= -3 and e ~= "Interrupted system call") then break end
      local n = vp.pending()
      while n ~= 0 do
        __onsignal(n)
        n = vp.pending()
      end
    end
    S.waitext, S.waitkid = nil, nil
    vp.trapmask(2, false, false)
    S.wsig = sg
    S.wcore = co
    if st and sg and rep then
      fatalfirst(S)
      rep(st, sg, co)
    end
    local got = S.gotint
    S.gotint = nil
    local n = vp.pending()
    if n ~= 0 and n ~= 2 then __onsignal(n) end
    if not st then return 127 end
    if sg == 2 or (got and st ~= 0) then throw("sig", 2) end
    return st, e
  end
  -- a trapped signal that comes meanwhile is queued; its trap runs once the command is done (bash). An untrapped one
  -- ends the shell at once (__onsignal throws). The wait builtin has its own loop, which a trap interrupts.
  -- bash: an untrapped SIGINT that comes while it waits for a command is held; it ends the shell only when the
  -- command died of it too (a command that handled it lets the shell go on)
  local function queue()
    local n = vp.pending()
    while n ~= 0 do
      __onsignal(n)
      n = vp.pending()
    end
  end
  -- (the shell's own process, SIGINT neither trapped nor ignored from the start: __onsignal holds it, S.wceint)
  local hw = S.wcehold
  local hold = S.bash and not S.sub and not hw and S.traps[2] == nil and not R.startign(S, 2)
  if hold then
    S.wcehold = true
    vp.trapmask(2, true, false)
    vp.realtrap(2, "g")
  end
  local function done()
    if hold then
      S.wcehold = hw
      vp.trapmask(2, false, false)
      vp.realtrap(2, (S.traps[0] and S.traps[0] ~= "") and "h" or "d")
    end
    local h = S.wceint
    S.wceint = nil
    return h
  end
  while true do
    local ok, st, e, sg, co = pcall(vp.wait, id)
    if not ok then
      done()
      error(st, 0)
    end
    S.wsig = sg
    S.wcore = co
    if e == -4 then
      S.wstop = true
      done()
      checksig(S)
      return 128 + (vp.stopped(id) or 20)
    end
    if st and hold then
      vp.settle()
      pcall(queue)
    end
    -- (a SIGINT the command sent us before it ended is taken as held)
    if st then
      if done() and sg == 2 then __onsignal(2) end
      if sg and rep then
        fatalfirst(S)
        rep(st, sg, co)
      end
      local o = S.st
      S.st = st
      checksig(S)
      S.st = o
      return st, e
    end
    local qok, qe = pcall(queue)
    if not qok then
      done()
      error(qe, 0)
    end
    if e ~= -3 and e ~= "Interrupted system call" then
      done()
      checksig(S)
      return 127
    end
  end
end

-- end children for good: signal, grace, KILL; always takes every status. Signals to us wait meanwhile
-- Without sig it is TERM, but HUP after a hangup, and then they are never killed: one that ignores it was meant to
-- outlive the terminal (nohup), as under a shell (endkids, core/vp.c). A kill the script asks for says 15
function R.reap(ids, sig, grace)
  if #ids == 0 then return {} end
  local hungup = R.hungup and not sig
  local pass = sig and vp.kill or vp.passon
  if hungup then sig = 1 end
  local m = vp.mask(1)
  -- -> {[id]={status,info,signal}}: what each stage ended with
  local got = {}
  local ok, e = pcall(function()
    -- (the last stage first: one that reads would find the end of what a stage before it wrote, and go on)
    for i = #ids, 1, -1 do pass(ids[i], sig or 15) end
    local left, stop, hard, step = {table.unpack(ids)}, vp.now() + (grace or 2), false, 0.0005
    while #left > 0 do
      for i = #left, 1, -1 do
        local st, e, sg = vp.wait(left[i], true)
        if st then got[left[i]] = {st, e, sg} end
        if st or e == -1 then table.remove(left, i) end
      end
      if #left > 0 then
        if not hard and vp.now() > stop then
          if hungup then break end
          hard = true
          for _, id in ipairs(left) do vp.kill(id, 9) end
        end
        vp.sleep(step)
        if step < 0.01 then step = step * 2 end
      end
    end
  end)
  vp.mask(m)
  if not ok then error(e, 0) end
  return got
end
-- what waits for strands: with a witness while a trap is set (rt/apart.lua)
function R.watched(f)
  return function(S, ...)
    if next(S.traps) then return R.need("apart").watch(S, f, S, ...) end
    return f(S, ...)
  end
end
R.subshell = R.watched(function(S, fn)
  local id = R.strand(S, fn)
  return R.status(S, R.waitfor(S, id))
end)
-- inlast (bash lastpipe): the last stage runs in this shell, reading the pipe; inlast() is called to run it
R.pipeline = R.watched(function(S, stages, neg, inlast, defer)
  local pf = S.opts.pipefail
  local last = S.tail
  S.tail = nil
  if last and (not S.sub or next(S.traps) or S.inlast) or inlast then last = nil end
  local n = #stages
  local ids, prev, box = {}, nil, {id = false}
  for i = 1, inlast and n - 1 or n do
    local r, w
    local ok, id = true
    box.id = false
    if i < n then
      r, w = vp.pipe()
      if not r then
        ok, id = false, "pipe: " .. tostring(w)
        w = nil
      end
    end
    -- (bash: a stage that is a simple command is still in the loop around it: break or continue ends the stage)
    if ok then
      S.keeploops = S.simplest and S.simplest[i] or nil
      ok, id = pcall(R.stage, S, stages[i], prev, w, nil, nil, box)
      S.keeploops = nil
    end
    if prev then vp.close(prev) end
    if w then vp.close(w) end
    prev = r
    if not ok then
      if r then vp.close(r) end
      ids[i] = box.id or nil
      R.reap(ids)
      if type(id) == "string" then R.die(S, id, 2) end
      error(id, 0)
    end
    -- no stage is left behind
    ids[i] = id
  end
  if last then vp.dropstd() end
  local lst
  if inlast then
    local s0 = save(S, 0)
    local kept, drop = R.rdkeep(S, {s0})
    local pst = S.bgstage and vp.stat("/dev/fd/" .. prev) or nil
    local bad = place(S, prev, 0)
    vp.close(prev)
    local ok, e = pcall(bad or inlast, stages[n])
    drop()
    POL.undoall({{0, s0 and kept[1][2]}})
    -- a background pipeline's job only waits from here: user descriptors still on the pipe (exec 3<&0) would keep the
    -- producers writing
    if pst then
      for f = 3, 511 do
        local st = vp.stat("/dev/fd/" .. f)
        if st and st.type == "p" and st.ino == pst.ino and st.dev == pst.dev then vp.close(f) end
      end
    end
    if not ok then
      R.unstage(S, ids, e)
      error(e, 0)
    end
    lst = S.st
  end
  local ps, sgs = {}, {}
  local st = 0
  for i = 1, n do
    if i == n and inlast then
      ps[i] = lst
    else
      ps[i] = R.waitfor(S, ids[i])
      sgs[i] = S.wsig and {S.wsig, S.wcore}
    end
    if pf then
      if ps[i] ~= 0 then st = ps[i] end
    end
  end
  -- the last stage was killed: bash reports the pipeline
  S.pipekill = sgs[n] and {ids = ids, ps = ps, sgs = sgs} or nil
  if not pf then st = ps[n] end
  S.pipestatus = ps
  if neg then
    S.st = st == 0 and 1 or 0
    return S.st
  end
  if defer then return st end
  if S.dialect == "sh" then S.psfresh = true end
  return R.status(S, st)
end)
-- puts each descriptor `from` in the place `to` (list: {from, to}, ...) while a strand is launched. Returns what puts
-- back what was there; when one cannot be saved (raised), those before it are back already
local function installfds(S, list)
  local done = {}
  local function back()
    for k = #done, 1, -1 do
      local to, old = done[k].to, done[k].old
      if old then
        -- (one that cannot come back is closed: left on a strand's pipe, the shell would wait for its own end of it)
        if not vp.dup2(old, to) then vp.close(to) end
        vp.close(old)
      else
        vp.close(to)
      end
    end
  end
  for _, f in ipairs(list) do
    local ok, old = pcall(save, S, f[2])
    if not ok then
      back()
      error(old, 0)
    end
    done[#done + 1] = {to = f[2], old = old}
    local bad = place(S, f[1], f[2], nil, 2) -- (a launch refused, as "cannot create strand")
    if bad then
      back()
      bad()
    end
  end
  return back
end
-- the two pipes of a coprocess: its output's read and write end, its input's read and write end, or nil and why. bash's
-- numbers: each the highest free at or below 63, in the order its read end, the child's write end, the child's read
-- end, its write end (63 60 for the first). Ours are hidden from the strands started later
function R.coprocpipes()
  local fds = {}
  local function fail(why)
    for _, fd in ipairs(fds) do vp.close(fd) end
    return nil, why
  end
  for k = 1, 3, 2 do
    local r, w = vp.pipe()
    if not r then return fail("pipe: " .. tostring(w)) end
    fds[k], fds[k + 1] = r, w
  end
  for k, fd in ipairs(fds) do
    local to = R.hifd()
    vp.dup2(fd, to)
    vp.close(fd)
    fds[k] = to
  end
  for k = 1, 4, 3 do
    local ok, why = vp.hide(fds[k])
    if not ok then return fail(why) end
  end
  return table.unpack(fds)
end
-- a stage: the new strand inherits fds 0/1 as they are when it is launched
local function stage(S, fn, i, o, bg, own, box)
  -- bg: not waited for (a process substitution: a process, as a job is); own: it closes its copies of i and o, keeping
  -- 0 and 1
  local list = {}
  if i then list[1] = {i, 0} end
  if o then list[#list + 1] = {o, 1} end
  local back = installfds(S, list)
  -- Bash (including bash --posix) lets a job in a pipeline stage keep the pipe as standard input.
  local pin = S.pipein
  if i and S.bash then S.pipein = true end
  local ok, id = pcall(R.strand, S, fn, own and i and o and {{i, 0}, {o, 1}} or nil, bg, nil, nil, nil, nil, box)
  S.pipein = pin
  back()
  if not ok then error(id, 0) end
  return id
end
-- (signals wait until 0 and 1 are the shell's own again: a Ctrl-C would leave a prompt with a closed pipe as its output)
function R.stage(...)
  local m = vp.mask(1)
  local ok, id = pcall(stage, ...)
  vp.mask(m)
  if not ok then error(id, 0) end
  return id
end
-- launch a strand with fds {[0]=,[1]=,[2]=,...} installed while it is created
function R.launchfds(S, code, fds, args, bg, reserve)
  local list = {}
  for n, f in pairs(fds) do list[#list + 1] = {f, n} end
  local back = installfds(S, list)
  local ok, id = pcall(R.strand, S, code, nil, bg, args, nil, nil, reserve)
  back()
  if not ok then error(id, 0) end
  return id
end
-- process object: {read()->chunk|nil, finish(natural)->status, errbuf}. spec: argv | code | src+dialect; state, args,
-- rd;
-- input: function()->chunk|nil (pulled lazily, close in `inclose`), out/err: capture. pipeerr swaps the two
-- capture destinations for Nu's e>|. One poll loop, no extra threads.
-- wait: as vp.waitset (cond -> ready list), for the descriptors and the end of the process; a caller with async tasks
-- passes its scheduler's (dsh: M.hostwait), so a task suspends there instead of blocking every task. Nil: vp.poll.
-- errmax: the most bytes of captured stderr (default 64 MiB); past it the process is stopped and read() raises.
-- A write the process no longer reads (it ended, or closed its input) ends the input, and the SIGPIPE it posted is
-- taken, as sh.lua does: the reader of its output goes on
local ARGV = "local S,a=... if a.rd and not R.redirs(S,a.rd) then R.throw('exit',R.rdfail(S)) end S.wsig=nil local st=R.exec(S,a.argv,nil,true) if S.wsig and S.wsig>0 and st==128+S.wsig then vp.died(S.wsig) end R.throw('exit',st)"
local SRC = "local S,a=... R.eval(S,a.src,a.dialect)"
local ERRMAX = 64 << 20
function R.proc(S, sp)
  local r1, w1, r2, w2, r3, w3
  local fds = {}
  local function pipe()
    local r, w = vp.pipe()
    if not r then
      for _, f in pairs({r1, w1, r2, w2, r3, w3}) do vp.close(f) end
      error("pipe: " .. tostring(w), 0)
    end
    return r, w
  end
  if sp.input then
    r1, w1 = pipe()
    vp.nonblock(w1)
    fds[0] = r1
  end
  if sp.out then
    r2, w2 = pipe()
    fds[sp.pipeerr and 2 or 1] = w2
  end
  if sp.err then
    r3, w3 = pipe()
    fds[sp.pipeerr and 1 or 2] = w3
  end
  local code = sp.code or R.worker(sp.argv and ARGV or SRC)
  local okl, id = pcall(R.launchfds, sp.state or S, code, fds, sp.args
    or {argv = sp.argv, rd = sp.rd, src = sp.src, dialect = sp.dialect})
  if not okl then
    for _, f in ipairs{r1 or -1, w1 or -1, r2 or -1, w2 or -1, r3 or -1, w3 or -1} do
      if f >= 0 then vp.close(f) end
    end
    error(id, 0)
  end
  if r1 then vp.close(r1) end
  if w2 then vp.close(w2) end
  if w3 then vp.close(w3) end
  local P = {id = id, out = r2, err = r3, errcap = sp.err}
  local nx, cl, wbuf, wpos = sp.input, sp.inclose, "", 0
  local wait, errmax, errt, errn = sp.wait, sp.errmax or ERRMAX, {}, 0
  local function closew()
    if w1 then
      vp.close(w1)
      w1 = nil
    end
  end
  local function closein()
    if cl then
      local c = cl
      cl = nil
      c()
    end
    nx = nil
  end
  local function errdone()
    if errn > 0 then
      P.errbuf = table.concat(errt)
      errt = {}
      errn = -1
    end
  end
  -- Propagate side-pipe readiness through upstream readers. Only nil
  -- without the readiness flag ends the input.
  function P.read(side)
    while P.out or P.err or w1 do
      -- Empty chunks leave nothing to poll for on stdin. Pull through to data or EOF.
      while w1 and wpos >= #wbuf do
        local chunk, ready = nx(side)
        if ready then return nil, true end
        wbuf, wpos = chunk or "", 0
        if not chunk then
          closew()
          closein()
        end
      end
      local ps, m = {}, {}
      if P.out then
        ps[1] = {fd = P.out}
        m[1] = "out"
      end
      if P.err then
        ps[#ps + 1] = {fd = P.err}
        m[#ps] = "err"
      end
      if side then
        ps[#ps + 1] = {fd = side}
        m[#ps] = "side"
      end
      if w1 and wpos < #wbuf then
        ps[#ps + 1] = {fd = w1, w = true}
        m[#ps] = "w"
      end
      if #ps > 0 then
        local r, why, no
        if wait then
          r = wait{fds = ps}
          if r and not next(r) then r = nil end
        else
          r, why, no = vp.poll(ps, -1)
          if not r and no ~= 4 then R.die(S, "poll: " .. tostring(why), 2) end
        end
        if not r then
          checksig(S)
        else
          for k = 1, #ps do
            if r[k] then
              if m[k] == "side" then
                return nil, true
              elseif m[k] == "w" then
                local n = vp.writesome(w1, wbuf, wpos)
                if not n then
                  vp.pending(13)
                  wbuf, wpos = "", 0
                  closew()
                  closein()
                else
                  wpos = wpos + n
                end
              else
                local d = vp.read(P[m[k]])
                if not d or d == "" then
                  vp.close(P[m[k]])
                  P[m[k]] = nil
                  if m[k] == "err" then errdone() end
                elseif m[k] == "out" then
                  return d
                else
                  errn = errn + #d
                  errt[#errt + 1] = d
                  if errn > errmax then
                    errt, errn = {}, 0
                    P.finish(false)
                    error("the command's error output is larger than " .. errmax .. " bytes", 0)
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  function P.finish(natural)
    closew()
    closein()
    for _, k in ipairs{"out", "err"} do
      if P[k] then
        vp.close(P[k])
        P[k] = nil
      end
    end
    errdone()
    if P.id then
      if not natural then vp.kill(P.id, R.endsig(S)) end
      -- the end of the process through the caller's wait first: R.waitfor then returns at once
      if wait then
        while true do
          local _, e = wait{jobs = {P.id}}
          if e and e[1] then break end
          checksig(S)
        end
      end
      P.status, P.result = R.waitfor(S, P.id)
      P.sig = S.wsig
      P.id = nil
    end
    return P.status, P.result
  end
  return P
end
-- a trap is set (not only ignored): the shell stays around its last command to run it (an ignored signal stays ignored
-- across exec)
function R.trapset(S, job)
  for name, v in pairs(S.traps) do
    if v ~= "" and not (job and name == "ERR") then return true end
  end
  return false
end
-- the name a strand takes when it runs argv as its last command (as exec would), known before it starts; nil when
-- unsure
local function execname(S, argv)
  if not S.bash or #hooks > 0 or R.isoall then return nil end
  if R.trapset(S) then return nil end
  local kind = R.resolve(S, argv[1])
  if kind ~= "lua" and kind ~= "external" and kind ~= "applet" then return nil end
  return concat(argv, " ")
end
-- `cmd args &` with literal words and nothing around it: the job is the command itself, spawned as bash's child
-- would exec it (no shell process in between); a utility of ours runs as our binary under its name. Anything else,
-- or a launch that fails (its message is the job's), goes through a process of the shell
local function bgdirect(S, ew, pg)
  if S.restricted or not ew or not DSH_CHILD or #hooks > 0 or R.isoall or R.trapset(S) then return nil end
  local kind, impl, fc = R.resolve(S, ew[1])
  local av = table.move(ew, 1, #ew, 1, {})
  if fc == "collate" and (vp.untrusted() or fbenv("DSH_NOFALLBACK") or fbenv("DSH_FALLBACK_LOG")) then return nil end
  -- A direct C utility process would skip the runtime's option checks: a call ours does not support goes through a
  -- process of the shell, whose R.exec hands it over or refuses it
  if kind == "applet" and not R.accepts[ew[1]](av) then return nil end
  -- bash's forked child execs it: SHLVL one lower, and _ its path (R.launch); ex is environ's extra
  local ex
  if S.bash then
    ex = {_ = kind == "external" and impl or R.which(S, ew[1]) or ew[1]}
    local l = R.shlvlexec(S)
    if l then ex.SHLVL = l end
  end
  if kind == "external" then
    local st = vp.stat(impl)
    if not st or st.type ~= "f" or not vp.access(impl, "x") then return nil end
    local k = R.shebang(impl, nil, S)
    if k == "sh" or k == "text" or k == "bash" then return nil end
    -- a script of ours runs in our shell
    return (vp.spawn(impl, av, environ(S, ex), nil, nil, nil, pg, true))
  end
  if kind == "applet" or (kind == "lua" and ew[1] ~= "sh" and ew[1] ~= "bash") then
    return (vp.spawn("/proc/self/exe", av, utilenv(S, ew[1], ex), nil, nil, true, pg, true))
  end
end
function R.bg(S, fn, text, ew, keep0, late)
  -- a process (a job); ew: its words when it is one simple command (launched directly)
  -- keep0: standard input was redirected for it (bash): it keeps it instead of /dev/null; so does a bash job in a stage
  -- reading a pipe
  -- late (bash, a simple command with words to expand): the job expands them on the standard input it inherited and
  -- takes /dev/null for the command (R.simple, after prefix assignments)
  local s0
  local nul = not S.opts.monitor and not keep0 and not S.pipein
  if nul and late then
    S.bgnull = "launch"
  elseif nul then
    s0 = save(S, 0)
    local n = vp.open("/dev/null", "r")
    if n then
      vp.dup2(n, 0)
      vp.close(n)
    end
  end
  local pg = S.opts.monitor or nil
  -- (bash: a simple command started in a loop is in it still: break there ends the job; a group or subshell not)
  -- (S.injob: inside a job with a group of its own, its commands stay in that group, as bash runs a job's subshell
  -- without job control)
  local ok, id = true, bgdirect(S, ew, pg)
  if not id then
    S.bgloops = S.bash and S.bgsimple and S.loops or nil
    local oij = S.injob
    S.injob = S.injob or pg
    ok, id = pcall(R.strand, S, fn, nil, true, nil, nil, pg)
    S.injob = oij
    S.bgloops = nil
  end
  if ok and ew then
    local nm = execname(S, ew)
    if nm then vp.setname(nm, id) end
  end
  S.bgnull = nil
  if s0 then
    vp.dup2(s0, 0)
    vp.close(s0)
  elseif s0 == false then
    vp.close(0)
  end
  if not ok then error(id, 0) end
  S.bang = id
  local n = R.addjob(S, {id = id, pg = S.opts.monitor or nil, text = text})
  -- an interactive shell names the job it started (POSIX 2.9.3.1: "[%d] %d\n" on standard error); not in a subshell
  if S.prompt and S.opts.monitor and not S.sub then vp.write(2, "[" .. n .. "] " .. id .. "\n") end
  S.st = 0
  return 0
end
-- a job's launch, launch(): without job control it starts with SIGINT and SIGQUIT ignored, as an asynchronous list does
-- (POSIX 2.11); S.bgign: the shell's own doing, which a trap in the job undoes. The shell itself does not ignore them:
-- one that comes meanwhile is taken after the launch (a Ctrl-C into a loop that starts jobs was lost)
function R.bglaunch(S, launch)
  local obg, add = S.bgign, {}
  for n = 2, 3 do
    if not S.opts.monitor and S.traps[n] ~= "" then
      add[#add + 1] = n
      if not R.startign(S, n) then
        S.bgign = S.bgign == obg and setmetatable({}, {__index = obg}) or S.bgign
        S.bgign[n] = true
      end
    end
  end
  return R.held(function()
    vp.kidsignore(table.unpack(add))
    local ok, e = pcall(launch)
    vp.kidsignore()
    S.bgign = obg
    if not ok then error(e, 0) end
    return e
  end)
end
-- sh's asynchronous list
function R.shbg(S, fn, text)
  return R.bglaunch(S, function() return R.bg(S, fn, text) end)
end
-- all that r gives until its end; nil, message: it cannot be read
local function drain(S, r)
  local t = {}
  while true do
    local d, e, no = vp.read(r, 65536)
    if d == "" then return concat(t) end
    if d then
      t[#t + 1] = d
    elseif no == 4 then -- EINTR: a signal waits; its trap runs after the command
      checksig(S)
    else
      return nil, "command substitution: its output cannot be read: " .. tostring(e)
    end
  end
end
R.csub = R.watched(function(S, fn)
  -- (bash: a command substitution is still in the loop around it: break or continue ends it)
  local r, w = vp.pipe()
  if not r then R.die(S, "pipe: " .. tostring(w), 2) end
  S.keeploops = S.bash and "c" or nil
  local ia = S.inasg
  S.inasg = nil
  -- (the command being expanded is not the substitution's final command: its strand starts with none marked)
  local tl, os = S.tail, S.oneshot
  S.tail = nil
  S.oneshot = nil
  -- In sh the outer test exempts the parent command from errexit. Tests inside the substitution start afresh.
  local ne = S.noerr
  if not S.bash then S.noerr = 0 end
  local ok, id = pcall(R.stage, S, fn, nil, w)
  S.noerr = ne
  S.tail = tl
  S.oneshot = os
  S.inasg = ia
  S.keeploops = nil
  vp.close(w)
  if not ok then
    vp.close(r)
    error(id, 0)
  end
  local td = S.trapdefer
  S.trapdefer = true
  local okr, o, lost = pcall(drain, S, r)
  vp.close(r)
  if not okr then -- (Ctrl-C at the prompt: the shell goes on, and the error may come from any instruction of drain)
    S.trapdefer = td
    error(o, 0)
  end
  local okw, cst = pcall(R.waitfor, S, id)
  S.trapdefer = td
  if not okw then error(cst, 0) end
  if lost then R.die(S, lost, 2) end -- never a part of the output for the whole
  S.csubst = cst
  if not (S.inasg and S.opts.posix) then S.st = cst end
  -- (bash, not interactive: a substitution SIGINT killed is as if the shell had it, its trap runs or it dies of it)
  if S.bash and not S.inter and S.wsig == 2 then __onsignal(2) end
  -- bash drops a NUL and tells so, once for the substitution
  if not S.zsh and o:find("\0", 1, true) then
    if S.bash then R.bx.say(S, "warning: command substitution: ignored null byte in input") end
    o = o:gsub("%z", "")
  end
  return (o:gsub("\n+$", ""))
end)
-- process substitution building block: returns a /dev/fd path that applets and externals both understand
-- the highest free descriptor at or below 63 (where bash puts process substitutions and coprocs)
-- Under an open-files limit at or below 64 (bash's own, which for us is the one ulimit set for this strand's commands,
-- or the process's) bash cannot go there and keeps the lowest free one, as do we
function R.hifd()
  local so = vp.rlimit(7)
  if so < 0 or so > 63 then
    for t = 63, 10, -1 do
      if not vp.dup2(t, t) then return t end
    end
  end
  -- The preferred range can be full even with a large open-files limit.
  local t = 3
  while vp.dup2(t, t) do
    t = t + 1
  end
  return t, so
end
-- a process substitution outlives the command (exec > >(tee log) keeps draining after the shell is gone): a
-- process, not a strand
-- (bash: a process substitution is still in the loop around it, as a command substitution is)
function R.psub(S, fn, mode)
  local r, w
  if mode == "=" then
    -- zsh =(...) is seekable and complete before the consumer starts.
    w, r = R.tmpfds(R.get(S, "TMPDIR") or "/tmp")
    if not w then R.die(S, "process substitution: " .. tostring(r), 2) end
  else
    r, w = vp.pipe()
    if not r then R.die(S, "pipe: " .. tostring(w), 2) end
  end
  local id, fd, ok
  S.keeploops = S.bash and "c" or nil
  if mode == "<" or mode == "=" then
    ok, id = pcall(R.stage, S, fn, nil, w, mode == "<")
    vp.close(w)
    fd = r
  else
    ok, id = pcall(R.stage, S, fn, r, nil, true)
    vp.close(r)
    fd = w
  end
  S.keeploops = nil
  if not ok then
    vp.close(fd)
    error(id, 0)
  end
  if mode == "=" then
    local waited, err = pcall(R.waitfor, S, id)
    if not waited then
      vp.close(fd)
      error(err, 0)
    end
    id = nil
  end
  local t, limit = R.hifd()
  local moved, err
  if limit and limit >= 0 and t >= limit then
    err = "Too many open files"
  else
    moved, err = vp.dup2(fd, t)
  end
  vp.close(fd)
  if not moved then R.die(S, "process substitution: " .. err, 2) end
  return "/dev/fd/" .. t, t, id
end

R.toplevel = toplevel
