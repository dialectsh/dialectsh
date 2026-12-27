-- SPDX-License-Identifier: MIT
-- runtime of the Taskfile frontend (lib/fe_task.lua): go-task v3 semantics (3.55.0), spec/15-task.md. Our own code. MIT
-- The command line, the Taskfile search, reading (lib/rt/yaml.lua) and includes, variables and Go templates
-- (lib/pure/gotmpl.lua), and running tasks. Commands run through dialectsh's own bash, in-process, with errexit as
-- go-task's interpreter (mvdan.cc/sh) runs them. Up-to-date checks: status commands, and sources/generates by checksum
-- (.task/checksum) or timestamp. Everything outside the subset fails with "unsupported:" and runs nothing more.
local R, vp = R, vp
local M = {}
M.untrusted = false
local VERSION = "3.55.0"
local T = R.pure("gotmpl")
local FN, H = R.pure("gotmplfn").funcs(T)
local str, clean = H.str, H.clean

-- the sh environment and the shell state of this run
local E
local function out(s) if E then E.io.stdout:write(s) else vp.write(1, s) end end
local function eout(s) if E then E.io.stderr:write(s) else vp.write(2, s) end end
-- errors: {k = "task", msg, code (go-task's exit code), status (a command's own), raw (printed without "task: ")}
local function terr(msg, code, t) t = t or {} t.k, t.msg, t.code = "task", msg, code or 1 error(t, 0) end
local function unsupported(what) terr("unsupported: " .. R.need("hints").text("task", what), 1) end
M.unsupported = unsupported

local isnil, islist, ismap = T.isnil, T.islist, T.ismap
local function newmap() return T.map() end
local function put(m, k, v) T.put(m, k, v) end
local function copymap(m) local r = newmap() for _, k in ipairs(m.k) do put(r, k, m.v[k]) end return r end
local function get(m, k) if ismap(m) then local v = m.v[k] if isnil(v) then return nil end return v end return nil end

local function isabs(p) return p:sub(1, 1) == "/" end
local function join(a, b) if isabs(b) then return clean(b) end return clean(a .. "/" .. b) end
local function exists(p) return vp.stat(p) ~= nil end
local function isdir(p) local st = vp.stat(p) return st and st.type == "d" end
-- files go through the session's policy: reads with R.source (nil, the reason, and true when the policy denied it),
-- writes with R.open
local function readfile(p)
  local s, e = R.source(R.cur, p)
  if s then return s end
  return nil, e end

-- ------------------------------------------------------------------------------------------ templates
local FUNCS
local function funcs()
  if FUNCS then return FUNCS end
  local F = {}
  for k, v in pairs(FN) do F[k] = v end
  local senv = R.need("sh").env
  F.env = function(k) return senv[str(k)] or "" end
  F.OS = function() return "linux" end
  F.ARCH = function()
    local m = R.need("sh").P.cmd("uname", "-m")
    local ok, st, _, so = pcall(m.outcome, m, true)
    so = ok and st == 0 and R.need("trim").right(so) or ""
    return ({x86_64 = "amd64", aarch64 = "arm64", i686 = "386", i386 = "386", armv7l = "arm", riscv64 = "riscv64"})[so] or so end
  F.numCPU = function() local n = 0 local s = readfile("/proc/cpuinfo") or "" for _ in s:gmatch("\nprocessor") do n = n + 1 end if s:find("^processor") then n = n + 1 end return math.max(n, 1) end
  F.exeExt = function() return "" end
  F.sha256sum = function(s) return vp.sha256(str(s)) end
  -- regex functions: RE2's common syntax through lib/rt/regex.lua (its subset; the rest fails loudly)
  local function rx(p) return R.need("regex").compile(str(p)) end
  -- every match of re in s: {start, end (exclusive), caps}, as Go's FindAll (an empty match right after one is skipped)
  local function all(re, s, n)
    local r, init, o = rx(re), 1, {}
    while init <= #s + 1 and (not n or n < 0 or #o < n) do
      local a, b, caps = r:find(s, init)
      if not a then break end
      if not (b == a and o[#o] and o[#o][2] == a) then o[#o + 1] = {a, b, caps} end
      init = b > a and b or a + 1 end
    return o end
  F.regexMatch = function(re, s) return rx(re):find(str(s), 1) ~= nil end
  F.regexFind = function(re, s) s = str(s) local m = all(re, s, 1)[1] return m and s:sub(m[1], m[2] - 1) or "" end
  F.regexFindAll = function(re, s, n) s = str(s) local l = T.list() for _, m in ipairs(all(re, s, n and math.tointeger(n))) do l[#l + 1] = s:sub(m[1], m[2] - 1) end return l end
  local function replace(re, s, repl, literal)
    s, repl = str(s), str(repl)
    local o, p = {}, 1
    for _, m in ipairs(all(re, s)) do
      o[#o + 1] = s:sub(p, m[1] - 1)
      if literal then o[#o + 1] = repl
      else o[#o + 1] = (repl:gsub("%$(%b{})", function(x) return "$" .. x:sub(2, -2) .. "\0" end):gsub("%$(%w+)%z?", function(x)
          local k = math.tointeger(tonumber(x))
          if k == 0 then return s:sub(m[1], m[2] - 1) end
          local a, b = k and m[3] and m[3][k * 2 - 1], k and m[3] and m[3][k * 2]
          if a and b then return s:sub(a, b - 1) end
          return "" end)) end
      p = m[2] end
    o[#o + 1] = s:sub(p)
    return table.concat(o) end
  F.regexReplaceAll = function(re, s, repl) return replace(re, s, repl, false) end
  F.regexReplaceAllLiteral = function(re, s, repl) return replace(re, s, repl, true) end
  F.regexSplit = function(re, s, n) s = str(s) local l, p = T.list(), 1
    for _, m in ipairs(all(re, s)) do if n and n > 0 and #l == n - 1 then break end l[#l + 1] = s:sub(p, m[1] - 1) p = m[2] end
    l[#l + 1] = s:sub(p) return l end
  F.regexQuoteMeta = function(s) return (str(s):gsub("[%^%$%(%)%.%[%]%*%+%-%?{}|\\]", "\\%0")) end
  F.now = function() local t = vp.wall and vp.wall() or os.time() return {t = "time", s = math.floor(t)} end
  -- date "2006-01-02" t: Go's reference layout, the common fields
  F.date = function(layout, t)
    local secs = type(t) == "table" and t.s or (type(t) == "number" and math.floor(t)) or os.time()
    local map = {{"2006", "%Y"}, {"January", "%B"}, {"Jan", "%b"}, {"Monday", "%A"}, {"Mon", "%a"}, {"MST", "%Z"}, {"-0700", "%z"},
      {"01", "%m"}, {"02", "%d"}, {"15", "%H"}, {"03", "%I"}, {"04", "%M"}, {"05", "%S"}, {"06", "%y"}, {"PM", "%p"}, {"_2", "%e"}}
    local l, o, i = str(layout), {}, 1
    while i <= #l do
      local hit
      for _, p in ipairs(map) do if l:sub(i, i + #p[1] - 1) == p[1] then hit = p break end end
      if hit then o[#o + 1] = hit[2] i = i + #hit[1] else local c = l:sub(i, i) o[#o + 1] = c == "%" and "%%" or c i = i + 1 end end
    return vp.strftime(table.concat(o), secs) end
  FUNCS = F
  return F end

local CACHE = {}
-- the text of s with vars; go-task leaves an unset variable empty ("<no value>" removed)
local function tmpl(s, vars)
  if type(s) ~= "string" or not s:find("{{", 1, true) then return s end
  local tree = CACHE[s]
  if not tree then
    local ok, t = pcall(T.parse, s, funcs())
    if not ok then if type(t) == "table" and t.k == "tmpl" then if t.unsupported then unsupported(t.msg:gsub("^unsupported: ", "")) end terr(t.msg, 1, {raw = true}) end error(t, 0) end
    tree = t CACHE[s] = t end
  local ok, r = pcall(T.exec, tree, vars, funcs())
  if not ok then if type(r) == "table" and r.k == "tmpl" then if r.unsupported then unsupported(r.msg:gsub("^unsupported: ", "")) end terr(r.msg, 1, {raw = true}) end error(r, 0) end
  return (r:gsub("<no value>", "")) end
-- {{.X}} alone keeps X's own value (a list stays a list): go-task's ref and for: var
local function tmplvalue(s, vars)
  local name = type(s) == "string" and s:match("^{{%s*%.([%w_]+)%s*}}$")
  if name then return get(vars, name) end
  return tmpl(s, vars) end

-- ------------------------------------------------------------------------------------------ running commands
-- A Taskfile selects the interpreter itself. Use the runtime's bash command directly,
-- keeping the normal exec hook and the recipe's own PATH for commands inside it.
local BASH = R.worker([[
  local S, a = ...
  if not vp.chdir(a.dir) then S.st = 127 return end
  S.cwd = vp.getcwd()
  S.vars.PWD = {v = S.cwd, x = true}
  -- The scope sends TERM directly to bash. Keep its launcher waiting for
  -- cleanup even when strands run as processes, without inheriting SIG_IGN.
  S.traps[15] = ""
  vp.trapmask(15, true, false)
  S.quietsig = a.timed
  S.st = R.exec(S, {"bash", "-c", a.text}, a.env, true, {"lua", R.bx.bashcmd})
]])
-- the deadline of a dependency with timeout: {at (vp.now()), task, text}; commands past it fail with exit 208
local DEADLINE
local function timedout() terr("[" .. DEADLINE.task .. "] command timeout exceeded (" .. DEADLINE.text .. ")", 208, {timeout = DEADLINE}) end
-- The launcher can exit before bash and its jobs. Signal the whole recipe once,
-- then allow the shell's usual two seconds for traps before forcing survivors out. After a hangup it gets HUP, and
-- what survives that is left (R.reap, lib/rt/strands.lua).
local function stoprecipe(scope, id)
  local mask = vp.mask(1)
  local stop = math.min(vp.now() + 2, DEADLINE and DEADLINE.cleanup or math.huge)
  vp.scopekill(scope, R.hungup and 1 or 15)
  -- A zero signal includes background jobs and adopted process groups.
  while vp.scopekill(scope, 0) > 0 do
    if vp.now() >= stop then
      if R.hungup then break end
      vp.scopekill(scope, 9)
    end
    vp.sleep(0.005) end
  if id then vp.wait(id) end
  vp.mask(mask) end
-- run text in dir through dialectsh's bash with errexit (and the set/shopt options); -> status, stdout (when captured)
-- a missing command reads as in go-task's interpreter
local NOTFOUND = "command_not_found_handle() { printf '\"%s\": executable file not found in $PATH\\n' \"$1\" >&2; return 127; }"
local function runsh(text, dir, env, opts, capture, drain)
  local P = R.need("sh").P
  local pre = {"set -e", NOTFOUND}
  for _, o in ipairs(opts and opts.set or {}) do
    local m = ({e = "errexit", u = "nounset", x = "xtrace", errexit = "errexit", nounset = "nounset", pipefail = "pipefail", xtrace = "xtrace"})[o]
    if not m then unsupported("set: " .. o) end
    pre[#pre + 1] = "set -o " .. m end
  for _, o in ipairs(opts and opts.shopt or {}) do
    if not (o == "globstar" or o == "nullglob" or o == "expand_aliases") then unsupported("shopt: " .. o) end
    pre[#pre + 1] = "shopt -s " .. o end
  local function wait(cond)
    cond.ms = (DEADLINE.at - vp.now()) * 1000
    if cond.ms <= 0 then timedout() end
    local ready, ended, why = vp.waitset(cond)
    if why == "timeout" then timedout() end
    return ready, ended end
  if DEADLINE and DEADLINE.at <= vp.now() then timedout() end
  local args = {dir = dir, text = table.concat(pre, "\n") .. "\n" .. text, env = {}, timed = DEADLINE ~= nil}
  for k, v in pairs(env) do
    if not k:match("^[%a_][%w_]*$") then terr("env: invalid variable name '" .. k .. "'", 102) end
    args.env[#args.env + 1] = {k, v} end
  local scope, outer = vp.scope(nil, true)
  local launched, p = pcall(R.proc, R.cur, {code = BASH, args = args, out = capture, wait = DEADLINE and wait})
  vp.scope(outer)
  if not launched then error(p, 0) end
  local ok, st, so = pcall(function()
    local buf, n = {}, 0
    for chunk in p.read do
      n = n + #chunk
      if n > P.capture_max then terr("command output exceeds " .. P.capture_max .. " bytes") end
      buf[#buf + 1] = chunk end
    return p.finish(true), capture and table.concat(buf) or nil end)
  if ok then
    -- Checks and individual defers have no later command to wait for their jobs.
    if drain and vp.scopekill(scope, 0) > 0 then stoprecipe(scope) end
    return st, so end
  if p.out then vp.close(p.out) end
  if p.id then stoprecipe(scope, p.id) end
  error(st, 0) end

-- a Go duration (time.ParseDuration) -> seconds, and its text as Go's Duration.String writes it
local DUNITS = {ns = 1e-9, us = 1e-6, ["µs"] = 1e-6, ms = 1e-3, s = 1, m = 60, h = 3600}
local function duration(v, key)
  local s = str(v)
  local total, rest = 0, s
  if s == "0" then return 0, "0s" end
  while rest ~= "" do
    local num, unit, r = rest:match("^(%d*%.?%d+)(%a+)(.*)$")
    if not num then num, unit, r = rest:match("^(%d*%.?%d+)(µs)(.*)$") end
    if not num or not DUNITS[unit] then terr((key or "timeout") .. ": invalid duration \"" .. s .. "\"", 102) end
    total = total + tonumber(num) * DUNITS[unit] rest = r end
  local ns = math.floor(total * 1e9 + 0.5)
  local function frac(n, d) local w, f = n // d, n % d
    if f == 0 then return tostring(w) end
    local fs = string.format("%0" .. #tostring(d - 1) .. "d", f):gsub("0+$", "")
    return w .. "." .. fs end
  local text
  if ns < 1000 then text = ns .. "ns"
  elseif ns < 1000000 then text = frac(ns, 1000) .. "µs"
  elseif ns < 1000000000 then text = frac(ns, 1000000) .. "ms"
  else
    local h, m = ns // 3600000000000, ns // 60000000000 % 60
    local sec = frac(ns % 60000000000, 1000000000) .. "s"
    text = h > 0 and h .. "h" .. m .. "m" .. sec or m > 0 and m .. "m" .. sec or sec end
  return total, text end

-- f(...) under a deadline secs from now (an outer one that comes first stays); -> the deadline in force, pcall's results
local function withdeadline(secs, text, task, f, ...)
  local outer = DEADLINE
  local mine = {at = vp.now() + secs, task = task, text = text, cleanup = outer and outer.cleanup}
  if outer and outer.at <= mine.at then mine = outer end
  DEADLINE = mine
  local r = table.pack(pcall(f, ...))
  DEADLINE = outer
  return mine, table.unpack(r, 1, r.n) end

-- ------------------------------------------------------------------------------------------ globbing (sources)
-- a pattern relative to dir, with ** for any directories; -> sorted absolute paths of files
local function glob(dir, pat)
  local base = isabs(pat) and "/" or dir
  local segs = {}
  for s in pat:gmatch("[^/]+") do segs[#segs + 1] = s end
  local found, seen = {}, {}
  local function add(p) if not seen[p] then seen[p] = true found[#found + 1] = p end end
  local function walk(d, k)
    if k > #segs then local st = vp.stat(d) if st and st.type ~= "d" then add(d) end return end
    local s = segs[k]
    if s == "**" then
      walk(d, k + 1)
      for _, e in ipairs(vp.readdir(d) or {}) do
        if e ~= "." and e ~= ".." then
          local p = d .. "/" .. e
          local st = vp.stat(p)
          if st and st.type == "d" then walk(p, k)
          elseif st and k == #segs then add(p) end end end
    elseif s:find("[*?[]") then
      for _, e in ipairs(vp.readdir(d) or {}) do
        if e ~= "." and e ~= ".." and vp.fnmatch(s, e) then walk(d .. "/" .. e, k + 1) end end
    elseif s == "." then walk(d, k + 1)
    elseif s == ".." then walk(clean(d .. "/.."), k + 1)
    else local p = d == "/" and "/" .. s or d .. "/" .. s if exists(p) then walk(p, k + 1) end end end
  walk(clean(base), 1)
  table.sort(found)
  return found end

-- ------------------------------------------------------------------------------------------ reading Taskfiles
local NAMES = {"Taskfile.yml", "taskfile.yml", "Taskfile.yaml", "taskfile.yaml", "Taskfile.dist.yml", "taskfile.dist.yml", "Taskfile.dist.yaml", "taskfile.dist.yaml"}
local function findin(dir) for _, n in ipairs(NAMES) do local p = join(dir, n) if exists(p) and not isdir(p) then return p end end end

local TASKKEYS = {}
for w in ([[cmds cmd deps desc summary vars env dotenv dir sources generates status preconditions silent method run label
  aliases internal ignore_error platforms requires prefix interactive set shopt prompt watch output]]):gmatch("%S+") do TASKKEYS[w] = true end
local TOPKEYS = {}
for w in ([[version vars env tasks includes dotenv silent set shopt run method output interval]]):gmatch("%S+") do TOPKEYS[w] = true end

local function yamlread(path)
  local src, why = readfile(path)
  if not src then
    if why == "denied by policy" then terr(path .. ": Permission denied", 100) end
    terr("No Taskfile found at \"" .. path .. "\"", 100) end
  local Y = R.need("yaml")
  local ok, v = pcall(Y.parse, src)
  if not ok then
    local m = type(v) == "table" and (v.msg or v.m) or tostring(v)
    if m:find("^unsupported:") then unsupported(m:gsub("^unsupported: ", "")) end
    terr("Failed to parse " .. path:match("[^/]*$") .. ":\n" .. m, 109) end
  return v end

-- Check the whole file before even a variable's sh: can run. In particular,
-- an empty sequence and an empty mapping are distinct YAML values.
local function scalar(v) return v ~= nil and type(v) ~= "table" end
local function checkvars(defs, key, exported)
  if not ismap(defs) then terr(key .. " must be a mapping", 102) end
  for _, name in ipairs(defs.k) do
    if exported and not name:match("^[%a_][%w_]*$") then terr(key .. ": invalid variable name '" .. name .. "'", 102) end
    local d = defs.v[name]
    if ismap(d) then
      local what = key .. "." .. name
      for _, k in ipairs(d.k) do
        if k == "sh" or k == "ref" or k == "dir" then
          if not scalar(get(d, k)) then terr(what .. "." .. k .. " must be a scalar", 102) end
        elseif k == "map" then
          if not ismap(d.v[k]) then terr(what .. ".map must be a mapping", 102) end
        elseif k ~= "map" and k ~= "value" then terr(what .. ": invalid variable type '" .. k .. "'", 102) end end
      if d.v.sh == nil and d.v.ref == nil and d.v.map == nil and d.v.value == nil then
        terr(what .. " needs sh, ref, map or value", 102) end end end end

local structured = {cmds=true, deps=true, sources=true, generates=true, preconditions=true}
local lists = {status=true, dotenv=true, set=true, shopt=true, aliases=true, platforms=true, excludes=true}
local flags = {silent=true, internal=true, ignore_error=true, interactive=true, optional=true, flatten=true, watch=true}
-- Additional YAML spellings accepted when the destination field is a boolean.
local bools = {y=true, Y=true, yes=true, Yes=true, YES=true, on=true, On=true, ON=true,
               n=false, N=false, no=false, No=false, NO=false, off=false, Off=false, OFF=false}
local function fields(m, where)
  for _, k in ipairs(m.k) do
    local v, key = m.v[k], where .. k
    if not k:find("^x%-") then
      if k == "vars" or k == "env" then checkvars(v, key, k == "env")
      elseif k == "tasks" or k == "includes" or k == "requires" then
        if not ismap(v) then terr(key .. " must be a mapping", 102) end
      elseif structured[k] or lists[k] or k == "prompt" and islist(v) then
        if not islist(v) then terr(key .. " must be a list", 102) end
        if not structured[k] then
          for _, x in ipairs(v) do
            local arch = k == "platforms" and x == 386
            if not scalar(x) or (k == "platforms" or k == "set" or k == "shopt") and type(x) ~= "string" and not arch then
              terr(key .. " entries must be strings", 102) end end end
      elseif isnil(v) then
        -- Optional scalar fields may be left blank.
      elseif flags[k] then
        if bools[v] ~= nil then m.v[k] = bools[v]
        elseif type(v) ~= "boolean" then terr(key .. " must be a boolean", 102) end
      elseif k == "timeout" then duration(v, key)
      elseif k ~= "cmd" and k ~= "defer" and k ~= "for" and not scalar(v) then terr(key .. " must be a scalar", 102) end end end end

local function checkcmd(x, key)
  if scalar(x) then return end
  if not ismap(x) then terr(key .. " needs a command or a mapping", 102) end
  local cmd, task, defer = get(x, "cmd"), get(x, "task"), get(x, "defer")
  if cmd == nil and task == nil and defer == nil then
    local keys = #x.k > 0 and " (got '" .. table.concat(x.k, "', '") .. "')" or ""
    terr(key .. " needs cmd, task or defer" .. keys, 102) end
  for _, k in ipairs(x.k) do
    if not (k == "cmd" or k == "task" or k == "defer" or k == "silent" or k == "ignore_error" or k == "platforms" or k == "for" or k == "vars" or k == "timeout") then
      unsupported("the command key '" .. k .. "' (" .. key .. ")") end end
  fields(x, key .. ".")
  if cmd ~= nil and not scalar(cmd) then terr(key .. ".cmd must be a scalar", 102) end
  if defer ~= nil then
    if get(defer, "defer") ~= nil then unsupported("defer: inside a deferred command") end
    checkcmd(defer, key .. ".defer") end
  local fo = get(x, "for")
  if ismap(fo) then
    for _, k in ipairs(fo.k) do
      if not (k == "var" or k == "split" or k == "as" or k == "matrix") then
        unsupported("the for key '" .. k .. "' (" .. key .. ".for)") end end
    if get(fo, "matrix") ~= nil then unsupported("for: matrix") end
    if type(get(fo, "var")) ~= "string" then terr(key .. ".for needs a variable name", 102) end
    fields(fo, key .. ".for.")
  elseif fo ~= nil and not islist(fo) and fo ~= "sources" and fo ~= "generates" then
    terr(key .. ".for needs a list, var, sources or generates", 102) end end

local function checktask(raw, name)
  if isnil(raw) then raw = newmap() end
  if type(raw) == "string" or islist(raw) then local m = newmap() put(m, "cmds", type(raw) == "string" and T.list{raw} or raw) raw = m end
  if not ismap(raw) then terr("task \"" .. name .. "\" is not a mapping", 102) end
  for _, k in ipairs(raw.k) do if not TASKKEYS[k] then unsupported("the task key '" .. k .. "' (task " .. name .. ")") end end
  local key = "tasks." .. name .. "."
  fields(raw, key)
  for _, k in ipairs({"sources", "generates"}) do
    for _, x in ipairs(get(raw, k) or {}) do
      if ismap(x) then
        for _, name in ipairs(x.k) do
          if name ~= "exclude" then unsupported("the " .. k .. " key '" .. name .. "' (" .. key .. k .. ")") end end end
      if type(x) ~= "string" and type(get(x, "exclude")) ~= "string" then
        terr(key .. k .. " entries need a pattern or exclude", 102) end end end
  for _, d in ipairs(get(raw, "deps") or {}) do
    if ismap(d) then
      if d.v["for"] ~= nil then unsupported("for: in deps") end
      for _, k in ipairs(d.k) do
        if not (k == "task" or k == "vars" or k == "silent" or k == "timeout") then
          unsupported("the dependency key '" .. k .. "' (" .. key .. "deps)") end end
      fields(d, key .. "deps.")
      if not scalar(get(d, "task")) then terr(key .. "deps entries need a task name", 102) end
    elseif type(d) ~= "string" then terr(key .. "deps entries need a task name", 102) end end
  for _, p in ipairs(get(raw, "preconditions") or {}) do
    if not scalar(p) and not scalar(get(p, "sh")) then terr(key .. "preconditions entries need a scalar sh command", 102) end
    if ismap(p) then
      for _, k in ipairs(p.k) do
        if k ~= "sh" and k ~= "msg" then unsupported("the precondition key '" .. k .. "' (" .. key .. "preconditions)") end end
      fields(p, key .. "preconditions.") end end
  local req = get(raw, "requires")
  if req then
    for _, k in ipairs(req.k) do
      if k ~= "vars" then unsupported("the requires key '" .. k .. "' (" .. key .. "requires)") end end end
  local rv = req and req.v.vars
  if rv ~= nil then
    if not islist(rv) then terr(key .. "requires.vars must be a list", 102) end
    for _, v in ipairs(rv) do
      if ismap(v) then
        for _, k in ipairs(v.k) do
          if k == "enum" then unsupported("requires: enum") end
          if k ~= "name" then unsupported("the requires.vars key '" .. k .. "' (" .. key .. "requires.vars)") end end end
      if not scalar(v) and not scalar(get(v, "name")) then terr(key .. "requires.vars entries need a name", 102) end end end
  local cmds, cmd = get(raw, "cmds"), get(raw, "cmd")
  if cmd ~= nil then
    if cmds then terr(key .. "cmd and cmds cannot both be set", 102) end
    checkcmd(cmd, key .. "cmd") end
  for i, x in ipairs(cmds or {}) do checkcmd(x, key .. "cmds[" .. i .. "]") end
  return raw end

-- a Taskfile as read: {path, dir, raw, tasks (map), vars, env, includes, dotenv, ...}
local TFCACHE = {}
local loadtf0
local function loadtf(path) local tf = TFCACHE[path] if not tf then tf = loadtf0(path) TFCACHE[path] = tf end return tf end
function loadtf0(path)
  local raw = yamlread(path)
  if isnil(raw) then raw = newmap() end
  if not ismap(raw) then terr("Failed to parse " .. path:match("[^/]*$") .. ":\nyaml: the Taskfile is not a mapping", 102) end
  for _, k in ipairs(raw.k) do if not TOPKEYS[k] and not k:find("^x%-") then unsupported("the Taskfile key '" .. k .. "'") end end
  fields(raw, "")
  local v = get(raw, "version")
  if v == nil then terr("Missing schema version in Taskfile \"" .. path .. "\"", 102) end
  local vs = tostring(v)
  if not (vs == "3" or vs:match("^3%.")) then terr("Taskfile \"" .. path .. "\" has schema version " .. vs .. "; dialectsh-task reads version 3 only", 102) end
  if get(raw, "output") and get(raw, "output") ~= "interleaved" then unsupported("output: " .. T.show(get(raw, "output"))) end
  return {path = path, dir = path:match("^(.*)/[^/]*$") or ".", raw = raw, tasks = get(raw, "tasks") or newmap(), vars = get(raw, "vars"), env = get(raw, "env"),
    includes = get(raw, "includes"), dotenv = get(raw, "dotenv"), silent = get(raw, "silent"), set = get(raw, "set"), shopt = get(raw, "shopt"),
    run = get(raw, "run"), method = get(raw, "method")} end

local function strlist(v, what)
  if v == nil then return {} end
  if type(v) == "string" then return {v} end
  if not islist(v) then terr(what .. " must be a list", 102) end
  local o = {} for i = 1, #v do o[i] = v[i] end return o end

-- the whole run: TASKS (name -> task record), ORDER (names as read), ALIASES (name -> task name), ROOT
local TASKS, ORDER, ALIASES, ROOT, CFG
-- the included Taskfiles, in the order read
local INCLUDED = {}

-- one task record: {name, raw, tf, levels (include levels from the root down), base (directory it runs in), internal}
local function addtask(name, raw, tf, levels, base, internal, ns)
  if TASKS[name] then terr("Found multiple tasks (" .. name .. ") included by \"" .. ns .. "\"", 203) end
  local t = {name = name, raw = raw, tf = tf, levels = levels, base = base, internal = internal or get(raw, "internal") == true}
  TASKS[name] = t ORDER[#ORDER + 1] = name
  return t end

local function loadall(rootpath, rootdir)
  TASKS, ORDER, ALIASES = {}, {}, {}
  local seen = {}
  local function walk(path, prefix, levels, base, internal, stack, flatten, excludes)
    if stack[path] then terr("include cycle detected between " .. stack[path] .. " <--> " .. path, 102) end
    local tf = loadtf(path)
    if not ROOT then ROOT = tf end
    local st2 = setmetatable({[path] = path}, {__index = stack})
    for _, name in ipairs(tf.tasks.k) do
      local full = flatten and name or prefix .. name
      local raw = checktask(tf.tasks.v[name], full)
      if not (excludes and excludes[name]) then
        local t = addtask(full, raw, tf, levels, base, internal, prefix)
        t.short = name t.prefix = prefix
        local al = get(t.raw, "aliases")
        t.aliases = {}
        for _, a in ipairs(strlist(al, "aliases")) do t.aliases[#t.aliases + 1] = (flatten and "" or prefix) .. str(a) end
        -- an included Taskfile's default task answers to the namespace itself
        if name == "default" and prefix ~= "" and not flatten then t.bare = {prefix:sub(1, -2)} end
        if t.prefix ~= "" and t.nsaliases then for _, a in ipairs(t.nsaliases) do t.aliases[#t.aliases + 1] = a end end end end
    if tf.includes then
      for _, ns in ipairs(tf.includes.k) do
        local inc = tf.includes.v[ns]
        local spec = ismap(inc) and inc or nil
        local file = spec and get(spec, "taskfile") or inc
        if type(file) ~= "string" then terr("include \"" .. ns .. "\" needs a taskfile", 102) end
        if spec then for _, k in ipairs(spec.k) do
            if not (k == "taskfile" or k == "dir" or k == "optional" or k == "internal" or k == "aliases" or k == "vars" or k == "flatten" or k == "excludes") then unsupported("the include key '" .. k .. "'") end end end
        if spec then fields(spec, "includes." .. ns .. ".") end
        if file:find("://", 1, true) then unsupported("remote Taskfiles (" .. file .. ")") end
        if file:find("{{", 1, true) then unsupported("templates in an include's taskfile (" .. file .. ")") end
        local p = join(tf.dir, file)
        if isdir(p) then p = findin(p) or p end
        if not exists(p) or isdir(p) then
          if not (spec and get(spec, "optional") == true) then terr("No Taskfile found at \"" .. p .. "\"", 100) end
        else
          local dir = spec and get(spec, "dir")
          if dir and type(dir) == "string" and dir:find("{{", 1, true) then unsupported("templates in an include's dir") end
          local nbase = dir and join(tf.dir, str(dir)) or base
          local lv = {} for i, l in ipairs(levels) do lv[i] = l end
          lv[#lv + 1] = {vars = spec and get(spec, "vars"), tfpath = p, parentdir = tf.dir, parentpath = tf.path, adv = spec ~= nil}
          local ex
          if spec and get(spec, "excludes") then ex = {} for _, e in ipairs(strlist(get(spec, "excludes"), "excludes")) do ex[e] = true end end
          local before = #ORDER
          local flat = spec and get(spec, "flatten") == true
          walk(p, flat and prefix or prefix .. ns .. ":", lv, nbase, internal or (spec and get(spec, "internal") == true), st2, flat, ex)
          -- the include's own aliases: other namespaces for the same tasks
          for _, a in ipairs(strlist(spec and get(spec, "aliases"), "aliases")) do
            for k = before + 1, #ORDER do local t = TASKS[ORDER[k]]
              if t.prefix == prefix .. ns .. ":" then
                local an = prefix .. str(a) .. ":" .. t.short
                t.nsal = t.nsal or {} t.nsal[#t.nsal + 1] = an
                for _, ta in ipairs(strlist(get(t.raw, "aliases"), "aliases")) do t.nsal[#t.nsal + 1] = prefix .. str(a) .. ":" .. str(ta) end
                if t.short == "default" then t.bare = t.bare or {} t.bare[#t.bare + 1] = prefix .. str(a) end end end end
        end end end
    if not seen[path] and tf ~= ROOT then INCLUDED[#INCLUDED + 1] = path end
    seen[path] = tf
    return tf end
  walk(rootpath, "", {}, rootdir, false, {}, false, nil)
  for _, n in ipairs(ORDER) do local t = TASKS[n]
    for _, a in ipairs(t.aliases) do ALIASES[a] = ALIASES[a] or n end
    for _, a in ipairs(t.nsal or {}) do ALIASES[a] = ALIASES[a] or n end
    for _, a in ipairs(t.bare or {}) do ALIASES[a] = ALIASES[a] or n end end end

-- ------------------------------------------------------------------------------------------ variables
local SHCACHE = {}
-- --summary shows sh: variables as written and runs none of them
local SUMMARY = false
local DOTENV = {}
-- a dotenv file: KEY=VALUE lines, export, quotes, comments (godotenv's common form)
local function readdotenv(path)
  local s, why = readfile(path)
  if not s then
    if why == "denied by policy" then terr(path .. ": Permission denied", 1) end
    return nil end
  local r, bindings = {}, {}
  for line in (s .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    local l = line:gsub("^%s*export%s+", "")
    local k, v = l:match("^%s*([%w_%.]+)%s*[=:]%s*(.-)%s*$")
    if k then
      if v:sub(1, 1) == "'" then v = v:match("^'(.*)'") or v:sub(2)
      else
        if v:sub(1, 1) == '"' then v = v:match('^"(.*)"') or v:sub(2) v = v:gsub("\\n", "\n"):gsub('\\"', '"')
        else v = v:gsub("%s+#.*$", "") end
        -- Expand once, using only earlier assignments in this file.
        v = v:gsub("(\\?)%$({?)([A-Z0-9_]+)(}?)", function(esc, open, name, close)
          if esc ~= "" or open == "{" and close == "" then return "$" .. open .. name .. close end
          return (bindings[name] or "") .. (open == "" and close or "") end)
      end
      bindings[k] = v
      r[#r + 1] = {k, v} end end
  return r end

local function mkdirs(p)
  local acc = ""
  for part in p:gmatch("[^/]+") do acc = acc .. "/" .. part if not exists(acc) then
      local P = R.need("sh").P
      P.cmd("mkdir", "-p", p):run() return end end end
local function preparedir(dir)
  if not exists(dir) then
    local ok, err = pcall(mkdirs, dir)
    if not ok then
      if type(err) ~= "table" or err.k ~= "cmd" then error(err, 0) end
      terr("cannot make directory \"" .. dir .. "\"", 201) end end
end

local function collection(v, scope)
  if type(v) == "string" then return tmpl(v, scope) end
  if islist(v) then local r = T.list() for i = 1, #v do r[i] = collection(v[i], scope) end return r end
  if ismap(v) then local r = newmap() for _, k in ipairs(v.k) do put(r, k, collection(v.v[k], scope)) end return r end
  return v end

-- one var definition -> its value: a string is a template; sh: runs; ref: names a value; map: a map
local function evalvar(name, def, scope, dir, env)
  if type(def) == "string" then return tmpl(def, scope) end
  if type(def) == "number" or type(def) == "boolean" then return def end
  if isnil(def) then return "" end
  if islist(def) then return collection(def, scope) end
  if ismap(def) then
    local sh, ref, mp, val = get(def, "sh"), get(def, "ref"), get(def, "map"), get(def, "value")
    if sh ~= nil and SUMMARY then return "" end
    if sh ~= nil then
      local cmd = tmpl(str(sh), scope)
      local d = get(def, "dir") and join(dir, tmpl(str(get(def, "dir")), scope)) or dir
      local key = d .. "\0" .. cmd
      if SHCACHE[key] == nil then
        -- the command sees the variables so far (strings, numbers, booleans) as environment; the process's own win
        local e, os_ = {}, R.need("sh").env
        for k, v in pairs(env or {}) do e[k] = v end
        for _, k in ipairs(scope.k) do local v = scope.v[k]
          local ty = type(v)
          if os_[k] == nil and (ty == "string" or ty == "number" or ty == "boolean") then e[k] = str(v) end end
        -- The evaluation directory may be an include base before TASK_DIR is resolved.
        if not CFG.status and d == dir then preparedir(d) end
        local st, so = runsh(cmd, d, e, nil, true)
        if st ~= 0 then terr("Command \"" .. cmd .. "\" failed: exit status " .. st, 1, {shfail = true}) end
        SHCACHE[key] = (so or ""):gsub("\r?\n$", "") end
      return SHCACHE[key] end
    if ref ~= nil then
      local r = str(ref)
      local expr = r:match("^%s*{{") and r or "{{" .. r .. "}}"
      local v = tmplvalue(expr, scope)
      if v ~= nil then return v end
      local ok, tree = pcall(T.parse, expr, funcs())
      if ok then local ok2, x = pcall(function()
          -- the pipeline's own value: run it as {{$v := …}} and read $v back
          local t2 = T.parse("{{$__v := " .. expr:match("^%s*{{%-?%s*(.-)%s*%-?}}%s*$") .. "}}", funcs())
          local got
          local F2 = setmetatable({__got = function(v) got = v return "" end}, {__index = funcs()})
          T.exec(T.parse("{{$__v := " .. expr:match("^%s*{{%-?%s*(.-)%s*%-?}}%s*$") .. "}}{{__got $__v}}", F2), scope, F2)
          return got end)
        if ok2 then return x end end
      return nil end
    if mp ~= nil then return collection(mp, scope) end
    if val ~= nil then return val end
    return "" end
  return def end

-- add a vars: map to scope, each value evaluated in order with the ones before it visible
local function applyvars(scope, defs, dir, env, skip)
  if defs == nil or isnil(defs) then return scope end
  for _, k in ipairs(defs.k) do
    if not (skip and skip[k]) then put(scope, k, evalvar(k, defs.v[k], scope, dir, env)) end end
  return scope end

local function envmap(m) local t = {} for k, v in pairs(m) do t[k] = v end return t end
-- the env: map of a Taskfile or task -> {NAME = text} (the operating system's own values win, as go-task)
local function applyenv(envt, defs, scope, dir, osenv, base, overrides)
  local all = {}
  if defs == nil or isnil(defs) then return all end
  for _, k in ipairs(defs.k) do
    if not overrides or overrides.v[k] == nil then
      local v = evalvar(k, defs.v[k], scope, dir, base)
      if osenv[k] == nil then envt[k] = str(v) end
      all[#all + 1] = {k, str(v)} end
  end
  return all end

local GLOBAL, GLOBALENV, ENVDEFS
local function osenv() return R.need("sh").env end
local function cliargs_text()
  local o = {} for i, a in ipairs(CFG.cli_args) do o[i] = FN.shellQuote(a) end return table.concat(o, " ") end
local function specials(scope)
  put(scope, "CLI_ARGS", cliargs_text())
  put(scope, "CLI_ARGS_LIST", T.list(table.move(CFG.cli_args, 1, #CFG.cli_args, 1, {})))
  put(scope, "CLI_FORCE", CFG.force == true)
  put(scope, "CLI_SILENT", CFG.silent == true)
  put(scope, "CLI_VERBOSE", CFG.verbose == true)
  put(scope, "CLI_OFFLINE", false)
  put(scope, "CLI_ASSUME_YES", CFG.yes == true)
  put(scope, "ROOT_TASKFILE", ROOT.path)
  put(scope, "ROOT_DIR", CFG.rootdir)
  put(scope, "TASKFILE", ROOT.path)
  put(scope, "TASKFILE_DIR", ROOT.dir)
  put(scope, "USER_WORKING_DIR", CFG.userdir)
  put(scope, "TASK_EXE", CFG.exe or "task")
  put(scope, "TASK_VERSION", VERSION) end

-- the global scope: the operating system's environment, the special variables, dotenv, the root Taskfile's env and
-- vars (command-line NAME=value ones win, but the root's templates see them)
local function globals()
  if GLOBAL then return GLOBAL, GLOBALENV end
  local scope = newmap()
  local os_ = osenv()
  local names = {} for k in pairs(os_) do names[#names + 1] = k end table.sort(names)
  for _, k in ipairs(names) do put(scope, k, os_[k]) end
  specials(scope)
  local envt = {}
  -- dotenv: the first file that sets a name wins; the environment wins over all
  for _, f in ipairs(strlist(ROOT.dotenv, "dotenv")) do
    local p = join(ROOT.dir, tmpl(str(f), scope))
    for _, kv in ipairs(readdotenv(p) or {}) do
      if DOTENV[kv[1]] == nil then DOTENV[kv[1]] = kv[2] DOTENV.__order = DOTENV.__order or {} table.insert(DOTENV.__order, kv[1]) end end end
  -- go-task merges the env and vars of every included Taskfile into the root's: a later one overwrites a name in place
  local function mergeall(key)
    local defs = newmap()
    for _, tf in ipairs({ROOT, table.unpack(INCLUDED)}) do
      if type(tf) == "string" then tf = loadtf(tf) end
      local m = tf[key]
      if ismap(m) then for _, k in ipairs(m.k) do put(defs, k, m.v[k]) end end end
    return defs end
  local fromenv = {}
  ENVDEFS = mergeall("env")
  for _, kv in ipairs(applyenv(envt, ENVDEFS, scope, CFG.rootdir, os_, envt)) do put(scope, kv[1], kv[2]) fromenv[kv[1]] = true end
  for _, k in ipairs(DOTENV.__order or {}) do if os_[k] == nil and envt[k] == nil then envt[k] = DOTENV[k] end end
  for _, k in ipairs(DOTENV.__order or {}) do if not fromenv[k] then put(scope, k, DOTENV[k]) end end
  -- the command line's NAME=value ones win over all of them
  local cli = {} for _, kv in ipairs(CFG.vars) do put(scope, kv[1], kv[2]) cli[kv[1]] = true end
  applyvars(scope, mergeall("vars"), CFG.rootdir, envt, cli)
  GLOBAL, GLOBALENV = scope, envt
  return scope, envt end

-- what a listing's descriptions see: the environment and the special variables (go-task lists without running sh:)
local function listscope()
  local scope = newmap()
  local os_ = osenv()
  for k, v in pairs(os_) do put(scope, k, v) end
  specials(scope)
  for _, kv in ipairs(CFG.vars) do put(scope, kv[1], kv[2]) end
  return scope end

-- ------------------------------------------------------------------------------------------ tasks
local function lookup(name)
  if TASKS[name] then return TASKS[name], name, nil end
  if ALIASES[name] then return TASKS[ALIASES[name]], name, nil end
  -- wildcard names: build-* matches build-x and MATCH holds the parts
  for _, n in ipairs(ORDER) do
    if n:find("*", 1, true) then
      local pat = "^" .. n:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", "(.-)") .. "$"
      local caps = table.pack(name:match(pat))
      if caps[1] ~= nil then local l = T.list() for i = 1, caps.n do l[i] = caps[i] end return TASKS[n], name, l end end end
  return nil end

local function notfound(name)
  local e = {k = "task", msg = "Task \"" .. name .. "\" does not exist", code = 200, notfound = true}
  error(e, 0) end

-- the compiled view of a task for one call: vars, env, dir and its fields with templates applied
local function compile(name, callvars)
  local t, called, match = lookup(name)
  if not t then notfound(name) end
  local g, genv = globals()
  local scope = copymap(g)
  local envt = {} for k, v in pairs(genv) do envt[k] = v end
  local os_ = osenv()
  -- include levels: for an include written as a mapping, the include's vars, then the vars of the including Taskfile
  -- with the included one's merged in (go-task's copy taken when it read them: these win over the command line's)
  for _, l in ipairs(t.levels) do
    local tf = loadtf(l.tfpath)
    if l.adv then
      applyvars(scope, l.vars, CFG.rootdir, envt)
      local snap = newmap()
      for _, m in ipairs({loadtf(l.parentpath).vars or false, tf.vars or false}) do if ismap(m) then for _, k in ipairs(m.k) do put(snap, k, m.v[k]) end end end
      applyvars(scope, snap, CFG.rootdir, envt) end
    for _, f in ipairs(strlist(tf.dotenv, "dotenv")) do
      for _, kv in ipairs(readdotenv(join(tf.dir, tmpl(str(f), scope))) or {}) do if os_[kv[1]] == nil and envt[kv[1]] == nil then envt[kv[1]] = kv[2] end end end end
  if callvars then for _, k in ipairs(callvars.k) do put(scope, k, callvars.v[k]) end end
  put(scope, "TASK", match and called or t.name)
  put(scope, "ALIAS", called)
  put(scope, "TASKFILE", t.tf.path)
  put(scope, "TASKFILE_DIR", t.tf.dir)
  if match then put(scope, "MATCH", match) end
  local raw = t.raw
  -- the directory: the task's dir: relative to where its Taskfile's tasks run
  local dir = t.base
  local dirv = get(raw, "dir")
  local c = {t = t, name = match and called or t.name, raw = raw, scope = scope}
  -- A literal dir also applies to task-local sh: variables. A directory
  -- template can depend on those variables, which run from the task base.
  local templated = dirv and str(dirv):find("{{", 1, true)
  if dirv and not templated then dir = join(t.base, str(dirv)) end
  if not templated then put(scope, "TASK_DIR", dir) end
  -- Status checks need an existing shell directory without changing the paths being checked.
  local function vardir(path)
    if CFG.status and not exists(path) then return exists(t.base) and t.base or CFG.rootdir end
    return path end
  applyvars(scope, get(raw, "vars"), vardir(dir), envt)
  if templated then dir = join(t.base, tmpl(str(dirv), scope)) end
  put(scope, "TASK_DIR", dir)
  c.dir = dir
  -- Merge task exports before evaluating global env so a shadowed sh: does not run again.
  -- Earlier dotenv files win, then the task's explicit env takes precedence.
  local exports = get(raw, "env")
  local files = strlist(get(raw, "dotenv"), "dotenv")
  if #files > 0 then
    local merged = newmap()
    for i = #files, 1, -1 do
      local path = join(dir, tmpl(str(files[i]), scope))
      for _, kv in ipairs(readdotenv(path) or {}) do put(merged, kv[1], kv[2]) end end
    if exports then for _, k in ipairs(exports.k) do put(merged, k, exports.v[k]) end end
    exports = merged end
  c.exports = exports
  -- The global template scope saw env before vars. Render the exported values
  -- separately for each call, with its include, caller and task variables in scope.
  applyenv(envt, ENVDEFS, scope, CFG.rootdir, os_, envt, exports)
  applyenv(envt, exports, scope, vardir(dir), os_, envt)
  c.env = envt
  c.silent = get(raw, "silent") == true or (t.tf.silent == true and get(raw, "silent") == nil)
  c.label = get(raw, "label") and tmpl(str(get(raw, "label")), scope) or c.name
  if c.label == "" then c.label = c.name end
  c.ignore_error = get(raw, "ignore_error") == true
  c.set = {} for _, x in ipairs(strlist(t.tf.set, "set")) do c.set[#c.set + 1] = x end for _, x in ipairs(strlist(get(raw, "set"), "set")) do c.set[#c.set + 1] = x end
  c.shopt = {} for _, x in ipairs(strlist(t.tf.shopt, "shopt")) do c.shopt[#c.shopt + 1] = x end for _, x in ipairs(strlist(get(raw, "shopt"), "shopt")) do c.shopt[#c.shopt + 1] = x end
  c.run = get(raw, "run") or t.tf.run or "always"
  c.method = get(raw, "method") or t.tf.method or "checksum"
  if get(raw, "prompt") and not (SUMMARY or CFG.dry or CFG.yes) then unsupported("prompt: (task " .. t.name .. ")") end
  if get(raw, "watch") == true then unsupported("watch: (task " .. t.name .. ")") end
  if get(raw, "output") then unsupported("output: (task " .. t.name .. ")") end
  if get(raw, "interactive") == true then c.interactive = true end
  return c end

-- platforms: [linux, amd64, linux/amd64]
local function platformok(list, scope)
  if list == nil then return true end
  local arch = funcs().ARCH()
  for _, p in ipairs(strlist(list, "platforms")) do
    p = str(p)
    local o, a = p:match("^([^/]+)/([^/]+)$")
    if o then if o == "linux" and a == arch then return true end
    elseif p == "linux" or p == arch then return true end end
  return false end

-- the sources and generates of a task (globs, with exclude: entries)
local function statedir() return CFG.tempdir or join(CFG.rootdir, ".task") end
local function filesof(c, key)
  local l = get(c.raw, key)
  if l == nil then return nil end
  local files, ex = {}, {}
  for i = 1, #l do local x = l[i]
    if ismap(x) and get(x, "exclude") then for _, f in ipairs(glob(c.dir, tmpl(str(get(x, "exclude")), c.scope))) do ex[f] = true end
    elseif type(x) == "string" then
      local pat = tmpl(x, c.scope)
      local state = key == "sources" and pat:find("[*?[]") and statedir() .. "/"
      for _, f in ipairs(glob(c.dir, pat)) do
        if not state or f:sub(1, #state) ~= state then files[#files + 1] = f end end
    else terr(key .. " entries are strings", 102) end end
  local o, seen = {}, {}
  for _, f in ipairs(files) do if not ex[f] and not seen[f] then seen[f] = true o[#o + 1] = f end end
  table.sort(o)
  return o, l end

local function statefile(kind, label)
  -- Keep ordinary labels readable. Reserve % for labels that need encoding.
  if label == "" or label == "." or label == ".." or #label > 255 or label:find("[:/\\*%%%z]") then
    label = "%" .. vp.sha256(label) end
  return statedir() .. "/" .. kind .. "/" .. label end
local function writefile(p, s)
  mkdirs(p:match("^(.*)/"))
  local fd = R.open(R.cur, p, "w")
  if fd then vp.write(fd, s) vp.close(fd) end end

local function checksum(files)
  local parts = {}
  for _, f in ipairs(files) do parts[#parts + 1] = f .. "\0" .. (readfile(f) or "") .. "\0" end
  return vp.sha256(table.concat(parts)):sub(1, 32) end

-- -> up to date?, and what to record after a successful run
local function uptodate(c)
  local status = get(c.raw, "status")
  local sources, rawsrc = filesof(c, "sources")
  local statusok
  if status ~= nil then
    statusok = true
    for _, s in ipairs(strlist(status, "status")) do
      local st = runsh("exec >/dev/null 2>&1\n" .. tmpl(str(s), c.scope), c.dir, c.env, c, false, true)
      if st ~= 0 then statusok = false break end end end
  if rawsrc == nil then return statusok == true, nil end
  local gens = filesof(c, "generates")
  local rawgen = get(c.raw, "generates")
  local gensok = true
  if rawgen then for i = 1, #rawgen do local x = rawgen[i]
      if type(x) == "string" and #glob(c.dir, tmpl(x, c.scope)) == 0 then gensok = false end end end
  local ok, record
  if c.method == "none" then ok = false
  elseif c.method == "timestamp" then
    local newest = -math.huge
    for _, f in ipairs(sources) do local st = vp.stat(f) if st and st.mtime > newest then newest = st.mtime end end
    if rawgen and #rawgen > 0 then
      local oldest = math.huge
      for _, f in ipairs(gens or {}) do local st = vp.stat(f) if st and st.mtime < oldest then oldest = st.mtime end end
      ok = gensok and #sources > 0 and oldest >= newest
    else
      local st = vp.stat(statefile("timestamp", c.label))
      ok = st ~= nil and st.mtime >= newest end
    record = function() writefile(statefile("timestamp", c.label), "") end
  elseif c.method == "checksum" then
    local sum = checksum(sources)
    local sf = statefile("checksum", c.label)
    local old = readfile(sf)
    ok = old ~= nil and old:gsub("%s+$", "") == sum and gensok
    record = function() writefile(sf, sum .. "\n") end
    if #sources == 0 then ok = false end
  else terr("unknown method \"" .. tostring(c.method) .. "\"", 102) end
  if statusok ~= nil then ok = ok and statusok end
  return ok, record end

-- ------------------------------------------------------------------------------------------ the run
local RUNONCE = {}
local runtask, runtask2
-- calls per task (go-task stops at 1000); how deep calls nest, in pcalls (each costs C stack: LUAI_MAXCCALLS is 4000)
local CALLS, MAXCALLS, MAXDEPTH = {}, 1000, 3000

-- a task named from inside an included Taskfile is in its namespace; ":name" is the root's
local function rel(c, name)
  if name:sub(1, 1) == ":" then return name:sub(2) end
  return (c.t.prefix or "") .. name end

local function wrapfail(c, e)
  -- an sh: variable of a called task failed
  if type(e) == "table" and e.k == "task" and e.shfail then
    return {k = "task", code = 201, cmdfail = true, msg = "Failed to run task \"" .. c.name .. "\": task: " .. e.msg} end
  -- a called task that does not exist
  if type(e) == "table" and e.k == "task" and (e.notfound or e.timeout or e.toomany or e.toodeep) then
    return {k = "task", code = e.code, notfound = e.notfound, timeout = e.timeout, toomany = e.toomany, toodeep = e.toodeep, msg = "Failed to run task \"" .. c.name .. "\": task: " .. e.msg} end
  if type(e) == "table" and e.k == "task" and e.cmdfail then
    return {k = "task", code = e.code, status = e.status, cmdfail = true, msg = "Failed to run task \"" .. c.name .. "\": " .. (e.inner and "task: " or "") .. e.msg} end
  return e end

local function callvarsof(cv, scope)
  if cv == nil or isnil(cv) then return nil end
  local m = newmap()
  for _, k in ipairs(cv.k) do put(m, k, evalvar(k, cv.v[k], scope, CFG.rootdir, {})) end
  return m end

-- Use the same loop bindings for template checks, execution and summaries.
local function forscopes(c, fo)
  local list, as, map = {}, "ITEM"
  if islist(fo) then for i = 1, #fo do list[i] = fo[i] end
  elseif fo == "sources" or fo == "generates" then
    for _, f in ipairs(filesof(c, fo) or {}) do list[#list + 1] = FN.relPath(c.dir, f) end
  elseif ismap(fo) then
    if get(fo, "matrix") then unsupported("for: matrix") end
    as = get(fo, "as") or "ITEM"
    local vname = get(fo, "var")
    if not vname then terr("for: needs a list, var: or sources", 102) end
    local v = get(c.scope, vname)
    if ismap(v) then list, map = v.k, v.v
    elseif islist(v) then for i = 1, #v do list[i] = v[i] end
    elseif v ~= nil then
      local sep = get(fo, "split")
      if sep then list = FN.splitList(sep, str(v)) else for w in str(v):gmatch("%S+") do list[#list + 1] = w end end end
  else terr("for: needs a list, var: or sources", 102) end
  local i = 0
  return function()
    i = i + 1
    if i > #list then return end
    local sc, value = copymap(c.scope), list[i]
    if map then put(sc, "KEY", value) value = map[value] end
    put(sc, as, value)
    return sc end end

-- the command or task: call of one command (a plain table: cmd, task, vars, silent, ignore_error)
local function runone(c, item, scope)
  if item.task ~= nil then
    local name = rel(c, tmpl(str(item.task), scope))
    local ok, e = pcall(runtask, name, callvarsof(item.vars, scope), {silent = item.silent == true or nil, depth = c.depth + 3})
    if not ok then
      if type(e) == "table" and e.k == "task" and e.cmdfail then e.inner = true end
      if item.ignore_error == true and type(e) == "table" and e.k == "task" and e.cmdfail then return end
      if c.ignore_error and type(e) == "table" and e.k == "task" and e.cmdfail then c.onerror() return end
      error(e, 0) end
    return end
  if item.cmd == nil then return end
  local text = tmpl(str(item.cmd), scope)
  local silent = item.silent == true or c.silent or CFG.silent or c.callsilent
  if not silent then eout("task: [" .. c.label .. "] " .. text .. "\n") end
  if CFG.dry then return end
  local st = runsh(text, c.dir, c.env, c, false)
  if st ~= 0 then
    if item.ignore_error == true or c.ignore_error then
      if item.ignore_error ~= true then c.onerror() end
      if CFG.verbose then eout("task: [" .. c.label .. "] command error ignored: exit status " .. st .. "\n") end
      return end
    terr("exit status " .. st, 201, {status = st, cmdfail = true}) end end

-- one command of a task: a string, or {cmd | task | defer, silent, ignore_error, platforms, for, vars}
local function runcmd(c, item, defers, scope)
  -- a scalar is a command: an unquoted false runs `false`
  if scalar(item) then item = {cmd = str(item)}
  elseif ismap(item) then
    local fo = get(item, "for")
    if fo ~= nil and not scope then
      for sc in forscopes(c, fo) do runcmd(c, item, defers, sc) end
      return end
    local m = {}
    for _, k in ipairs(item.k) do m[k] = get(item, k) end
    item = m
  else terr("a command is a string or a mapping (task " .. c.name .. ")", 102) end
  scope = scope or c.scope
  if item.platforms and not platformok(item.platforms) then return end
  if item.defer ~= nil then
    if not defers then unsupported("defer: inside a deferred command") end
    local d = item.defer
    defers[#defers + 1] = {item = d, scope = scope, silent = item.silent}
    return end
  -- timeout: a deadline for this command (a task: call included)
  if item.timeout ~= nil then
    local secs, text = duration(item.timeout)
    if secs > 0 then
      local _, ok, e = withdeadline(secs, text, c.name, runone, c, item, scope)
      if not ok then error(e, 0) end
      return end end
  runone(c, item, scope) end

local function rundefer(c, d, exitcode)
  local scope = copymap(d.scope) put(scope, "EXIT_CODE", exitcode and tostring(exitcode) or "")
  local item = d.item
  if get(item, "task") ~= nil then
    local ok, e = pcall(runtask, rel(c, tmpl(str(get(item, "task")), scope)), callvarsof(get(item, "vars"), scope), {depth = c.depth + 1})
    if not ok and not (type(e) == "table" and e.k == "task" and e.cmdfail) then error(e, 0) end
    return end
  local cmd = item
  if ismap(item) then cmd = get(item, "cmd") end
  local text = tmpl(str(cmd), scope)
  if not (d.silent or c.silent or CFG.silent) then eout("task: [" .. c.label .. "] " .. text .. "\n") end
  if not CFG.dry then runsh(text, c.dir, c.env, c, false, true) end end

local function rundefers(c, defers, exitcode)
  local first, outer = nil, DEADLINE
  for i = #defers, 1, -1 do
    if DEADLINE and DEADLINE.cleanup and vp.now() >= DEADLINE.at then break end
    local ok, e = pcall(rundefer, c, defers[i], exitcode)
    if not ok then
      if type(e) == "table" and (e.timeout or e.k == "sig") then
        if not (type(first) == "table" and (first.timeout or first.k == "sig")) then first = e end
        if DEADLINE and DEADLINE.cleanup then
          if vp.now() >= DEADLINE.at then break end
        else
          -- A caller can expire during a defer. Give the remaining defers the
          -- same bounded cleanup period as a timeout in the command list.
          local cause = e.timeout or e
          cause.cleanup = cause.cleanup or vp.now() + 5
          DEADLINE = {at = cause.cleanup, cleanup = cause.cleanup, task = c.name, text = "5s"}
        end
      end
      first = first or e end end
  DEADLINE = outer
  if first then error(first, 0) end end

-- go-task renders a task's commands (not the deferred ones) before it runs anything: a template error comes first
local function precheck(c, cmds)
  for i = 1, #(cmds or {}) do local x = cmds[i]
    if ismap(x) then
      if get(x, "defer") == nil then
        local scopes = {c.scope}
        local fo = get(x, "for")
        if fo ~= nil then scopes = {}
          for sc in forscopes(c, fo) do scopes[#scopes + 1] = sc end end
        for _, sc in ipairs(scopes) do
          for _, k in ipairs({"cmd", "task"}) do if get(x, k) ~= nil then tmpl(str(get(x, k)), sc) end end
          local v = get(x, "vars")
          if ismap(v) then for _, k in ipairs(v.k) do if type(v.v[k]) == "string" then tmpl(v.v[k], sc) end end end end end
    elseif x ~= nil and not isnil(x) then tmpl(str(x), c.scope) end end end

local function hashvars(v)
  if not v then return "" end
  local o = {} for _, k in ipairs(T.sortedkeys(v)) do o[#o + 1] = k .. "=" .. T.show(v.v[k]) end return table.concat(o, "\0") end

-- run a task (and its deps first); opts: {silent}
function runtask(name, callvars, opts, top)
  -- platforms: checked before the task's variables run (its sh: ones included)
  local t0 = lookup(name)
  if t0 and not platformok(get(t0.raw, "platforms")) then
    if CFG.verbose then eout("task: \"" .. name .. "\" not for current platform - ignored\n") end
    return end
  local okc, c = pcall(compile, name, callvars)
  if not okc then
    -- go-task reports missing required variables before a failing sh: variable of the task
    local t = lookup(name)
    local req = t and ismap(t.raw) and get(t.raw, "requires")
    if type(c) == "table" and c.shfail and ismap(req) then
      local tv = get(t.raw, "vars")
      local miss = {}
      for _, v in ipairs(strlist(get(req, "vars"), "requires vars")) do local nm = str(ismap(v) and get(v, "name") or v)
        if get(globals(), nm) == nil and not (callvars and get(callvars, nm) ~= nil) and not (ismap(tv) and get(tv, nm) ~= nil) then miss[#miss + 1] = nm end end
      if #miss > 0 then terr("Task \"" .. t.name .. "\" cancelled because it is missing required variables: " .. table.concat(miss, ", "), 206) end end
    error(c, 0) end
  if c.t.internal and top then
    error({k = "task", msg = "Task \"" .. name .. "\" is internal", code = 200, notfound = true}, 0) end
  c.callsilent = opts and opts.silent
  c.depth = opts and opts.depth or 0
  -- run: once / when_changed
  if c.run == "once" or c.run == "when_changed" then
    local key = c.name .. (c.run == "when_changed" and "\1" .. hashvars(callvars) or "")
    if RUNONCE[key] then return end
    RUNONCE[key] = true
  elseif c.run ~= "always" then terr("unknown run \"" .. tostring(c.run) .. "\"", 102) end
  -- requires: vars
  local req = get(c.raw, "requires")
  if req then
    local miss = {}
    for _, v in ipairs(strlist(get(req, "vars"), "requires vars")) do
      local nm = ismap(v) and get(v, "name") or v
      if get(c.scope, str(nm)) == nil then miss[#miss + 1] = str(nm) end end
    if #miss > 0 then terr("Task \"" .. c.name .. "\" cancelled because it is missing required variables: " .. table.concat(miss, ", "), 206) end end
  -- templates of the commands: an error in one stops the task before anything runs
  local cmds = get(c.raw, "cmds")
  if cmds == nil and get(c.raw, "cmd") ~= nil then cmds = T.list{get(c.raw, "cmd")} end
  precheck(c, cmds)
  -- go-task's limit on calls of one task; and how deep calls nest here (each costs C stack)
  CALLS[c.name] = (CALLS[c.name] or 0) + 1
  if CALLS[c.name] >= MAXCALLS then
    terr("Maximum task call exceeded (" .. MAXCALLS .. ") for task \"" .. c.name .. "\": probably an cyclic dep or infinite loop", 204, {toomany = true}) end
  if c.depth > MAXDEPTH then
    terr("Maximum task call nesting exceeded at task \"" .. c.name .. "\": probably a cyclic dep or infinite loop", 204, {toodeep = true}) end
  return runtask2(c, callvars, opts, top) end

function runtask2(c, callvars, opts, top)
  -- a failed command: the saved checksum no longer stands for the outputs (go-task removes it, forced runs too)
  function c.onerror()
    if not CFG.dry and get(c.raw, "sources") ~= nil and c.method == "checksum" then local sf = statefile("checksum", c.label) R.remove(sf) end end
  -- prompt: only with --yes (asking on the terminal is not supported); a dry run skips it
  local pr = get(c.raw, "prompt")
  if pr ~= nil and CFG.yes and not CFG.dry then
    for _, p in ipairs(islist(pr) and strlist(pr, "prompt") or {str(pr)}) do out(tmpl(str(p), c.scope) .. " [assuming yes]\n") end end
  -- deps (go-task runs them at once; here one after another, in order)
  local deps = get(c.raw, "deps")
  if deps ~= nil then
    for i = 1, #deps do local d = deps[i]
      local dn, dv, ds
      if type(d) == "string" then dn = rel(c, tmpl(d, c.scope))
      elseif ismap(d) then
        dn = rel(c, tmpl(str(get(d, "task")), c.scope)) dv = callvarsof(get(d, "vars"), c.scope) ds = get(d, "silent") == true
      else terr("a dependency is a name or a mapping", 102) end
      local tmo = ismap(d) and get(d, "timeout")
      local secs, text = 0
      if tmo then secs, text = duration(tmo) end
      local mine, ok, e
      if secs > 0 then mine, ok, e = withdeadline(secs, text, dn, runtask, dn, dv, {silent = ds or nil, depth = c.depth + 1})
      else ok, e = pcall(runtask, dn, dv, {silent = ds or nil, depth = c.depth + 1}) end
      if not ok then
        if type(e) == "table" and e.k == "task" and e.cmdfail then e.inner = true end
        -- this dependency's own deadline: its error is the timeout itself
        if mine and type(e) == "table" and e.timeout == mine and mine.task == dn then e = {k = "task", code = 208, timeout = mine, msg = "[" .. dn .. "] command timeout exceeded (" .. mine.text .. ")"} end
        error(wrapfail(c, e), 0) end end end
  -- --force (the tasks named on the command line; --force-all: every one) skips preconditions and the up-to-date check
  local forced = CFG.force and (top or CFG.forceall)
  -- preconditions: a scalar is a command (an unquoted false runs `false`)
  local pre = get(c.raw, "preconditions")
  if pre ~= nil and not forced then
    if #pre > 0 then preparedir(c.dir) end
    for i = 1, #pre do local p = pre[i]
      local sh, msg
      if ismap(p) then sh, msg = get(p, "sh"), get(p, "msg") else sh = p end
      sh = tmpl(sh == nil and "" or str(sh), c.scope)
      local st = runsh(sh, c.dir, c.env, c, false, true)
      if st ~= 0 then
        eout("task: " .. (msg and tmpl(str(msg), c.scope) or "`" .. sh .. "` failed") .. "\n")
        terr("Failed to run task \"" .. c.name .. "\": task: precondition not met", 201, {precondition = true}) end end end
  -- up to date
  local record
  if not forced then
    local up up, record = uptodate(c)
    if up then
      if not (c.silent or CFG.silent) or CFG.verbose then eout("task: Task \"" .. c.name .. "\" is up to date\n") end
      return end end
  preparedir(c.dir)
  local cmds = get(c.raw, "cmds")
  if cmds == nil and get(c.raw, "cmd") ~= nil then cmds = T.list{get(c.raw, "cmd")} end
  local defers = {}
  -- Keep background jobs from earlier commands in this task until the command
  -- list ends. Stop them together before a defer can restore files they use.
  local jobs, outer = vp.scope()
  local ok, e = pcall(function() for i = 1, #(cmds or {}) do runcmd(c, cmds[i], defers) end end)
  vp.scope(outer)
  if vp.scopekill(jobs, 0) > 0 then stoprecipe(jobs) end
  if not ok then c.onerror() end
  if #defers > 0 then
    if not ok and type(e) == "table" and (e.timeout or e.k == "sig") then
      -- Share one cleanup deadline across the unwinding calls. A failed
      -- defer must leave the original timeout or signal in force.
      local outer, cause = DEADLINE, e.timeout or e
      cause.cleanup = cause.cleanup or (outer and outer.cleanup) or vp.now() + 5
      DEADLINE = {at = cause.cleanup, cleanup = cause.cleanup, task = c.name, text = "5s"}
      if vp.now() < DEADLINE.at then pcall(rundefers, c, defers, e.status) end
      DEADLINE = outer
    else rundefers(c, defers, not ok and type(e) == "table" and e.status or nil) end end
  -- The caller reports its own timeout after the child's cleanup.
  if not ok and DEADLINE and type(e) == "table" and e.timeout == DEADLINE then error(e, 0) end
  if not ok then error(wrapfail(c, e), 0) end
  if record and not CFG.dry then record() end end

-- ------------------------------------------------------------------------------------------ listing
-- the name, description and aliases column (text/tabwriter: padding 6, cells of the alias column aligned per block)
local function listing(all)
  local rows = {}
  for _, n in ipairs(ORDER) do local t = TASKS[n]
    local desc = get(t.raw, "desc")
    if not t.internal and (all or desc) then rows[#rows + 1] = t end end
  local mode = CFG.sort or "default"
  if mode == "default" or mode == "alphanumeric" then
    table.sort(rows, function(a, b)
      if mode == "default" then local ar, br = not a.name:find(":", 1, true), not b.name:find(":", 1, true) if ar ~= br then return ar end end
      return a.name < b.name end)
  elseif mode ~= "none" then terr("unknown sort \"" .. mode .. "\"", 1) end
  if #rows == 0 then
    if all then eout("task: No tasks available\n") else
      eout("task: No tasks with description available. Try --list-all to list all tasks\n") end
    return end
  SUMMARY = true
  local g = globals()
  local w = 0
  local cells = {}
  for i, t in ipairs(rows) do
    local desc = get(t.raw, "desc")
    desc = desc and FN.catLines(tmpl(str(desc), g)) or ""
    local al = {}
    for _, a in ipairs(t.aliases) do al[#al + 1] = a end
    for _, a in ipairs(t.nsal or {}) do al[#al + 1] = a end
    for _, a in ipairs(t.bare or {}) do al[#al + 1] = a end
    cells[i] = {"* " .. t.name .. ":", desc, #al > 0 and "(aliases: " .. table.concat(al, ", ") .. ")" or nil}
    if #cells[i][1] > w then w = #cells[i][1] end end
  local o = {"task: Available tasks for this project:\n"}
  local i = 1
  while i <= #cells do
    -- a block of rows with aliases: their descriptions form a column
    local j = i
    if cells[i][3] then while cells[j + 1] and cells[j + 1][3] do j = j + 1 end end
    local dw = 0
    for k = i, j do if cells[k][3] and utf8.len(cells[k][2]) > dw then dw = utf8.len(cells[k][2]) end end
    for k = i, j do local r = cells[k]
      local line = r[1] .. (" "):rep(w - #r[1] + 7) .. r[2]
      if r[3] then line = line .. (" "):rep(dw - utf8.len(r[2]) + 6) .. r[3] end
      o[#o + 1] = line .. "\n" end
    i = j + 1 end
  out(table.concat(o)) end

local function quotev(v) return "\"" .. T.show(v) .. "\"" end
local function summary(name)
  local t = lookup(name)
  if not t then notfound(name) end
  SUMMARY = true
  local c = compile(name, nil)
  local o = {"task: " .. c.name .. "\n\n"}
  local s = get(c.raw, "summary") or get(c.raw, "desc")
  if s then local x = tmpl(str(s), c.scope) if get(c.raw, "summary") then x = x:gsub("\n$", "") end o[#o + 1] = x .. "\n" else o[#o + 1] = "(task does not have description or summary)\n" end
  -- vars: the Taskfile's and the task's own definitions, as written (sh: ones unevaluated)
  local vlines = {}
  local function addvars(defs)
    if not ismap(defs) then return end
    local os_ = osenv()
    for _, k in ipairs(defs.k) do local d = defs.v[k]
      local text
      -- go-task leaves out a variable the environment also has, and shows an sh: whose template fails as written
      if os_[k] ~= nil then
      elseif ismap(d) and get(d, "sh") then local okt, x = pcall(tmpl, str(get(d, "sh")), c.scope) text = "sh: " .. (okt and x or str(get(d, "sh"))) else local v = get(c.scope, k) if v == nil then v = evalvar(k, d, copymap(globals()), CFG.rootdir, {}) end text = quotev(v) end
      if text then vlines[k] = text
      vlines.__o = vlines.__o or {} local seen = false for _, x in ipairs(vlines.__o) do if x == k then seen = true end end if not seen then table.insert(vlines.__o, k) end end end end
  addvars(ROOT.vars)
  for _, p in ipairs(INCLUDED) do addvars(loadtf(p).vars) end
  for _, l in ipairs(c.t.levels) do addvars(l.vars) addvars(loadtf(l.tfpath).vars) end
  addvars(get(c.raw, "vars"))
  if vlines.__o then o[#o + 1] = "\nvars:\n" for _, k in ipairs(vlines.__o) do o[#o + 1] = "  " .. k .. ": " .. vlines[k] .. "\n" end end
  local _, genv = globals()
  local elines = {}
  local eidx = {}
  local function eput(k, line) if eidx[k] then elines[eidx[k]] = line else elines[#elines + 1] = line eidx[k] = #elines end end
  local function addenv(defs, src)
    if not ismap(defs) then return end
    for _, k in ipairs(defs.k) do local d = defs.v[k]
      eput(k, "  " .. k .. ": " .. ((ismap(d) and get(d, "sh")) and "sh: " .. str(get(d, "sh")) or FN.quote(c.env[k] or src[k] or T.show(d))) .. "\n") end end
  addenv(ROOT.env, genv)
  for _, k in ipairs(DOTENV.__order or {}) do if not (ROOT.env and get(ROOT.env, k) ~= nil) then eput(k, "  " .. k .. ": " .. FN.quote(DOTENV[k]) .. "\n") end end
  addenv(c.exports, c.env)
  if #elines > 0 then o[#o + 1] = "\nenv:\n" for _, l in ipairs(elines) do o[#o + 1] = l end end
  local req = get(c.raw, "requires")
  local rv = ismap(req) and get(req, "vars")
  if rv and islist(rv) and #rv > 0 then o[#o + 1] = "\nrequires:\n  vars:\n"
    for i = 1, #rv do local v = rv[i] o[#o + 1] = "    - " .. str(ismap(v) and get(v, "name") or v) .. "\n" end end
  local deps = get(c.raw, "deps")
  if deps and #deps > 0 then o[#o + 1] = "\ndependencies:\n"
    for i = 1, #deps do local d = deps[i] o[#o + 1] = " - " .. rel(c, type(d) == "string" and tmpl(d, c.scope) or tmpl(str(get(d, "task")), c.scope)) .. "\n" end end
  -- aliases as they are called: with the namespace and the include's aliases
  local al = {}
  for _, a in ipairs(c.t.aliases or {}) do al[#al + 1] = a end
  for _, a in ipairs(c.t.nsal or {}) do al[#al + 1] = a end
  for _, a in ipairs(c.t.bare or {}) do al[#al + 1] = a end
  if #al > 0 then o[#o + 1] = "\naliases:\n" for i = 1, #al do o[#o + 1] = " - " .. al[i] .. "\n" end end
  local cmds = get(c.raw, "cmds")
  if cmds == nil and get(c.raw, "cmd") ~= nil then cmds = T.list{get(c.raw, "cmd")} end
  local function one(x, sc)
    if scalar(x) then o[#o + 1] = " - " .. tmpl(str(x), sc) .. "\n"
    elseif get(x, "task") ~= nil then o[#o + 1] = " - Task: " .. rel(c, tmpl(str(get(x, "task")), sc)) .. "\n"
    elseif get(x, "cmd") ~= nil then o[#o + 1] = " - " .. tmpl(str(get(x, "cmd")), sc) .. "\n"
    elseif get(x, "defer") ~= nil then
      local d = get(x, "defer")
      -- Loop scopes supply bindings for the summary. Other defers retain
      -- placeholders such as EXIT_CODE until execution.
      if sc ~= c.scope then one(d, sc)
      else o[#o + 1] = " - " .. (scalar(d) and str(d) or "Task: " .. str(get(d, "task"))) .. "\n" end end end
  if cmds and #cmds > 0 then o[#o + 1] = "\ncommands:\n"
    for i = 1, #cmds do local x = cmds[i]
      if get(x, "for") ~= nil then
        for sc in forscopes(c, get(x, "for")) do one(x, sc) end
      else one(x, c.scope) end end end
  out(table.concat(o)) end

-- ------------------------------------------------------------------------------------------ command line
local USAGE = [[
Usage: task [flags...] [task...]

dialectsh-task: runs Taskfile.yml tasks as go-task 3 does, for the subset in docs/frontends/task.md
of the dialectsh source.

Options:
  -d, --dir string        Run in this directory and look for the Taskfile there.
  -n, --dry               Print the commands of the tasks in run order without running them.
  -x, --exit-code         Exit with the failed command's own status instead of 201.
  -f, --force             Run the tasks even when they are up to date.
  -h, --help              Print this help.
  -l, --list              List the tasks that have a description.
  -a, --list-all          List every task, described or not.
  -p, --parallel          Run the named tasks concurrently (here: one after another).
  -s, --silent            Do not print commands before running them.
      --sort string       Order of the task list: default, alphanumeric or none.
      --status            Exit non-zero when a named task is not up to date.
      --summary           Print a task's summary and its commands.
  -t, --taskfile string   Read this Taskfile instead of Taskfile.yml.
      --temp-dir string   Keep checksums and other state here instead of .task.
  -v, --verbose           Print more about what runs and why.
      --version           Print the version.
  -y, --yes               Answer yes to every prompt.
]]

local BOOLS = {dry = "dry", ["exit-code"] = "exitcode", force = "force", help = "help", list = "list", ["list-all"] = "listall",
  parallel = "parallel", silent = "silent", status = "status", summary = "summary", verbose = "verbose", version = "version",
  yes = "yes", color = "color", failfast = "failfast", ["disable-fuzzy"] = "nofuzzy", offline = "offline"}
local STRINGS = {dir = "dir", taskfile = "taskfile", sort = "sort", concurrency = "concurrency", ["temp-dir"] = "tempdir", output = "output", interval = "interval"}
local SHORT = {n = "dry", x = "exit-code", f = "force", h = "help", l = "list", a = "list-all", p = "parallel", s = "silent", v = "verbose",
  y = "yes", c = "color", F = "failfast", d = "dir", t = "taskfile", C = "concurrency", o = "output", I = "interval"}
local UNSUP = {watch = true, json = true, init = true, global = true, interactive = true, completion = true, experiments = true, nested = true,
  ["no-status"] = true, download = true, insecure = true, ["clear-cache"] = true, cacert = true, cert = true, ["cert-key"] = true, expiry = true,
  ["remote-cache-dir"] = true, timeout = true, ["trusted-hosts"] = true, ["output-group-begin"] = true, ["output-group-end"] = true,
  ["output-group-error-only"] = true}
local UNSUPSHORT = {w = "watch", j = "json", i = "init", g = "global"}

local function parse_cli(argv)
  local cfg = {tasks = {}, vars = {}, cli_args = {}}
  local function setbool(name, v)
    if v ~= nil and v ~= "true" and v ~= "false" then terr("invalid argument \"" .. v .. "\" for \"--" .. name .. "\" flag: strconv.ParseBool: parsing \"" .. v .. "\": invalid syntax", 1) end
    cfg[BOOLS[name]] = v ~= "false" end
  local i = 1
  while argv[i] do
    local a = argv[i]
    if a == "--" then for k = i + 1, #argv do cfg.cli_args[#cfg.cli_args + 1] = argv[k] end break
    elseif a:sub(1, 2) == "--" then
      local name, val = a:match("^%-%-([^=]+)=(.*)$")
      name = name or a:sub(3)
      if UNSUP[name] then unsupported("the option --" .. name) end
      if BOOLS[name] then setbool(name, val)
      elseif STRINGS[name] then
        if not val then i = i + 1 val = argv[i] if val == nil then terr("flag needs an argument: --" .. name, 1) end end
        cfg[STRINGS[name]] = val
      else terr("unknown flag: --" .. name, 1) end
    elseif a:sub(1, 1) == "-" and #a > 1 then
      local k = 2
      while k <= #a do
        local ch = a:sub(k, k)
        if UNSUPSHORT[ch] then unsupported("the option -" .. ch .. " (--" .. UNSUPSHORT[ch] .. ")") end
        local long = SHORT[ch]
        if not long then terr("unknown shorthand flag: '" .. ch .. "' in " .. a, 1) end
        if BOOLS[long] then
          if a:sub(k + 1, k + 1) == "=" then setbool(long, a:sub(k + 2)) break end
          setbool(long, nil)
        else
          local val = a:sub(k + 1)
          if val:sub(1, 1) == "=" then val = val:sub(2) end
          if val == "" then i = i + 1 val = argv[i] if val == nil then terr("flag needs an argument: '" .. ch .. "' in -" .. ch, 1) end end
          cfg[STRINGS[long]] = val break end
        k = k + 1 end
    else
      local n, v = a:match("^([%a_][%w_]*)=(.*)$")
      if n then cfg.vars[#cfg.vars + 1] = {n, v} else cfg.tasks[#cfg.tasks + 1] = a end end
    i = i + 1 end
  if cfg.output and cfg.output ~= "interleaved" then unsupported("--output " .. cfg.output) end
  return cfg end

-- the report of an error -> exit status
local function report(e)
  if type(e) ~= "table" or e.k ~= "task" then
    if type(e) == "table" and (e.k == "exit" or e.k == "sig") then error(e, 0) end
    eout("task: internal error in dialectsh-task (please report): " .. tostring(type(e) == "table" and (e.msg or e.m) or e) .. "\n")
    return 1 end
  if e.raw then eout(e.msg .. "\n") else eout("task: " .. e.msg .. "\n") end
  if CFG and CFG.exitcode and e.status then return e.status end
  return e.code or 1 end

-- `dialectsh-task ARGS` (or dsh called as task): the options and the Taskfile search; the Taskfile then runs as the task
-- dialect (lib/fe_task.lua), with this run's state in S.task. -> an exit status or the new argv
function M.cli(S, argv)
  local args = table.move(argv, 1, #argv, 1, {})
  local ok, r = pcall(function()
    local cfg = parse_cli(args)
    CFG = cfg
    if cfg.help then vp.write(1, USAGE) return 0 end
    if cfg.version then vp.write(1, R.version("task") .. "\n") return 0 end
    cfg.userdir = vp.getcwd()
    local start = cfg.dir and join(cfg.userdir, cfg.dir) or cfg.userdir
    local path
    if cfg.taskfile then
      path = join(start, cfg.taskfile)
      if isdir(path) then path = findin(path) or path end
      if not exists(path) or isdir(path) then terr("No Taskfile found at \"" .. path .. "\"", 100) end
    else
      local d = start
      while true do
        path = findin(d)
        if path or d == "/" or cfg.dir then break end
        d = clean(d .. "/..") end
      if not path then
        -- (go-task names its --init here, which this one has not)
        terr("No Taskfile found in \"" .. start .. "\" (or any of the parent directories). To begin, create the file "
          .. "Taskfile.yml there, with the first line: version: '3'", 100)
      end
    end
    cfg.rootdir = cfg.dir and start or path:match("^(.*)/[^/]*$")
    if cfg.tempdir then cfg.tempdir = join(cfg.rootdir, cfg.tempdir) end
    S.task = {cfg = cfg, path = path}
    return {[0] = argv[0], "--dialect", "task", path} end)
  if ok then return r end
  local okr, st = pcall(report, r)
  if okr then return st end
  error(st, 0) end

function M.environment(S, args, sh)
  E = sh.environment(S, args)
  local J = S.task
  if not J then
    local a = {"-t", S.file or "Taskfile.yml"}
    for i = 1, #args do a[#a + 1] = args[i] end
    local r = M.cli(S, a)
    if type(r) == "number" then error({k = "exit", n = r, err = r ~= 0}, 0) end
    J = S.task end
  local t = {}
  function t.main()
    local ok, st = pcall(M.run, J)
    if not ok then st = report(st) end
    if st ~= 0 then error({k = "exit", n = st, err = true}, 0) end end
  return {__t = t} end

-- after the command line: read the Taskfiles, then list, summarise or run
function M.run(J)
  CFG = J.cfg
  local cfg = CFG
  CFG.exe = "task"
  loadall(J.path, cfg.rootdir)
  if cfg.list or cfg.listall then listing(cfg.listall) return 0 end
  if cfg.summary then
    local names = #cfg.tasks > 0 and cfg.tasks or {"default"}
    for k, n in ipairs(names) do if k > 1 then out("\n") end summary(n) end
    return 0 end
  local names = #cfg.tasks > 0 and cfg.tasks or {"default"}
  for _, n in ipairs(names) do
    local t = lookup(n)
    if not t or t.internal then
      if not t and (n ~= "default" or #cfg.tasks > 0) then listing(false) end
      terr(t and "Task \"" .. n .. "\" is internal" or "Task \"" .. n .. "\" does not exist", t and 202 or 200) end end
  if cfg.status then
    for _, n in ipairs(names) do
      local c = compile(n)
      local up = uptodate(c)
      if not up then terr("Task \"" .. c.name .. "\" is not up-to-date", 1) end end
    return 0 end
  for _, n in ipairs(names) do runtask(n, nil, nil, true) end
  return 0 end

return M
