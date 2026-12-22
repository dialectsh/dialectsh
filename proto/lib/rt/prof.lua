-- SPDX-License-Identifier: MIT
-- rt/prof.lua - a sampling profiler for the main Lua state, development builds only (bench/RULES.md section 4).
-- DSH_PROF=FILE: a count hook every DSH_PROF_N (default 1000) VM instructions records the running line, its
-- function and the caller's line. The report is written to FILE every 2,000 samples and when the shell ends
-- normally: the top lines, functions and caller pairs, each with its share of the samples. Time spent inside a C
-- function is counted at the Lua line that called it. Strands (nested bash, subshells) are not sampled. The signal
-- poll's hook (core/vp_hook.c) replaces this one while a signal is pending, so a run that takes signals loses some
-- samples.
local vp = vp
local P = {}
local getinfo, sethook = debug.getinfo, debug.sethook

local lines, funcs, pairs_, n = {}, {}, {}, 0
local out, every, hook
-- the next sample after a random count around the mean, so a loop of a fixed length is not sampled at the same
-- instruction each time
local seed = 12345
local function again()
  seed = (seed * 1103515245 + 12345) % 2147483648
  sethook(hook, "", every // 2 + seed % every + 1)
end

-- a library file by its name below lib/, a script by its short name
local function src(i)
  local s = i.source
  if s:sub(1, 1) == "@" then return (s:match("/lib/(.*)$") or s:sub(2)) end
  return i.short_src
end
local function where(i)
  if not i then return "?" end
  return src(i) .. ":" .. (i.currentline or 0)
end

local function top(t, k)
  local a = {}
  for name, c in pairs(t) do a[#a + 1] = {name, c} end
  table.sort(a, function(x, y) if x[2] ~= y[2] then return x[2] > y[2] end return x[1] < y[1] end)
  local o = {}
  for i = 1, math.min(k, #a) do
    o[#o + 1] = string.format("%6d %5.1f%%  %s", a[i][2], 100 * a[i][2] / n, a[i][1])
  end
  return table.concat(o, "\n")
end

function P.write()
  if not out or n == 0 then return end
  local f = io.open(out, "w")
  if not f then return end
  local nl = tonumber(os.getenv("DSH_PROF_TOP") or "") or 60
  f:write(n, " samples\n== lines\n", top(lines, nl), "\n== functions\n", top(funcs, 40),
    "\n== caller -> line\n", top(pairs_, 40), "\n")
  f:close()
end

function hook()
  again()
  local i = getinfo(2, "Sl")
  if not i then return end
  local l = where(i)
  lines[l] = (lines[l] or 0) + 1
  local fn = src(i) .. ":" .. (i.linedefined or 0)
  funcs[fn] = (funcs[fn] or 0) + 1
  local c = where(getinfo(3, "Sl"))
  local cp = c .. " -> " .. l
  pairs_[cp] = (pairs_[cp] or 0) + 1
  n = n + 1
  if n % 2000 == 0 then P.write() end
end

-- on when DSH_PROF names a file and the library is not the embedded one
function P.start()
  out = os.getenv("DSH_PROF")
  if not out or out == "" or vp.libembedded() then out = nil return end
  every = tonumber(os.getenv("DSH_PROF_N") or "") or 1000
  again()
end

return P
