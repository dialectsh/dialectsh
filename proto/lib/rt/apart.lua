-- SPDX-License-Identifier: MIT
-- rt/apart.lua: commands that run in this process while the shell has a trap on a signal that would end them. As programs
-- of their own they would have that signal's default action: one sent to the group (Ctrl-C, timeout, a service manager)
-- ends them, waiting for input or computing, and the shell's trap runs then; one sent to the shell alone (kill -TERM PID)
-- leaves them be, and the trap waits for their end. The core tells the two apart for strands by a witness in the group
-- (core/vp_witness.h) that is there from the first such command on (M.watch). A utility written in
-- Lua gets a strand of its own for that (M.run): in the shell's own the signal could only cut its read short or be held
-- back for as long as it runs.
-- lib/rt/exec.lua and lib/rt/strands.lua load this file with the first trap.
local vp, R = vp, R
local concat = table.concat
local wraps = R.need("resolve").wraps
local M = {}

-- the signals whose default action ends nothing: CHLD, CONT, STOP, TSTP, TTIN, TTOU, URG, WINCH; 0 is EXIT
local HARMLESS = {[0] = true, [17] = true, [18] = true, [19] = true, [20] = true, [21] = true, [22] = true,
  [23] = true, [28] = true}
-- whether the shell has a trap on a signal that ends programs
local function trapped(S)
  for sig, action in pairs(S.traps) do
    if action ~= "" and math.type(sig) == "integer" and not HARMLESS[sig] then return true end
  end
end
local function unwatch(before, ok, ...)
  vp.witness(before)
  if not ok then error((...), 0) end
  return ...
end
-- f(...) runs commands and waits for them, with a witness. It comes before what feeds them (< <(cat)): that one's death
-- by a signal is an end of input for the command. M.stand -> what vp.witness gets when they are done, or false
function M.stand(S)
  if not trapped(S) then return false end
  local before, made = vp.witness()
  if made then
    -- a signal that came in that moment came before the command: so does its trap, which may end the script
    vp.settle()
    local ok, e = pcall(R.checksig, S)
    if not ok then
      vp.witness(before)
      error(e, 0)
    end
  end
  return before
end
function M.watch(S, f, ...)
  local before = M.stand(S)
  if not before then return f(...) end
  return unwatch(before, pcall(f, ...))
end
-- a simple command, f(S, argv, ...). It may have a witness already, with a <(cat) among its arguments
function M.command(S, f, argv, ...)
  local before = S.psubwit
  S.psubwit = nil
  if S.funcs[argv[1]] or not M.inside(S, argv[1]) then
    if before then vp.witness(before) end
    return f(S, argv, ...)
  end
  if not before then return M.watch(S, f, S, argv, ...) end
  return unwatch(before, pcall(f, S, argv, ...))
end
-- whether NAME may be a command that runs in this process: a utility of ours, or a script (all but a program of another
-- kind)
local LIB = (DSH_LIB or ".") .. "/cmd/"
function M.inside(S, name)
  if name == "command" or name == "bash" then return true end
  if S.bash and R.bx.BB[name] or not S.bash and (R.builtin[name] or R.special[name]) then return false end
  if rawget(R.luacmd, name) or vp.isapplet(name) or name:match("^[%w_%-]+$") and vp.libhas(LIB .. name .. ".lua") then
    return true
  end
  if #R.need("policy").hooks > 0 then return true end -- (a policy would be asked about the look)
  local p, _, _, me = R.which(S, name)
  if me then return true end
  local fd = p and vp.open(p, "r")
  if not fd then return p and true or false end
  local head = vp.read(fd, 4)
  vp.close(fd)
  return head ~= "\127ELF"
end

-- -> whether NAME runs apart. Not in a stage of dialectsh script (a strand already), nor a utility that only starts
-- another, which has its own strand then
function M.needed(S, name, argv)
  if S.lsh or name == "sh" or name == "bash" then return false end
  if not trapped(S) then return false end
  local w = wraps[name]
  if type(w) == "function" then w = w(argv) end
  return not w
end

-- the trapped signal of the group that came since the time t and is to end the utility, or nil
local function ending(S, t)
  for _, sig in ipairs(S.trapq or {}) do
    if not HARMLESS[sig] then
      if select(3, vp.inttime(sig)) >= t then return sig end
    end
  end
end

-- A utility is loaded before its command begins (some milliseconds the first time). A signal that comes meanwhile would
-- not reach the command, and its trap would wait for that: it runs before the command instead. After one that would
-- have ended the command, that is not begun. -> its status then
function M.load(S, name)
  local t = vp.now()
  if not R.luacmd[name] then return end
  local td = S.trapdefer
  S.trapdefer = true
  -- (every signal that came before S.apartat is taken here, or its trap would wait for a command that never had it)
  S.apartat = vp.now()
  vp.settle()
  local ok, e = pcall(R.checksig, S)
  S.trapdefer = td
  if not ok then error(e, 0) end
  local sig = ending(S, t)
  if sig then return 128 + sig end
  R.checksig(S)
end

local body = R.worker [[
  local S = ...
  local u = S.apart
  -- (__onsignal notes the signal in u.sig, and no read or open begins after that; __reset forgets it)
  S.apart, R.apart = nil, u
  vp.setname(table.concat(u.argv, " "))
  S.st = R.luacmd[u.name](S, u.argv) or 0
  if u.sig then R.throw("sig", u.sig) end
  return u.stopped
]]

-- what the utility's strand gets of the shell's state: all but what a program does not see, which may be large (each
-- strand copies its state). Its variables are its environment, exported functions included
local OWN = {"funcs", "ftext", "fetext", "fsrc", "fline", "fbline", "fexp", "dynx", "frames", "fstack", "pos",
  "argv0pos", "darr", "editorhist", "trapq", "chldq", "bgst", "bgsto", "coprocs"}
-- the exported variables, as they are; nil: a local variable of a function hides one, or bash makes a value when it is
-- read, and R.environ has to tell
local function exported(S)
  if S.dynx and next(S.dynx) then return end
  local t, top = {}, S.bash and #S.frames or 0
  for k, v in pairs(S.vars) do
    if v.x and v.v ~= nil and not v.items and k:byte() ~= 0 then
      t[k] = v
    else
      for f = top, 1, -1 do
        local o = S.frames[f][k]
        if o and o.x then return end
      end
    end
  end
  return t
end
local function state(S, name, argv)
  local N = {}
  for k, v in pairs(S) do N[k] = v end
  for _, k in ipairs(OWN) do N[k] = nil end
  N.funcs, N.frames, N.pos, N.jobs = {}, {}, {}, {}
  N.vars = exported(S)
  local path = R.getv(S, "PATH")
  if N.vars then
    N.fenv = {}
    for k, v in pairs(S.fenv or {}) do N.fenv[k] = v end
    for k, on in pairs(S.bash and S.fexp or {}) do
      if on and S.funcs[k] and S.ftext and S.ftext[k] then
        N.fenv[k] = "() " .. (S.fetext and S.fetext[k] or S.ftext[k])
      end
    end
  else
    N.vars, N.fenv, N.envraw = {}, nil, nil
    R.importenv(N, R.environ(S))
  end
  -- (not exported: what it starts is looked for there all the same, but does not get it)
  if path and not N.vars.PATH then N.vars.PATH = {v = path} end
  -- (what it starts has the shell for its parent, as when it runs in place: rt/exec.lua invoke)
  N.apart, N.aslast = {name = name, argv = argv}, true
  return N
end

function M.run(S, name, argv)
  local t = S.apartat or vp.now()
  S.apartat = nil
  local id = R.strand(state(S, name, argv), body)
  -- (one that came before the strand was there: the command has it too)
  local ok, st, e = pcall(function()
    R.checksig(S)
    local sig = ending(S, t)
    if sig then vp.passon(id, sig) end
    return R.waitfor(S, id, S.bash and function(st, sg, core)
      if sg > 0 and st == 128 + sg then R.bx.sigreport(S, id, sg, core, S.bashcmd or concat(argv, " ")) end
    end)
  end)
  if not ok then error(st, 0) end
  for _, job in ipairs(type(e) == "table" and e or {}) do
    vp.ownkid(job.id)
    R.stoppedjob(S, job)
  end
  return st
end
return M
