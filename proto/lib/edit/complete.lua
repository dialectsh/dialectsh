-- SPDX-License-Identifier: MIT
-- completion sources shared by the input modes. Never starts a program: files and memory only.
-- Everything that touches the file system is reached through answer(), on a worker strand (facts.lua). MIT
local fs = require("dfs")
local M = {}
local function readall(p, max)
  local fd = vp.open(p, "r")
  if not fd then
    return nil
  end
  local t, n = {}, 0
  while n < (max or 1 << 20) do
    local d = vp.read(fd)
    if not d or d == "" then
      break
    end t[#t + 1] = d n = n + #d
  end vp.close(fd)
  return table.concat(t)
end
M.readall = readall
local specs
function M.spec(name)
  if not specs then
    local src = vp.libread(DSH_LIB .. "/complete/common.lua")
    local f = src and load(src, "=complete", "t", {}) specs = f and f() or {}
  end
  return specs[name]
end

-- program names on PATH: cached by PATH text and directory times. Only what can run is offered: a regular file (or a
-- link to one) this user may execute, as the shell's own lookup takes. A relative entry (and an empty one, the current
-- directory) is made absolute by M.abspath before the question is asked, so the key changes with the directory
function M.abspath(path, cwd) local o = {}
  for d in (path .. ":"):gmatch("([^:]*):") do
    if d:sub(1, 1) ~= "/" and cwd then
      d = (d == "" or d == ".") and cwd or (cwd:gsub("/$", "")) .. "/" .. d
    end o[#o + 1] = d
  end
  return table.concat(o, ":") end
local function runnable(p, t)
  if t == "l" then
    local st = vp.stat(p)
    if not st or st.type ~= "f" then
      return false
    end
  elseif t ~= "f" then
    return false
  end
  return vp.access(p, "x")
end
function M.programs(path, have)
  local key = {path} local dirs = {}
  for d in (path .. ":"):gmatch("([^:]*):") do
    if d:sub(1, 1) == "/" then
      local st = vp.stat(d)
      if st then
        dirs[#dirs + 1] = d key[#key + 1] = st.mtime .. ""
      end
    end
  end
  key = table.concat(key, "\0")
  if have == key then return {same = true} end
  local set = {}
  for i = #dirs, 1, -1 do
    for _, e in ipairs(fs.readdir(dirs[i]) or {}) do
      if runnable(dirs[i] .. "/" .. e[1], e[2]) then
        set[e[1]] = dirs[i]
      end
    end
  end
  return {key = key, set = set} end

-- files: prefix as typed (unquoted), directory part kept. want: "file" "dir" "file:EXT" "exec"
function M.paths(prefix, want, home)
  local dirpart, base = prefix:match("^(.*/)([^/]*)$") if not dirpart then dirpart, base = "", prefix end
  local real = dirpart
  if real:find("^~/") and home then
    real = home .. real:sub(2)
  elseif prefix == "~" then
    return {{text = "~/", show = "~/", nospace = true}}
  end
  local list = fs.readdir(real == "" and "." or real) or {} local o, more = {}, #list > 5000
  local ext = want:match("^file:(.+)$")
  for i = 1, math.min(#list, 5000) do local n, t = list[i][1], list[i][2]
    if n:sub(1, 1) ~= "." or base:sub(1, 1) == "." then
      if t == "l" then local st = vp.stat(real .. n) t = st and st.type or "l" end
      local isdir = t == "d"
      if isdir or want == "file" or (ext and n:sub(-#ext - 1) == "." .. ext) or (want == "exec" and t == "f" and vp.access(real .. n, "x")) then
        o[#o + 1] = {text = dirpart .. n .. (isdir and "/" or ""), show = n .. (isdir and "/" or ""), match = n, nospace = isdir, kind = isdir
            and "prompt" or nil}
      end
    end
  end
  if ext and #o == 0 then return M.paths(prefix, "file", home) end
  return o, base, more end

-- git, read from files only (git itself can run programs a repository configures)
function M.gitdir(dir) while true do local g = (dir == "/" and "" or dir) .. "/.git" local st = vp.stat(g)
    if st and st.type == "d" then
      return g, dir
    elseif st and st.type == "f" then
      local l = (readall(g, 4096) or ""):match("^gitdir: ([^\n]+)")
      if l then
        if l:sub(1, 1) ~= "/" then
          l = dir .. "/" .. l
        end
        return l, dir
      end
    end
    if dir == "/" or dir == "" then return nil end dir = dir:match("^(.*)/[^/]*$") if dir == "" then dir = "/" end end end
function M.gitbranch(cwd)
  local g = M.gitdir(cwd)
  if not g then
    return nil
  end
  local h = readall(g .. "/HEAD", 4096) or ""
  return h:match("^ref: refs/heads/([^\n]+)") or (h:match("^%x%x%x%x%x%x%x") and h:sub(1, 7))
end
local function refs(cwd, kinds)
  local g = M.gitdir(cwd) if not g then return {} end
  local common = (readall(g .. "/commondir", 4096) or ""):match("[^\n]+") if common then g = common:sub(1, 1) == "/" and common or g .. "/" .. common end
  local seen, o = {}, {}
  local function add(full)
    for _, k in ipairs(kinds) do
      local n = full:match("^refs/" .. k[1] .. "/(.+)$")
      if n and not seen[n] and not n:find("HEAD$") then
        seen[n] = true o[#o + 1] = {text = n, desc = k[2]}
      end
    end
  end
  local function walk(rel, depth)
    if depth > 6 or #o > 2000 then
      return
    end
    for _, e in ipairs(fs.readdir(g .. "/" .. rel) or {}) do
      if e[2] == "d" then
        walk(rel .. "/" .. e[1], depth + 1)
      elseif e[2] == "f" then
        add(rel .. "/" .. e[1])
      end
    end
  end
  for _, k in ipairs(kinds) do walk("refs/" .. k[1], 0) end
  for l in (readall(g .. "/packed-refs", 4 << 20) or ""):gmatch("[^\n]+") do local r = l:match("^%x+ (refs/.+)$") if r then add(r) end end
  return o end

local function processes()
  local o = {}
  local uid = (readall("/proc/self/status") or ""):match("Uid:%s*(%d+)")
  if not uid then return o end
  for _, e in ipairs(fs.readdir("/proc") or {}) do
    local pid = e[1]
    if pid:find("^%d+$") then
      local base = "/proc/" .. pid
      local st = readall(base .. "/status") or ""
      if st:match("Uid:%s*(%d+)") == uid then
        local c = readall(base .. "/cmdline", 4096) or ""
        if not c:find("[^%c%s]") then c = readall(base .. "/comm", 256) or "" end
        local desc = c:gsub("%c", " "):gsub("%s+$", "")
        if desc ~= "" then
          -- starttime is field 22, counting pid and the parenthesized command.
          local stat = readall(base .. "/stat") or ""
          local fields = {}
          for v in (stat:match("^%d+ %(.+%) (.*)$") or ""):gmatch("%S+") do fields[#fields + 1] = v end
          o[#o + 1] = {text = pid, kind = "pid", desc = desc, described = true, keep = true, started = tonumber(fields[20]) or 0}
        end
      end
    end
  end
  table.sort(o, function(a, b)
    return a.started > b.started or a.started == b.started and tonumber(a.text) > tonumber(b.text)
  end)
  return o
end

-- argument kinds -> items
local SIG = {"HUP", "INT", "QUIT", "KILL", "TERM", "USR1", "USR2", "STOP", "CONT", "CHLD", "PIPE", "ALRM", "WINCH", "EXIT"}
function M.kind(k, ctx, env)
  local function names(t, d) local o = {} for i, n in ipairs(t) do o[i] = {text = n, desc = d} end return o end
  if k == "none" or k == "text" then return {}
  elseif k == "dir" or k == "file" or k:find("^file:") then return M.paths(ctx.prefix, k, env.home)
  elseif k == "git.branch" then return refs(env.cwd, {{"heads", "branch"}})
elseif k == "git.ref" then
  local o = refs(env.cwd, {{"heads", "branch"}, {"tags", "tag"}, {"remotes", "remote branch"}})
  for _, x in ipairs((M.paths(ctx.prefix, "file", env.home))) do
    -- Branches can contain slashes, so the filter compares the whole prefix for both kinds.
    x.match = x.text
    o[#o + 1] = x
  end
  return o
  elseif k == "git.changed" then return M.paths(ctx.prefix, "file", env.home)
  elseif k == "signal" then return names(SIG, "signal")
elseif k == "user" then
  local o = {}
  for l in (readall("/etc/passwd") or ""):gmatch("[^\n]+") do
    local n, d = l:match("^([^:]+):[^:]*:[^:]*:[^:]*:([^:,]*)")
    if n then
      o[#o + 1] = {text = n, desc = d ~= "" and d or "user"}
    end
  end
  return o
  elseif k == "host" then local o, seen = {}, {}
    local function add(h, d) if not seen[h] and not h:find("[*?|%[!]") then seen[h] = true o[#o + 1] = {text = h, desc = d} end end
    if env.home then
      for l in (readall(env.home .. "/.ssh/config") or ""):gmatch("[^\n]+") do
        local hs = l:match("^%s*[Hh]ost%s+(.+)$")
        if hs then
          for h in hs:gmatch("%S+") do
            add(h, "ssh config")
          end
        end
      end
      for l in (readall(env.home .. "/.ssh/known_hosts") or ""):gmatch("[^\n]+") do
        local hs = l:match("^([^%s#@]+)")
        if hs then
          for h in hs:gmatch("[^,]+") do
            add(h, "known host")
          end
        end
      end
    end
    return o
  elseif k == "pid" then return processes()
  elseif k == "make.target" then local o, seen = {}, {} for _, f in ipairs{"GNUmakefile", "makefile", "Makefile"} do local s = readall(f) if s then
      for l in s:gmatch("[^\n]+") do
        local t = l:match("^([%w_][%w_./-]*)%s*:[^=]") or l:match("^([%w_][%w_./-]*)%s*:$")
        if t and not seen[t] then
          seen[t] = true o[#o + 1] = {text = t, desc = "target"}
        end
      end
      break
    end
  end
  return o
  end
  return nil end

-- one question, plain data in and out
function M.answer(q) local k = q[1]
  if k == "stat" then local st = vp.stat(q[2]) return st and {type = st.type, x = vp.access(q[2], "x")} or false
  elseif k == "paths" then local l, base, more = M.paths(q[2], q[3], q[4] or nil) return {list = l, base = base or "", more = more or false}
  elseif k == "programs" then return M.programs(q[2], q[3] or nil)
  elseif k == "branch" then return M.gitbranch(q[2]) or false
  elseif k == "kind" then return M.kind(q[2], {prefix = q[3]}, {home = q[4] or nil, cwd = q[5]}) or false end
  return false end

-- best tier only: prefix, prefix in any case, substring, letters in order
function M.filter(items, want, max)
  local tiers = {{}, {}, {}, {}} local lw = want:lower()
  local fuzzy = {} for c in lw:gmatch(utf8.charpattern) do fuzzy[#fuzzy + 1] = c end
  for _, it in ipairs(items) do local n = it.match or it.show or it.text local ln = n:lower()
    if n:sub(1, #want) == want then tiers[1][#tiers[1] + 1] = it
    elseif ln:sub(1, #lw) == lw then tiers[2][#tiers[2] + 1] = it
    elseif #want > 1 and ln:find(lw, 1, true) then tiers[3][#tiers[3] + 1] = it
  elseif #want > 1 then
    local p = 1
    for _, c in ipairs(fuzzy) do
      p = p and ln:find(c, p, true)
      if not p then
        break
      end p = p + #c
    end
    if p then
      tiers[4][#tiers[4] + 1] = it
    end
  end
end
  for _, t in ipairs(tiers) do if #t > 0 then
    if not t[1].keep then table.sort(t, function(a, b) return (a.show or a.text) < (b.show or b.text) end) end
    local more = #t > max if more then t = table.move(t, 1, max, 1, {}) end return t, more end end
  return {} end
return M
