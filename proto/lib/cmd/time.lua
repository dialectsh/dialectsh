-- SPDX-License-Identifier: MIT
-- Wall time is monotonic. CPU deltas are process-wide so concurrent strands
-- may contribute. In-process utilities share the shell's peak resident size.
local R = ...
local fmt = string.format
local escapes = {t = "\t", n = "\n", ["\\"] = "\\"}
local function format_parts(s)
  local parts = {}
  local i = 1
  while i <= #s do
    local j = s:find("[%%\\]", i)
    if not j then
      parts[#parts + 1] = s:sub(i)
      break
    end
    parts[#parts + 1] = s:sub(i, j - 1)
    local c = s:sub(j + 1, j + 1)
    if s:sub(j, j) == "\\" then
      if not escapes[c] then return end
      parts[#parts + 1] = escapes[c]
    elseif c == "%" then
      parts[#parts + 1] = "%"
    elseif c:match("[eEUSMPxC]") then
      parts[#parts + 1] = {c}
    else
      return
    end
    i = j + 2
  end
  return parts
end

local function parse(a)
  local i, portable, parts = 2, false
  while a[i] and a[i]:sub(1, 1) == "-" do
    local opt = a[i]
    if opt == "--" then
      i = i + 1
      break
    elseif opt == "-p" or opt == "--portability" then
      portable, parts = true, nil
    else
      local s = opt:match("^%-f(.+)$") or opt:match("^%-%-format=(.*)$")
      if opt == "-f" or opt == "--format" then
        i = i + 1
        s = a[i]
      end
      parts = s and format_parts(s)
      if not parts then return nil end
      portable = false
    end
    i = i + 1
  end
  return portable, R.subargv(a, i), parts
end

local function elapsed(t)
  local cs = math.floor(t * 100)
  local minutes = cs // 6000
  if minutes >= 60 then return fmt("%d:%02d:%02d", minutes // 60, minutes % 60, cs // 100 % 60) end
  return fmt("%d:%02d.%02d", minutes, cs // 100 % 60, cs % 100)
end

local function run(S, a)
  local portable, cmd, parts = parse(a)
  if portable == nil then return 125 end
  if #cmd == 0 then
    vp.write(2, "time: missing command\n")
    return 125
  end
  if not R.resolve(S, cmd[1], "util") then
    vp.write(2, "time: cannot run " .. cmd[1] .. ": No such file or directory\n")
    return 127
  end
  local mark = parts and vp.peakrss()
  local t0 = vp.now()
  local u0, s0, cu0, cs0 = vp.rusage()
  -- (a shell of ours that a signal ends is the command's end, not this process's: the times are still told, xargs too)
  local quiet = S.quietsig
  S.quietsig = true
  local ok, st = pcall(R.exec, S, cmd, nil, "util")
  S.quietsig = quiet
  if not ok then error(st, 0) end
  local real = vp.now() - t0
  local u, s, cu, cs = vp.rusage()
  local user, sys = (u - u0) + (cu - cu0), (s - s0) + (cs - cs0)
  if parts then
    local values = {
      e = fmt("%.2f", real), E = elapsed(real), U = fmt("%.2f", user), S = fmt("%.2f", sys),
      M = vp.peakrss(mark), x = st, C = table.concat(cmd, " "),
      P = real > 0 and fmt("%d%%", math.floor(100 * (user + sys) / real)) or "?%"
    }
    for i, part in ipairs(parts) do
      if type(part) == "table" then parts[i] = values[part[1]] end
    end
    vp.write(2, table.concat(parts) .. "\n")
  elseif portable then
    vp.write(2, fmt("real %.2f\nuser %.2f\nsys %.2f\n", real, user, sys))
  else
    local function f(x) return fmt("%dm%.3fs", x // 60, x % 60) end
    vp.write(2, fmt("\nreal\t%s\nuser\t%s\nsys\t%s\n", f(real), f(user), f(sys)))
  end
  return st
end

return {accepts = function(a) return parse(a) ~= nil end, run = run}
