-- SPDX-License-Identifier: MIT
local vp, R = vp, R
local say = R.say
local M = {}
-- ulimit: the limits of the processes this shell starts (vp.rlimit: kept per strand and set in each child; the shell's
-- own process keeps its limits, as a low -v or -s would take the runtime's threads). Options and texts are bash's:
-- each option may take its value (the rest of its word, or the next word that is not an option), several options
-- or -a show descriptions, setting changes both limits unless -H or -S
-- letter = {resource, description, unit, factor}; -c and -f count 512-byte blocks in POSIX (sh), 1024 in bash
local ULIM = {
  R = {15, "real-time non-blocking time", "microseconds", 1},
  c = {4, "core file size", "blocks", 1024},
  d = {2, "data seg size", "kbytes", 1024},
  e = {13, "scheduling priority", nil, 1},
  f = {1, "file size", "blocks", 1024},
  i = {11, "pending signals", nil, 1},
  l = {8, "max locked memory", "kbytes", 1024},
  m = {5, "max memory size", "kbytes", 1024},
  n = {7, "open files", nil, 1},
  p = {nil, "pipe size", "512 bytes", 512},
  q = {12, "POSIX message queues", "bytes", 1},
  r = {14, "real-time priority", nil, 1},
  s = {3, "stack size", "kbytes", 1024},
  t = {0, "cpu time", "seconds", 1},
  u = {6, "max user processes", nil, 1},
  v = {9, "virtual memory", "kbytes", 1024},
  x = {10, "file locks", nil, 1}
}
local ULORD = {"R", "c", "d", "e", "f", "i", "l", "m", "n", "p", "q", "r", "s", "t", "u", "v", "x"}
M.ulimit = function(S, a)
  local function usage(o)
    say(S, "ulimit: " .. o .. ": invalid option")
    vp.write(2, "ulimit: usage: ulimit [-SHabcdefiklmnpqrstuvxPRT] [limit]\n")
    return 2
  end
  local hard, soft, all, ops = false, false, false, {}
  local i = 2
  while a[i] and a[i]:match("^%-.") do
    local w = a[i]
    i = i + 1
    if w == "--" then break end
    local j = 2
    while j <= #w do
      local c = w:sub(j, j)
      j = j + 1
      if c == "H" then
        hard = true
      elseif c == "S" then
        soft = true
      elseif c == "a" then
        all = true
      elseif ULIM[c] then
        local v
        if j <= #w then
          v = w:sub(j)
          j = #w + 1
        elseif a[i] and not a[i]:match("^%-") then
          v = a[i]
          i = i + 1
        end
        ops[#ops + 1] = {c, v}
      else
        return usage("-" .. c)
      end
    end
  end
  if not S.bash and a[i] and (all or a[i + 1] or (#ops > 0 and ops[#ops][2])) then
    say(S, "ulimit: too many arguments")
    return 2
  end
  if a[i] then
    if #ops == 0 then
      ops[1] = {"f", a[i]}
    elseif ops[#ops][2] == nil then
      ops[#ops][2] = a[i]
    end
  end
  if #ops == 0 and not all then ops[1] = {"f"} end
  local function fac(c)
    return (c == "c" or c == "f") and (not S.bash or S.opts.posix) and 512 or ULIM[c][4]
  end
  local function get(c)
    local u = ULIM[c]
    if not u[1] then return 8, 8 end
    local so, ha = vp.rlimit(u[1])
    return so, ha
  end
  -- limits are unsigned: -1 is unlimited, other negative integers are 2^63 and up
  local function ustr(v)
    if v >= 0 then return tostring(v) end
    local q = (v >> 1) // 5
    return tostring(q) .. tostring(v - q * 10)
  end
  local function udiv(v, f)
    local s = 0
    while f > 1 do
      f = f >> 1
      s = s + 1
    end
    return v >> s
  end
  -- (the units are powers of two)
  local function show(c, desc)
    local so, ha = get(c)
    local v = (hard and not soft) and ha or so
    local t = v == -1 and "unlimited" or ustr(c == "p" and v or udiv(v, fac(c)))
    if desc then
      local u = ULIM[c]
      local us = u[3] and "(" .. u[3] .. ", -" .. c .. ") " or "(-" .. c .. ") "
      t = string.format("%-20s %20s", u[2], us) .. t
    end
    R.out(t .. "\n")
  end
  if all then
    for _, c in ipairs(ULORD) do show(c, true) end
    return 0
  end
  local rc, many = 0, #ops > 1
  for _, o in ipairs(ops) do
    local c, v = o[1], o[2]
    local u = ULIM[c]
    if v == nil then
      show(c, many)
    else
      local n
      if v == "unlimited" then
        n = -1
      elseif v == "hard" or v == "soft" then
        local so, ha = get(c)
        n = v == "hard" and ha or so
      elseif v:match("^%d+$") then
        -- unsigned, times the unit; what does not fit (or is unlimited's value) is out of range
        n = 0
        for d in v:gmatch("%d") do
          local m = n * 10 + tonumber(d)
          if math.ult(0x1999999999999999, n) or (n ~= 0 and math.ult(m, n * 10)) then
            n = nil
            break
          end
          n = m
        end
        local f = fac(c)
        if n and c ~= "p" then
          local s = 0
          while f > 1 do
            f = f >> 1
            s = s + 1
          end
          if s > 0 and (n >> (64 - s)) ~= 0 then
            n = nil
          else
            n = n << s
          end
        end
        if not n and S.bash then
          say(S, "ulimit: " .. v .. ": limit out of range")
          rc = 1
          break
        end
      elseif v:match(S.bash and "^0x" or "^0[xX]") then
        say(S, "ulimit: " .. v .. ": invalid hex number")
        return 1
      elseif S.bash and v:match("^0%d") then
        say(S, "ulimit: " .. v .. ": invalid octal number")
        return 1
      else
        say(S, "ulimit: " .. v .. ": invalid number")
        return 1
      end
      local ok, e
      if not n then
        ok, e = nil, "Numerical result out of range"
      elseif not u[1] then
        ok, e = nil, "Invalid argument"
      else
        local so, ha = get(c)
        -- (bash: unlimited for the soft limit alone is as far as the hard one goes, except for root: EINVAL)
        if S.bash and n == -1 and soft and not hard and ha ~= -1 and R.get(S, "EUID") ~= "0" then n = ha end
        if hard or not soft then ha = n end
        if soft or not hard then so = n end
        ok, e = vp.rlimit(u[1], so, ha)
      end
      if not ok then
        say(S, "ulimit: " .. u[2] .. ": cannot modify limit: " .. e)
        rc = 1
        break
      end
    end
  end
  return rc
end
return M
