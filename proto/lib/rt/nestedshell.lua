-- SPDX-License-Identifier: MIT
-- rt/nestedshell.lua: an sh or bash that a shell of ours starts as a process of this binary. Mostly it runs in a strand
-- of this process instead (R.luacmd.sh, R.bx.bashcmd, R.launch for a script by name); not when its environment asks for a
-- trust level this process does not have (DSH_UNTRUSTED): that is chosen where the binary starts, and so are the
-- refusals of bad values and the limits that come with it (spec/10-dsh.md, Selection). MIT
local vp, R = vp, R
local M = {}
-- DSH_AS says which shell it is, and with +job that this shell started it (as a job, or here: fg), so it does not wait
-- for its own jobs at its end, as one run in a strand does not (lib/rt/exitjobs.lua)
function M.env(S, env, name, fg)
  env[#env + 1] = "DSH_AS=" .. name .. ((S.sub or fg) and "+job" or "")
  return env
end
-- N: the nested shell's state, its variables imported from its environment (R.envstate). Unset or empty asks for
-- nothing; an untrusted process is what 1 and 2 ask for; any other value is the binary's to refuse
function M.asks(N)
  local c = N.vars.DSH_UNTRUSTED
  local v = c and c.x and c.v
  if not v or v == "" then return false end
  return not (vp.untrusted() and (v == "1" or v == "2"))
end
-- the process, in the environment of S and extra: its id, or nil once the failure is told (status 126). Its start has
-- been asked about already, as the command S ran
function M.start(S, name, argv, extra)
  local pid, e = vp.spawn("/proc/self/exe", argv, M.env(S, R.environ(S, extra), name, true), nil, S.inter)
  if not pid then R.say(S, name .. ": " .. tostring(e)) end
  return pid
end
-- its status. At a prompt it had the terminal and a process group of its own, as any command (S.inter, above): the shell
-- takes the terminal back, and a stopped one becomes a job (argv: its text there). Elsewhere other waits
function M.wait(S, id, argv, other)
  if not (S.prompt and vp.jobctl()) then return other(S, id) end
  S.extat = vp.now()
  return R.fgwait(S, id, argv)
end
-- a script run by its name: impl, its command line argv, k and so the kind and the option of its first line
function M.script(S, impl, argv, k, so, extra)
  local name = (k == "bash" or k == "text" and S.bash) and "bash" or "sh"
  local av = {name}
  if so and so ~= "-" and so ~= "--" then av[2] = so end
  av[#av + 1] = impl
  return M.start(S, name, table.move(argv, 2, #argv, #av + 1, av), extra)
end
return M
