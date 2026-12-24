-- SPDX-License-Identifier: MIT AND BSD-2-Clause
-- runtime of the ninja frontend (lib/fe_ninja.lua): ninja 1.13 semantics (spec/13-ninja.md). MIT
-- The statements of build.ninja are evaluated in order (scopes, rules, pools, include and subninja) into a graph of
-- nodes and edges. A build scans it as ninja does (dirty outputs: missing, older than an input, a changed command in
-- .ninja_log, deps from a depfile or .ninja_deps), plans the edges the targets need and runs them on the dsh task
-- engine (lib/rt/dsh_task.lua): commands in sh, their output captured and printed with ninja's "[N/M] description".
-- .ninja_log is ninja's v7 text format and .ninja_deps its v4 binary format, so dialectsh-ninja and ninja share a build dir.
-- What is not here fails with "unsupported:" (dyndep, the other tools, the other -d modes, -l).
local vp = vp
local M = {}
local VERSION = "1.13.2"
local find, match, sub, gsub, concat = string.find, string.match, string.sub, string.gsub, table.concat

local function eout(s) vp.write(2, s) end
-- what: a feature. unknown: ninja's own message, for a name that ninja does not know either
local function hint(what) return "unsupported: " .. R.need("hints").text("ninja", what) end
local function unsupported(what, unknown)
  if unknown and R.need("hints").find("ninja", what) == nil then eout("ninja: " .. R.need("hints").vis(unknown) .. "\n")
  else eout("ninja: error: " .. hint(what) .. "\n") end
  error({k = "exit", n = 1, err = true}, 0)
end

-- the command line ---------------------------------------------------------------------------------------------
local USAGE = [[usage: ninja [options] [targets...]

With no targets, ninja builds the targets of the file's 'default' statements, or every output that
no build statement uses as an input.

options:
  --version      print the ninja version this frontend follows ("]] .. VERSION .. [[") and exit
  -v, --verbose  print each command in full as it runs
  --quiet        print command output only, no progress lines

  -C DIR   enter DIR first, then read the build file
  -f FILE  read FILE as the build file [default=build.ninja]

  -j N     allow up to N commands at once; 0 is no limit [default: from the number of CPUs]
  -k N     stop starting commands after N failures; 0 is never [default=1]
  -n       dry run: list the commands, run none, and count each as succeeded

  -d MODE  turn on a debugging mode ('-d list' names them)
  -t TOOL  run a tool instead of building ('-t list' names them)
    the options after it belong to the tool
  -w FLAG  set a warning policy (dupbuild=err and phonycycle=err)

dialectsh-ninja (dialectsh): docs/frontends/ninja.md in the dialectsh source says what is supported.
]]

local function cpus()
  local f = io.open("/sys/devices/system/cpu/online") local s = f and f:read("a") if f then f:close() end
  local n = 0
  for a, b in (s or ""):gmatch("(%d+)%-?(%d*)") do n = n + (b ~= "" and tonumber(b) - tonumber(a) + 1 or 1) end
  if n < 1 then n = 1 end
  return n end

local function cli(args)
  local o = {j = nil, k = 1, d = {}, targets = {}, f = "build.ninja", C = {}}
  local i = 1
  local function val(flag, rest) if rest ~= "" then return rest end i = i + 1 local v = args[i]
    if v == nil then eout("ninja: option requires an argument -- '" .. flag .. "'\n" .. USAGE) error({k = "exit", n = 1, err = true}, 0) end return v end
  while i <= #args do
    local a = args[i]
    if a == "--" then for k = i + 1, #args do o.targets[#o.targets + 1] = args[k] end break
    elseif a == "--version" then o.version = true
    elseif a == "--verbose" then o.v = true
    elseif a == "--quiet" then o.quiet = true
    elseif a == "--help" then o.help = true
    elseif a:sub(1, 2) == "--" then eout("ninja: unrecognized option '" .. a .. "'\n" .. USAGE) error({k = "exit", n = 1, err = true}, 0)
    elseif a:sub(1, 1) == "-" and #a > 1 then
      local k = 2
      while k <= #a do
        local c, rest = a:sub(k, k), a:sub(k + 1)
        if c == "v" then o.v = true k = k + 1
        elseif c == "n" then o.n = true k = k + 1
        elseif c == "h" then o.help = true k = k + 1
        elseif c == "C" then o.C[#o.C + 1] = val(c, rest) break
        elseif c == "f" then o.f = val(c, rest) break
        elseif c == "j" then local v = val(c, rest) local nv = tonumber(v)
          if not nv or not match(v, "^%d+$") then eout("ninja: fatal: invalid -j parameter\n") error({k = "exit", n = 1, err = true}, 0) end
          o.j = nv == 0 and math.huge or nv break
        elseif c == "k" then local v = val(c, rest) local nv = tonumber(v)
          if not nv or not match(v, "^%-?%d+$") then
            eout("ninja: fatal: -k parameter not numeric; did you mean -k 0?\n") error({k = "exit", n = 1, err = true}, 0)
          end
          o.k = nv <= 0 and math.huge or nv break
        elseif c == "l" then val(c, rest) unsupported("-l (load average limit)")
        elseif c == "d" then local v = val(c, rest)
          if v == "list" then vp.write(1, [[debugging modes:
  stats        report totals and time spent on build operations
  explain      give the reason each build step needs to run
  keepdepfile  retain dependency files once their contents have been loaded
  keeprsp      retain response files when their commands succeed
Repeat -d MODE to select more than one debugging mode.
]]) error({k = "exit", n = 1, err = true}, 0)
          elseif v == "explain" or v == "keepdepfile" or v == "keeprsp" or v == "stats" then o.d[v] = true
          else unsupported("-d " .. v, "error: unknown debug setting '" .. v .. "'") end break
        elseif c == "w" then local v = val(c, rest)
          if v == "dupbuild=err" or v == "phonycycle=err" then
          else unsupported("-w " .. v, "error: unknown warning flag '" .. v .. "'") end break
        elseif c == "t" then o.tool = val(c, rest)
          o.toolargs = {} for m = i + 1, #args do o.toolargs[#o.toolargs + 1] = args[m] end i = #args break
        else eout("ninja: invalid option -- '" .. c .. "'\n" .. USAGE) error({k = "exit", n = 1, err = true}, 0) end end
    else o.targets[#o.targets + 1] = a end
    i = i + 1 end
  if not o.j then local n = cpus() o.j = n <= 1 and 2 or n == 2 and 3 or n + 2 end
  return o end

-- `dialectsh-ninja ARGS` (or dsh called as ninja): options, -C, the manifest; it then runs as the ninja dialect with this
-- run's state in S.ninja. -> an exit status or the new argv
function M.cli(S, argv)
  local args = table.move(argv, 1, #argv, 1, {})
  local ok, o = pcall(cli, args)
  if not ok then if type(o) == "table" and o.k == "exit" then return o.n end error(o, 0) end
  if o.help then vp.write(2, USAGE) return 1 end
  -- the bare number, as ninja prints it: cmake reads the whole line as a version ("dialectsh 0.1.5 (ninja 1.13.2 compatible)" fails its check; spec/13-ninja.md)
  if o.version then vp.write(1, VERSION .. "\n") return 0 end
  for _, d in ipairs(o.C) do
    if not vp.chdir(d) then eout("ninja: fatal: chdir to '" .. d .. "' - No such file or directory\n") return 1 end end
  if #o.C > 0 then local cwd = vp.getcwd() S.cwd = cwd if S.vars.PWD then S.vars.PWD = {v = cwd, x = true} end
    if not o.tool and not o.quiet then vp.write(1, "ninja: Entering directory `" .. o.C[#o.C] .. "'\n") end end
  -- the arguments for a restart (a remade manifest): without -C, this directory is current now
  local again, k = {}, 1
  while k <= #args do local a = args[k]
    if a == "-C" then k = k + 2 elseif a:sub(1, 2) == "-C" then k = k + 1 else again[#again + 1] = a k = k + 1 end end
  o.argv0, o.again = argv[0] or "ninja", again
  if o.tool == "list" then
    vp.write(1, [[ninja subtools:
    clean     remove files produced by build steps
    cleandead remove logged outputs no longer built by the manifest
    commands  display the shell commands needed for the requested outputs
    compdb    write compiler invocations as a JSON database
    graph     draw the selected dependency graph in DOT notation
    query     describe a path's dependencies and the build steps that use it
    recompact rewrite the build and dependency logs
    restat    update recorded output times from the files on disk
    targets   enumerate outputs, filtered by rule or limited by dependency depth
]]) return 0 end
  local st = vp.stat(o.f)
  if not st then eout("ninja: error: loading '" .. o.f .. "': No such file or directory\n") return 1 end
  -- the counters of a restart belong to this run, not to its commands
  o.restarts = math.tointeger(tonumber(os.getenv("DSH_NINJA_RESTARTS") or "")) or 0
  o.carried = math.tointeger(tonumber(os.getenv("DSH_NINJA_TOTAL") or "")) or 0
  S.vars.DSH_NINJA_RESTARTS, S.vars.DSH_NINJA_TOTAL = nil, nil
  S.ninja = o
  return {[0] = argv[0], "--dialect", "ninja", o.f} end

function M.environment(S, args, sh)
  local DE = R.need("dsh").environment(S, args, sh)
  return {__n = M.bind(S, DE.__d, sh.environment(S, args), args)} end

-- the hash of a command in .ninja_log (v7): rapidhash (BSD-2-Clause, Copyright (C) 2024 Nicolas De Carli; licenses/rapidhash.txt)
-- with its default seed and secrets
local SEC0, SEC1, SEC2 = 0x2d358dccaa6c78a5, 0x8bb84b93962eacc9, 0x4b33a62ed433d4a3
-- the 128-bit product of two 64-bit words: low, high
local function mum(a, b)
  local a0, a1, b0, b1 = a & 0xffffffff, a >> 32, b & 0xffffffff, b >> 32
  local p00, p01, p10, p11 = a0 * b0, a0 * b1, a1 * b0, a1 * b1
  local mid = (p00 >> 32) + (p01 & 0xffffffff) + (p10 & 0xffffffff)
  return a * b, p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) end
local function mix(a, b) local lo, hi = mum(a, b) return lo ~ hi end
local function r64(s, i) return (string.unpack("<i8", s, i)) end
local function r32(s, i) return (string.unpack("<I4", s, i)) end
local function hash(s)
  local len = #s
  local seed = 0xbdd89aa982704029
  seed = seed ~ mix(seed ~ SEC0, SEC1) ~ len
  local a, b
  local p = 1
  if len <= 16 then
    if len >= 4 then
      local last = len - 3
      a = (r32(s, 1) << 32) | r32(s, last)
      local delta = (len & 24) >> (len >> 3)
      b = (r32(s, 1 + delta) << 32) | r32(s, last - delta)
    elseif len > 0 then
      a = (string.byte(s, 1) << 56) | (string.byte(s, 1 + (len >> 1)) << 32) | string.byte(s, len) b = 0
    else a, b = 0, 0 end
  else
    local i = len
    if i > 48 then
      local see1, see2 = seed, seed
      while i >= 96 do
        seed = mix(r64(s, p) ~ SEC0, r64(s, p + 8) ~ seed)
        see1 = mix(r64(s, p + 16) ~ SEC1, r64(s, p + 24) ~ see1)
        see2 = mix(r64(s, p + 32) ~ SEC2, r64(s, p + 40) ~ see2)
        seed = mix(r64(s, p + 48) ~ SEC0, r64(s, p + 56) ~ seed)
        see1 = mix(r64(s, p + 64) ~ SEC1, r64(s, p + 72) ~ see1)
        see2 = mix(r64(s, p + 80) ~ SEC2, r64(s, p + 88) ~ see2)
        p = p + 96 i = i - 96 end
      if i >= 48 then
        seed = mix(r64(s, p) ~ SEC0, r64(s, p + 8) ~ seed)
        see1 = mix(r64(s, p + 16) ~ SEC1, r64(s, p + 24) ~ see1)
        see2 = mix(r64(s, p + 32) ~ SEC2, r64(s, p + 40) ~ see2)
        p = p + 48 i = i - 48 end
      seed = seed ~ see1 ~ see2 end
    if i > 16 then
      seed = mix(r64(s, p) ~ SEC2, r64(s, p + 8) ~ seed ~ SEC1)
      if i > 32 then seed = mix(r64(s, p + 16) ~ SEC2, r64(s, p + 24) ~ seed) end end
    a, b = r64(s, p + i - 16), r64(s, p + i - 8) end
  a, b = mum(a ~ SEC1, b ~ seed)
  return mix(a ~ SEC0 ~ len, b ~ SEC1) end
M.hash = hash

-- a path in ninja's canonical form: no ./, no x/.., no //
local function canon(p)
  if p == "" then return p end
  local abs = sub(p, 1, 1) == "/"
  local parts = {}
  for c in p:gmatch("[^/]+") do
    if c == "." then
    elseif c == ".." and #parts > 0 and parts[#parts] ~= ".." then parts[#parts] = nil
    else parts[#parts + 1] = c end end
  local s = concat(parts, "/")
  if abs then s = "/" .. s elseif s == "" then s = "." end
  return s end
M.canon = canon

-- a path for a shell command: as it is when every character is safe, else in single quotes
local function shellesc(s)
  if not find(s, "[^%w_+%-%./]") then return s end
  return "'" .. gsub(s, "'", "'\\''") .. "'" end

local RULEVARS = {command = 1, depfile = 1, dyndep = 1, description = 1, deps = 1, generator = 1, pool = 1, restat = 1, rspfile = 1,
    rspfile_content = 1, msvc_deps_prefix = 1}

-- `dsh --dialect ninja FILE ARGS`: the options from ARGS, and a restart as the same command
function M.dialectopts(S, args)
  local o = cli(args or {})
  o.argv0 = "dsh"
  o.again = {"--dialect", "ninja", S.arg0 or "build.ninja"}
  for _, a in ipairs(args or {}) do o.again[#o.again + 1] = a end
  o.restarts = math.tointeger(tonumber(os.getenv("DSH_NINJA_RESTARTS") or "")) or 0
  o.carried = math.tointeger(tonumber(os.getenv("DSH_NINJA_TOTAL") or "")) or 0
  S.vars.DSH_NINJA_RESTARTS, S.vars.DSH_NINJA_TOTAL = nil, nil
  return o end

function M.bind(S, d, E, args)
  local opt = S.ninja or M.dialectopts(S, args)
  local manifest = S.ninja and opt.f or S.arg0 or "build.ninja"
  local T = d.B.task
  local fe = R.frontend("ninja")
  local n = {}
  -- (a line that is lost does not stop the build: n.main tells it at the end)
  local function out(s)
    if not vp.write(1, s) then R.checksig(S) end
  end
  local explain = opt.d.explain and function(s) eout("ninja explain: " .. s .. "\n") end or function() end
  local stats = opt.d.stats and {nodes = 0, stattime = 0, commands = 0, cmdtime = 0, manifests = 0, manifest = 0}
  if stats then
    for key, value in (os.getenv("DSH_NINJA_STATS") or ""):gmatch("(%a+)=([%d.e+%-]+)") do
      local v = tonumber(value)
      if stats[key] and v and v >= 0 and v < math.huge then stats[key] = v end end end
  S.vars.DSH_NINJA_STATS = nil
  local function reportstats()
    if not stats then return end
    local function row(name, count, elapsed)
      if count > 0 then out(string.format("%-16s\t%d\t%.1f\t%.1f\n", name, count, elapsed * 1e6 / count, elapsed * 1e3)) end end
    out("metric          \tcount\tavg (us)\ttotal (ms)\n")
    row("manifest eval", stats.manifests, stats.manifest)
    row("node stat", stats.nodes, stats.stattime)
    row("command", stats.commands, stats.cmdtime) end

  local function fatal(msg) eout("ninja: error: " .. msg .. "\n") error({k = "exit", n = 1, err = true}, 0) end
  -- files go through the session's policy: reads with R.source, writes with R.open
  local function readfile(p) return R.source(S, p) end
  -- a file open for writing ("w" or "a"): a handle with write (-> true, or nil and the error) and close
  local function wopen(p, m)
    local fd, e = R.open(S, p, m)
    if not fd then return nil, e == true and "denied by policy" or tostring(e) end
    local h = {}
    function h:write(...)
      local ok, er = vp.write(fd, concat({...}))
      if not ok then return nil, tostring(er) end
      return true end
    function h:close() if fd then vp.close(fd) fd = nil end end
    return h end
  -- deletes and renames: under a policy the rm and mv commands do them, so that the policy sees them
  local function policed(...)
    local c = E.sh.cmd(...)
    local ok, e = pcall(c.run, c)
    if ok then return true end
    if type(e) == "table" and e.k ~= "cmd" then error(e, 0) end
    return nil, type(e) == "table" and e.msg or tostring(e) end
  local function remove(p)
    if #R.hooks == 0 then return os.remove(p) end
    return policed("rm", "-f", "--", p) end
  local function rename(a, b)
    if #R.hooks == 0 then return os.rename(a, b) end
    return policed("mv", "-f", "--", a, b) end
  -- a manifest error at a byte offset of a file: FILE:LINE: MSG, then the line and a caret (when not at its start)
  local sources = {}
  local function perr(file, at, msg)
    local src = sources[file] or ""
    local line, ls, i = 1, 1, 1
    while true do local j = find(src, "\n", i, true) if not j or j >= at then break end line = line + 1 ls = j + 1 i = j + 1 end
    local le = find(src, "\n", ls, true) or #src + 1
    local text, col = sub(src, ls, le - 1), at - ls
    local s = "ninja: error: " .. file .. ":" .. line .. ": " .. msg .. "\n"
    if col > 0 and col < 72 then
      if #text > 72 then text = sub(text, 1, 72) .. "..." end
      s = s .. text .. "\n" .. string.rep(" ", col) .. "^ near here" end
    eout(s .. "\n")
    error({k = "exit", n = 1, err = true}, 0) end
  function n.fail(e)
    local file = e.path or manifest
    if not sources[file] then sources[file] = readfile(file) or "" end
    perr(file, e.at, e.msg) end

  -- the graph --------------------------------------------------------------------------------------------------
  local nodes, edges, pools, defaults = {}, {}, {console = {name = "console", depth = 1, running = 0}}, {}
  local function node(p)
    local x = nodes[p]
    if not x then x = {path = p, outs = {}} nodes[p] = x end
    return x end
  -- mtimes in ns; 0: the file is missing. stat once, again when asked (after a command)
  local function stat(x)
    local start = stats and vp.now()
    local st = vp.stat(x.path)
    if stats then stats.nodes = stats.nodes + 1 stats.stattime = stats.stattime + (vp.now() - start) end
    x.mtime = st and st.mtns or 0
    if x.mtime == 0 and st then x.mtime = 1 end
    return x.mtime end
  local function mtime(x) if x.mtime == nil then stat(x) end return x.mtime end

  local function newscope(parent) return {vars = {}, rules = {}, parent = parent} end
  local root = newscope(nil)
  root.rules.phony = {name = "phony", binds = {}, phony = true}
  local function lookup(sc, name) while sc do local v = sc.vars[name] if v ~= nil then return v end sc = sc.parent end return "" end
  local function findrule(sc, name) while sc do local r = sc.rules[name] if r then return r end sc = sc.parent end end
  local function evaluate(ev, look)
    if #ev == 1 and type(ev[1]) == "string" then return ev[1] end
    local o = {}
    for i, p in ipairs(ev) do if type(p) == "string" then o[i] = p else o[i] = look(p[1]) end end
    return concat(o) end
  local function inscope(sc) return function(name) return lookup(sc, name) end end

  -- an edge's variable: $in, $out, the edge's own, the rule's (evaluated for the edge), the scope's
  local function edgevar(e, name, esc, stack)
    if name == "in" or name == "in_newline" or name == "out" then
      local list, k = name == "out" and e.outs or e.ins, name == "out" and e.nout or e.nin
      local o = {}
      for i = 1, k do local p = list[i].path o[i] = esc and shellesc(p) or p end
      return concat(o, name == "in_newline" and "\n" or " ") end
    local v = e.env.vars[name]
    if v ~= nil then return v end
    local b = e.rule.binds[name]
    if b then
      stack = stack or {}
      for _, s in ipairs(stack) do if s == name then
          local c = {} for _, x in ipairs(stack) do c[#c + 1] = x end c[#c + 1] = name
          fatal("cycle in rule variables: " .. concat(c, " -> ")) end end
      stack[#stack + 1] = name
      local r = evaluate(b, function(x) return edgevar(e, x, esc, stack) end)
      stack[#stack] = nil
      return r end
    return lookup(e.env.parent, name) end
  local function binding(e, name) return edgevar(e, name, true) end
  local function unescaped(e, name) return edgevar(e, name, false) end
  local function bool(e, name) return binding(e, name) ~= "" end
  local function command(e) if e.cmd == nil then e.cmd = e.rule.phony and "" or binding(e, "command") end return e.cmd end
  -- what the log's hash is of: the command, and the response file's content when there is one
  local function hashed(e)
    local rsp = unescaped(e, "rspfile")
    if rsp ~= "" then return command(e) .. ";rspfile=" .. binding(e, "rspfile_content") end
    return command(e) end

  -- statements -> graph
  local active = {}
  local function manifestkey(path)
    local st = vp.stat(path)
    return st and (st.dev .. ":" .. st.ino) or path end
  local function process(stmts, scope, file, depth, key)
    active[key] = true
    for _, s in ipairs(stmts) do
      local kind, at = s[1], s[2]
      if kind == "v" then
        local v = evaluate(s[4], inscope(scope))
        if s[3] == "ninja_required_version" then
          local function ver(x) local a, b = match(x, "^(%d+)%.(%d+)") return tonumber(a or 0), tonumber(b or 0) end
          local ma, mi = ver(v) local ca, ci = ver(VERSION)
          if ma > ca or (ma == ca and mi > ci) then
            eout("ninja: fatal: ninja version (" .. VERSION .. ") incompatible with build file ninja_required_version version (" .. v
                .. ").\n") error({k = "exit", n = 1, err = true}, 0)
          end
        end
        scope.vars[s[3]] = v
      elseif kind == "r" then
        local name = s[3]
        if scope.rules[name] then perr(file, at, "duplicate rule '" .. name .. "'") end
        local r = {name = name, binds = {}}
        for _, b in ipairs(s[4]) do
          if not RULEVARS[b[1]] then perr(file, b[3], "unexpected variable '" .. b[1] .. "'") end
          r.binds[b[1]] = b[2] end
        if (r.binds.rspfile == nil) ~= (r.binds.rspfile_content == nil) then perr(file, s[5], "rspfile and rspfile_content need to be both specified") end
        if not r.binds.command then perr(file, s[5], "expected 'command =' line") end
        scope.rules[name] = r
      elseif kind == "p" then
        local name = s[3]
        if pools[name] then perr(file, at, "duplicate pool '" .. name .. "'") end
        local depth
        for _, b in ipairs(s[4]) do
          if b[1] ~= "depth" then perr(file, b[3], "unexpected variable '" .. b[1] .. "'") end
          local v = evaluate(b[2], inscope(scope))
          -- as atol: leading digits, else 0
          depth = tonumber(match(v, "^%s*([-+]?%d+)") or "0") if depth < 0 then perr(file, b[3], "invalid pool depth") end end
        if not depth then perr(file, s[5], "expected 'depth =' line") end
        pools[name] = {name = name, depth = depth, running = 0}
      elseif kind == "b" then
        local rule = findrule(scope, s[5])
        if not rule then perr(file, at, "unknown build rule '" .. s[5] .. "'") end
        local env = scope
        if #s[10] > 0 then env = newscope(scope)
          for _, b in ipairs(s[10]) do env.vars[b[1]] = evaluate(b[2], inscope(scope)) end end
        local look = inscope(env)
        local e = {id = #edges + 1, rule = rule, env = env, outs = {}, ins = {}, file = file}
        local function add(list, evs, what)
          for _, ev in ipairs(evs) do local p = evaluate(ev, look)
            if p == "" then perr(file, s[11], "empty path") end
            list[#list + 1] = canon(p) end end
        local outs, ins = {}, {}
        add(outs, s[3]) e.nout = #outs add(outs, s[4])
        add(ins, s[6]) e.nin = #ins add(ins, s[7]) e.nimp = #ins - e.nin add(ins, s[8]) e.norder = #ins - e.nin - e.nimp
        local valids = {} add(valids, s[9])
        local seen = {}
        local k = 0
        for i, p in ipairs(outs) do
          local x = node(p)
          if seen[p] then perr(file, s[11], "multiple outputs aren't (yet?) supported by depslog; bring this up on the mailing list if it affects you") end
          seen[p] = true
          if x.edge then perr(file, s[11], "multiple rules generate " .. p) end
          k = k + 1 e.outs[k] = x x.edge = e end
        for i, p in ipairs(ins) do local x = node(p) e.ins[i] = x x.outs[#x.outs + 1] = e end
        e.valids = {} for i, p in ipairs(valids) do e.valids[i] = node(p) end
        edges[#edges + 1] = e
        if rule.phony then e.phony = true
          for i = 1, e.nin do
            if e.ins[i] == e.outs[1] and #e.outs == 1 then
              perr(file, s[11], "phony target '" .. e.outs[1].path .. "' names itself as an input")
            end
          end
        end
        local pn = binding(e, "pool")
        if pn ~= "" then e.pool = pools[pn] if not e.pool then perr(file, s[11], "unknown pool name '" .. pn .. "'") end end
        if unescaped(e, "dyndep") ~= "" then perr(file, s[11], hint("dyndep")) end
        local dt = binding(e, "deps")
        if dt ~= "" and dt ~= "gcc" then
          perr(file, s[11], dt == "msvc" and hint("deps = msvc") or "unknown deps type '" .. R.need("hints").vis(dt) .. "'")
        end
      elseif kind == "d" then
        for k, ev in ipairs(s[3]) do local p = canon(evaluate(ev, inscope(scope)))
          if not nodes[p] then perr(file, s[4][k], "unknown target '" .. p .. "'") end
          defaults[#defaults + 1] = nodes[p] end
      elseif kind == "i" or kind == "s" then
        local p = evaluate(s[3], inscope(scope))
        local child = manifestkey(p)
        if active[child] then perr(file, at, "include cycle involving '" .. p .. "'") end
        if depth >= 128 then perr(file, at, "include depth exceeds 128 at '" .. p .. "'") end
        local src, err = readfile(p)
        if not src then perr(file, at, "loading '" .. p .. "': " .. tostring(err or "No such file or directory")) end
        sources[p] = src
        local ok, st = pcall(fe.parse, src, p)
        if not ok then if type(st) == "table" and st.k == "ninja" then n.fail(st) end error(st, 0) end
        process(st, kind == "i" and scope or newscope(scope), p, depth + 1, child) end end
    active[key] = nil end

  -- the logs ---------------------------------------------------------------------------------------------------
  local builddir, logpath, depspath
  -- log: output path -> {s, e, mtime, hash}; logf: the append handle, opened at the first record
  local log, logf = {}, nil
  -- deps: output path -> {mtime, list of paths}; depsids: path -> its id in .ninja_deps
  local deps, depsids = {}, {}
  local depsn = 0
  local depsf
  local function loadlog()
    local text = readfile(logpath) if not text then return end
    local first = match(text, "^[^\n]*")
    local v = tonumber(match(first, "^# ninja log v(%d+)$"))
    if not v or v < 5 or v > 7 then
      if text ~= "" then eout("ninja: warning: build log version is too old; starting over\n") remove(logpath) end return end
    for l in text:gmatch("\n([^\n]*)") do
      local s1, e1, mt, p, h = match(l, "^(%d+)\t(%d+)\t(%-?%d+)\t(.-)\t(%x+)$")
      if s1 then log[p] = {s = tonumber(s1), e = tonumber(e1), mtime = math.tointeger(tonumber(mt)), hash = h} end end
    if v < 7 then log = {} remove(logpath) end end
  local t0 = vp.now()
  -- -> true, or nil and the error
  local function record(e, s, en, mt)
    local lines = {}
    if not logf then
      local exists = vp.stat(logpath)
      local err
      logf, err = wopen(logpath, "a")
      if not logf then return nil, err end
      if not exists then lines[1] = "# ninja log v7\n" end end
    local h = string.format("%x", hash(hashed(e)))
    for _, o in ipairs(e.outs) do
      log[o.path] = {s = s, e = en, mtime = mt, hash = h}
      lines[#lines + 1] = s .. "\t" .. en .. "\t" .. mt .. "\t" .. o.path .. "\t" .. h .. "\n" end
    return logf:write(concat(lines)) end
  -- the records up to the first one that is cut short or does not check out; the file is cut there (an atomic rewrite)
  local function loaddeps()
    local data = readfile(depspath) if not data then return end
    if sub(data, 1, 12) ~= "# ninjadeps\n" or #data < 16 or string.unpack("<i4", data, 13) ~= 4 then
      eout("ninja: warning: bad deps log signature or version; starting over\n") remove(depspath) return end
    local pos, names = 17, {}
    local function one()
      if pos + 4 > #data + 1 then return false end
      local size = string.unpack("<I4", data, pos)
      local isdeps = size & 0x80000000 ~= 0 size = size & 0x7fffffff
      if size % 4 ~= 0 or pos + 4 + size > #data + 1 then return false end
      if isdeps then
        if size < 12 then return false end
        local out, lo, hi = string.unpack("<i4I4I4", data, pos + 4)
        if names[out] == nil then return false end
        local list = {}
        for q = pos + 16, pos + 4 + size - 1, 4 do
          local id = string.unpack("<i4", data, q)
          if names[id] == nil then return false end
          list[#list + 1] = names[id] end
        deps[names[out]] = {mtime = (hi << 32) | lo, list = list}
      else
        if size < 8 then return false end
        -- the checksum is the complement of the path's id
        if string.unpack("<I4", data, pos + size) ~= ~depsn & 0xffffffff then return false end
        local p = sub(data, pos + 4, pos + 4 + size - 5)
        p = gsub(p, "%z+$", "")
        names[depsn] = p depsids[p] = depsn depsn = depsn + 1 end
      pos = pos + 4 + size
      return true end
    while pos <= #data do if not one() then break end end
    if pos <= #data then
      eout("ninja: warning: premature end of file; recovering\n")
      local tmp = depspath .. ".recover"
      local f = wopen(tmp, "w")
      local ok = f and f:write(sub(data, 1, pos - 1))
      if f then f:close() end
      if not (ok and rename(tmp, depspath)) then remove(tmp) remove(depspath) deps, depsids, depsn = {}, {}, 0 end end end
  local function depsrecord(out, mt, list)
    local old = deps[out.path]
    if old and old.mtime == mt and #old.list == #list then local same = true
      for i, p in ipairs(list) do if old.list[i] ~= p then same = false break end end
      if same then return true end end
    local w = {}
    if not depsf then
      local exists = vp.stat(depspath)
      local err
      depsf, err = wopen(depspath, "a") if not depsf then return nil, err end
      if not exists then w[1] = "# ninjadeps\n" .. string.pack("<i4", 4) end end
    -- new ids count only once they are written
    local newids, n0 = {}, depsn
    local function id(p)
      local i = depsids[p] or newids[p] if i then return i end
      local padded = p .. string.rep("\0", (4 - #p % 4) % 4)
      w[#w + 1] = string.pack("<I4", #padded + 4) .. padded .. string.pack("<I4", ~depsn & 0xffffffff)
      newids[p] = depsn depsn = depsn + 1 return depsn - 1 end
    local oid = id(out.path)
    local ids = {} for i, p in ipairs(list) do ids[i] = id(p) end
    local body = {string.pack("<i4I4I4", oid, mt & 0xffffffff, (mt >> 32) & 0xffffffff)}
    for _, x in ipairs(ids) do body[#body + 1] = string.pack("<i4", x) end
    local b = concat(body)
    w[#w + 1] = string.pack("<I4", #b | 0x80000000) .. b
    local ok, err = depsf:write(concat(w))
    if not ok then depsn = n0 return nil, err end
    for p, i in pairs(newids) do depsids[p] = i end
    deps[out.path] = {mtime = mt, list = list}
    return true end

  -- a gcc depfile -> its inputs, nil, its targets (the words before each ':'); nil, an error
  local function depfile(text, path)
    text = gsub(text, "\\\r?\n", " ")
    local ins, seen, targets, tseen = {}, {}, {}, {}
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
      local words, cur, i, nl = {}, {}, 1, #line
      while i <= nl do
        local c = sub(line, i, i)
        if c == "\\" and i < nl then
          local d = sub(line, i + 1, i + 1)
          if d == " " or d == "#" or d == "\\" or d == ":" then cur[#cur + 1] = d i = i + 2 else cur[#cur + 1] = c i = i + 1 end
        elseif c == "$" and sub(line, i + 1, i + 1) == "$" then cur[#cur + 1] = "$" i = i + 2
        elseif c == " " or c == "\t" or c == "\r" then if #cur > 0 then words[#words + 1] = concat(cur) cur = {} end i = i + 1
        else cur[#cur + 1] = c i = i + 1 end end
      if #cur > 0 then words[#words + 1] = concat(cur) end
      local after, lt, nin = false, {}, 0
      for _, w in ipairs(words) do
        if not after then
          if sub(w, -1) == ":" then after = true w = sub(w, 1, -2) end
          if w ~= "" then lt[#lt + 1] = canon(w) end
        else
          nin = nin + 1
          local p = canon(w)
          if not seen[p] then seen[p] = true ins[#ins + 1] = p end end end
      if #targets == 0 or nin > 0 then
        for _, p in ipairs(lt) do if not tseen[p] then tseen[p] = true targets[#targets + 1] = p end end end
      if #words > 0 and not after then return nil, path .. ": expected ':' in depfile" end end
    return ins, nil, targets end

  -- deps of an edge, as implicit inputs (once per run): false when they are missing (the edge is dirty)
  local function loadedgedeps(e)
    if e.depsloaded ~= nil then return e.depsloaded end
    e.depsloaded = true
    local list
    if binding(e, "deps") == "gcc" then
      local o = e.outs[1]
      local r = deps[o.path]
      if not r then explain("deps for '" .. o.path .. "' are missing") e.depsloaded = false return false end
      if mtime(o) > r.mtime then
        explain("stored deps info out of date for '" .. o.path .. "' (" .. r.mtime .. " vs " .. mtime(o) .. ")") e.depsloaded = false
        return false
      end
      list = r.list
    else
      local df = unescaped(e, "depfile")
      if df == "" then return true end
      local text = readfile(df)
      if not text or text == "" then explain("depfile '" .. df .. "' is missing") e.depsloaded = false return false end
      local err, targets
      list, err, targets = depfile(text, df)
      if not list then fatal(err) end
      if #targets == 0 then fatal(df .. ": no outputs declared") end
      -- a depfile for another output is stale; one that names outputs the edge does not have is an error
      if targets[1] ~= e.outs[1].path then
        explain("expected depfile '" .. df .. "' to mention '" .. e.outs[1].path .. "', got '" .. targets[1] .. "'")
        e.depsloaded = false return false end
      for _, t in ipairs(targets) do
        local found = false
        for _, o in ipairs(e.outs) do if o.path == t then found = true break end end
        if not found then fatal(df .. ": depfile mentions '" .. t .. "' as an output, but no such output was declared") end end end
    -- inserted before the order-only inputs
    local at = e.nin + e.nimp
    for _, p in ipairs(list) do local x = node(p)
      if not x.edge then x.fromdeps = true end
      table.insert(e.ins, at + 1, x) at = at + 1 e.nimp = e.nimp + 1
      x.outs[#x.outs + 1] = e end
    return true end

  -- dirty scan -------------------------------------------------------------------------------------------------
  local function orderonly(e, i) return i > e.nin + e.nimp end
  -- is one of the outputs dirty, given the newest input?
  local function outputsdirty(e, newest)
    local cmdhash
    for _, o in ipairs(e.outs) do
      if e.phony then
        if e.nin + e.nimp + e.norder == 0 and mtime(o) == 0 then explain("output " .. o.path .. " of phony edge with no inputs doesn't exist") return true end
        -- a phony output takes the newest input's time (also when a restat cleans it)
        if newest and mtime(newest) > mtime(o) then o.mtime = mtime(newest) end
      else
        if mtime(o) == 0 then explain("output " .. o.path .. " doesn't exist") return true end
        local entry
        if newest and mtime(o) < mtime(newest) then
          local omt = mtime(o)
          if bool(e, "restat") then entry = log[o.path] if entry then omt = entry.mtime end end
          if omt < mtime(newest) then
            explain("output " .. o.path .. " older than most recent input " .. newest.path .. " (" .. omt .. " vs " .. mtime(newest) .. ")")
            return true
          end
        end
        local gen = bool(e, "generator")
        entry = entry or log[o.path]
        if entry then
          if not gen then cmdhash = cmdhash or string.format("%x", hash(hashed(e)))
            if cmdhash ~= entry.hash then explain("command line changed for " .. o.path) return true end end
          if newest and entry.mtime < mtime(newest) then
            explain("recorded mtime of " .. o.path .. " older than most recent input " .. newest.path .. " (" .. entry.mtime .. " vs " .. mtime(newest) .. ")")
            return true
          end
        elseif not gen then explain("command line not found in log for " .. o.path) return true end end end
    return false end

  local visiting = {}
  local function scan(x, stack, valids)
    local e = x.edge
    if not e then
      if x.scanned then return end
      x.scanned = true
      if mtime(x) == 0 then explain(x.path .. " has no in-edge and is missing") end
      x.dirty = mtime(x) == 0
      return end
    if e.mark == "done" then return end
    if e.mark == "visiting" then
      local c, from = {}, nil
      for i = #stack, 1, -1 do if stack[i].edge == e then from = i break end end
      for i = from or 1, #stack do c[#c + 1] = stack[i].path end
      c[#c + 1] = x.path
      fatal("dependency cycle: " .. concat(c, " -> ")) end
    e.mark = "visiting"
    stack[#stack + 1] = x
    local dirty = false
    for _, o in ipairs(e.outs) do mtime(o) end
    if not loadedgedeps(e) then dirty = true e.depsmissing = true end
    for _, v in ipairs(e.valids) do valids[#valids + 1] = v end
    local newest
    for i, input in ipairs(e.ins) do
      scan(input, stack, valids)
      if input.edge and input.edge.phony and not input.dirty then end
      if not orderonly(e, i) then
        if input.dirty then if not dirty then explain(input.path .. " is dirty") end dirty = true
        elseif not newest or mtime(input) > mtime(newest) then newest = input end end end
    if not dirty then dirty = outputsdirty(e, newest) end
    for _, o in ipairs(e.outs) do o.dirty = dirty end
    -- ready: nothing to do here or below
    local ready = not dirty
    if ready then for _, input in ipairs(e.ins) do if input.edge and not input.edge.ready then ready = false break end end end
    e.ready = ready
    e.dirty = dirty
    stack[#stack] = nil
    e.mark = "done" end

  -- planning and running ---------------------------------------------------------------------------------------
  local NFAIL = setmetatable({k = "ninjafail"}, {__tostring = function() return "ninja: a command failed" end})
  local total, finished, started, running, failures = 0, 0, 0, 0, 0
  local lastcode = 1
  -- why the build stops at once (the logs cannot be written), as ninja prints it
  local stopwhy
  -- edge -> "run" | "nothing"
  local want = {}
  local planned = {}
  local cleaned = 0

  local function addsub(x, dependent)
    local e = x.edge
    if not e then
      if x.dirty and not x.fromdeps then
        fatal("'" .. x.path .. "'" .. (dependent and ", needed by '" .. dependent.path .. "'," or "") .. " missing and no known rule to make it") end
      return end
    if e.ready then return end
    local first = want[e] == nil
    if first then want[e] = "nothing" planned[#planned + 1] = e end
    if x.dirty and want[e] == "nothing" then want[e] = "run" if not e.phony then total = total + 1 end end
    if not first then return end
    for _, input in ipairs(e.ins) do addsub(input, x) end end

  -- the restat rule: an output a command left unchanged is clean, and so is what only it made dirty
  local function cleannode(x)
    x.dirty = false
    for _, oe in ipairs(x.outs) do
      if want[oe] == "run" and not oe.depsmissing and not oe.started then
        local alldone = true
        for i, input in ipairs(oe.ins) do if not orderonly(oe, i) and input.dirty then alldone = false break end end
        if alldone then
          local newest
          for i, input in ipairs(oe.ins) do if not orderonly(oe, i) and (not newest or mtime(input) > mtime(newest)) then newest = input end end
          if not outputsdirty(oe, newest) then
            want[oe] = "nothing"
            if not oe.phony then total = total - 1 end
            for _, o in ipairs(oe.outs) do cleannode(o) end end end end end end

  -- critical path: an edge's weight is 1 (0 when phony) plus the heaviest weight of what needs it
  local function weights()
    local order, seen = {}, {}
    local function topo(e) if seen[e] then return end seen[e] = true
      for _, input in ipairs(e.ins) do local p = input.edge if p and want[p] then topo(p) end end
      order[#order + 1] = e end
    for _, e in ipairs(planned) do topo(e) end
    for _, e in ipairs(order) do e.weight = e.phony and 0 or 1 end
    for i = #order, 1, -1 do local e = order[i]
      for _, input in ipairs(e.ins) do local p = input.edge
        if p and want[p] then local w = e.weight + (p.phony and 0 or 1) if w > p.weight then p.weight = w end end end end end

  -- NINJA_STATUS
  local statusfmt = os.getenv("NINJA_STATUS") or "[%f/%t] "
  local function status(now)
    return (gsub(statusfmt, "%%(.)", function(c)
      if c == "%" then return "%"
      elseif c == "s" then return tostring(started)
      elseif c == "t" then return tostring(total)
      elseif c == "r" then return tostring(running)
      elseif c == "u" then return tostring(total - started)
      elseif c == "f" then return tostring(finished)
      elseif c == "p" then return string.format("%3d%%", total > 0 and (100 * finished) // total or 0)
      elseif c == "e" then return string.format("%.3f", now - t0)
      elseif c == "w" then local s = math.floor(now - t0) return string.format("%02d:%02d", s // 60, s % 60)
      elseif c == "o" then local el = now - t0 return el > 0 and string.format("%.1f", finished / el) or "?"
      else fatal("unknown placeholder '%" .. c .. "' in $NINJA_STATUS") end end)) end
  local function statusline(e, now)
    if opt.quiet then return end
    local desc = binding(e, "description")
    if opt.v or desc == "" then desc = command(e) end
    out(status(now) .. desc .. "\n") end

  local madedirs = {}
  local function mkdirs(p)
    local dir = match(p, "^(.*)/[^/]*$")
    if not dir or dir == "" or madedirs[dir] then return end
    madedirs[dir] = true
    local st = vp.stat(dir)
    if st and st.type == "d" then return end
    E.sh.cmd("mkdir", "-p", "--", dir):run() end
  local lockpath
  local function fsnow()
    local f = wopen(lockpath, "w") if f then f:close() local st = vp.stat(lockpath) if st then return st.mtns end end
    return math.floor(vp.wall and vp.wall() * 1e9 or 0) end

  -- the end of an edge (it ran, or -n): log, deps, restat, the status line and its output
  local function finish(e, ok, code, output, tstart)
    local now = vp.now()
    if stats and not opt.n then stats.commands = stats.commands + 1 stats.cmdtime = stats.cmdtime + (now - tstart) end
    if e.pool then e.pool.running = e.pool.running - 1 end
    e.job = nil
    -- the outputs' times before the command, for restat (the deps record stats the first one)
    local before = {} for i, o in ipairs(e.outs) do before[i] = o.mtime end
    local logerr
    if binding(e, "deps") == "gcc" then
      local df = unescaped(e, "depfile")
      local err
      if not ok then
        if not opt.n and not opt.d.keepdepfile and df ~= "" then remove(df) end
      elseif df == "" then
        err = "edge with deps=gcc but no depfile makes no sense"
      elseif not opt.n then
        local text = readfile(df)
        local list
        -- no depfile: no deps (as ninja: the command made none)
        if not text then list = {} else list, err = depfile(text, df) end
        if list then
          local mt = stat(e.outs[1])
          local dok, derr = depsrecord(e.outs[1], mt, list)
          if not dok then logerr = "Error writing to deps log: " .. tostring(derr) end
          if not opt.d.keepdepfile then remove(df) end end end
      if err then ok = false code = 1 output = output .. (output ~= "" and "\n" or "") .. err end end
    finished = finished + 1
    if e.console then
      if not ok or not opt.quiet then end
    else statusline(e, now) end
    running = running - 1
    if not ok then
      local outs = {} for _, o in ipairs(e.outs) do outs[#outs + 1] = o.path .. " " end
      out("FAILED: [code=" .. code .. "] " .. concat(outs) .. "\n" .. command(e) .. "\n") end
    if output ~= "" then out(output) if sub(output, -1) ~= "\n" then out("\n") end end
    if not ok then failures = failures + 1 lastcode = code error(NFAIL, 0) end
    if logerr then stopwhy = logerr error(NFAIL, 0) end
    if opt.n then return end
    -- restat and the log
    local restat, gen = bool(e, "restat"), bool(e, "generator")
    local rec = e.tstartfs or 0
    local changed = false
    if rec == 0 or restat or gen then
      for i, o in ipairs(e.outs) do
        local new = stat(o)
        if new > rec then rec = new end
        if restat and before[i] == new then cleannode(o) changed = true end end end
    if changed then rec = e.tstartfs or rec end
    local rsp = unescaped(e, "rspfile")
    if rsp ~= "" and not opt.d.keeprsp then remove(rsp) end
    local lok, lerr = record(e, math.floor((tstart - t0) * 1000), math.floor((now - t0) * 1000), rec)
    if not lok then stopwhy = "Error writing to build log: " .. tostring(lerr) error(NFAIL, 0) end end

  -- a task of the engine for an edge in the plan
  local taskprefix = "\0edge"
  local function taskname(e) return taskprefix .. e.id end
  local function addtask(e)
    if T.has(taskname(e)) then return end
    local depl, seen = {}, {}
    for _, input in ipairs(e.ins) do local p = input.edge
      if p and want[p] and not seen[p] then seen[p] = true depl[#depl + 1] = taskname(p) end end
    local t = {name = taskname(e), deps = depl, inputs = {}, outputs = {}, quiet = true, native = true, edge = e,
      stale = function() return want[e] == "run" end}
    if e.phony then
      t.body = function() end
    else
      t.body = function() end
      -- the job of the command: console jobs have the terminal and stdin, the others read /dev/null
      local function launch(tstart)
        for _, o in ipairs(e.outs) do mkdirs(o.path) end
        local df = unescaped(e, "depfile")
        if df ~= "" then mkdirs(df) end
        local rsp = unescaped(e, "rspfile")
        if rsp ~= "" then mkdirs(rsp)
          local f, err = wopen(rsp, "w")
          local ok = f and f:write(binding(e, "rspfile_content"))
          if f then f:close() end
          if not ok then error(rsp .. ": " .. tostring(err), 0) end end
        e.tstartfs = fsnow()
        local cmd = command(e)
        if e.console then
          local j = E.sh.cmd("sh", "-c", cmd, E.sh.redir(0, "<&", "0")):start()
          e.job = j
          return {ended = function() return j:ended() end, wait = function()
            local ok, er = pcall(j.wait, j)
            local code = ok and 0 or (type(er) == "table" and (er.status or (er.signal and 128 + er.signal)) or 1)
            if not ok and type(er) == "table" and er.k ~= "cmd" then error(er, 0) end
            finish(e, ok, code, "", tstart) end} end
        local j = E.sh.cmd("sh", "-c", cmd, E.sh.redir(0, "<", "/dev/null"), E.sh.redir(2, ">&", 1)):capture():start()
        e.job = j
        return {ended = function() return j:ended() end, wait = function()
          local ok, r = pcall(j.result, j)
          if not ok then
            if type(r) == "table" and r.k ~= "cmd" then error(r, 0) end
            return finish(e, false, 1, tostring(r), tstart) end
          local code = r.status or 0
          if r.signal then code = 128 + r.signal end
          finish(e, code == 0, code, r.stdout or "", tstart) end} end
      t.start = function()
        -- depth 0: no limit
        if e.pool and e.pool.depth > 0 and e.pool.running >= e.pool.depth then return nil end
        e.started = true
        started = started + 1 running = running + 1
        if e.pool then e.pool.running = e.pool.running + 1 end
        local tstart = vp.now()
        e.console = e.pool and e.pool.name == "console"
        if e.console then statusline(e, tstart) end
        if opt.n then
          return {ended = function() return true end, wait = function() finish(e, true, 0, "", tstart) end} end
        local ok, j = pcall(launch, tstart)
        if ok then return j end
        -- a command that cannot start fails as its edge does (its pool slot is given back in finish)
        if type(j) == "table" and j.k ~= "cmd" then error(j, 0) end
        return {ended = function() return true end, wait = function() finish(e, false, 1, tostring(j), tstart) end} end end
    T.add(t) end

  -- a signal ends the build: the commands are ended, and the outputs they have changed so far are deleted, or the next
  -- build could take them for finished (ninja). INT, TERM and HUP end it with status 130, as ninja's own handler does; it dies from QUIT and PIPE
  local function interrupted(e)
    local mask = vp.mask(1)
    local jobs = {}
    for _, edge in ipairs(planned) do jobs[#jobs + 1] = edge.job end
    pcall(R.need("sh").endjobs, jobs)
    for _, edge in ipairs(planned) do
      if edge.job then
        for _, o in ipairs(edge.outs) do
          local st = vp.stat(o.path)
          if st and st.type == "f" and st.mtns ~= mtime(o) then pcall(remove, o.path) end
        end
        local df = unescaped(edge, "depfile")
        if df ~= "" and vp.stat(df) then pcall(remove, df) end
      end
    end
    vp.mask(mask)
    if e.n == 3 or e.n == 13 then error(e, 0) end
    pcall(out, "ninja: build stopped: interrupted by user.\n")
    error({k = "exit", n = 130, err = true}, 0)
  end

  -- build the targets (nodes): -> true, or false after failures
  local carried = opt.carried or 0
  local function build(targets)
    total, finished, started, running, failures = carried, 0, 0, 0, 0
    want, planned = {}, {}
    local valids = {}
    for _, x in ipairs(targets) do scan(x, {}, valids) end
    -- validations are targets too (they are scanned as they are found)
    local k = 1
    while k <= #valids do scan(valids[k], {}, valids) k = k + 1 end
    for _, x in ipairs(targets) do addsub(x, nil) end
    for _, v in ipairs(valids) do addsub(v, nil) end
    if total == carried then return true, 0 end
    weights()
    for _, e in ipairs(planned) do addtask(e) end
    T.order = function(a, b)
      local ea, eb = a.edge, b.edge
      if not ea or not eb then return (ea and 1 or 0) > (eb and 1 or 0) end
      if ea.weight ~= eb.weight then return ea.weight > eb.weight end
      return ea.id < eb.id end
    T.keep = true
    T.halt = function() return stopwhy ~= nil or failures >= opt.k end
    local goals = {}
    for _, e in ipairs(planned) do goals[#goals + 1] = taskname(e) end
    local ok, err = pcall(T.runpar, goals, opt.n and 1 or opt.j, nil)
    if type(err) == "table" and err.k == "sig" then interrupted(err) end
    if not ok and err ~= NFAIL then error(err, 0) end
    -- (kept by the engine, as T.keep asks: anything but an edge that failed is a failure of ninja itself)
    if T.err and T.err ~= NFAIL then error(T.err, 0) end
    return failures == 0 and not stopwhy, total - carried end

  local function closelogs()
    if logf then logf:close() logf = nil end
    if depsf then depsf:close() depsf = nil end
    if lockpath then remove(lockpath) end end

  -- tools ------------------------------------------------------------------------------------------------------
  local function roots()
    local r = {}
    for _, e in ipairs(edges) do for _, o in ipairs(e.outs) do if #o.outs == 0 then r[#r + 1] = o end end end
    if #r == 0 and #edges > 0 then fatal("could not determine root nodes of build graph") end
    return r end
  local function defaulttargets() if #defaults > 0 then return defaults end return roots() end
  local function targetnode(p)
    local caret = sub(p, -1) == "^"
    if caret then p = sub(p, 1, -2) end
    local x = nodes[canon(p)]
    if not x then fatal("unknown target '" .. p .. "'") end
    if caret then
      local e = x.outs[1]
      if not e then fatal("'" .. p .. "' has no out edge") end
      x = e.outs[1] end
    return x end
  local function json(s)
    return '"' .. gsub(s, '[%c"\\]', function(c)
      if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" elseif c == "\n" then return "\\n" elseif c == "\t" then return "\\t"
      elseif c == "\r" then return "\\r" elseif c == "\b" then return "\\b" elseif c == "\f" then return "\\f" end
      return string.format("\\u%04x", string.byte(c)) end) .. '"' end
  local TOOLS = {}
  function TOOLS.targets(a)
    local mode, arg = a[1] or "depth", a[2]
    if mode == "all" then
      for _, e in ipairs(edges) do for _, o in ipairs(e.outs) do out(o.path .. ": " .. e.rule.name .. "\n") end end
    elseif mode == "rule" then
      if not arg then
        local seen, list = {}, {}
        for p, x in pairs(nodes) do if not x.edge then list[#list + 1] = p end end
        table.sort(list) for _, p in ipairs(list) do out(p .. "\n") end
      else
        local list, seen = {}, {}
        for _, e in ipairs(edges) do
          if e.rule.name == arg then
            for _, o in ipairs(e.outs) do
              if not seen[o.path] then
                seen[o.path] = true list[#list + 1] = o.path
              end
            end
          end
        end
        table.sort(list) for _, p in ipairs(list) do out(p .. "\n") end end
    elseif mode == "depth" then
      local depth = tonumber(arg or "1") or 1
      local function walk(list, level)
        for _, x in ipairs(list) do
          out(string.rep("  ", level) .. x.path)
          if x.edge then out(": " .. x.edge.rule.name .. "\n")
            if depth == 0 or level < depth - 1 then walk(x.edge.ins, level + 1) end
          else out("\n") end end end
      walk(roots(), 0)
    else fatal("unknown target tool mode '" .. mode .. "'") end
    return 0 end
  function TOOLS.query(a)
    if #a == 0 then fatal("expected a target to query") end
    for _, p in ipairs(a) do
      local x = nodes[canon(p)]
      if not x then fatal("unknown target '" .. p .. "'") end
      out(x.path .. ":\n")
      if x.edge then
        local e = x.edge
        if not e.phony then loadedgedeps(e) end
        out("  input: " .. e.rule.name .. "\n")
        for i, input in ipairs(e.ins) do
          out("    " .. (orderonly(e, i) and "|| " or i > e.nin and "| " or "") .. input.path .. "\n") end
        if #e.valids > 0 then out("  validations:\n") for _, v in ipairs(e.valids) do out("    " .. v.path .. "\n") end end end
      out("  outputs:\n")
      for _, oe in ipairs(x.outs) do for _, o in ipairs(oe.outs) do out("    " .. o.path .. "\n") end end
      local vs = {}
      for _, e in ipairs(edges) do for _, v in ipairs(e.valids) do if v == x then for _, o in ipairs(e.outs) do vs[#vs + 1] = o.path end end end end
      if #vs > 0 then out("  validation for:\n") for _, p in ipairs(vs) do out("    " .. p .. "\n") end end end
    return 0 end
  function TOOLS.commands(a)
    local single = false
    local list = {}
    for _, x in ipairs(a) do if x == "-s" then single = true else list[#list + 1] = targetnode(x) end end
    if #list == 0 then list = defaulttargets() end
    local seen = {}
    local function walk(e)
      if not e or seen[e] then return end seen[e] = true
      if not single then for _, input in ipairs(e.ins) do walk(input.edge) end end
      if not e.phony then out(command(e) .. "\n") end end
    for _, x in ipairs(list) do walk(x.edge) end
    return 0 end
  function TOOLS.compdb(a)
    local expand, rules = false, {}
    for _, x in ipairs(a) do if x == "-x" then expand = true else rules[x] = true end end
    local cwd = vp.getcwd()
    local first = true
    out("[")
    for _, e in ipairs(edges) do
      if #e.ins > 0 and (next(rules) == nil or rules[e.rule.name]) then
        local cmd = command(e)
        if expand then local rsp = unescaped(e, "rspfile")
          if rsp ~= "" then local content = gsub(binding(e, "rspfile_content"), "\n", " ")
            cmd = gsub(cmd, "@" .. gsub(rsp, "%p", "%%%0"), (gsub(content, "%%", "%%%%"))) end end
        out((first and "\n" or ",\n") .. "  {\n    \"directory\": " .. json(cwd) .. ",\n    \"command\": " .. json(cmd) .. ",\n    \"file\": "
            .. json(e.ins[1].path) .. ",\n    \"output\": " .. json(e.outs[1].path) .. "\n  }")
        first = false end end
    out("\n]\n")
    return 0 end
  function TOOLS.graph(a)
    local list = {} for _, x in ipairs(a) do list[#list + 1] = targetnode(x) end
    if #list == 0 then list = defaulttargets() end
    local ids, nid = {}, 0
    local function id(x) if not ids[x] then nid = nid + 1 ids[x] = "n" .. nid end return ids[x] end
    out("digraph ninja {\nrankdir=\"LR\"\nnode [fontsize=10, shape=box, height=0.25]\nedge [fontsize=10]\n")
    local seennode, seenedge = {}, {}
    local function walk(x)
      if seennode[x] then return end seennode[x] = true
      out("\"" .. id(x) .. "\" [label=\"" .. gsub(x.path, '"', '\\"') .. "\"]\n")
      local e = x.edge
      if not e or seenedge[e] then return end seenedge[e] = true
      if #e.ins == 1 and #e.outs == 1 then
        out("\"" .. id(e.ins[1]) .. "\" -> \"" .. id(e.outs[1]) .. "\" [label=\" " .. e.rule.name .. "\"]\n")
      else
        local en = "e" .. e.id
        out("\"" .. en .. "\" [label=\"" .. e.rule.name .. "\", shape=ellipse]\n")
        for _, o in ipairs(e.outs) do out("\"" .. en .. "\" -> \"" .. id(o) .. "\"\n") end
        for i, input in ipairs(e.ins) do
          out("\"" .. id(input) .. "\" -> \"" .. en .. "\" [arrowhead=none" .. (orderonly(e, i) and " style=dotted" or i > e.nin and " style=dotted"
              or "") .. "]\n")
        end
      end
      for _, input in ipairs(e.ins) do walk(input) end end
    for _, x in ipairs(list) do walk(x) end
    out("}\n")
    return 0 end
  -- the logs rewritten: one entry per output that is still built or still there
  local function dead(p) local x = nodes[p] if x and x.edge then return false end return not vp.stat(p) end
  local function rewrite()
    if vp.stat(logpath) then
      local paths = {} for p in pairs(log) do if not dead(p) then paths[#paths + 1] = p end end
      table.sort(paths, function(a, b) local x, y = log[a], log[b] if x.e ~= y.e then return x.e < y.e end return a < b end)
      local f = wopen(logpath .. ".recompact", "w")
      if f then local t = {"# ninja log v7\n"}
        for _, p in ipairs(paths) do local x = log[p] t[#t + 1] = x.s .. "\t" .. x.e .. "\t" .. x.mtime .. "\t" .. p .. "\t" .. x.hash .. "\n" end
        f:write(concat(t)) f:close() rename(logpath .. ".recompact", logpath) end end
    if vp.stat(depspath) then
      local old = deps
      deps, depsids, depsn = {}, {}, 0
      remove(depspath)
      local outs = {} for p in pairs(old) do if not dead(p) then outs[#outs + 1] = p end end
      table.sort(outs)
      for _, p in ipairs(outs) do depsrecord(node(p), old[p].mtime, old[p].list) end
      if not depsf then local f = wopen(depspath, "w") if f then f:write("# ninjadeps\n", string.pack("<i4", 4)) f:close() end end end end
  function TOOLS.recompact() rewrite() closelogs() return 0 end
  -- the recorded mtimes of the outputs (all, or those named) set to the files' own
  function TOOLS.restat(a)
    local only
    if #a > 0 then only = {} for _, p in ipairs(a) do only[canon(p)] = true end end
    for p, x in pairs(log) do if not only or only[p] then local st = vp.stat(p) if st then x.mtime = st.mtns end end end
    rewrite() closelogs() return 0 end
  -- a file the clean tools remove: -> 1 when it was removed (or would be, -n); a failure is printed and makes the status 1
  local cleanstatus = 0
  local function cleanfile(p)
    if not opt.n then
      local ok, err = remove(p)
      if not ok then eout("ninja: error: remove(" .. p .. "): " .. tostring(err) .. "\n") cleanstatus = 1 return 0 end end
    if opt.v then out("Remove " .. p .. "\n") end
    return 1 end
  -- the files the log knows that nothing builds any more
  function TOOLS.cleandead()
    local removed = 0
    local paths = {} for p in pairs(log) do paths[#paths + 1] = p end
    table.sort(paths)
    for _, p in ipairs(paths) do local x = nodes[p]
      if not x or (not x.edge and #x.outs == 0) then
        if vp.stat(p, true) then removed = removed + cleanfile(p) end end end
    out("Cleaning... " .. removed .. " files.\n")
    return cleanstatus end
  function TOOLS.clean(a)
    local gen, byrule = false, false
    local list = {}
    for _, x in ipairs(a) do if x == "-g" then gen = true elseif x == "-r" then byrule = true else list[#list + 1] = x end end
    local removed, gone = 0, {}
    local function clean1(p)
      if gone[p] then return end gone[p] = true
      local st = vp.stat(p, true)
      if st then removed = removed + cleanfile(p) end end
    local function cleanedge(e, target)
      if target then clean1(target.path)
      else for _, o in ipairs(e.outs) do clean1(o.path) end end
      local df = unescaped(e, "depfile") if df ~= "" then clean1(df) end
      local rsp = unescaped(e, "rspfile") if rsp ~= "" then clean1(rsp) end end
    out(opt.v and "Cleaning...\n" or "Cleaning... ")
    if byrule then
      for _, r in ipairs(list) do
        if not root.rules[r] then eout("ninja: error: unknown rule '" .. r .. "'\n") cleanstatus = 1
        else for _, e in ipairs(edges) do if e.rule.name == r and not e.phony then cleanedge(e) end end end end
    elseif #list > 0 then
      local seen = {}
      local function walk(x)
        local e = x.edge
        if not e or seen[x] then return end seen[x] = true
        if not e.phony then cleanedge(e, x) end
        for _, input in ipairs(e.ins) do walk(input) end end
      for _, p in ipairs(list) do walk(targetnode(p)) end
    else
      for _, e in ipairs(edges) do if not e.phony and (gen or not bool(e, "generator")) then cleanedge(e) end end end
    out(removed .. " files.\n")
    return cleanstatus end

  -- the run ----------------------------------------------------------------------------------------------------
  local function main(stmts)
    local start = stats and vp.now()
    sources[manifest] = readfile(manifest) or ""
    process(stmts, root, manifest, 0, manifestkey(manifest))
    if stats then stats.manifests = stats.manifests + 1 stats.manifest = stats.manifest + (vp.now() - start) end
    builddir = root.vars.builddir
    local function inbuild(p) return (builddir and builddir ~= "") and builddir .. "/" .. p or p end
    logpath, depspath, lockpath = inbuild(".ninja_log"), inbuild(".ninja_deps"), inbuild(".ninja_lock")
    if opt.tool then
      local tool = TOOLS[opt.tool]
      if not tool then unsupported("the tool '" .. opt.tool .. "'", "fatal: unknown tool '" .. opt.tool .. "'") end
      loadlog() loaddeps()
      error({k = "exit", n = tool(opt.toolargs)}, 0) end
    if builddir and builddir ~= "" and not vp.stat(builddir) and not opt.n then E.sh.cmd("mkdir", "-p", "--", builddir):run() end
    loadlog() loaddeps()
    -- the manifest first: when a rule remade it, start again
    local mf = nodes[canon(manifest)]
    if mf and mf.edge then
      local ok = build({mf})
      if not ok then
        closelogs() reportstats() eout("ninja: error: rebuilding '" .. manifest .. "': " .. (stopwhy or "subcommand failed")
            .. "\n") error({k = "exit", n = 1, err = true}, 0)
      end
      -- A restat can clean the manifest even though its prerequisites ran.
      if mf.edge.started and mf.dirty then
        if opt.n then reportstats() return end
        closelogs()
        if (opt.restarts or 0) >= 100 then fatal("manifest '" .. manifest .. "' still dirty after 100 tries") end
        local env = {}
        for _, kv in ipairs(vp.environ()) do
          if not find(kv, "^DSH_NINJA_RESTARTS=") and not find(kv, "^DSH_NINJA_TOTAL=") and not find(kv, "^DSH_NINJA_STATS=") then
            env[#env + 1] = kv
          end
        end
        env[#env + 1] = "DSH_NINJA_RESTARTS=" .. ((opt.restarts or 0) + 1)
        -- ninja goes on counting the edges of the manifest's build in the total
        env[#env + 1] = "DSH_NINJA_TOTAL=" .. total
        if stats then
          local values = {}
          for _, key in ipairs{"nodes", "stattime", "commands", "cmdtime", "manifests", "manifest"} do
            values[#values + 1] = key .. "=" .. string.format("%.17g", stats[key]) end
          env[#env + 1] = "DSH_NINJA_STATS=" .. concat(values, " ") end
        if not vp.stat(depspath) then local df = wopen(depspath, "w") if df then df:write("# ninjadeps\n", string.pack("<i4", 4)) df:close() end end
        local av = {opt.argv0} for _, a in ipairs(opt.again) do av[#av + 1] = a end
        local _, e = vp.execve("/proc/self/exe", av, env)
        fatal("cannot start again after rebuilding the manifest: " .. tostring(e)) end
      -- The fresh plan may need a manifest prerequisite again. Give it separate tasks.
      carried = total
      taskprefix = "\0target"
      for _, x in pairs(nodes) do x.scanned, x.mtime = nil, nil end
      for _, e in ipairs(edges) do e.mark, e.started = nil, nil end end
    local targets = {}
    for _, p in ipairs(opt.targets) do targets[#targets + 1] = targetnode(p) end
    if #targets == 0 then targets = defaulttargets() end
    local ok, ran = build(targets)
    closelogs()
    if ok and ran == 0 and not opt.quiet then out("ninja: no work to do.\n") end
    if not ok then
      local why
      if stopwhy then why = stopwhy
      elseif failures >= opt.k and opt.k == 1 then why = "subcommand failed"
      elseif failures >= opt.k then why = "subcommands failed"
      else why = "cannot make progress due to previous errors" end
      out("ninja: build stopped: " .. why .. ".\n")
      reportstats()
      error({k = "exit", n = lastcode ~= 0 and lastcode or 1, err = true}, 0) end
    reportstats() end
  n.main = R.need("utilout").main("ninja", main)
  return n end
return M
