-- SPDX-License-Identifier: MIT
-- rt/disown.lua: the disown builtin of bash and sh.
local vp, R = vp, R
local sub, match = string.sub, string.match
local M = {}
-- a disowned job's pid: `wait PID` returns 0 at once, without a diagnostic (bash; its status is no longer kept)
local function disowned(S, j)
  local d = S.disowned or {}
  S.disowned = d
  d[j.id] = true
end
-- disown [-ar] [-h] [jobspec ... | pid ...]: the jobs leave the table (-h: they stay, but get no SIGHUP when the shell ends)
function M.run(S, a, say)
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
              disowned(S, j)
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
          disowned(S, j)
          break
        end
      end
    end
  end
  return st
end
return M
