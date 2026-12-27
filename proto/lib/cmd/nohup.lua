-- SPDX-License-Identifier: MIT
-- nohup [--] COMMAND [ARG]...: the command runs with SIGHUP ignored. As GNU nohup, a terminal is taken from it: standard
-- input is then /dev/null, opened so that reading fails; output goes to the end of nohup.out, here or else in HOME
-- (made with mode 600, whatever the umask); standard error goes where the output goes.
-- It is always a process of its own (R.ownproc, lib/rt/resolve.lua): a hangup ends the shell, and would take a strand
-- of it along. That process becomes the command.
local R, NAME = ...
-- (GNU nohup quotes for the shell, in ASCII marks whatever the locale)
local quote = vp.libload(DSH_LIB .. "/clitools/clilib.quote.lua", _ENV)().quoteaf
-- a build that starts no processes (DSH_CHILD=0): a strand, whose descriptors and signal mask are its own
local worker = R.worker[[local S,a=... S.becomes=true S.st=R.luacmd.nohup(S,a)]]

-- a message GNU's cannot write (standard error closed) is a failure
local function say(text)
  if not vp.write(2, "nohup: " .. text .. "\n") then error({k = "exit", n = 125}, 0) end
end
-- -> the descriptor of nohup.out and its name, or nil after the messages
local function output(S)
  local home, failed = R.get(S, "HOME"), {}
  for _, name in ipairs({"nohup.out", home and (home == "" and "" or home .. "/") .. "nohup.out"}) do
    local h, fd, e = R.dfs().hold(name, true)
    if h then
      local mask = vp.umask(127)
      fd, e = h:open("wac", 384)
      vp.umask(mask)
      h:close()
    else
      e = fd
      fd = nil
    end
    if fd then return fd, name end
    failed[#failed + 1] = "failed to open " .. quote(name) .. ": " .. tostring(e)
  end
  for _, text in ipairs(failed) do say(text) end
end

-- what a terminal on 0, 1 and 2 is replaced by. -> true, or nil after a message
local function redirect(S)
  local input, out, err = vp.isatty(0), vp.isatty(1), vp.isatty(2)
  local told = input and "ignoring input" or nil
  local function tell(text)
    if text then text = (told and told .. " and " or "") .. text else text = told end
    if text then say(text) end
  end
  if input then
    local null, e = vp.open("/dev/null", "w")
    if not null then return say("failed to render standard input unusable: " .. tostring(e)) end
    vp.dup2(null, 0)
    vp.close(null)
  end
  local fd, name
  -- (with standard output closed, standard error goes to nohup.out)
  if out or err and not vp.dup2(1, 1) then
    fd, name = output(S)
    if not fd then return nil end
    tell("appending output to " .. quote(name))
    if out then vp.dup2(fd, 1) end
  end
  if err then
    if not out then tell("redirecting standard error to standard output") end
    vp.dup2(fd or 1, 2)
  elseif not fd then
    tell()
  end
  if fd then vp.close(fd) end
  return true
end

return {
  -- at a prompt it has the terminal, so that Ctrl-Z and bg work for its command
  ttyreader = function() return true end,
  wraps = true,
  run = function(S, a)
    if not R.isown(a) and not a.strand then
      local own = table.move(a, 1, #a, 1, {strand = true})
      return (R.waitfor(S, R.strand(S, worker, nil, false, own)))
    end
    local function usage(text)
      say(text .. "\nTry 'nohup --help' for more information.")
      return 125
    end
    local cmd = R.subargv(a, a[2] == "--" and 3 or 2)
    if #cmd == 0 then return usage("missing operand") end
    if a[2]:match("^%-%-.") then return usage("unrecognized option '" .. a[2] .. "'") end
    if a[2]:match("^%-.") and a[2] ~= "--" then return usage("invalid option -- '" .. a[2]:sub(2, 2) .. "'") end
    -- (GNU's keeps the old standard error for the message below; with a terminal taken, that is where it goes)
    local stderr = vp.isatty(2) and vp.save(2) or nil
    if not redirect(S) then return 125 end
    local why, status = R.cannotrun(S, cmd[1])
    if why then
      if stderr then vp.dup2(stderr, 2) end
      say("failed to run command " .. quote(cmd[1]) .. ": " .. why)
      return status
    end
    if stderr then vp.close(stderr) end
    S.traps[1] = ""
    vp.trapmask(1, true, true)
    if R.isown(a) then
      vp.realtrap(1, "i") -- the process's own: really ignored, also by what it becomes
      S.execreal = true
    end
    return R.exec(S, cmd, nil, "util")
  end
}
