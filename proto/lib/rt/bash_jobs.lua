-- SPDX-License-Identifier: MIT
-- rt/bash_jobs.lua: kill and disown.
local R, vp = R, vp
local X = R.need("bash")
local B, BB = R.builtin, X.BB
local concat = table.concat
local sub, match = string.sub, string.match
local say = X.say
local out = R.need("bash_options").out
local Traps = R.need("bash_traps")
local SIGN = Traps.SIGN
local sigkey = Traps.sigkey
local siglist = Traps.siglist

-- kill: bash's -l/-L and signal names (RTMIN+n); the rest is the runtime's. Posix mode takes no SIG prefix; a
-- target that is no pid or no job is reported there without failing the command (bash)
local function ksig(S, x)
  if S.opts.posix and match(x, "^[sS][iI][gG]") then
    return nil
  end
  if match(x, "^%+?%d+$") then
    local n = tonumber(x)
    if n > 64 then
      return nil
    end
    return n
  end
  return sigkey(x)
end
BB.kill = function(S, a)
  if a[2] == "-l" or a[2] == "-L" then
    if not a[3] then
      -- (posix mode: kill -l gives the names on one line)
      if S.opts.posix and a[2] == "-l" then
        local o = {}
        for n = 1, 64 do
          if SIGN[n] then
            o[#o + 1] = SIGN[n]
          end
        end
        out(concat(o, " ") .. "\n")
        return 0
      end
      siglist()
      return 0
    end
    local st = 0
    for i = (a[3] == "--" and a[4]) and 4 or 3, #a do
      local x = a[i]
      if match(x, "^%+?%d+$") then
        local n = tonumber(x)
        if n > 128 then
          n = n - 128
        end
        if n == 0 then
          out("EXIT\n")
        elseif SIGN[n] then
          out(SIGN[n] .. "\n")
        else
          say(S, "kill: " .. x .. ": invalid signal specification")
          st = 1
        end
      else
        local k = ksig(S, x)
        local u = string.upper(x)
        -- (trap's own names have numbers past the signals in bash)
        local ps = ({DEBUG = 65, ERR = 66, RETURN = 67})[u]
        if type(k) == "number" then
          out(k .. "\n")
        elseif ps then
          out(ps .. "\n")
        else
          say(S, "kill: " .. x .. ": invalid signal specification")
          st = 1
        end
      end
    end
    return st
  end
  -- the signal: -s SIG / -sSIG, -n NUM / -nNUM (again after another, the last counts), or -SIG first
  local sig, i = nil, 2
  while a[i] do
    local x = a[i]
    local o, rest = sub(x, 1, 2), sub(x, 3)
    if (o == "-s" or o == "-n") and (rest == "" or not ksig(S, sub(x, 2))) then
      local v = rest ~= "" and rest or a[i + 1]
      if v == nil then
        say(S, "kill: " .. o .. ": option requires an argument")
        return 1
      end
      local k = ksig(S, v)
      if type(k) ~= "number" then
        say(S, "kill: " .. v .. ": invalid signal specification")
        return 1
      end
      sig = "-" .. k
      i = i + (rest ~= "" and 1 or 2)
    elseif i == 2 and match(x, "^%-.") and x ~= "--" then
      local k = ksig(S, sub(x, 2))
      if type(k) ~= "number" then
        say(S, "kill: " .. sub(x, 2) .. ": invalid signal specification")
        return 1
      end
      sig = "-" .. k
      i = 3
    else
      break
    end
  end
  if a[i] == "--" then
    i = i + 1
  end
  if not a[i] then
    vp.write(2, "kill: usage: kill [-s sigspec | -n signum | -sigspec] pid | jobspec ... or kill -l [sigspec]\n")
    return 2
  end
  -- the status: bash's default, 0 when any target was signalled; posix mode, 1 when a pid failed (a job or word
  -- that failed does not count)
  local st, any = 0, false
  for k = i, #a do
    local r = B.kill(S, sig and {"kill", sig, "--", a[k]} or {"kill", "--", a[k]})
    if r == 0 then
      any = true
    elseif S.opts.posix then
      if match(a[k], "^%-?%d+$") then
        st = r
      end
    else
      st = r
    end
  end
  if not S.opts.posix and any then
    return 0
  end
  return st
end
-- disown [-ar] [-h] [jobspec ... | pid ...]: the jobs leave the table (-h: they stay, but get no SIGHUP when the shell ends)
BB.disown = function(S, a)
  local i, o = 2, {}
  while a[i] and match(a[i], "^%-.") and a[i] ~= "--" do
    for c in sub(a[i], 2):gmatch(".") do
      if c == "a" or c == "r" or c == "h" then
        o[c] = true
      else
        say(S, "disown: -" .. c .. ": invalid option")
        vp.write(2, "disown: usage: disown [-h] [-ar] [jobspec ... | pid ...]\n")
        return 2
      end
    end
    i = i + 1
  end
  if a[i] == "--" then
    i = i + 1
  end
  local sel, st = {}, 0
  if a[i] then
    for k = i, #a do
      local x, j = a[k]
      local x0 = x
      if not match(x, "^%%") and not match(x, "^%d+$") then
        say(S, "disown: warning: " .. x .. ": job specification requires leading `%'")
        x = "%" .. x
      end
      if match(x, "^%%") then
        j = R.jobspec(S, x, nil, "disown")
      else
        local id = tonumber(x)
        for _, y in ipairs(S.jobs) do
          if y.id == id then
            j = y
          end
        end
      end
      -- (each leaves the table in its turn: named again, it is no job, bash)
      if j then
        if o.h then
          j.nohup = true
        else
          for q, y in ipairs(S.jobs) do
            if y == j then
              table.remove(S.jobs, q)
              R.bx.disowned(S, j)
              break
            end
          end
        end
      else
        say(S, "disown: " .. x0 .. ": no such job")
        st = 1
      end
    end
  elseif o.a or o.r then
    for _, j in ipairs(S.jobs) do
      if not o.r or (not j.st and not vp.stopped(j.id)) then
        sel[#sel + 1] = j
      end
    end
  else
    local j = R.jobspec(S, "%+")
    if not j then
      say(S, "disown: current: no such job")
      return 1
    end
    sel[1] = j
  end
  for _, j in ipairs(sel) do
    if o.h then
      j.nohup = true
    else
      for k, y in ipairs(S.jobs) do
        if y == j then
          table.remove(S.jobs, k)
          R.bx.disowned(S, j)
          break
        end
      end
    end
  end
  return st
end
-- a disowned job's pid: `wait PID` returns 0 at once, without a diagnostic (bash; its status is no longer kept)
function R.bx.disowned(S, j)
  local d = S.disowned or {}
  S.disowned = d
  d[j.id] = true
end
