-- runtime.lua - the dialect-neutral ABI (experiment). SPDX-License-Identifier: MIT
-- S = shell state: plain data only, so it can be deep-copied into a new strand.
R = {}
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local LIB = DSH_LIB or "."
-- a sh or bash script that ends leaves its & jobs running ("leave") or waits for them ("wait", lib/rt/exitjobs.lua): the
-- one place for the default of DSH_EXIT_JOBS (build.sh)
R.exitjobs = "leave"
-- embedded shell defaults
if not vp.libembedded() then
  local exe = vp.realpath("/proc/self/exe")
  local file = exe and io.open(exe:match("^.*/") .. "shell-defaults", "rb")
  if file then
    local jobs
    R.shmode, jobs = (file:read("l") or ""):match("^(%S*) ?(.*)")
    if jobs ~= "" then R.exitjobs = jobs end
    if file:read("l") == "x" then R.defaultpath = file:read("a") end
    file:close()
  end
end
local pathready = false
function R.initialpath()
  if not pathready and R.defaultpath then
    R.defaultpath = R.need("defaultpath").expand(R.defaultpath)
  end
  pathready = true
  return R.defaultpath
end
function R.bashsh(S)
  return (R.get(S, "DIALECTSH_SH") or R.shmode) == "bash"
end
local SIG = {
  URG = 23, WINCH = 28, TTIN = 21, TTOU = 22, IO = 29, XCPU = 24, XFSZ = 25, VTALRM = 26, PROF = 27, SYS = 31, TRAP = 5,
  BUS = 7, STKFLT = 16, PWR = 30, HUP = 1, INT = 2, QUIT = 3, ILL = 4, ABRT = 6, FPE = 8, KILL = 9, USR1 = 10,
  SEGV = 11, USR2 = 12, PIPE = 13, ALRM = 14, TERM = 15, CHLD = 17, CONT = 18, STOP = 19, TSTP = 20
}
local SIGN = {}
for k, v in pairs(SIG) do SIGN[v] = k end
R.SIG, R.SIGN = SIG, SIGN

-- control flow: tagged tables, never strings
local function throw(k, n, lvl) error({k = k, n = n, lvl = lvl}, 0) end
R.throw = throw
function R.newstate(env)
  return {
    vars = {}, funcs = {}, opts = {}, traps = {}, pos = {}, arg0 = "dialectsh", st = 0, jobs = {}, frames = {},
    noerr = 0, depth = 0, dialect = "sh"
  }
end
-- the library loader ------------------------------------------------------
-- a library file of ours: compiled once per process tree (vp.chunk keeps the bytecode; a child strand gets the
-- parent's). Only files under LIB, loaded here as text, go in. The bytecode is made (string.dump) only when another
-- state may want it: before a strand starts (R.strand), when the compile cache takes the library's fingerprint,
-- or when the file is asked for again; a shell that starts none (most) does not pay for it. A release build keeps
-- none: every state takes the bytecode from the binary itself, as this one did, and dumping it would be all cost
local pend, npend = {}, 0
local EMB = vp.libembedded()
function R.chunkflush()
  if npend == 0 then return end
  for p, f in pairs(pend) do vp.chunk(p, string.dump(f)) end
  pend, npend = {}, 0
end
-- env nil: the global one (an explicit nil would be taken)
local function libload(path, env)
  if pend[path] then R.chunkflush() end
  local bc = vp.chunk(path)
  if bc then
    if env then return load(bc, "@" .. path, "b", env) end
    return load(bc, "@" .. path, "b")
  end
  local f, e = vp.libload(path, env)
  if f and not EMB then
    pend[path] = f
    npend = npend + 1
  end
  return f, e
end
R.libload = libload
-- R.held(f): f() with signals held; those that came are taken after, in order
function R.held(f)
  if R.holdsig then return f() end
  R.holdsig = true
  R.heldsig = {}
  local ok, m = pcall(f)
  R.holdsig = nil
  local h = R.heldsig
  R.heldsig = nil
  for _, n in ipairs(h) do __onsignal(n) end
  if not ok then error(m, 0) end
  return m
end
-- R.loadmain(f): f() with signals held, for what it loads. The collector waits meanwhile
-- (as it does while core/vp.c makes a state): what loading a library file makes stays, so a cycle would only walk
-- it; it runs again after the outermost load, unless it was stopped already
function R.loadmain(f)
  if R.loading then return f() end
  return R.held(function()
    R.loading = true
    local gc = collectgarbage("isrunning")
    if gc then collectgarbage("stop") end
    local ok, m = pcall(f)
    if gc then collectgarbage("restart") end
    R.loading = nil
    if not ok then error(m, 0) end
    return m
  end)
end
local rtmods = {}
function R.need(n)
  local m = rtmods[n]
  if m == nil then
    -- (compiled inside the load too: what compiling makes stays as well)
    m = R.loadmain(function() return assert(libload(LIB .. "/rt/" .. n .. ".lua"))() end)
    rtmods[n] = m or true
  end
  return rtmods[n]
end
function R.pure(n) return R.need("../pure/" .. n) end

-- variables ---------------------------------------------------------------
-- IFS's characters: in a multibyte locale (sh and bash) a UTF-8 sequence is one character, which splits and joins whole
-- R.chat: the character at byte i of s (mbm: that locale); R.ifs1: the first character of IFS, which joins $*
local LEAD = {}
for b = 0xC2, 0xDF do LEAD[b] = 2 end
for b = 0xE0, 0xEF do LEAD[b] = 3 end
for b = 0xF0, 0xF4 do LEAD[b] = 4 end
function R.chat(mbm, s, i)
  if mbm then
    local l = LEAD[s:byte(i) or 0]
    if l then
      local c = s:sub(i, i + l - 1)
      if #c == l and utf8.len(c) == 1 then return c end
    end
  end
  return s:sub(i, i)
end
function R.ifsmb(S, ifs)
  if S.bash then return R.bx.ismb(S) end
  return S.dialect == "sh" and ifs:find("[\128-\255]") and R.bx.ismb(S)
end
function R.ifs1(S, ifs)
  if ifs == nil then return " " end
  return R.chat(R.ifsmb(S, ifs), ifs, 1)
end
-- (bash: a name reference is followed: declare -n IFS=sep splits at $sep)
local function getv(S, n)
  local v = S.vars[n]
  if v and v.n and S.bash then return R.bx.scalar(S, n) end
  if v then
    local x = v.v
    if x == nil and v.a then
      return v.a[0]
    elseif x == nil and v.A then
      return v.A["0"]
    end
    return x
  end
end
R.getv = getv
function R.get(S, n)
  -- value or nil if unset
  local c = n:byte()
  if not c then return nil end
  -- (a set plain variable: no special parameter, dynamic name or reference to look at)
  if c >= 65 and not S.zsh then
    local v = S.vars[n]
    if v and not v.n and v.v ~= nil then return v.v end
  end
  if c >= 48 and c <= 57 then
    local i = tonumber(n)
    if i == 0 then return S.arg0 end
    return S.pos[i]
  end
  if n == "?" then
    return tostring(S.st)
  elseif n == "#" then
    return tostring(#S.pos)
  elseif n == "$" then
    return tostring(S.pid)
  elseif n == "!" then
    return S.bang and tostring(S.bang) or nil
  elseif n == "-" and S.bash then
    return R.bx.dashflags(S)
  elseif n == "-" then
    local o = {}
    for k, f in pairs({
          errexit = "e", nounset = "u", noglob = "f", xtrace = "x", noexec = "n", allexport = "a", noclobber = "C",
          verbose = "v", monitor = "m", errtrace = "E", hashall = "h", utf8 = "U"
        }) do
      if S.opts[k] then o[#o + 1] = f end
    end
    if S.inter then o[#o + 1] = "i" end
    table.sort(o)
    return concat(o)
  elseif n == "*" or n == "@" then
    if #S.pos == 0 then return nil end
    local ifs = getv(S, "IFS")
    return concat(S.pos, R.ifs1(S, ifs))
  elseif n == "PIPESTATUS" and S.dialect == "sh" and not S.vars[n] then
    return tostring(S.pipestatus and S.pipestatus[1] or S.st)
  elseif n == "status" and S.zsh then
    return tostring(S.st)
  elseif n == "LINENO" and not S.vars.LINENO and not (S.undyn and S.undyn.LINENO) then
    return tostring(S.line or 1)
  end
  return getv(S, n)
end
-- the start of a message of sh (dash's form): "$0: LINE: " while a line of the script runs, else "$0: "
function R.shpfx(S)
  local l = S.dialect == "sh" and not S.inter and S.line
  return (S.arg0 or "sh") .. ": " .. (l and l .. ": " or "")
end
function R.die(S, msg, code)
  if S.bash then
    R.bx.say(S, msg)
    error({k = "exit", n = code or 2, err = true}, 0)
  end
  vp.write(2, R.shpfx(S) .. msg .. "\n")
  error({k = "exit", n = code or 2, err = true}, 0)
end
function R.set(S, n, v)
  local x = S.vars[n]
  if S.bash then return R.bx.assign(S, n, nil, false, v) end
  if n == "PATH" then S.owncache = nil end
  if x then
    if x.ro then R.die(S, n .. ": is read only", 2) end
    if x.assoc then R.die(S, n .. ": associative assignment needs a key") end
    if n == "OPTIND" then x.go = nil end
    if x.ibase or x.width then v = R.need("sh_typeset").assign(S, x, v) end
    x.v = v
    if S.opts.allexport then x.x = true end
  else
    S.vars[n] = {v = v, x = S.opts.allexport or nil}
  end
end
function R.sv(S, n)
  local v = R.get(S, n)
  if v == nil then
    if S.opts.nounset and n ~= "@" and n ~= "*" then R.die(S, n .. ": parameter not set", 2) end
    return ""
  end
  return v
end
-- extra: name -> value, over the variable of that name; false: the command does not get it
local function environ(S, extra)
  local e, i = {}, 0
  -- (not a global variable a function's reference to its own name holds meanwhile, hidden by that local: bx.upref)
  for k, v in pairs(S.vars) do
    if v.x and not v.items and v.v ~= nil and k:byte() ~= 0 and not (extra and extra[k] ~= nil)
        and not (k == "_" and S.bash) then
      local t = v.s or (type(v.v) ~= "table" and tostring(v.v))
      if t then
        if S.zsh and (v.uc or v.lc) then t = R.bx.casefold(S, v, t) end
        i = i + 1
        e[i] = k .. "=" .. t
      end
    end
  end
  -- (bash: the environment takes, for each name, the innermost variable that is exported and set: a local that is
  -- not exported, or declared and not set, hides nothing; one that is an array, empty too, is passed as nothing)
  if S.bash and S.frames and #S.frames > 0 then
    local function isset(o)
      return o.v ~= nil or (o.a and (next(o.a) or not o.decl)) or (o.A and (next(o.A) or not o.decl))
    end
    for k, v in pairs(S.vars) do
      if not (v.x and isset(v)) and not (extra and extra[k] ~= nil) and not (k == "_") then
        for f = #S.frames, 1, -1 do
          local o = S.frames[f][k]
          if o ~= nil then
            if not o then break end
            if o.x and isset(o) then
              if o.v ~= nil and type(o.v) ~= "table" then
                i = i + 1
                local value = o.s or tostring(o.v)
                if S.zsh and (o.uc or o.lc) then value = R.bx.casefold(S, o, value) end
                e[i] = k .. "=" .. value
              end
              break
            end
          end
        end
      end
    end
  end
  if S.bash and S.dynx then
    for k, on in pairs(S.dynx) do
      if on and on ~= "given" and not S.vars[k] and not (extra and extra[k] ~= nil) then
        local t = R.bx.dynv(S, k)
        if t then
          i = i + 1
          e[i] = k .. "=" .. t
        end
      end
    end
  end
  if extra then
    for k, v in pairs(extra) do
      if v then
        i = i + 1
        e[i] = k .. "=" .. v
      end
    end
    -- (the core adds the start-only names: for a host's program behind a call of ours few of them, core/vp_env.c)
    if extra["BASH_FUNC_*"] == false then e[0] = true end
  end
  -- bash: a utility of ours that runs now has its own path as _ (over a variable or assignment named _); what it
  -- starts gets its own (extra._, from R.launch)
  if S.bash and S.cmdpath and not (extra and extra._) then
    local j = nil
    for n = 1, i do
      if e[n]:sub(1, 2) == "_=" then
        j = n
        break
      end
    end
    if not j then
      i = i + 1
      j = i
    end
    e[j] = "_=" .. S.cmdpath
  end
  if S.bash then
    for k, on in pairs(S.fexp or {}) do
      if on and S.funcs[k] and S.ftext and S.ftext[k] then
        i = i + 1
        e[i] = "BASH_FUNC_" .. k .. "%%=() " .. (S.fetext and S.fetext[k] or S.ftext[k])
      end
    end
  end
  if S.fenv then
    for k, b in pairs(S.fenv) do
      if not (S.bash and S.fexp and S.fexp[k]) then
        i = i + 1
        e[i] = "BASH_FUNC_" .. k .. "%%=" .. b
      end
    end
  end
  -- (what came in the environment under a name no variable can have: passed on as it came, bash)
  if S.envraw then
    for _, kv in ipairs(S.envraw) do
      local k = kv:match("^([^=]*)")
      if not (extra and extra[k] ~= nil) then
        i = i + 1
        e[i] = kv
      end
    end
  end
  return e
end
-- the environment of a program the shell starts or becomes: after exec -c it is empty. (The host's program behind a
-- call of ours has the system's PATH then too, and the mark: with neither, a sh it starts may look in "." and has the
-- session's start values. lib/rt/hostenv.lua)
function R.execenv(S, extra)
  if not (S.execopt and S.execopt.c) then return environ(S, extra) end
  if extra and extra["BASH_FUNC_*"] == false then return {[0] = true, "PATH=" .. extra.PATH} end
  return {}
end
-- In a bash or zsh session the command name bash is this program's bash, also where a utility of ours starts it
-- (nohup bash, find -exec bash). A utility that runs as a process of its own learns that from this entry of its
-- environment. Every utility gets it, not a list of those known to start commands: one left out of such a list
-- would start the host's bash, without the policy or the untrusted mode. Without an '=' the entry cannot be a
-- variable assignment, and it is never exported to the command a utility starts.
local bashpath = "@dialectsh:bash-path"
local function hasbashpath(list)
  for _, e in ipairs(list) do
    if e == bashpath then return true end
  end
end
-- the environment of the utility (or shell of ours) name, started by S as a process or an applet thread
local function utilenv(S, name, extra)
  local e = environ(S, extra)
  if (S.bash or S.bashpath) and name ~= "sh" and name ~= "bash" then e[#e + 1] = bashpath end
  return e
end
-- an environment taken in by a fresh state: variables, exported; functions passed as BASH_FUNC_name%%; what names
-- neither, kept to pass on
function R.importenv(N, list)
  for _, kv in ipairs(list) do
    local k, v = kv:match("^([^=]*)=(.*)$")
    if k then
      if k:match("^[%a_][%w_]*$") then
        N.vars[k] = {v = v, x = true}
      else
        local f = k:match("^BASH_FUNC_(.-)%%%%$")
        if f then
          N.fenv = N.fenv or {}
          N.fenv[f] = v
        else
          N.envraw = N.envraw or {}
          N.envraw[#N.envraw + 1] = kv
        end
      end
    end
  end
end
function R.envstate(S, extra)
  local N = R.newstate()
  R.importenv(N, environ(S, extra))
  return N
end
-- what a shell sets at startup over its environment: IFS and OPTIND (exported still when they came so), PWD when it
-- does not name the directory it is in (cwd). In a directory that was removed there is no name to set: what was
-- inherited stays as the variable, and N.cwd, which says where the shell is, stays unset
function R.startvars(N, cwd)
  -- A fresh shell inherits the current ignores. Subshells copy this snapshot even across a process launch.
  N.startign = {}
  for _, n in ipairs(vp.ignored()) do N.startign[n] = true end
  local function set(n, v)
    local o = N.vars[n]
    N.vars[n] = {v = v, x = o and o.x or nil}
  end
  set("IFS", " \t\n")
  set("OPTIND", "1")
  set("DIALECTSH_VERSION", R.VERSION)
  local pw = N.vars.PWD and N.vars.PWD.v
  -- (what was inherited, for bash: R.bashpwd)
  N.pwdin = pw
  N.pwdcwd = cwd
  N.pwdset = nil
  if not (pw and pw:sub(1, 1) == "/" and not (pw .. "/"):find("/%.%.?/")
        and (function()
          local x, y = vp.stat(pw), vp.stat(cwd or ".")
          return x and y and x.ino == y.ino and x.dev == y.dev
        end)()) then
    local _, no
    pw = cwd
    if not pw then pw, _, no = vp.getcwd() end
    if no ~= 2 or not N.vars.PWD then N.vars.PWD = {v = pw, x = true} end -- (2: ENOENT)
  end
  N.cwd = pw
end
-- bash: an inherited PWD that names the working directory is kept, as it came, the shell's own name for it its
-- canonical
-- form; one that does not gives way to the directory's real path
function R.bashpwd(N)
  if N.pwdset or N.pwdin == nil and N.pwdcwd == nil then return end
  N.pwdset = true
  local pw, cwd = N.pwdin, N.pwdcwd
  local function same(p)
    local x, y = vp.stat(p), vp.stat(cwd or ".")
    return x and y and x.ino == y.ino and x.dev == y.dev
  end
  -- (checked as written, /bin/.. the system's walk; known then by its canonical name, ., .. and repeated / gone)
  local pn = pw
  if pw and pw:sub(1, 1) == "/" then
    local t = {}
    for c in pw:gmatch("[^/]+") do
      if c == ".." then
        t[#t] = nil
      elseif c ~= "." then
        t[#t + 1] = c
      end
    end
    pn = "/" .. concat(t, "/")
  end
  if pn and pn:sub(1, 1) == "/" and same(pw) then
    local o = N.vars.PWD
    N.vars.PWD = {v = pw, x = o and o.x or true}
    N.cwd = pn
  else
    local d = (cwd and vp.realpath(cwd)) or vp.getcwd()
    if d then
      N.vars.PWD = {v = d, x = true}
      N.cwd = d
    end
  end
end
-- what a command started now gets (exported functions too)
R.environ = environ

-- word expansion, patterns, parameters, assignments and arithmetic (R.fields, R.str, R.pat, R.param, R.arith ...):
-- lib/rt/expand.lua, loaded here
R.need("expand")

-- the policy and its hooks, guarded opens and temp files, redirections (R.eventmode, R.hook, R.open, R.redirs,
-- R.with ...): lib/rt/policy.lua, loaded here; __reset reads its hooks list
local hooks = R.need("policy").hooks

-- status & errexit ----------------------------------------------------------
-- (zsh: ERR_RETURN in a function counts from where the function was called: a function tested by if still returns at a
-- failure, S.zerrbase)
function R.status(S, n)
  local pf = S.psfresh
  if S.dialect == "sh" and not pf then S.pipestatus = nil end
  S.st = n
  S.nost = nil
  -- (S.pendlast: the id of the command whose last word S.pendarg is, rt/bash_simple.lua)
  local pl = S.pendlast
  if pl then
    S.lastarg = S.pendarg
    S.pendlast = nil
  end
  local ne = S.noerrst
  S.noerrst = nil
  if n ~= 0 and S.traps.ERR and not ne and S.noerr == 0 and not S.inerr and S.noerrt ~= S.depth
        and (S.depth == 0 or S.bash or S.dialect == "sh" and S.opts.errtrace) then
    S.inerr = true
    if pl then S.errfor = pl end
    local l = S.traps.ERR
    local tp, ps, ots = S.trapping, S.pipestatus, S.trapst
    S.trapst = {n, S.depth}
    if not S.psfresh then S.pipestatus = nil end
    S.trapping = true
    S.xlev = (S.xlev or 0) + 1
    local ok, e = pcall(R.eval, S, l, nil, "trap", S.line)
    S.xlev = S.xlev - 1
    S.trapping = tp
    S.pipestatus = ps
    S.trapst = ots
    S.inerr = nil
    S.st = n
    if not ok
          and not (S.bash and type(e) == "table" and (e.k == "break" or e.k == "cont") and S.opts.errexit
            and S.noerr == 0) then
      error(e, 0)
    end
  end
  S.psfresh = nil
  if n ~= 0 and S.zsh and S.noerr == (S.zerrbase or 0) and not S.trapping and R.bx.Z.opt(S, "errreturn") then
    if S.depth > 0 then error({k = "ret", n = n}, 0) end
    error({k = "exit", n = n, ee = true}, 0)
  end
  if n ~= 0 and S.opts.errexit and S.noerr == 0 then
    if S.bash and S.depth > 0 then
      if not pf then S.pipestatus = nil end
      n = R.bx.errexittrap(S, n)
    end
    error({k = "exit", n = n, ee = true}, 0)
  end
  if S.trapq and not S.trapdefer then R.runtraps(S) end
  return n
end
function R.cond(S, fn)
  S.noerr = S.noerr + 1
  local ok, e = pcall(fn, S)
  S.noerr = S.noerr - 1
  if not ok then error(e, 0) end
  return S.st == 0
end
-- a builtin's output: a failed write is kept for the command (bash reports it once the builtin is done)
function R.out(t)
  local ok, e, no = vp.write(1, t)
  if not ok then
    local S = R.cur
    if S and not S.wfail then S.wfail = {e, no} end
  end
  return ok, e, no
end
-- sh: a builtin's output that could not be written is told, and the builtin fails (a closed pipe: the signal tells,
-- unless PIPE is trapped or ignored, also when ignored at startup)
function R.wtold(S, no) return no ~= 32 or S.traps[13] ~= nil or R.startign(S, 13) end
function R.shwfail(S, name)
  local w = S.wfail
  S.wfail = nil
  if not R.wtold(S, w[2]) then return 1 end
  R.say(S, name .. ": write error: " .. tostring(w[1]))
  return 1
end
function R.loop(S, body)
  -- returns true to stop
  S.loops = (S.loops or 0) + 1
  local ok, e = pcall(body, S)
  S.loops = S.loops - 1
  if ok then return false end
  -- (a jump out of every loop by a failed break or continue, bash: the loop fails, errexit as for a command, no ERR
  -- trap)
  if type(e) == "table" and (e.k == "break" or e.k == "cont") and e.fail and not (e.n > 1 and S.loops > 0) then
    S.noerrst = true
    R.status(S, S.st or 1)
    return true
  end
  if type(e) == "table" then
    if e.k == "break" then
      if e.n > 1 and S.loops > 0 then throw("break", e.n - 1) end
      return true
    elseif e.k == "cont" then
      if e.n > 1 and S.loops > 0 then throw("cont", e.n - 1) end
      -- continue bypasses the normal check after a simple command.
      if S.dialect == "sh" then R.checksig(S) end
      return false
    end
  end
  error(e, 0)
end
-- the while, until and for runners the compilers emit (R.whilel, R.forl): lib/rt/loops.lua, loaded here
R.need("loops")

-- strands, signal delivery, waiting, pipelines, processes, background jobs and substitutions (R.strand, R.waitfor,
-- R.pipeline, R.bg, R.csub, __strand, __onsignal ...): lib/rt/strands.lua, loaded here
R.hasbashpath, R.utilenv = hasbashpath, utilenv
R.need("strands")
-- A trapped CHLD or WINCH that comes while a utility of ours reads in the shell's strand, or opens a FIFO, is not the end
-- of its input nor an error: the call goes on, and the trap waits for the end of the command (S.trapdefer); the program
-- it stands for would not notice it. While a signal that would end the utility is trapped, it runs in a strand of its
-- own (rt/apart.lua), so this holds back none that is to end it; an untrapped one ends the shell as before
for _, name in ipairs {"read", "open"} do
  local call, EINTR = vp[name], 4
  vp[name] = function(...)
    local u = R.apart or R.inplace
    if u and u.sig then R.throw("sig", u.sig) end
    local got, why, no = call(...)
    while no == EINTR and not got and R.cur and (R.cur.trapdefer or R.apart) do
      R.checksig(R.cur)
      got, why, no = call(...)
    end
    return got, why, no
  end
end

-- eval / source in any dialect -------------------------------------------------
R.frontends = {}
-- by dialect: what its runtime does with the frontend as soon as that is loaded, before or after the runtime itself
R.onfrontend = {}
-- no memory for it: Lua's own error, which names no place. A pcall that goes on after an error (a prompt shown as
-- written, a value taken as text) must not go on after this one: what did not run would be lost without a word
function R.isnomem(e)
  return type(e) == "string" and string.find(e, "^not enough memory$") ~= nil
    or type(e) == "string" and string.find(e, "^[^\n]*:%d+: not enough memory$") ~= nil
end
function R.nomem(e)
  if R.isnomem(e) then error(e, 0) end
end
-- a trap's action is read when it runs, a clean-up at the very end. What reads it is loaded when the trap is set: where
-- it does not fit, `trap` says so, and nothing that counts on the trap has run
function R.trapparser(S)
  if S.bash or S.dialect == "sh" then R.frontend(S.bash and "bash" or "sh") end
end
-- room to read and start an EXIT trap, held from when it is set until it runs: what the shell did meanwhile may have
-- taken the rest of its memory
function R.exitroom(hold)
  R.exitkeep = hold and (R.exitkeep or string.rep("\0", 65536)) or nil
end
function R.whenfrontend(d, f)
  R.onfrontend[d] = f
  if R.frontends[d] then f(R.frontends[d]) end
end
-- a frontend is a pure compiler: it is loaded in a sealed environment without R, vp, io, os or load
--   units(src,opts) -> next() -> lua text | nil     raises {k="syntax",m=,line=,eof=}
--   opts: aliases() -> table|nil, line, strict, commands (signatures only), const (operators for folding)
--   optional: word(txt,opts) -> lua text of one quoted word; program=true (stdin is one unit); message(e); analyze;
-- parse
local SAFE = {}
for _, n in ipairs{
      "string", "table", "math", "utf8", "pairs", "ipairs", "next", "select", "type", "tostring", "tonumber", "error",
      "pcall", "assert", "setmetatable", "getmetatable", "rawget", "rawset", "rawequal", "rawlen"
    } do
  SAFE[n] = _G[n]
end
function R.frontend(d)
  if d == "lua" and vp.untrusted() then
    vp.write(2, "dialectsh: the Lua dialect is trusted code; this session runs only untrusted code\n")
    error({k = "exit", n = 2, err = true}, 0)
  end
  local f = R.frontends[d]
  if f then return f end
  if type(d) ~= "string" or not string.match(d, "^[%w_]+$") then error("bad dialect name", 0) end
  -- parts: the library files this compiler was loaded from (rt/ccache: the cache is kept per compiler)
  local parts = {}
  local function libload(p, env)
    local m, e = R.libload(p, env)
    -- A compile failure for a fallback module must survive the earlier missing-file error.
    if not m and e == "not enough memory" then error(e, 0) end
    if m then parts[#parts + 1] = p end
    return m, e
  end
  local E, mods = {}, {}
  for k, v in pairs(SAFE) do
    E[k] = type(v) == "table"
        and table.move(
          v,
          1,
          0,
          1,
          (function()
            local c = {}
            for kk, vv in pairs(v) do c[kk] = vv end
            return c
          end)()
        )
      or v
  end
  E._G = E
  -- a compiler (library blocks too) cannot reach the shared string library
  E.getmetatable = function(x)
    if type(x) == "string" then return nil end
    return getmetatable(x)
  end
  -- A compilation failure for lack of memory must not turn into a
  -- misleading missing-file diagnostic from a different directory.
  local function module(path)
    local m, e = libload(path, E)
    if not m and e == "not enough memory" then error(e, 0) end
    return m, e
  end
  -- a module name is a plain string checked with the host's own string library (never a method of the argument:
  -- a table can answer :match one way and concatenate another)
  function E.require(n)
    if type(n) ~= "string" or not string.match(n, "^[%w_]+$") then
      error("bad module name " .. (type(n) == "string" and n or type(n)), 2)
    end
    if mods[n] == nil then
      local m, e = module(LIB .. "/" .. d .. "/" .. n .. ".lua")
      if not m then m = module(LIB .. "/pure/" .. n .. ".lua") end
      if not m and n == "shtool" then m = module(LIB .. "/sh/tool.lua") end
      -- the sh prompt's scanner (pure): colours inside sh { }
      -- library blocks (block_*) from DSH_BLOCK_PATH, sealed like ours, only when no built-in has the name
      if not m and d == "dsh" and n:match("^block_") then m = R.blockfile(n, E) end
      if not m then error(e, 2) end
      mods[n] = m() or true
    end
    return mods[n]
  end
  local m, e = libload(LIB .. "/fe_" .. d .. ".lua", E)
  if not m then
    error({k = "exit", n = 2, err = true, m = "unknown dialect " .. d .. ": " .. tostring(e)}, 0)
  end
  f = R.loadmain(m)
  R.frontends[d] = f
  R.feparts[d] = parts
  if R.onfrontend[d] then R.onfrontend[d](f) end
  return f
end
R.feparts = {}
-- shared value library (typed pipelines, operators, commands); loaded on first use
function R.values()
  local N = R.need("value")
  if not N.C then
    R.need("vproc")
    R.need("vcmds")
    R.need("vops")
  end
  return N
end
-- what a compiler is given of the runtime: read-only views, fresh for each compile session (a view cannot be changed;
-- rawset on one changes only that session's copy of the view), so a compiler cannot change what later compilations
-- or the running shell see. cache: the session's views, by table
function R.roview(t, cache)
  local p = cache[t]
  if p then return p end
  local function w(v)
    if type(v) == "table" then return R.roview(v, cache) end
    return v
  end
  p = setmetatable({}, {
    __index = function(_, k) return w(t[k]) end,
    __newindex = function() error("read-only", 2) end,
    __len = function() return #t end,
    __pairs = function()
      local k
      return function()
        local v
        k, v = next(t, k)
        return k, w(v)
      end
    end,
    __metatable = false
  })
  cache[t] = p
  return p
end
local function feopts(S, fe, line, strict)
  local views = {}
  local o = {
    line = line,
    strict = strict,
    aliases = function()
      local a = S.aliases
      return a and R.roview(a, views)
    end
  }
  if fe.environment == "python" then o.digit_limit = S.python_digit_limit end
  -- operators: a pure type check of two literals; null is a sentinel of this session (the runtime's NULL stays out)
  if fe.values then
    local N = R.values()
    local null = {}
    o.commands = R.roview(N.signatures(), views)
    o.const = {
      NULL = null,
      optype = function(op, a, b)
        if a == null then a = N.NULL end
        if b == null then b = N.NULL end
        return N.optype(op, a, b)
      end
    }
    -- nu reads `source`d and `use`d files while parsing: the type of a path ("f", "d" or nil), its text (through the
    -- policy, as `open` reads), the current directory and the directories of $env.NU_LIB_DIRS
    o.files = {
      cwd = S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd(),
      stat = function(p)
        local st = type(p) == "string" and vp.stat(p)
        return st and st.type or nil
      end,
      read = function(p)
        if type(p) ~= "string" then return nil end
        return R.source(S, p)
      end,
      real = function(p) return type(p) == "string" and vp.realpath(p) or nil end,
      libdirs = {}
    }
    local function var(n)
      local x = S.vars[n]
      return x and x.v ~= "" and x.v or nil
    end
    local ld, h = var("NU_LIB_DIRS"), var("HOME")
    o.files.home = h
    -- unset: nu's default, the scripts directory of its configuration and the completions directory of its data
    if not ld and h then
      ld = (var("XDG_CONFIG_HOME") or h .. "/.config") .. "/nushell/scripts:"
        .. (var("XDG_DATA_HOME") or h .. "/.local/share") .. "/nushell/completions"
    end
    for d in ((ld or "") .. ":"):gmatch("([^:]*):") do
      if d ~= "" then o.files.libdirs[#o.files.libdirs + 1] = d end
    end
  end
  return o
end
function R.errstatus(e)
  local v = e.value
  local c = type(v) == "table" and v.t == "rec" and v.v.exit_code or e.status
  return math.type(c) == "integer" and c ~= 0 and c or 1
end
function R.report(S, e)
  local fe = R.frontends[S.dialect]
  if fe and fe.message then
    -- (a refusal of ours, not a script's own error: what to write instead)
    if fe.hints and (e.unsup or e.k == "syntax") then e = R.need("hints").refusal(fe.hints, e, S) end
    vp.write(2, fe.message(e))
  else
    local m = tostring(e.m or e.msg)
    if e.k == "syntax" then m = "Syntax error: " .. (m:match("^syntax error: (.*)") or m) end
    vp.write(2, S.arg0 .. ": " .. (e.line and e.line .. ": " or "") .. m .. "\n")
  end
end
function R.compile(d, src, S, check)
  local fe = R.frontend(d)
  local o = feopts(S or R.cur or R.newstate(), fe)
  o.check = check
  local n = fe.units(src, o)
  local o = {}
  for c in n do o[#o + 1] = c end
  return concat(o, "\n")
end
-- dialectsh --check: a block's own text (lib/dsh/*.lua verify), checked as the script's load checks it (sh, make, a
-- literal re) or as it runs (jq, a re with values), without running it. A value's place holds what the runtime puts
-- there: an empty group in a re, the variable $__dN in jq. -> list of {pos = byte in the dsh file} or {line =}, with m
function R.blockcheck(S, b)
  if b.lang == "sh" or b.lang == "make" then
    local ok, e = pcall(R.compile, b.lang, string.rep("\n", b.nline - 1) .. b.text:gsub("\r\n", "\n"), S, true)
    if ok then return {} end
    if type(e) ~= "table" or e.k ~= "syntax" then error(e, 0) end
    return {{line = e.line or b.line, m = b.lang .. ": " .. tostring(e.m or e.msg)}}
  end
  -- the text with a value's place filled; at(k): the dsh byte of the text's byte k
  local t, segs, n, vars = {}, {}, 0, {}
  for _, x in ipairs(b.parts) do
    segs[#segs + 1] = {o = n + 1, at = x.at, lit = x.t == "lit"}
    local s = x.s
    if x.t ~= "lit" then
      vars[#vars + 1] = "__d" .. (#vars + 1)
      s = b.lang == "re" and "(?:)" or "$" .. vars[#vars]
    end
    t[#t + 1] = s
    n = n + #s
  end
  t = concat(t)
  local function at(k)
    local g = segs[1]
    for _, s in ipairs(segs) do
      if s.o <= k then g = s end
    end
    if not g then return nil end
    return g.lit and g.at + k - g.o or g.at
  end
  local out = {}
  if b.lang == "re" then
    if #vars == 0 and t == "" then
      return {
        {
          line = b.line,
          m = "re { } is empty, which matches between every two characters; the blanks at its ends are not part of it: a space is [ ] or \\x20"
        }
      }
    end
    local m, off = R.need("dsh_re").syntax(t, b.flags)
    if m then
      local p = off and at(math.min(off + 1, math.max(n, 1)))
      out[1] = p and {pos = p, m = m} or {line = b.line, m = m}
    end
  else
    for _, e in ipairs(R.need("jq").syntax(t, vars)) do
      local p = at(math.min(e.pos, math.max(n, 1)))
      out[#out + 1] = p and {pos = p, m = "jq: " .. e.msg} or {line = b.line, m = "jq: " .. e.msg}
    end
  end
  return out
end
-- dialectsh --check FILE... (spec/10 "Checking a script"): compiles each, runs nothing, and prints every error found as
-- file:line:col: message on stdout. -> 0 clean, 1 an error, 2 a file that cannot be read
function R.check(S, files)
  if #files == 0 then
    vp.write(2, "dialectsh: --check needs a file\n")
    return 2
  end
  local st = 0
  for _, f in ipairs(files) do
    local d = S.dialect
    if d == "sh" and f:find("%.dsh$") then d = "dsh" end
    -- only a file of a dialect with a checker is read (a FIFO would block)
    local checked = d == "dsh" or d == "python"
    local src, e
    if checked then src, e = R.source(S, f) end
    if not checked then
      vp.write(2, "dialectsh: " .. f .. ": --check reads dialectsh script (a .dsh file, or dialectsh run as itself)\n")
      st = 2
    elseif not src then
      vp.write(2, "dialectsh: " .. f .. ": cannot open" .. (e and ": " .. tostring(e) or "") .. "\n")
      st = 2
    else
      local fe = R.frontend(d)
      local errs, code
      local nul = src:find("\0", 1, true)
      -- columns count characters (UTF-8 lead bytes), as the check's own do
      if nul then
        local l = 1
        for _ in src:sub(1, nul):gmatch("\n") do l = l + 1 end
        local s0 = src:sub(1, nul):match(".*\n()") or 1
        errs = {{line = l, col = select(2, src:sub(s0, nul - 1):gsub("[^\128-\191]", "")) + 1, m = "holds a NUL byte"}}
      else
        local o = feopts(S, fe)
        o.verify = function(b) return R.blockcheck(S, b) end
        errs, code = fe.check(src, o)
      end
      -- Lua's own limits (200 names in a function, its registers) show when the code is loaded: so load it, run nothing
      if code and #errs == 0 then
        local ok, le = load(code, "=c", "t", {})
        if not ok then
          local m = R.need("sh").loaderr(le)
          local l = tonumber(m:match("^c:(%d+): ")) or 1
          m = m:gsub("^c:%d+: ", "")
          local text, k = "", 0
          for ln in (src .. "\n"):gmatch("([^\n]*)\n") do
            k = k + 1
            if k == l then
              text = ln
              break
            end
          end
          errs[#errs + 1] = {line = l, col = (text:find("%S") or 1), m = m}
        end
      end
      for _, x in ipairs(errs) do vp.write(1, f .. ":" .. x.line .. ":" .. x.col .. ": " .. x.m .. "\n") end
      if #errs > 0 and st == 0 then st = 1 end
    end
  end
  return st
end
function R.analyze(d, src)
  local fe = R.frontend(d)
  return fe.analyze and fe.analyze(src, feopts(R.cur or R.newstate(), fe))
end
-- compile and run one unit at a time (aliases and syntax errors take effect in order)
function R.eval(S, src, d, name, line, streamEnd)
  if (d or S.dialect) == "bash" then
    if src:find("\0", 1, true) then src = src:gsub("%z", "") end
    return R.bx.eval(S, src, name, line)
  end
  if (d or S.dialect) == "lua" then R.dirty = true end
  d = d or S.dialect
  local fe = R.frontend(d)
  if d ~= "nu" and src:find("\0", 1, true) then
    if d == "sh" then
      src = src:gsub("%z", "")
    else
      R.die(S, (name or "source") .. ": holds a NUL byte", 2)
    end
  end
  local od = S.dialect
  -- sh -c TEXT: its last command is the strand's last one, as the shell would exec it
  local o = feopts(S, fe, line)
  o.tail = S.ctail
  S.ctail = nil
  o.name = name
  o.streamEnd = streamEnd
  local ok, nx = pcall(fe.units, src, o)
  local lead = ok
  local units = 0
  while true do
    local code
    if lead then
      ok, code = pcall(nx)
    else
      code = nx
    end
    if not ok then
      if type(code) == "table" and code.k == "syntax" then
        if d == "python" then
          R.need("python/syntax").report(S, src, code)
          error({k = "exit", n = 1, syn = true}, 0)
        end
        code.name = fe.chunk and (name or "eval") or nil
        S.dialect = d
        R.report(S, code)
        S.dialect = od
        error({k = "exit", n = fe.values and 1 or 2, syn = true}, 0)
      end
      error(code, 0)
    end
    if not code then break end
    units = units + 1
    if R.dump then vp.write(2, code .. "\n") end
    if fe.chunk then
      if S.opts.noexec then return end
      local a = table.move(S.pos, 1, #S.pos, 1, {})
      a[0] = S.arg0
      if fe.trace_source then a.source = src end
      S.dialect = d
      local st = R.need("sh").main(S, code, name or "eval", a, fe.environment)
      S.st = st
      if st ~= 0 then R.throw("exit", st) end
      return
    end
    if not S.opts.noexec then
      local f, e
      if d == "lua" then
        f, e = load(code, "=" .. (name or "eval"), "t")
      else
        f, e = load(code, "=" .. (name or "eval"), "t", R.genv)
      end
      if not f then
        R.report(S, {k = "syntax", m = "unsupported: script too large or bad code (" .. e .. ")"})
        R.throw("exit", 2)
      end
      if fe.values then
        S.dialect = d
        local okr, er = pcall(f(), S)
        S.dialect = od
        if not okr then error(er, 0) end
        S.st = 0
      else
        f()(S)
      end
    end
  end
  return units
end
-- untrusted, a script's source (a file, stdin, a launch record's text) is at most R.MAXSRC bytes, checked while it
-- is read (spec/16 §1)
R.MAXSRC = 1 << 26
local function srcbig(S, what)
  R.die(S, what .. ": larger than " .. (R.MAXSRC >> 20) .. " MiB, the most an untrusted script's source may be", 2)
end
-- can line l finish a text whose shallowest open compound command is k (fe_sh's P.outer)? Only a line with its closer
local function closes(w) return function(l) return l:find("%f[%w_]" .. w .. "%f[^%w_]") end end
local STDCLOSE = {
  ["("] = function(l) return l:find(")", 1, true) end,
  ["{"] = function(l) return l:find("^%s*}") or l:find("[%s;&)]}") end,
  ["if"] = closes("fi"),
  ["while"] = closes("done"),
  ["until"] = closes("done"),
  ["for"] = closes("done"),
  ["case"] = closes("esac")
}
local function stdquote(l) return l:find("['\"]") end
local function stdbq(l) return l:find("`", 1, true) end
-- The editor and an explicit sh -i reading a pipe expand the same
-- prompt. A substitution in the prompt must not change the last status.
function R.shprompttext(S, n)
  local v = R.get(S, "PS" .. n)
  if not v then return nil end
  local st, sub = S.st, S.csubst
  local ok, text = pcall(R.word, S, v)
  S.st, S.csubst = st, sub
  if not ok then R.nomem(text) end
  return ok and type(text) == "string" and text or v
end
-- (what came before the error may end in half a command: it is not run, as bash)
local function unread(S, why) R.die(S, "script file read error: " .. tostring(why), 128) end
function R.stdin(S)
  -- feed stdin unit by unit without over-reading; program dialects read it whole. "Nothing there yet" is no error of
  -- the script's input: it is made one that waits, as bash does
  vp.nonblock(0, false)
  local fe = R.frontend(S.dialect)
  local cap = vp.untrusted() and R.MAXSRC
  if fe.program then
    local t, n = {}, 0
    while true do
      local x, why = vp.read(0)
      if not x then unread(S, why) end
      if x == "" then break end
      n = n + #x
      if cap and n > cap then srcbig(S, "stdin") end
      t[#t + 1] = x
    end
    return R.eval(S, concat(t), nil, "stdin")
  end
  -- the open unit is parsed again only when the new line can finish it (else a long function read from a pipe costs
  -- a parse of all of it per line): inside a compound command only a line with its closer can, inside a quote only
  -- one with a quote. Otherwise (after && or |, inside $( ), a here-document, a line continued, an alias that may
  -- stand for a closer) every line can
  -- a trapped signal while waiting for a line (EINTR): its trap runs now and the line is read on, as bash
  local t, size, line, n, need, pre = {}, 0, 1, 1, nil, ""
  local prompts = S.dialect == "sh" and S.inter
  local retry
  while true do
    if prompts and not retry then
      local first = #t == 0
      vp.write(2, R.shprompttext(S, first and 1 or 2) or (first and "$ " or "> "))
    end
    retry = false
    local l, ok, why, en = vp.readline(0)
    if ok == nil and en == 4 then
      pre = pre .. l
      retry = true
      R.checksig(S)
      goto more
    end
    if ok == nil and not S.inter then unread(S, why) end
    l = pre .. l
    pre = ""
    if ok then n = n + 1 end
    size = size + #l + 1
    if cap and size >= cap then srcbig(S, "stdin") end
    t[#t + 1] = l .. (ok and "\n" or "")
    if not ok then
      local buf = concat(t)
      if buf ~= "" then R.eval(S, buf, nil, "stdin", line, true) end
      return
    end
    if not need or need(l) then
      local buf = concat(t)
      local good, e = pcall(function()
        for _ in fe.units((buf:gsub("%z", "")), feopts(S, fe, line, true)) do
        end
      end)
      if good or type(e) ~= "table" or not e.eof then
        t, size, need = {}, 0, nil
        local ln = line
        line = n
        -- A complete but malformed interactive input unit is discarded.
        -- As in the line editor, leave the next prompt a status of 2.
        if prompts and not good and type(e) == "table" and e.k == "syntax" then
          R.report(S, e)
          S.st = 2
        else
          R.eval(S, buf, nil, "stdin", ln)
        end
      else
        local m = tostring(e.m or "")
        t = {buf}
        if S.aliases and next(S.aliases) then
          need = nil
        elseif e.outer then
          need = STDCLOSE[e.outer]
        elseif m:find("Unterminated quoted string", 1, true) then
          need = stdquote
        elseif m:find("backquote", 1, true) then
          need = stdbq
        else
          need = nil
        end
      end
    end
    ::more::
  end
end
-- expand a string as one double-quoted word of the sh dialect (PS4)
function R.word(S, txt) return load(R.frontend("sh").word(txt, feopts(S, {})), "=word", "t", R.genv)()(S) end
-- The input of a redirection-only $(<file) runs in the substitution's strand.
-- Leave both descriptors open for the enclosing R.with to restore.
function R.copyinput(S)
  while true do
    local data, err = vp.read(0, 65536)
    if not data then R.die(S, "read: " .. tostring(err), 1) end
    if data == "" then return R.status(S, 0) end
    local ok, why = vp.write(1, data)
    if not ok then R.die(S, "write: " .. tostring(why), 1) end
  end
end
-- (nil: it cannot be read, or not all of it)
function R.readfd(fd)
  local t, n, cap = {}, 0, vp.untrusted() and R.MAXSRC
  while true do
    local d = vp.read(fd)
    if not d then
      vp.close(fd)
      return nil
    end
    if d == "" then break end
    n = n + #d
    if cap and n > cap then
      vp.close(fd)
      return nil
    end
    t[#t + 1] = d
  end
  vp.close(fd)
  return concat(t)
end
-- a library block's file (block_NAME.lua for the compiler, rt_NAME.lua for its runtime half) from DSH_BLOCK_PATH, the
-- one
-- extension point that reads code from disk (spec/01, spec/10 "Library blocks"). Only absolute directories; each file
-- is read through the open event, so a policy sees it. -> the chunk and its path, or nil when no directory holds the
-- file; a relative entry, a denial, another failure or a syntax error is an error naming DSH_BLOCK_PATH
function R.blockfile(n, env)
  for dir in (os.getenv("DSH_BLOCK_PATH") or ""):gmatch("[^:]+") do
    if dir:sub(1, 1) ~= "/" then
      error(
        "DSH_BLOCK_PATH: '" .. dir .. "' is not an absolute directory; library blocks are read only from absolute ones",
        0
      )
    end
    local p = dir .. "/" .. n .. ".lua"
    local fd, e, no = R.open(R.cur or R.newstate(), p, "r")
    if fd then
      local t = {}
      while true do
        local d, re = vp.read(fd)
        if not d and re then
          vp.close(fd)
          error("DSH_BLOCK_PATH: " .. p .. ": " .. tostring(re), 0)
        end
        if not d or d == "" then break end
        t[#t + 1] = d
      end
      vp.close(fd)
      local f, le
      if env then
        f, le = load(concat(t), "@" .. p, "t", env)
      else
        f, le = load(concat(t), "@" .. p, "t")
      end
      if not f then error("DSH_BLOCK_PATH: " .. tostring(le), 0) end
      return f, p
    end
    if e == true then error("DSH_BLOCK_PATH: " .. p .. ": denied by policy", 0) end
    if no ~= 2 and no ~= 20 then error("DSH_BLOCK_PATH: " .. p .. ": " .. tostring(e), 0) end
  end
end
-- (a trapped signal does not cut it short: its trap runs at once, as while the read builtin waits, and may end the shell)
local function sourcetext(S, fd)
  local t, n, cap = {}, 0, vp.untrusted() and R.MAXSRC
  while true do
    local d, re, no = vp.read(fd)
    if d == "" then return concat(t) end
    if d then
      n = n + #d
      if cap and n > cap then
        return nil, "larger than " .. (cap >> 20) .. " MiB, the most an untrusted script's source may be", true
      end
      t[#t + 1] = d
    elseif no == 4 and S then
      R.checksig(S)
    else
      return nil, re or "cannot be read", true
    end
  end
end
function R.source(S, path)
  local fd, e, no = R.open(S, path, "r")
  if not fd then return nil, e == true and "denied by policy" or e, nil, no end
  local ok, text, why, read = pcall(sourcetext, S, fd)
  vp.close(fd)
  if not ok then error(text, 0) end
  return text, why, read
end

-- commands: the builtin table, the applet tables, the utilities in Lua, which and resolve (R.builtin, R.accepts,
-- R.luacmd, R.which, R.resolve ...): lib/rt/resolve.lua, loaded here
R.need("resolve")
-- running a command: R.say, R.callfn, R.shebang, R.launch, R.fgwait, R.exec, R.simple, R.defun:
-- lib/rt/exec.lua, loaded here
R.need("exec")

-- the special builtins and cd pwd echo printf export readonly local unset shift set (R.bslash, R.quote ...):
-- lib/rt/builtins.lua, loaded here
R.need("builtins")
-- traps, signals and the job table (trap kill wait jobs fg bg, R.addjob ...): lib/rt/jobs.lua, loaded here
R.need("jobs")
-- umask read command type alias unalias ulimit hash times getopts test [, the sh wrapper, R.main:
-- lib/rt/utilbuiltins.lua, loaded here
R.need("utilbuiltins")
-- the version (spec/00-naming.md): dialectsh first, then what it is compatible with. DIALECTSH_VERSION holds it in
-- every
-- dialect; BASH_VERSION, BASH_VERSINFO and MAKE_VERSION keep the values scripts test
R.VERSION="0.1.6"
local COMPAT = {
  sh = "POSIX sh", ["dsh-sh"] = "POSIX sh", nu = "nu 0.117 compatible subset", bash = "GNU bash 5.3 compatible",
  make = "GNU make 4.4.1 compatible", just = "just 1.59.0 compatible subset", task = "go-task 3.55.0 compatible subset",
  zsh = "zsh 5.9 compatible script mode, non-interactive", jq = "jq 1.8 compatible",
  ["dialectsh-python"] = "Python 3.13 subset, experimental"
}
-- the --version line for a frontend name, or nil for one whose frontend answers itself
function R.version(base)
  if base == "dialectsh" or base == "dsh" or base == "dsh-dsh" then return "dialectsh " .. R.VERSION end
  local c = COMPAT[base]
  if c then return "dialectsh " .. R.VERSION .. " (" .. c .. ")" end
end
-- the binary's entry (the names argv[0] selects a frontend by, the options, the usage texts, __main) is
-- lib/rt/entry.lua, loaded by the main state when C calls __main: these stubs load it, which replaces them
function __main(argv)
  R.need("entry")
  return __main(argv)
end
function R.usage(own, base)
  R.need("entry")
  return R.usage(own, base)
end

-- (R.rawopen: the shell's own reads of a system file, opened, read and closed at once: the state stays fit for reuse)
do
  local o = io.open
  R.rawopen = o
  io.open = function(...)
    R.dirty = true
    return o(...)
  end
  local i, u, l = io.input, io.output, io.lines
  io.input = function(f)
    if f then R.dirty = true end
    return i(f)
  end
  io.output = function(f)
    if f then R.dirty = true end
    return u(f)
  end
  io.lines = function(...)
    R.dirty = true
    return l(...)
  end
end
-- What generated code sees: the functions frontends may emit, and pure Lua. Frontend output is loaded with this
-- environment;
-- only the trusted `lua` dialect and the runtime's own strand code (always text) get full globals.
R.bx = setmetatable({}, {
  __index = function(t, k)
    local m = R.need("bash")
    R.need("bash_b")
    setmetatable(t, {__index = m})
    return m[k]
  end
})
-- Ordinary scalar commands and the other frontends need no array code.
R.sharrays = setmetatable({}, {
  __index = function(t, k)
    local m = R.need("sh_arrays")
    setmetatable(t, {__index = m})
    return m[k]
  end
})
local ABI = {sharrays = R.sharrays}
for n in ("arith bg shbg bx case cond copyinput csub defun die fields field1 loop param pat ptrim pipeline pos pword pwstr rep set simple status str astr subshell sv tilde values whilel forl with"):gmatch(
      "%S+"
    ) do
  ABI[n] = assert(R[n], n)
end
local GENV = {
  R = setmetatable({}, {
    __index = ABI,
    __newindex = function() error("the ABI table is read-only", 2) end,
    __metatable = false
  })
}
for n in ("assert error ipairs next pairs pcall rawequal rawget rawlen select tonumber tostring type"):gmatch("%S+") do
  GENV[n] = _G[n]
end
for _, n in ipairs{"math", "string", "table", "utf8"} do
  local c = {}
  for k, v in pairs(_G[n]) do c[k] = v end
  GENV[n] = c
end
GENV.string.dump = nil
-- K: the generated code's constants (fe_sh.lua and fe_bash.lua, K()). A key is the code of a value that never changes
-- and that nothing writes to (a literal fragment, a list of them, a closure that uses only those); it is made at its
-- first use in this state and kept, so a loop turn makes no new table or closure for it. Generated functions travel as
-- bytecode without upvalues (R.defun, strands), so the constants are found by their text. Past KMAX values the table
-- starts again empty: any value can be made again.
do
  local KMAX, kn = 20000, 0
  GENV.K = setmetatable({}, {
    __index = function(t, code)
      if type(code) ~= "string" then error("bad constant", 2) end
      local f, e = load("return " .. code, "=K", "t", GENV)
      if not f then error(e, 2) end
      local v = f()
      if kn >= KMAX then
        for k in pairs(t) do t[k] = nil end
        kn = 0
      end
      kn = kn + 1
      rawset(t, code, v)
      return v
    end,
    __newindex = function() error("the constants table is read-only", 2) end,
    __metatable = false
  })
end
setmetatable(GENV, {
  __index = function(_, k)
    error("generated code uses '" .. tostring(k) .. "', which is not in the ABI", 2)
  end,
  __newindex = function(_, k) error("generated code sets global '" .. tostring(k) .. "'", 2) end
})
setmetatable(ABI, {
  __index = function(_, k)
    error("generated code uses R." .. tostring(k) .. ", which is not in the ABI", 3)
  end
})
R.genv = GENV
-- a state that loaded a policy is not reused: a hook's own state (a counter in a closure) would carry from one strand
-- to the next by pool history. Each strand starts from the policy's initial state
-- Budget tokens (vp.membudget) still holding bytes: a collection gives back the dead ones; a live one closes the state
-- R.onreset(fn): fn() runs when this state is given back to the pool, before the verdict on its reuse (a module
-- closes what a script left open, e.g. the SQLite sinks of lib/rt/dsh.lua); a hook that fails closes the state
local resets = {}
function R.onreset(fn)
  if type(fn) ~= "function" then error("R.onreset takes a function", 2) end
  resets[#resets + 1] = fn
end
-- What belongs to the strand that ended goes: a signal noted for it (rt/apart.lua) would end the next one, a hangup or
-- a held signal of its would change how that ends what it started. A utility that a signal ended may have been anywhere
-- in its work, its modules' own tables too: that state is not used again
function __reset()
  local u = R.apart
  R.cur, R.apart, R.hungup, R.holdsig, R.heldsig, R.softstrand, R.exitkeep = nil, nil, nil, nil, nil, nil, nil
  if u and u.sig then return false end
  for i = 1, #resets do resets[i]() end
  if vp.memheld() > 0 then
    collectgarbage()
    if vp.memheld() > 0 then return false end
  end
  return not R.dirty and #hooks == 0
end
