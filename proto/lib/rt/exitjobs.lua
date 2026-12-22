-- SPDX-License-Identifier: MIT
-- rt/exitjobs.lua: a non-interactive sh or bash that has ended waits for its own `&` jobs (the build option
-- DSH_EXIT_JOBS=wait, or DIALECTSH_EXIT_JOBS=wait in the shell's variables). docs/ENVIRONMENT.md says what it means
-- for scripts; lib/rt/entry.lua calls it, after the EXIT trap, only when the shell has jobs.
--
-- The EXIT trap runs first, then the shell waits, as onExit does in dialectsh script. bash runs the trap inside `exit`,
-- where it still sees the locals of the functions, and the most common trap that knows of jobs is
-- `trap 'kill $server' EXIT`: waiting before it would never end. A trap that removes what the jobs still use has to say
-- `wait` itself, as it has to in bash.
local vp, R = vp, R
local M = {}

-- a file of /proc/PID, nil once the process is gone
local function proc(pid, name)
  local f = io.open("/proc/" .. pid .. "/" .. name)
  if not f then return nil end
  local t = f:read("a")
  f:close()
  return t
end
-- the state and the session of a process (the 3rd and 6th field of its stat; the 2nd, its name, may have blanks and
-- parentheses)
local function stat(pid)
  local t = proc(pid, "stat")
  if t then return t:match("^.*%) (%S+) %S+ %S+ (%S+)") end
end
local function ignoreshup(pid)
  local t = proc(pid, "status")
  local mask = t and t:match("SigIgn:%s*(%x+)")
  return mask ~= nil and tonumber(mask, 16) & 1 == 1
end
-- the end of the shell word that starts at i: quotes, $( ), and the & of a redirection (2>&1, &>log) belong to it
local function wordend(t, i)
  while i <= #t do
    local c = t:sub(i, i)
    if c == "'" then
      i = (t:find("'", i + 1, true) or #t) + 1
    elseif c == '"' then
      local j = i + 1
      while j <= #t and t:sub(j, j) ~= '"' do j = j + (t:sub(j, j) == "\\" and 2 or 1) end
      i = j + 1
    elseif c == "\\" then
      i = i + 2
    elseif t:find("^%$%b()", i) then
      i = select(2, t:find("^%$%b()", i)) + 1
    elseif t:find("^[<>]&", i) or t:find("^&>", i) then
      i = i + 2
    elseif c:find("[%s;&|()]") then
      break
    else
      i = i + 1
    end
  end
  return i
end
local BEFORE = {["{"] = true, ["}"] = true, ["!"] = true, exec = true, command = true, time = true}
-- whether the last command of a job's text is nohup or setsid: `cd /srv && nohup ./server >log 2>&1 &` is a process of
-- the shell that runs nohup, so /proc says nothing about it
local function saysdetached(text)
  local i, name, hit, target = 1, nil, false, false
  while i <= #text do
    if text:find("^[;&|()\n]", i) and not text:find("^&>", i) then
      name = nil
      i = i + 1
    elseif text:find("^%s", i) then
      i = i + 1
    else
      local e = wordend(text, i)
      local w = text:sub(i, e - 1)
      i = e
      if target then
        target = false
      elseif w:find("^&?%d*[<>]+&?$") then
        target = true -- the file is the next word
      elseif not name and not BEFORE[w] and not w:find("^[%a_][%w_]*=") and not w:find("^&?%d*[<>]") then
        name = w:match("[^/]*$")
        hit = name == "nohup" or name == "setsid"
      end
    end
  end
  return hit
end
-- a job that leaves the shell on its own, or is stopped: started with setsid or nohup, or a process that by now has
-- another session than the shell (own) or ignores SIGHUP. A shell that ignores SIGHUP itself gives that to every job,
-- which then says nothing
local function detached(S, j, own)
  if j.own == nil then j.own = saysdetached(j.text or "") end
  if j.own then return true end
  local state, theirs = stat(j.id)
  if own and theirs and own ~= theirs then return true end
  -- (stopped from outside: vp.stopped knows only of a job with a process group of its own)
  if state == "T" then return true end
  return S.traps[1] ~= "" and not R.startign(S, 1) and ignoreshup(j.id)
end

-- the jobs the shell waits for now: not one that ended, was disowned (disown -h: j.nohup), is stopped, or is a coproc
-- (it waits for its input, which is the shell's to close)
local function live(S)
  local ids = {}
  local _, own = stat("self")
  for _, j in ipairs(S.jobs) do
    if not j.nohup and not j.coproc and not R.jpoll(S, j) and not vp.stopped(j.id) and not detached(S, j, own) then
      ids[#ids + 1] = j.id
    end
  end
  return ids
end

-- the end of a shell closes its descriptors, and a job may wait for just that (`tee log <fifo & exec >fifo`): the pipes
-- and sockets the script opened are closed before the wait. Files stay, and so do the shell's first standard output
-- and error, for the traps that may still run
local function release(w)
  for fd = 0, 255 do
    local c = w.channel(fd)
    if c and (fd == 0 or c ~= w.out and c ~= w.err) then
      if fd > 2 then
        vp.close(fd)
      else
        local null = vp.open("/dev/null", fd == 0 and "r" or "w")
        if null then
          vp.dup2(null, fd)
          vp.close(null)
        else
          vp.close(fd)
        end
      end
    end
  end
end

-- true: the shell S waits for its jobs when it ends
function M.waits(S)
  if S.inter or S.prompt or S.sub or S.diedof or S.jobshell then return false end
  if S.zsh or not (S.bash or S.dialect == "sh") then return false end
  local v = R.get(S, "DIALECTSH_EXIT_JOBS")
  if v ~= "leave" and v ~= "wait" then v = R.exitjobs end
  return v == "wait"
end
-- waits until a job ends, a signal comes (its trap, or the shell's death, is the caller's) or it is time to look again
-- whether a job was detached or stopped; true when there is nothing left to wait for. w: {channel = the function
-- that names a pipe, out, err = those of the shell's start}, kept by the caller between the calls
function M.step(S, w)
  local ids = live(S)
  if #ids == 0 then return true end
  if not w.released then
    release(w)
    w.released = true
  end
  -- (a job just started has not run its setsid or nohup yet: soon at first, then once a second)
  w.ms = math.min((w.ms or 2) * 2, 1000)
  vp.waitset({jobs = ids, ms = w.ms})
  return false
end
return M
