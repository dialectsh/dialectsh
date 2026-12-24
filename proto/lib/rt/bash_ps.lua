-- rt/bash_ps.lua - the built-in ps of bash mode, which stands in for /usr/bin/ps. SPDX-License-Identifier: MIT
local R, vp = R, vp
local sort = table.sort
local tointeger = math.tointeger
local function out(s) R.out(s) end
local M = {}
-- ps: strands and utilities are threads of this process, invisible to the system's ps. The built-in one stands in
-- for /usr/bin/ps for `ps -A|-e|-p LIST|--ppid LIST -o pid,ppid,pgid,stat,args...`: it shows the runtime's own table
-- (a strand by its thread id, which is its $BASHPID; a process by its pid; each under its real parent) and the other
-- processes from /proc. Any other call goes to the system's ps.
local PSF = {pid = "PID", ppid = "PPID", pgid = "PGID", stat = "STAT", args = "COMMAND", cmd = "CMD",
  command = "COMMAND", comm = "COMMAND", sid = "SID", tty = "TT"}
local NUMCOL = {pid = true, ppid = true, pgid = true, sid = true}
-- a list of process ids, as procps reads one: numbers separated by commas or blanks; nil for anything else
local function idlist(set, x)
  if not x or not x:match("%d") then return nil end
  for n in x:gmatch("[^,%s]+") do
    if not n:match("^%d+$") then return nil end
    set[tointeger(tonumber(n)) or -1] = true
  end
  return set
end
-- As procps 4: `-o` takes items separated by commas or blanks, each NAME or NAME=HEADER, so `-o pid=,comm=` gives
-- two empty headers; a header line of empty headers is left out. `-p LIST` (`--pid`) and `--ppid LIST` select
-- processes by id or by parent (either one matches); otherwise `-A`/`-e` selects all.
local function psparse(a)
  local noheaders
  local all, cols, heads, pids, ppids = false, nil, {}, nil, nil
  local i = 2
  while a[i] do
    local x = a[i]
    local long, eq, v = x:match("^%-%-(p?pid)(=?)(.*)$")
    if x == "-A" or x == "-e" then all = true
    elseif x == "--no-headers" or x == "--no-heading" then noheaders = true
    elseif x == "-p" or long and eq == "" and v == "" then
      i = i + 1
      if long == "ppid" then ppids = idlist(ppids or {}, a[i]) if not ppids then return nil end
      else pids = idlist(pids or {}, a[i]) if not pids then return nil end end
    elseif long and eq == "=" then
      if long == "ppid" then ppids = idlist(ppids or {}, v) if not ppids then return nil end
      else pids = idlist(pids or {}, v) if not pids then return nil end end
    elseif x:match("^%-p%d") then pids = idlist(pids or {}, x:sub(3)) if not pids then return nil end
    elseif x == "-o" or x:match("^%-[Ae]o$") then
      if x ~= "-o" then all = true end
      i = i + 1 if not a[i] then return nil end
      cols = cols or {}
      for item in a[i]:gmatch("[^,%s]+") do
        local c, h = item:match("^(%w+)=(.*)$")
        c = c or item
        if not PSF[c] then return nil end
        cols[#cols + 1] = c heads[#cols] = h
      end
    else return nil end
    i = i + 1
  end
  -- the default columns (TTY, TIME) are the system's ps's
  if not (all or pids or ppids) or not cols then return nil end
  if noheaders then for k in ipairs(cols) do heads[k] = "" end end
  return cols, heads, not all and {pids = pids or {}, ppids = ppids or {}} or nil
end
M.parse = psparse
local function slurp(p) local f = io.open(p, "rb") if not f then return nil end local t = f:read("a") f:close() return t end
local function pslist()
  local rows, seen = {}, {}
  local me = select(2, vp.self())
  local self = (slurp("/proc/self/cmdline") or ""):gsub("%z$", ""):gsub("%z", " ")
  local byid, procs = {}, vp.procs() -- once: other member processes are asked for their rows
  for _, p in ipairs(procs) do byid[p[1]] = p end
  for _, p in ipairs(procs) do
    local name = p[4]
    if p[3] == "proc" then name = (slurp("/proc/" .. p[1] .. "/cmdline") or ""):gsub("%z$", ""):gsub("%z", " ") end
    -- a subshell is a copy of the shell it came from: it shows that shell's command line
    local q, n = p, 0
    while name == "" and q and n < 64 do q = byid[q[2]] n = n + 1 name = q and q[4] or "" end
    -- another member's subshell: that process's line
    if name == "" and p[5] then name = (slurp("/proc/" .. p[5] .. "/cmdline") or ""):gsub("%z$", ""):gsub("%z", " ") end
    if name == "" then name = self end
    -- (this process: its own name, which an exec may have made the utility's)
    local comm = (p[3] == "proc" or p[1] == me) and (slurp("/proc/" .. p[1] .. "/comm") or ""):gsub("\n$", "") or nil
    rows[#rows + 1] = {p[1], p[2], name, comm ~= "" and comm or nil} seen[p[1]] = true
  end
  seen[me] = true
  for _, e in ipairs(vp.readdir("/proc") or {}) do
    local pid = tointeger(tonumber(e))
    if pid and not seen[pid] then
      local st = slurp("/proc/" .. pid .. "/stat")
      local comm, pp
      if st then comm, pp = st:match("^%d+ %((.*)%) %S+ (%d+)") end
      if pp then
        local cl = (slurp("/proc/" .. pid .. "/cmdline") or ""):gsub("%z$", ""):gsub("%z", " ")
        rows[#rows + 1] = {pid, tointeger(tonumber(pp)), cl ~= "" and cl or "[" .. comm .. "]", comm}
      end
    end
  end
  sort(rows, function(x, y) return x[1] < y[1] end)
  return rows
end
-- the PGID and STAT columns of a process (or of a strand, by its thread id) from /proc, as procps shows them: the
-- state letter, then < or N (nice below or above 0), L (locked pages), s (session leader), l (several threads), +
-- (in the terminal's foreground group); "-" when it is gone
local function procstat(id, c)
  local st = slurp("/proc/" .. id .. "/stat")
  local f = {}
  for w in (st and st:match("%) (.*)$") or ""):gmatch("%S+") do f[#f + 1] = w end
  if not f[18] then return "-" end
  if c == "pgid" then return f[3] end
  if c == "sid" then return f[4] end
  if c == "tty" then
    local dev=tonumber(f[5])
    if dev==0 then return "?" end
    local major=(dev >> 8) & 4095
    local minor=(dev & 255) | ((dev >> 12) & 1048320)
    if major>=136 and major<=143 then return "pts/"..((major-136)*256+minor) end
    if major==4 then return minor<64 and "tty"..minor or "ttyS"..(minor-64) end
    return "?"
  end
  local s, nice = f[1], tonumber(f[17])
  if nice < 0 then s = s .. "<" elseif nice > 0 then s = s .. "N" end
  local lck = (slurp("/proc/" .. id .. "/status") or ""):match("\nVmLck:%s*(%d+)")
  if lck and lck ~= "0" then s = s .. "L" end
  if f[4] == tostring(id) then s = s .. "s" end
  if tonumber(f[18]) > 1 then s = s .. "l" end
  if f[3] == f[6] then s = s .. "+" end
  return s
end
function M.pscmd(S, a, ext)
  local cols, heads, pids = psparse(a)
  if not cols then
    -- the word the gate names: the first that no completion of the words before it (-e -o pid) parses
    local function ok(k) local t = table.move(a, 1, k, 1, {}) t[#t + 1] = "-e" t[#t + 1] = "-o" t[#t + 1] = "pid" return psparse(t) ~= nil end
    local why = "(call)"
    for i = 2, #a do if not ok(i) and not ok(i + 1) then why = a[i] break end end
    -- (a column ours lacks: -o=COLUMNS, the list it was in)
    if why:match("^%-[Ae]?o$") then for i = 2, #a do if a[i] == why then why = "-o=" .. (a[i + 1] or "") break end end end
    if ext and R.fbgate(S, "ps", a, why) then return 2 end
    if ext then return R.exec(S, a, nil, "util", {"external", ext, handed = true}) end -- authorized as the system's ps, held
    vp.write(2, "ps: option not supported by the built-in ps (and no external ps found)\n") return 2
  end
  -- as procps: control characters in a command line show as ?, one process per line
  local function clean(x) return (x:gsub("[%c\127]", "?")) end
  local function cell(c, r)
    if c == "pid" then return r[1] elseif c == "ppid" then return r[2]
    elseif c == "pgid" or c == "stat" or c == "sid" or c == "tty" then return procstat(r[1], c)
    elseif c == "comm" then return clean(r[4] or (r[3]:match("^(%S+)") or ""):match("([^/]*)$")) end
    return clean(r[3])
  end
  local o = {}
  -- (procps: numbers right-aligned in 7 columns, STAT left-aligned in 4 but at the end of the line)
  local function line(get)
    local f = {}
    for k, c in ipairs(cols) do
      local v = tostring(get(c, k))
      if NUMCOL[c] then v = string.format("%7s", v)
      elseif k < #cols then
        if c == "stat" then v = string.format("%-4s", v)
        elseif c == "tty" then v = string.format("%-8s", v)
        elseif c == "comm" then v = string.format("%-15s", v) end
      end
      f[k] = v
    end
    o[#o + 1] = table.concat(f, " ") .. "\n"
  end
  local named = false
  for k, c in ipairs(cols) do if heads[k] ~= "" then named = true end end
  if named then line(function(c, k) return heads[k] or PSF[c] end) end
  local sel = pids
  local st = sel and 1 or 0
  for _, r in ipairs(pslist()) do
    if not sel or sel.pids[r[1]] or sel.ppids[r[2]] then line(function(c) return cell(c, r) end) st = 0 end
  end
  out(table.concat(o))
  return st
end
return M
