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
    return S.zsh and 1 or 2
  end
  -- Default bash succeeds if any target was signalled. Pass the whole
  -- list to the builtin so traps run only after the last target.
  if not S.opts.posix then
    local args = sig and {"kill", sig, "--"} or {"kill", "--"}
    for k = i, #a do args[#args + 1] = a[k] end
    return B.kill(S, args)
  end
  -- In POSIX mode a failed pid makes the command fail. A failed
  -- job spec or other word does not count towards this status.
  local st = 0
  for k = i, #a do
    local r = B.kill(S, sig and {"kill", sig, "--", a[k]} or {"kill", "--", a[k]})
    if r ~= 0 and match(a[k], "^%-?%d+$") then st = r end
  end
  return st
end
-- disown: lib/rt/disown.lua, which sh has too
BB.disown = function(S, a) return R.need("disown").run(S, a, say) end
