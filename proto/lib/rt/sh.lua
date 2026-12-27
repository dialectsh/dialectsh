-- SPDX-License-Identifier: MIT
-- the `sh` library: commands and pipelines as Lua values; what dsh's run { }, sh { } and awk { } lower to (lib/dsh/run.lua). MIT

local M, P = {}, {}                             -- module, and the published table `sh`
local R, vp = R, vp
local SHELLS = {sh = true, bash = true, dash = true, ash = true, zsh = true, ksh = true}
local GRACE = 2                                 -- seconds between TERM and KILL
local TERM, KILL = 15, 9
local BUILTIN = {} for n in ("[ echo false history kill printf pwd test true"):gmatch("%S+") do BUILTIN[n] = true end
P.capture_max = 64 << 20

-- commands that run another one: a '--' ends their own options only, so it covers the next word and no more
local WRAP = {} for n in ("env nice nohup timeout xargs time command exec sudo doas stdbuf setsid ionice chroot"):gmatch("%S+") do WRAP[n] = true end

-- per shell state: chunk names, jobs. Keyed by S because pooled Lua states are reused
local ctxs = setmetatable({}, {__mode = "k"})
local EXITBUDGET = 5                             -- seconds for all onExit blocks' commands
local budgetmsg = "the " .. EXITBUDGET .. " s for cleanup at the script's end (finally and onExit blocks) ran out"
local function ctx() local S = R.cur local c = ctxs[S] if not c then c = {S = S, jobs = {}} ctxs[S] = c end return c end
-- the scheduler of a dsh script's async tasks (spec/16 8), set by lib/rt/dsh.lua: FW.active() is true when a wait
-- here goes through FW.wait (a fiber suspends; main code with live fibers runs the loop), FW.infiber() in a fiber,
-- FW.own(close) gives a started job to the running fiber. Nil, or active() false: today's blocking path
local FW
function M.setfiber(w) FW = w end

-- errors ----------------------------------------------------------------------
local ErrMT = {__name = "command failure"}
function ErrMT.__tostring(e)
  local t = (e.where and e.where .. ": " or "") .. (e.name and e.name .. ": " or "") .. e.msg
  if e.note then t = t .. "\nnote: " .. e.note end return t end
local function where()
  local c = ctxs[R.cur] if not c or not c.chunk then return end
  for l = 3, 60 do local i = debug.getinfo(l, "Sl") if not i then return end
    if i.source == c.chunk and i.currentline > 0 then return i.source:sub(2) .. ":" .. i.currentline end end end
local function raise(t) t.k = "cmd" t.where = t.where or where() error(setmetatable(t, ErrMT), 0) end
local function bad(msg, name) raise{why = "value", msg = msg, name = name, status = 1} end
local function control(e) return type(e) == "table" and (e.k == "sig" or e.k == "exit") end
-- control, or a task's cancellation (lib/pure/dsched.lua)
local function ctlc(e) return type(e) == "table" and (e.k == "cancel" or e.k == "sig" or e.k == "exit") end

-- values ------------------------------------------------------------------------
local V, W, PAT, RD, ENV, MAYBE, OPTS = {}, {}, {}, {}, {}, {}, {}
local function add(self, ...) local n = self.n for i = 1, select("#", ...) do self[n + i] = (select(i, ...)) end self.n = n + select("#", ...) return self end
W.__index = {add = add} PAT.__index = W.__index
function P.v(x) return setmetatable({x = x}, V) end
function P.w(...) return setmetatable(table.pack(...), W) end
function P.wd(...) local w = table.pack(...) w.dash = true return setmetatable(w, W) end   -- --${flag?} (lib/dsh/run.lua)
function P.pat(...) return setmetatable(table.pack(...), PAT) end
function P.redir(fd, op, target) return setmetatable({fd, op, target}, RD) end
function P.env(name, value) return setmetatable({name, value}, ENV) end
function P.maybe(x) return setmetatable({x = x}, MAYBE) end
-- ${x!}: words that may start with '-' (pass-through of options)
function P.opts(x) return setmetatable({x = x}, OPTS) end
local mt = getmetatable

-- messages speak dsh (spec/10-dsh.md): null, list, map; the values come from dsh as plain Lua (lib/rt/dshcore.lua D.arg)
local MAYBEHINT = "; for 'maybe nothing' write ${x?}"
local function seq(x) for k in pairs(x) do if math.type(k) ~= "integer" or k < 1 then return false end end return true end
local function kind(x)
  local t = type(x)
  if x == nil then return "null" elseif t == "table" and mt(x) == nil then return seq(x) and "a list" or "a map"
  elseif t == "boolean" then return "a Boolean" elseif t == "function" then return "a function" end
  local m = mt(x) local n = type(m) == "table" and rawget(m, "__name")   -- dsh's own values name themselves (list, map, range)
  return type(n) == "string" and "a " .. n or "an object" end
-- arg: x is a command argument (a hint on null)
local function scalar(x, what, arg)
  local t = type(x)
  if t == "string" then if x:find("\0", 1, true) then bad(what .. " holds a NUL byte") end return x end
  if t == "number" then
    if x ~= x or x == math.huge or x == -math.huge then bad(what .. " is not a finite number") end
    return tostring(math.tointeger(x) or x) end
  local k = kind(x)
  bad(what .. " is " .. k .. (arg and (k == "a list" and "; a list works only as a whole word ($name)" or x == nil and MAYBEHINT) or ""))
end
-- list check: keys 1..n only. Returns n
local function listlen(x, what)
  if mt(x) ~= nil then bad(what .. " is " .. kind(x) .. ", not a list") end
  if not seq(x) then bad(what .. " is a map, not a list") end
  local n = 0 for k in pairs(x) do if k > n then n = k end end
  for i = 1, n do if x[i] == nil then bad(what .. ": element " .. (i - 1) .. " is null") end end
  return n end

-- pieces of a mixed word: {text, inserted, optional}
local function pieces(w, what)
  local o = {}
  for i = 1, w.n do local x = w[i]
    if i % 2 == 1 then if x ~= "" then o[#o + 1] = {scalar(x, what, true)} end
    else local opt = type(x) == "table" and mt(x) == MAYBE
      if opt then x = x.x if x == nil then x = "" end end
      o[#o + 1] = {scalar(x, what, true), true, opt} end end
  return o end
-- V5: a path component made of nothing but empty insertions
local function components(ps, what)
  local slash = false for _, p in ipairs(ps) do if not p[2] and p[1]:find("/", 1, true) then slash = true end end
  if not slash then return end
  local text, ins = "", false
  local function close() if ins and text == "" then bad(what .. " has an empty path component; for 'maybe empty' write ${x?}") end text, ins = "", false end
  for _, p in ipairs(ps) do
    if p[2] then text = text .. p[1] if not p[3] then ins = true end
    else local rest = p[1] while true do local i = rest:find("/", 1, true) if not i then break end
        text = text .. rest:sub(1, i - 1) close() rest = rest:sub(i + 1) end text = text .. rest end end
  close() end
-- the hint for a value that starts with '-': '--' only where the command takes it
local function dashhint(what, name, after)
  if after then
    return what .. " starts with '-' and looks like an option, after " .. after .. ": if it is " .. after
        .. "'s value write ${x!} (it may start with '-'), or join them: " .. after .. "=$x or " .. after .. "$x"
  end
  if name == "echo" then
    return what .. " starts with '-' (a value is never an option): echo would take it as one, and prints a '--' too; write printf --\32'%s\\n' $x, or ${x!} to pass it as it is"
  end
  if name == "printf" then
    return what .. " starts with '-' (a value is never an option): a '--' after printf's format is printed; put it first: printf --\32'%s\\n' $x, or write ${x!}"
  end
  return what .. " starts with '-' (a value is never an option): write --\32before it for an operand, ${x!} to pass it as it is (options passed on), or the dash in the command for an option: -$x, --name=$x"
end
-- after an option word (-m $msg) a value may start with '-' unless it looks like an option itself: a dash and a letter,
-- no blank (-v, -k2,2, --x=1); a negative number or a text (-5 degrees) passes. An option needs ${x!}
local function optlike(s) return s:find("^%-%-?%a") ~= nil and not s:find("%s") end
-- V4
local function lead(ps, what, dashok, name, after)
  for _, p in ipairs(ps) do if p[1] ~= "" then
    if p[2] and p[1]:byte() == 45 and not dashok then
      if after then local t = "" for _, q in ipairs(ps) do t = t .. q[1] end if not optlike(t) then return end end
      bad(dashhint(what, name, after)) end return end end end

local function globesc(s) return (s:gsub("[%*%?%[%]\\]", "\\%0")) end
local function expand(pattern, cwd)
  local pre = ""
  if cwd and pattern:sub(1, 1) ~= "/" then pre = globesc(cwd:gsub("/*$", "")) .. "/" end
  local plain = pre:gsub("\\(.)", "%1")
  local g, o = vp.glob(pre .. pattern), {}
  local dirs = pattern:sub(-1) == "/"
  -- . and .. never come from a wildcard: .* would hand the parent to chmod -R
  local wild, pc = {}, 0
  for c in (pre .. pattern):gmatch("[^/]+") do pc = pc + 1 wild[pc] = c:gsub("\\.", ""):find("[%*%?%[]") ~= nil end
  for _, path in ipairs(g) do local k, keep = 0, true
    for c in path:gmatch("[^/]+") do k = k + 1 if (c == "." or c == "..") and wild[k] then keep = false end end
    if keep and dirs then
      local st = vp.stat(path)
      keep = st and st.type == "d"
      if keep then path = path:gsub("/*$", "/") end end
    if keep then o[#o + 1] = path:sub(#plain + 1) end end
  table.sort(o)
  for i = 1, #o do if o[i]:byte() == 45 then o[i] = "./" .. o[i] end end
  return o end

-- one word that must give exactly one string (redirect target, assignment)
local function single(x, what)
  if type(x) == "string" then return scalar(x, what) end
  local m = mt(x)
  if m == V then return scalar(x.x, what)
  elseif m == W then local ps = pieces(x, what) components(ps, what) local t = {} for i, p in ipairs(ps) do t[i] = p[1] end return table.concat(t) end
  return scalar(x, what) end

-- commands ------------------------------------------------------------------------
local C = {} C.__index = C
local function stage(...)
  local st = {items = {}}
  return st end
local function additems(st, ...)
  for i = 1, select("#", ...) do local it = (select(i, ...)) local m = type(it) == "table" and mt(it)
    if type(it) ~= "string" and not (m == V or m == W or m == PAT or m == RD or m == ENV) then
      bad("sh.cmd: argument " .. i .. " must be a string or sh.v(x)")
    end
    st.items[#st.items + 1] = it end end
function P.cmd(...) local st = stage() additems(st, ...) return setmetatable({stages = {st}, m = {}}, C) end
-- a dsh `sh { }` block: `sh -c text …` whose $$ is the script's own pid, as a subshell's (lib/dsh/sh.lua). A count
-- first: the block's named values, which come first after $0 and are taken off (shift) before the text runs, so a
-- positional value is told by the number the text sees
function P.block(k, ...)
  if math.type(k) ~= "integer" then local c = P.cmd(k, ...) c.stages[1].block = true return c end
  local c = P.cmd(...) c.stages[1].block = true c.stages[1].named = k return c end
function C:pipe(...) local st = stage() additems(st, ...) self.stages[#self.stages + 1] = st return self end
function C:add(...) additems(self.stages[#self.stages], ...) return self end

function C:cwd(d) self.m.cwd = scalar(d, "cwd") if self.m.cwd == "" then bad("cwd is empty") end return self end
function C:env(t) if type(t) ~= "table" then bad(".env needs a map: .env([NAME: value])") end local e = self.m.env or {}
  for k, v in pairs(t) do
    if type(k) ~= "string" or not k:find("^[%a_][%w_]*$") then
      bad(".env: " .. (type(k) == "string" and "'" .. k .. "'" or tostring(k)) .. " is not a variable name")
    end
    if v == false then
      e[k] = false
    else
      e[k] = scalar(v, ".env " .. k)
    end
  end self.m.env = e
  return self
end
function C:input(x)
  if self.m.input ~= nil then bad(".input was given twice") end
  if type(x) == "table" and mt(x) == nil then
    local n = listlen(x, "the input")
    local t = {}
    for i = 1, n do
      local v = type(x[i]) == "string" and x[i] or scalar(x[i], "element " .. (i - 1) .. " of the input")
      if v:find("\n", 1, true) then
        bad("element " .. (i - 1) .. " of the input holds a line break; give one string: .input(l.joinToString(\"\\n\"))")
      end t[i] = v .. "\n"
    end x = table.concat(t)
  elseif type(x) ~= "string" then x = scalar(x, "the input") end
  self.m.input = x return self end
function C:allow(...)
  local a = ...
  if type(a) == "table" then self.m.allow = self.m.allow or {}
    for k, v in pairs(a) do if type(k) ~= "string" then bad(".allow needs command names: .allow([grep: 1])") end local s = self.m.allow[k] or {}
      for _, c in ipairs(type(v) == "table" and v or {v}) do
        if math.type(c) ~= "integer" then
          bad(".allow needs exit codes (integers)")
        end s[c] = true
      end self.m.allow[k] = s
    end
  else if #self.stages > 1 then bad(".allow(n) needs a command name in a pipeline: .allow([grep: 1])") end
    local s = self.m.codes or {}
    for i = 1, select("#", ...) do
      local c = (select(i, ...))
      if math.type(c) ~= "integer" then
        bad(".allow needs exit codes (integers)")
      end s[c] = true
    end self.m.codes = s
  end
  return self end
function C:ignore() self.m.ignore = true return self end
-- .capture().start(): the job's stdout and stderr go to unlinked files (not pipes: nothing would drain a pipe while the
-- script does other work), read by job.text(), lines(), result()
-- a policy session: the spool files are the runtime's, outside the policy and unbounded until read (no per-launch RLIMIT_FSIZE yet)
function C:capture()
  if vp.untrusted() then
    bad(".capture() is not available to an untrusted script yet (its files would grow outside the policy); read the output as it comes: for (line in run { … }), or wait for it: run { … }.result()")
  end
  self.m.capture = true return self end
-- block: the whole budget of a block of several commands, for the message
function C:timeout(n, block)
  if type(n) ~= "number" or not (n > 0) then
    bad(".timeout needs seconds (a number above 0)")
  end self.m.timeout, self.m.tblock = n, block
  return self
end

-- all checks before anything is launched; returns a list of {name, argv, ins, rd, env, unset}
local function prepare(self)
  local S, m, o = R.cur, self.m, {}
  if m.cwd then
    local st = vp.stat(m.cwd)
    if not st or st.type ~= "d" then
      raise{why = "launch", status = 1, msg = "cwd: " .. m.cwd .. ": " .. (st and "Not a directory" or "No such directory")}
    end
  end
  for si, st in ipairs(self.stages) do
    local argv, ins, rd, env, dashdash, name, wcmd = {}, {}, {}, {}, false, nil, false
    local count = 0
    local base                                   -- sh -c text name a b (also sh(a, b) { }): after the text, $0 $1 …, never options
    -- the number the text sees: a block's named values (st.named) are shifted off first
    local function dollar(j) local k = st.named or 0 return j > k and j - k or j end
    -- the option written just before this word (-m $msg): its value may start with '-'
    local after
    for _, it in ipairs(st.items) do
      -- (the shell's options may come first: sh -e -o pipefail -c text, as sh { } runs)
      if not base and #argv >= 3 and argv[#argv - 1] == "-c" and SHELLS[argv[1]:match("[^/]*$")] then local j = 2
        while j < #argv - 1 and argv[j]:find("^[-+]%a") do j = j + ((argv[j] == "-o" or argv[j] == "+o") and 2 or 1) end
        if j == #argv - 1 then dashdash = true base = #argv end end
      do
      local k = type(it) == "table" and mt(it)
      local what = base and "$" .. dollar(#argv - base) .. " of sh -c" or (name or (count == 0 and "the command word")) and (count == 0
          and "the command word" or "argument " .. count .. " of " .. name) or "argument " .. count
      local first = #argv == 0 local guarded = dashdash
      if not k then scalar(it, what, true) argv[#argv + 1] = it ins[#argv] = false if it == "--" then dashdash = true end
      elseif k == V then
        local x, opt, opts = it.x, false, false
        if type(x) == "table" and mt(x) == MAYBE then opt = true x = x.x end
        if type(x) == "table" and mt(x) == OPTS then opts = true x = x.x end
        local function one(y, inlist)
          local wy = base and "$" .. dollar(#argv - base) .. " of sh -c" or #argv == 0 and "the command word" or "argument " .. #argv .. " of " .. (name or argv[1]:match("[^/]*$"))   -- each element of a list its own place
          y = scalar(y, wy, true)
          if y:byte() == 45 and (first or not dashdash) and not (opts and not first) and not (after and not inlist and not optlike(y)) then
            bad(first and "the command word starts with '-'" or inlist and wy
                .. " starts with '-' (a value is never an option, in a list too): a command kept in a list holds no options; write them in the block (run { " .. (y:find("^%-%-?[%w][%w-]*$") and ((type(inlist) == "string" and inlist:byte() ~= 45) and inlist or name or argv[1]):match("[^/]*$") .. " " .. y .. " …" or "cmd -x …") .. " }), or pass the list on as options and all: ${xs!}" or dashhint(wy, name, after))
          end
          argv[#argv + 1] = y ins[#argv] = true end
        if x == nil and opt then
        elseif type(x) == "table" then local n = listlen(x, what)
          if n == 0 and not opt and not opts then bad(what .. " is an empty list" .. MAYBEHINT) end
          local head = (first or (WRAP[name] and not wcmd)) and type(x[1]) == "string" and x[1] or true   -- a list at a command's place (also after env, timeout …): its first element is the command
          for i = 1, n do one(x[i], head) first = false if WRAP[name] and not wcmd then dashdash = false end end
        else one(x) end
    elseif k == W and it.dash and (function()
      for i = 2, it.n, 2 do
        if it[i].x ~= nil then
          return false
        end
      end return true
    end)() then
      -- the option is absent
      elseif k == W then local ps = pieces(it, what)
        if it.dash then local t = "" for _, p in ipairs(ps) do t = t .. p[1] end
          if not t:find("[^-]") then
            bad(what .. " is only dashes ('" .. t .. "'): for no option give null, not empty text: --${flag?} with flag = if (v) \"verbose\" else null")
          end
        end lead(ps, first and "the command word" or what, dashdash and not first, name, not first and after) components(ps, what)
        local t = {} for i, p in ipairs(ps) do t[i] = p[1] end argv[#argv + 1] = table.concat(t) ins[#argv] = true
      elseif k == PAT then
        local ps, t = {}, {}
        for i = 1, it.n do local x = it[i] if i % 2 == 1 then t[i] = x else t[i] = "" end end
        ps = pieces({n = it.n, table.unpack(it, 1, it.n)}, what) components(ps, what) lead(ps, what, true)
        local pt = {} for _, p in ipairs(ps) do pt[#pt + 1] = p[2] and globesc(p[1]) or p[1] end
        local g = expand(table.concat(pt), m.cwd)
        if #g == 0 then
          bad(what .. ": no file matches " .. table.concat(pt) .. (table.concat(pt):find("^%-") and "; for the command's own pattern quote it: '"
              .. table.concat(pt) .. "'" or ""))
        end
        for _, f in ipairs(g) do argv[#argv + 1] = f ins[#argv] = true end
      elseif k == RD then
        if type(it[3]) == "number" then rd[#rd + 1] = {it[1], it[2], tostring(it[3])}
        else local t = single(it[3], "a redirect target") if t == "" then bad("a redirect target is empty") end rd[#rd + 1] = {it[1], it[2], t} end
      elseif k == ENV then env[#env + 1] = {it[1], single(it[2], it[1])} end
      if not (k == RD or k == ENV) then
        after = not k and not dashdash and type(it) == "string" and #argv > 1 and (it:find("^%-%a[%w]*$") or it:find("^%-%-%a[%w-]*$")) and it or nil
        count = count + 1
        if count == 1 then
          name = type(it) == "string" and it:match("[^/]*$") or (argv[1] or ""):match("[^/]*$") st.key = type(it) == "string" and name or nil
        end
        if guarded and WRAP[name] and not wcmd then dashdash = false end
        -- the wrapped command is there once a word is no option, assignment or number: then a later -- is the command's own
        if WRAP[name] and count > 1 and name ~= "chroot" and not (type(it) == "string" and (it:find("^%-") or it:find("=")
            or it:find("^%d+%.?%d*[smhd]?$"))) and not (guarded) then
          wcmd = true
        end
      end
      end
    end
    if not argv[1] or argv[1] == "" then bad("the command word is empty") end
    if m.env then local have = {} for _, e in ipairs(env) do have[e[1]] = true end
      for k, v in pairs(m.env) do if v and not have[k] then table.insert(env, 1, {k, v}) end end end
    local unset = {} if m.env then for k, v in pairs(m.env) do if v == false then unset[#unset + 1] = k end end end
    o[si] = {name = name, argv = argv, ins = ins, rd = rd, env = #env > 0 and env or nil, unset = unset, cwd = m.cwd, block = st.block}
  end
  if m.allow then for k in pairs(m.allow) do local ok for _, st in ipairs(self.stages) do if st.key == k then ok = true end end
    if not ok then bad(".allow names '" .. k .. "', which is not a command of this pipeline") end end end
  if m.input ~= nil then for _, r in ipairs(o[1].rd) do if r[1] == 0 and r[2] == "<" then bad(".input with '<' on the first command") end end end
  -- resolve all stages before the first one starts
  for _, st in ipairs(o) do
    local pp = S.vars.PATH
    if st.env then for _, e in ipairs(st.env) do if e[1] == "PATH" then S.vars.PATH = {v = e[2], x = true} end end end
    local cmd = st.argv[1]
    -- relative names and PATH entries count from the stage's directory: the script goes there for the lookup and back
    -- through a descriptor (its path may not be walkable); an error in between still brings it back
    local old
    if st.cwd then
      local e old, e = vp.cwdfd()
      if not old then
        bad("cwd: the working directory cannot be held: " .. tostring(e))
      end vp.chdir(st.cwd)
    end
    local rok, kind, impl, there, isdir, execok, oneword = pcall(function()
      local kind, impl = R.resolve(S, cmd, true)
      local there, isdir, execok = vp.stat(cmd), nil, true
      if kind == "external" then local s = vp.stat(impl) isdir = s and s.type == "d" execok = vp.access(impl, "x") end
      -- run { $line }: is its first word a command here?
      local first = not kind and not there and cmd:find("%s") and cmd:match("^%s*(%S+)")
      return kind, impl, there, isdir, execok, first and R.resolve(S, first, true) end)
    if old then local back = vp.fchdir(old) vp.close(old) if not back then S.vars.PATH = pp error("cannot return to the working directory", 0) end end
    if not rok then S.vars.PATH = pp error(kind, 0) end
    S.vars.PATH = pp
    local function no(msg, code) raise{why = "launch", name = st.name, msg = msg, status = code} end
    if oneword then   -- run { $line }: a value is one word (a missing path with a blank stays "No such file")
      raise{why = "launch", name = "'" .. cmd
          .. "'", msg = "not a command: a value is one word, all of its text; give the words as a list (run { $words }), or a command line to sh: run { sh -c $line }", status = 127}
    elseif not kind then
      -- a name no command has (%s after --format=%h|%s): most likely it followed a '|' meant as text (blind test 198)
      local cut = cmd:find("^[^%w_./~%[]") and " (a '|', ';' or '&' in a word ends the command: quote the word that holds it, as 'a|b')" or ""
      no(cmd:find("/", 1, true) and not there and "No such file" or "not found" .. cut, 127)
    elseif kind == "special" or (kind == "builtin" and not BUILTIN[cmd]) then
      -- (a value or a pattern in the command word: the compiler's E19 sees only literal names)
      no("is a sh builtin, not a program, so run { } cannot start it; for sh's own commands write a sh { } block", 127)
    elseif isdir then no("is a directory", 126)
    elseif not execok then no("Permission denied", 126) end
  end
  return o end

-- body of a stage strand
M.STAGE = R.worker("local S,a=... return R.need('sh').stage(S,a)", {"sh", "tbopts"})
function M.stage(S, a)
  vp.plain(true) -- (one command, no trap: a make recipe's shell runs in such a stage)
  if a.cwd then local ok, e = vp.chdir(a.cwd) if not ok then S.st = 1 return {lfail = "cwd: " .. a.cwd .. ": " .. tostring(e), code = 1} end
    S.cwd = vp.getcwd() S.vars.PWD = {v = S.cwd, x = true} end
  for _, r in ipairs(a.rd) do local ok, e = R.redir1(S, r) if not ok then S.st = 1 return {redir = e} end end
  for _, n in ipairs(a.unset) do S.vars[n] = nil end
  S.lsh = {} S.arg0 = a.name
  if #R.hooks > 0 then a.argv.ins = a.ins end
  -- (a sh { } block: the script's $PPID, taken before the stage's environment is laid over it)
  S.shblock = a.block and {ppid = S.vars.PPID and S.vars.PPID.v} or nil
  S.tail = true                                 -- the stage keeps no pipe end open for an external command
  S.wsig = nil
  local ok, st = pcall(R.exec, S, a.argv, a.env, true)
  if not ok then local pid = S.lsh.pid          -- cancelled: the command got TERM; stay until it is gone, at most the grace time
    -- after a hangup it got HUP: one that ignores it lives on, R.reap; one that does something else has TERM too
    if R.hungup then
      local own = pid or S.lsh.util
      if not own then   -- (a shell of ours that ends of it too: its EXIT trap may run)
        local stop = vp.now() + GRACE - 0.3
        while vp.kids(1) > 0 and vp.now() < stop do vp.pending() vp.sleep(0.001) end
        error(st, 0)
      end
      if R.need("exitjobs").ignoreshup(own) then   -- (the launcher is told which: the script may still kill it, J:kill)
        S.st = 129 vp.died(1)
        return {sig = 1, ext = true, left = own}
      end
      pid = own
      vp.killkid(pid, 15)
    end
    if pid then local stop = vp.now() + GRACE - 0.3
      while vp.killkid(pid, 0) do vp.wait(pid, true) if vp.now() > stop then vp.killkid(pid, KILL) break end vp.pending() vp.sleep(0.01) end
    -- the cancellation hook may throw between the launch and S.lsh.pid: what the stage started is waited for all the
    -- same, so the script never ends before its command is reaped
    elseif vp.kids() > 0 then
      -- (a stage that is a process had the signal alone: a strand's reaches what it started, too)
      if vp.nounshare() and type(st) == "table" and st.k == "sig" then vp.cancelkids(st.n) end
      local stop, killed = vp.now() + GRACE - 0.3, false
      while vp.kids() > 0 do
        if vp.now() > stop then if killed then break end vp.cancelkids(KILL) killed, stop = true, vp.now() + 0.3 end
        vp.pending() vp.sleep(0.01) end end
    if type(st) == "table" and st.k == "exit" and not pid then S.st = st.n return {sig = st.n == 141 and 13 or nil} end -- our utilities end so on a closed pipe
    -- no memory to launch the command (its environment, its record) before it ran: the command's failed launch,
    -- reported at wait (spec/16 S6). S.lsh.ran, not the reservation: a stage run as a process holds none here
    if type(st) == "string" and st:find("not enough memory", 1, true) and not pid then local why = vp.memwhy() or "not enough memory"
      vp.unreserve() if not S.lsh.ran then S.st = 126 return {lfail = "cannot create strand: " .. why, code = 126} end end
    error(st, 0) end
  local sig = S.wsig and st == 128 + S.wsig and S.wsig or nil
  S.st = st local l = S.lsh S.lsh = nil
  if l and l.fail then return {lfail = l.fail, code = st} end
  return {sig = sig, ext = l and l.pid ~= nil}
end

local function reapall(ids, sig) return R.reap(ids, sig, GRACE) end
-- the commands that the stages of these jobs left after a hangup (M.stage): TERM, and KILL after the grace time
local function endleft(jobs, got)
  local pids = {}
  for _, j in ipairs(jobs) do
    for i, id in ipairs(j.P.ids) do
      local r = j.P.res and j.P.res[i] or got[id]
      if r and type(r[2]) == "table" and r[2].left then pids[#pids + 1] = r[2].left end
    end
  end
  -- (one that has ended meanwhile is gone, and its number may be another program's: vp.killkid)
  for _, pid in ipairs(pids) do vp.killkid(pid, 15, true) end
  local stop = vp.now() + GRACE
  for _, pid in ipairs(pids) do
    while vp.killkid(pid, 0, true) do
      if vp.now() > stop then vp.killkid(pid, KILL, true) break end
      vp.sleep(0.01)
    end
  end
end

-- whether what ends a command now is the script's own clean-up (a time limit or a cancellation in its finally and
-- onExit blocks), as its kill() is: it ends one that ignores HUP too. Else, after a hangup, it is the hangup, which
-- leaves such a one. E: the error that ends the wait for it
local function asked(e)
  if type(e) == "table" and e.k == "sig" then return false end
  return type(e) == "string" or M.cleanstate.n > 0
end
M.asked = asked
-- ends the commands of the stages IDS of a running command (P0, as launch gives it)
local function endstages(P0, ids, own)
  local got = reapall(ids, own and 15 or nil)
  if own then endleft({{P = P0}}, got) end
end

local function closeall(t) for _, f in pairs(t) do vp.close(f) end end
-- starts all stages; opt: out, err (capture), job. Returns {ids, stages, out=fd, err=fd, w=fd}
local function launch(self, opt)
  local S, st = R.cur, prepare(self)
  local c, m = ctx(), self.m
  if io.stdout then io.stdout:flush() end
  local P0 = {ids = {}, stages = st, cmd = self, started = vp.now()}
  local fds = {}                                -- open in the parent until handed over
  local function pipe() local r, w = vp.pipe() if not r then error("pipe: " .. tostring(w), 0) end return r, w end
  local soft = R.softstrand R.softstrand = true
  local fi = 1
  local ok, e = pcall(function()
    local first
    local hasin = false for _, r in ipairs(st[1].rd) do if r[1] == 0 and (r[2] == "<" or r[2] == "<&") then hasin = true end end
    if m.input ~= nil then
      if opt.job or opt.fib then table.insert(st[1].rd, 1, {0, "<<", m.input})
      else local r, w = pipe() vp.nonblock(w) fds.r, P0.w = r, w P0.wbuf = m.input first = r end
    elseif hasin then
    -- a command in an async task reads /dev/null (spec/16 §8.2, as sh gives & jobs); a job's standard input is closed
    elseif opt.fib then first = assert(vp.open("/dev/null", "r")) fds.r = first
      P0.note = "a command in an async task reads /dev/null as its standard input: to give it input, use .input(text)"
    elseif opt.job then first = assert(vp.open("/dev/null", "w")) fds.r = first
      P0.note = (opt.out and "a streamed command" or "a job") .. "'s standard input is closed: if it reads one, give it .input(text)" end
    local ew
    if opt.err then P0.err, ew = pipe() fds.ew = ew end
    if opt.job and m.capture then P0.spool = {} local sp = P0.spool   -- two unlinked files: write ends for the stages, read ends kept
      -- the process's TMPDIR: the script cannot steer it; each file is 0600 and has no name (O_TMPFILE), so no other
      -- process can fill it, and the read end is its own descriptor of it
      local dir = os.getenv("TMPDIR") or "/tmp"
      for _, k in ipairs{"o", "e"} do
        local w, rd = R.tmpfds(dir) local er if not w then er = rd end
        if not w then bad(".capture() needs a temporary file in " .. dir .. " (TMPDIR): " .. tostring(er)) end
        sp[k .. "w"], sp[k .. "r"] = w, rd end end
    local prev = first
    for i = 1, #st do
      local f = {} if prev then f[0] = prev end
      local r, w
      if i < #st then r, w = pipe() fds.nr, fds.w = r, w f[1] = w
      elseif opt.out then P0.out, w = pipe() fds.w = w f[1] = w
      elseif P0.spool then f[1] = P0.spool.ow end
      if ew then f[2] = ew elseif P0.spool then f[2] = P0.spool.ew end
      fi = i
      P0.ids[i] = R.launchfds(S, M.STAGE, f, st[i], nil, true)
      if prev then vp.close(prev) fds.r = nil end
      if w then vp.close(w) fds.w = nil end
      prev = r fds.r, fds.nr = r, nil
    end
    if ew then vp.close(ew) fds.ew = nil end
    if P0.spool then vp.close(P0.spool.ow) vp.close(P0.spool.ew) P0.spool.ow, P0.spool.ew = nil, nil end
  end)
  R.softstrand = soft
  if not ok then closeall(fds) if P0.spool then for _, fd in pairs(P0.spool) do vp.close(fd) end P0.spool = nil end
    for _, k in ipairs{"out", "err", "w"} do if P0[k] then vp.close(P0[k]) P0[k] = nil end end reapall(P0.ids)
    -- no strand (threads or memory used up): a command failure at the script's line, which a catch takes
    if type(e) == "table" and e.k == "nostrand" then
      raise{why = "launch", name = st[fi].name, status = 126, msg = tostring(e.msg) .. (opt.fib and not tostring(e.msg):find("refused", 1, true)
          and "; too many commands at once: give the tasks a lower limit, mapAsync(limit = n) or scope(limit = n)" or "")}
    end
    error(e, 0) end
  return P0 end

-- runs the poll loop until every stage has ended; fills st[i].status etc.
local function finish(P0)
  local S, n = R.cur, #P0.ids
  P0.res = P0.res or {}
  local res, buf, size = P0.res, {out = {}, err = {}}, {out = 0, err = 0}
  local limit = P0.cmd.m.timeout and P0.started + P0.cmd.m.timeout
  local dl = ctx().deadline                       -- onExit blocks share one time budget
  if dl and (not limit or dl < limit) then limit = dl P0.cleanup = true end
  local function shutw() if P0.w then vp.close(P0.w) P0.w = nil end end
  local function left() local t = {} for i = 1, n do if not res[i] then t[#t + 1] = P0.ids[i] end end return t end
  local why
  local fw = FW and FW.active()
  local ok, e = pcall(function()
    local pos = 0
    if P0.w and P0.wbuf == "" then shutw() end
    while P0.out or P0.err or P0.w do
      local ps, k = {}, {}
      for _, x in ipairs{"out", "err", "w"} do if P0[x] then ps[#ps + 1] = {fd = P0[x], w = x == "w"} k[#k + 1] = x end end
      local ms = -1
      if limit then ms = math.max(0, math.ceil((limit - vp.now()) * 1000)) if ms == 0 then why = "timeout" return end end
      if P0.w and not P0.out and not P0.err then ms = limit and math.min(ms, 100) or 100 -- only feeding: notice that everybody ended
        local live = false
        for i = 1, n do
          if not res[i] then
            local s, r, sg = vp.wait(P0.ids[i], true)
            if s then
              res[i] = {s, r, sg}
            else
              live = true
            end
          end
        end
        if not live then shutw() break end end
      local r, pe, no
      if fw then
        r = FW.wait{fds = ps, ms = ms}
      else
        r, pe, no = vp.poll(ps, ms)
        if not r and no ~= 4 then error("poll: " .. tostring(pe), 0) end
      end
      if not r then R.checksig(S) else for j = 1, #ps do if r[j] then local x = k[j]
        if x == "w" then local w = vp.writesome(P0.w, P0.wbuf, pos)
          if not w then vp.pending(13) shutw() else pos = pos + w if pos >= #P0.wbuf then shutw() end end
        else local d = vp.read(P0[x])
          if not d or d == "" then vp.close(P0[x]) P0[x] = nil
          else buf[x][#buf[x] + 1] = d size[x] = size[x] + #d if size[x] > P.capture_max then why = "limit" return end end
        end end end end
    end
    for i = 1, n do while not res[i] do
      if fw then local s, r, sg = vp.wait(P0.ids[i], true)
        if s then res[i] = {s, r, sg} elseif r ~= -2 and r ~= -3 then res[i] = {127} elseif limit and vp.now() >= limit then why = "timeout" return
        else FW.wait{jobs = {P0.ids[i]}, ms = limit and math.max(1, math.ceil((limit - vp.now()) * 1000)) or nil, keep = P0.nokill} end
      elseif limit then local s, r, sg = vp.wait(P0.ids[i], true)
        if s then
          res[i] = {s, r, sg}
        elseif r ~= -2 and r ~= -3 then
          res[i] = {127}
        elseif vp.now() >= limit then
          why = "timeout"
          return
        else
          R.checksig(S) vp.sleep(0.005)
        end
      else local s, r = R.waitfor(S, P0.ids[i]) res[i] = {s, r, S.wsig} end end end
  end)
  for _, x in ipairs{"out", "err", "w"} do if P0[x] then vp.close(P0[x]) P0[x] = nil end end
  local early                                   -- a stage that never ran is the cause, not the timeout
  if why then for i = 1, n do if not res[i] then local s, r = vp.wait(P0.ids[i], true) if s then res[i] = {s, r} end end
    local r = res[i] and res[i][2] if type(r) == "table" and (r.lfail or r.redir) then early = {i, res[i][1], r} end end end
  -- j.wait() cancelled or interrupted (P0.nokill) leaves the job to its owner
  if why or not ok and not (P0.nokill and ctlc(e)) then endstages(P0, left(), why or asked(e)) end
  if not ok then error(e, 0) end
  local o = {stdout = P0.hasout and table.concat(buf.out) or nil, stderr = P0.haserr and table.concat(buf.err) or nil}
  if early then
    raise{why = early[3].lfail and "launch" or "redirect", name = P0.stages[early[1]].name, stage = early[1], status = early[2],
        msg = early[3].lfail or early[3].redir}
  end
  if why then raise{why = why, name = P0.stages[n].name, status = why == "timeout" and 124 or 1, stdout = o.stdout, stderr = o.stderr,
    msg = why == "timeout" and (P0.cleanup and budgetmsg or "timed out after " .. (P0.cmd.m.tblock or P0.cmd.m.timeout) .. " s"
        .. (P0.cmd.m.tblock and ", the block's budget" or "")) or "the output is larger than " .. P.capture_max
        .. " bytes; read it as it comes: for (line in run { … })"}
  end
  local list = {}
  for i = 1, n do local s, r = res[i][1], res[i][2] r = type(r) == "table" and r or {}
    local sig = r.sig or res[i][3]
    list[i] = {name = P0.stages[i].name, status = s, signal = sig, ext = r.ext,
      lfail = r.lfail or r.__xerr, redir = r.redir} end -- (__xerr: how the stage ended could not be passed to us)
  o.stages = list
  -- what no verb can accept
  for i = n, 1, -1 do local x = list[i]
    if x.lfail then raise{why = "launch", name = x.name, stage = i, status = x.status, msg = x.lfail, stages = list, stdout = o.stdout, stderr = o.stderr} end
    if x.redir then raise{why = "redirect", name = x.name, stage = i, status = 1, msg = x.redir, stages = list, stdout = o.stdout, stderr = o.stderr} end end
  return o end

local function allowed(self, i, code)
  local m = self.m
  if m.ignore or (m.codes and m.codes[code]) then return true end
  local key = self.stages[i].key local a = m.allow and key and m.allow[key] return a and a[code] or false end
-- index of the rightmost stage that is not fine, or nil. lastfine: the caller judges the last stage
local function failure(self, list, lastfine)
  local n, fine, bad = #list, {}, nil
  for i = n, 1, -1 do local x = list[i]
    fine[i] = (i == n and lastfine) or x.status == 0 or (not x.signal and allowed(self, i, x.status)) or (i < n and x.signal == 13 and fine[i + 1])
    if not fine[i] and not bad then bad = i end end
  return bad end
local GREPS = {grep = true, egrep = true, fgrep = true, zgrep = true}
-- own: the command wrote to the script's own standard output. When its last stage died of SIGPIPE the reader has gone
-- (dialectsh f.dsh | head): the script ends by SIGPIPE itself with no message, as bash and a println there do;
-- finally and onExit run. Only when the last command wrote to the script's
-- own stdout and that is a pipe or a socket (no path): a captured command, one whose stdout the block redirects, or
-- a SIGPIPE from elsewhere (a socket the command opened) is reported
local function ownpipe(st)
  for _, r in ipairs(st and st.rd or {}) do if r[1] == 1 then return false end end
  return not vp.realpath("/proc/self/fd/1") end
local function fail(P0, o, i, own)
  local x = o.stages[i]
  if own and x.signal == 13 and i == #o.stages and ownpipe(P0.stages[i]) then R.throw("sig", 13) end
  raise{why = x.signal and "signal" or "exit", name = x.name, stage = i, status = x.status, signal = x.signal, stages = o.stages, stdout = o.stdout,
      stderr = o.stderr, note = P0.note,
    msg = x.signal and "killed by signal " .. x.signal or "exit status " .. x.status .. (x.status == 1 and GREPS[x.name] and " (" .. x.name
        .. " found no line: .ok() tests for one, .allow([" .. x.name .. ": 1]) takes none as success)" or "")}
  end
-- bash's rule for Ctrl-C: the script is cancelled when a command died from it, not when the command handled it. Only
-- for the group's INT (a terminal's, timeout's: vp.inttime's class): one sent to the script's process alone is raised
-- by __onsignal as TERM is, and finish ends the command (spec/10)
local function foreground(P0)
  local S = R.cur
  if S.traps[2] == "" then return finish(P0) end
  S.lshfg, S.lshint = P0.ids, nil vp.trapmask(2, true, false)
  local ok, o = pcall(finish, P0)
  S.lshfg = {} local okc, ec = pcall(R.checksig, S) -- a signal that came with the end of the command
  local int = S.lshint
  -- the terminal's INT held until every foreground child is done (a started job too): a stage died of it, so it is taken now
  if not int and ok then for _, x in ipairs(o.stages) do if x.signal == 2 and vp.takeheld(2) then int = true break end end end
  S.lshfg, S.lshint = nil, nil vp.trapmask(2, false, false)
  if not okc then error(ec, 0) end
  if int and ok then local handled = false -- only a program of its own can handle it
    for _, x in ipairs(o.stages) do if x.signal == 2 then R.throw("sig", 2) elseif x.ext then handled = true end end
    if not handled then R.throw("sig", 2) end end
  if int and not ok and not control(o) then R.throw("sig", 2) end
  if not ok then error(o, 0) end
  return o end
local function execute(self, opt)
  if self.m.capture then bad(".capture() goes with .start(): val j = run { … }.capture().start(), then j.text()") end
  -- in a fiber: stdin is /dev/null, and Ctrl-C is the script's (it cancels every fiber), not the command's
  if FW and FW.infiber() then opt.fib = true local P0 = launch(self, opt) P0.hasout, P0.haserr = opt.out, opt.err
    local o = finish(P0)
    -- a Ctrl-C from a terminal reaches the commands and the script at once: when a stage died of a signal the script
    -- was sent too, the script's signal comes first, so no task is told that its command failed
    -- The script's own may be a moment behind the command's death: when the script was sent INT while the command ran
    -- (or the command died of TERM, whose sending is not recorded), wait for it, at most 0.2 s
    for _, x in ipairs(o.stages) do if x.signal == 2 or x.signal == 15 then
      local t1 = vp.now() + ((x.signal == 15 or vp.inttime() >= P0.started) and 0.2 or 0)
      while true do R.checksig(R.cur) if vp.now() >= t1 then break end vp.sleep(0.002) end
      break end end
    return P0, o end
  local P0 = launch(self, opt) P0.hasout, P0.haserr = opt.out, opt.err return P0, foreground(P0) end

function C:run() local P0, o = execute(self, {}) local b = failure(self, o.stages) if b then fail(P0, o, b, true) end end
local function captured(self) local P0, o = execute(self, {out = true}) local b = failure(self, o.stages) if b then fail(P0, o, b) end return o.stdout end
-- the trailing line ends go, CRLF ones too (a Windows file read with cat), as bash's $( ) drops the newlines
local function trimnl(t)
  local n = #t
  while true do
    if t:byte(n) == 10 then
      n = n - 1
      if t:byte(n) == 13 then
        n = n - 1
      end
    else
      break
    end
  end
  return t:sub(1, n)
end
P.trimnl = trimnl
function C:text() return trimnl(captured(self)) end
local function splitter(s, sep, crlf)              -- crlf: the default separator, where a CRLF ends a line too (Kotlin's lines())
  local p, n = 1, #s
  return function() if p > n then return nil end
    local a, b = s:find(sep, p, true) local l if a then l = s:sub(p, a - 1) p = b + 1 else l = s:sub(p) p = n + 1 end
    if crlf and a and l:byte(-1) == 13 then l = l:sub(1, -2) end return l end end   -- a CR before LF; a lone one stays
local function checksep(sep)
  if sep == nil then
    return "\n"
  end
  if type(sep) ~= "string" or sep == "" then
    bad("the separator must be a non-empty string")
  end
  return sep
end
function C:lines(sep) local crlf = sep == nil sep = checksep(sep) return splitter(captured(self), sep, crlf) end
-- a pipeline answers as bash's pipefail does: the rightmost failed stage's status (make | tee log), not only
-- the last one's; a signal (other than an upstream SIGPIPE) raises
-- a stage a signal ended, in any place (an upstream SIGPIPE is the reader having stopped): .ok() and .status() raise for
-- it, even when a stage after it failed with a status
local function signalled(list) for i, x in ipairs(list) do if x.signal and (x.signal ~= 13 or i == #list) then return i end end end
function C:status()
  local P0, o = execute(self, {}) local k = signalled(o.stages) if k then fail(P0, o, k, true) end local b = failure(self, o.stages)
  if b then local x = o.stages[b] if x.signal then fail(P0, o, b, true) end return x.status end
  return o.stages[#o.stages].status end
-- sh's meaning: true for status 0, false for any other exit status (curl 6, ssh 255,
-- systemctl 3), in any stage; a signal raises, and so does a status above 1 of the commands that use it for trouble, not
-- for "no" (grep's 2 is a missing file, test's 2 a bad expression): there "no" would be a guess
local TROUBLE = {grep = true, egrep = true, fgrep = true, zgrep = true, test = true, ["["] = true, diff = true, cmp = true}
function C:ok()
  local P0, o = execute(self, {}) local k = signalled(o.stages) if k then fail(P0, o, k, true) end local b = failure(self, o.stages)
  if b then local x = o.stages[b]
    -- a "no" at the right does not hide trouble to its left (grep "[" | grep x): the first such stage raises
    if not x.signal and (x.status == 1 or not TROUBLE[x.name]) then local t = nil
      for i = 1, #o.stages do
        local y = o.stages[i]
        if not y.signal and y.status > 1 and TROUBLE[y.name] and not allowed(self, i, y.status) then
          t = i
          break
        end
      end
      if not t then return false end b, x = t, o.stages[t] end
    if not x.signal then
      P0.note = (P0.note and P0.note .. "\n" or "") .. "for " .. x.name
          .. " a status above 1 is trouble, not 'no', so .ok() raises; for any failure as false write .status() == 0, or take the status as an answer: .allow([" .. x.name .. ": " .. x.status .. "])"
    end
    fail(P0, o, b) end
  return o.stages[#o.stages].status == 0 end
-- the last stage's status and signal, and its stdout when out is true; nothing raises for them (a runtime that reports
-- failures in its own words: lib/rt/just.lua)
function C:outcome(out) local _, o = execute(self, {out = out}) local x = o.stages[#o.stages] return x.status, x.signal, o.stdout end
function C:result()
  local _, o = execute(self, {out = true, err = true}) local x = o.stages[#o.stages]
  local b = failure(self, o.stages)               -- failed: the stage run() would raise for (dsh reports its status)
  for _, s in ipairs(o.stages) do s.lfail, s.redir, s.ext = nil, nil, nil end
  return {stdout = o.stdout, stderr = o.stderr, status = x.status, signal = x.signal, stages = o.stages, failed = b} end

-- jobs ------------------------------------------------------------------------------
local J = {} J.__index = J
local unspool, latedetached
J.__gc = function(j) if unspool then unspool(j.P) end end   -- a captured job nobody holds any more: its files close (the prompt keeps jobs across lines)
function C:start()
  local c = ctx() latedetached(c) local P0 = launch(self, {job = true})
  local j = setmetatable({P = P0, where = where(), c = c}, J) c.jobs[#c.jobs + 1] = j
  if FW and FW.infiber() then FW.own(function() if not j.detached then j:kill(not asked()) end end) end
  if P0.spool then c.caps = c.caps or setmetatable({}, {__mode = "k"}) c.caps[j] = true end return j end
local function forget(j) local l = j.c.jobs for i = #l, 1, -1 do if l[i] == j then table.remove(l, i) end end end
local checked                                   -- a captured job's answer (below)
-- j.wait() in several tasks: one waits, the others wait for its answer; a waiter cancelled (or a signal) leaves the job
-- running (it belongs to whoever started it), so a later wait still works. A failure is raised once to each wait that
-- was waiting when the job ended; a wait after that returns (the failure was reported), as for a job that succeeded
function J:wait()
  if self.P.cmd.m.capture then checked(self, "wait") return end   -- a captured job: its output stays for text()
  if self.detached then return end
  if self.waiting then
    if FW and FW.active() then FW.wait{test = function() return not self.waiting end, what = "a j.wait() of a job another task waits for"} end
    if self.done and self.werr then error(self.werr, 0) end
    return self:wait() end
  if self.done then return end
  self.waiting = true self.P.nokill = true
  local ok, o = pcall(finish, self.P)
  self.waiting = false
  if not ok and ctlc(o) then error(o, 0) end
  self.done = true forget(self)
  if not ok then self.werr = o error(o, 0) end
  local b = failure(self.P.cmd, o.stages) if b then local _, e = pcall(fail, self.P, o, b, true) self.werr = e error(e, 0) end end
unspool = function(P0) if P0.spool then for _, fd in pairs(P0.spool) do vp.close(fd) end P0.spool = nil end end
-- a captured job keeps what it wrote and how it ended: kill(), then text() raises for the signal, result() answers
-- ends the jobs of LIST together: each gets one TERM, all share the time until KILL. ENDING: not by the script's own
-- kill() but as what started them ends; after a hangup a command that ignores HUP is left then (R.reap, M.stage)
local function endjobs(list, ending)
  local ids, live = {}, {}
  for _, j in ipairs(list) do
    if not j.done and not j.detached then
      j.done = true
      forget(j)
      live[#live + 1] = j
      table.move(j.P.ids, 1, #j.P.ids, #ids + 1, ids)
    end
  end
  local got = reapall(ids, not ending and 15 or nil)
  if not ending then endleft(live, got) end
  -- (into the table a waiter's finish looks at: it answers with how the stages ended)
  for _, j in ipairs(live) do
    if j.P.spool then
      local res = j.P.res or {}
      for i, id in ipairs(j.P.ids) do res[i] = res[i] or got and got[id] or {1} end
      j.P.res = res
    end
  end
end
-- (LIST: all of the script's or the prompt's when there is none)
function M.endjobs(list) endjobs(list or {table.unpack(ctx().jobs)}, true) end
function J:kill(ending) endjobs({self}, ending) end
-- a detached job nobody waits for: a stage that could not launch its command after start() (no memory for its
-- environment) says so on stderr, and the script's status stays as it is (spec/16 §1). Looked at without waiting, at
-- detach(), at every start() and at the script's end; a job whose stages have all ended is dropped from the list
latedetached = function(c)
  local l = c.detached if not l then return end
  for k = #l, 1, -1 do local j, all = l[k], true local P0 = j.P P0.res = P0.res or {}
    for i, id in ipairs(P0.ids) do if not P0.res[i] then local s, r, sg = vp.wait(id, true)
      if s then P0.res[i] = {s, r, sg}
        if type(r) == "table" and r.lfail then vp.write(2, (j.where or "dsh") .. ": " .. tostring(P0.stages[i].name) .. ": " .. tostring(r.lfail) .. "\n") end
      else all = false end end end
    if all then table.remove(l, k) end end end
function J:detach() if self.P.cmd.m.capture then bad("a captured job cannot be detached: its output is read by text(), lines() or result()") end
  if self.P.cmd.m.timeout then
    bad("a job with .timeout cannot be detached: nobody would end it; put the timeout command in the block: run { timeout 3 cmd }.start().detach()")
  end
  if self.detached then return end self.detached = true forget(self)
  local c = self.c c.detached = c.detached or {} c.detached[#c.detached + 1] = self latedetached(c) end
-- a captured job: waits once (an error there closes the files and comes back on every later call), then reads stderr;
-- stdout only when it is asked for (wait() and the script's end leave it unread, so an unread job meets no limit)
local function slurp(j, k)
  local t, size, fd = {}, 0, j.P.spool[k .. "r"]
  while true do local d = vp.read(fd, 65536) if not d or d == "" then break end size = size + #d
    if size > P.capture_max then return nil end t[#t + 1] = d end
  vp.close(fd) j.P.spool[k .. "r"] = nil return table.concat(t) end
local function spooled(j, what, out)
  if j.err then error(j.err, 0) end
  if not j.P.cmd.m.capture then bad("." .. what .. "() on a job needs .capture() before .start(): val j = run { … }.capture().start()") end
  local function over() local ok, e = pcall(raise, {why = "limit", name = j.P.stages[#j.P.stages].name, status = 1,
    msg = "the output is larger than " .. P.capture_max .. " bytes; read it as it comes: for (line in run { … })"}) unspool(j.P) j.err = e error(e, 0) end
  -- one task waits for the job, the others for its answer (as J:wait); a waiter cancelled leaves the job running and
  -- its files open for the next one; the job is done (isDone) only once its stages have ended
  if not j.o and j.swaiting then
    if FW and FW.active() then FW.wait{test = function() return not j.swaiting end, what = "a ." .. what .. "() of a job another task waits for"} end
    return spooled(j, what, out) end
  if not j.o then j.swaiting = true j.P.nokill = true
    local ok, o = pcall(finish, j.P) j.swaiting = false
    if not ok and ctlc(o) and not j.done then error(o, 0) end
    j.done = true forget(j)
    if not ok then unspool(j.P) j.err = o error(o, 0) end
    j.o = o o.stderr = slurp(j, "e") if not o.stderr then over() end end
  if out and j.o.stdout == nil then j.o.stdout = slurp(j, "o") if not j.o.stdout then over() end end
  return j.o end
local function shown(j, quiet)
  if quiet then
    j.errshown = true
  end
  if not j.errshown then
    j.errshown = true
    if j.o.stderr ~= "" then
      vp.write(2, j.o.stderr)
    end
  end
end   -- nothing captured is swallowed
checked = function(j, what, out) local o = spooled(j, what, out) shown(j) local b = failure(j.P.cmd, o.stages) if b then fail(j.P, o, b) end return o end
function J:text() return trimnl(checked(self, "text", true).stdout) end
function J:lines(sep) local crlf = sep == nil sep = checksep(sep) return splitter(checked(self, "lines", true).stdout, sep, crlf) end
function J:result() local o = spooled(self, "result", true) shown(self, true) local x = o.stages[#o.stages]
  local st = {} for i, s in ipairs(o.stages) do st[i] = {name = s.name, status = s.status, signal = s.signal} end
  return {stdout = o.stdout, stderr = o.stderr, status = x.status, signal = x.signal, stages = st, failed = failure(self.P.cmd, o.stages)} end
-- true when every stage has ended (collects them without waiting); the task runner polls its jobs with it (lib/rt/dsh_task.lua)
-- isDone(): the job has ended (or its .timeout ran out: wait() then kills it and raises), without waiting (design note item 7)
function J:isDone()
  if self.detached then bad("isDone() on a detached job: nobody watches it any more") end
  if self.done then return true end
  local lim = self.P.cmd.m.timeout if lim and vp.now() >= self.P.started + lim then return true end
  return self:ended() end
function M.inscript() return ctx().onexit ~= nil end   -- a script runs (not a prompt line): it has a standard input of its own
function J:ended()
  local P0, all = self.P, true P0.res = P0.res or {}
  for i, id in ipairs(P0.ids) do if not P0.res[i] then local s, r, sg = vp.wait(id, true) if s then P0.res[i] = {s, r, sg} else all = false end end end
  return all end
local K = {__close = function(k) k.stop() end} -- what ends a loop over a stream
-- live reading ----------------------------------------------------------------------------
function C:stream(sep)
  local crlf = sep == nil sep = checksep(sep)
  local P0 = launch(self, {job = true, out = true})
  local buf, pos, eof, over = "", 1, false, false
  local limit = self.m.timeout and P0.started + self.m.timeout
  local function stop(own) if over then return end over = true if P0.out then vp.close(P0.out) P0.out = nil end
    local l = {} for i, id in ipairs(P0.ids) do if not (P0.res and P0.res[i]) then l[#l + 1] = id end end
    endstages(P0, l, own or asked()) end
  local function more()
    local ms
    if limit then ms = math.ceil((limit - vp.now()) * 1000)
      if ms <= 0 then
        stop(true) raise{why = "timeout", name = P0.stages[#P0.stages].name, status = 124, msg = "timed out after " .. (self.m.tblock or self.m.timeout)
            .. " s" .. (self.m.tblock and ", the block's budget" or "")}
      end
    end
    -- a wait cancelled (withTimeout, a failed sibling) or interrupted ends the stream: no pipe or child is left
    if FW and FW.active() then local ok, r = pcall(FW.wait, {fds = {{fd = P0.out}}, ms = ms}) if not ok then stop() error(r, 0) end if not r[1] then return end
    elseif limit then local r = vp.poll({{fd = P0.out}}, ms) if not r then R.checksig(R.cur) return elseif not r[1] then return end end
    local d, e = vp.read(P0.out)
    if d == nil then R.checksig(R.cur) if e ~= "Interrupted system call" then eof = true end
    elseif d == "" then eof = true
    else buf = buf:sub(pos) .. d pos = 1
      if #buf > P.capture_max and not buf:find(sep, 1, true) then
        stop(true) raise{why = "limit", name = P0.stages[#P0.stages].name, status = 1, msg = "a line is larger than " .. P.capture_max .. " bytes"}
      end
    end
  end
  local function nextpiece()
    if over then return nil end
    while true do
      local a, b = buf:find(sep, pos, true)
      if a then local l = buf:sub(pos, a - 1) pos = b + 1 if crlf and l:byte(-1) == 13 then l = l:sub(1, -2) end return l end
      if eof then break end
      more() end
    local l = buf:sub(pos) buf, pos = "", 1
    if l ~= "" then return l end
    vp.close(P0.out) P0.out = nil over = true
    local o = foreground(P0)
    local b = failure(self, o.stages) if b then fail(P0, o, b) end end
  return nextpiece, nil, nil, setmetatable({stop = stop}, K) end

-- other functions ---------------------------------------------------------------------
function P.glob(p) p = scalar(p, "glob: the pattern")
  -- as in a command (E14): no ** and no braces, rather than a pattern that matches less quietly
  -- the pattern's own characters: \x and [ … ] are literal (a file named a{x,y}.txt is glob("a\\{x,y}.txt"))
  local plain, i, n = {}, 1, #p
  while i <= n do local c = p:sub(i, i)
    if c == "\\" then plain[#plain + 1] = " " i = i + 2
    elseif c == "[" then local j = p:find("]", i + 2, true) if j then plain[#plain + 1] = " " i = j + 1 else plain[#plain + 1] = c i = i + 1 end
    else plain[#plain + 1] = c i = i + 1 end end
  plain = table.concat(plain)
  if plain:find("**", 1, true) then
    bad("glob: '**' is not supported (a * matches one level); for a tree: run { find dir -name '*.png' }.lines(); a literal * is \\*")
  end
  if plain:find("{[^}]*,[^}]*}") then bad("glob: no brace expansion; join two globs: glob(\"*.png\") + glob(\"*.jpg\"); a literal brace is \\{") end
  -- a policy that declares look (spec/16 §9.1) is asked before the directory is read; any answer but none refuses
  if R.eventmode("look") == "ask" then local d = R.hook(R.cur, {kind = "look", path = p, op = "glob"})
    if d then bad("glob: " .. p .. ": denied by policy" .. (d.why and ": " .. d.why or "")) end end
  return expand(p) end
function P.cd(d) local s = scalar(d, "cd: the directory") local S = R.cur
  local ok, e = vp.chdir(s) if not ok then raise{why = "redirect", name = "cd", status = 1, msg = s .. ": " .. tostring(e)} end
  local old = S.vars.PWD S.vars.OLDPWD = old and {v = old.v, x = true} or S.vars.OLDPWD S.cwd = vp.getcwd() S.vars.PWD = {v = S.cwd, x = true} end
function P.home() local h = M.env.HOME if not h or h == "" then bad("HOME is not set") end return h end
function P.sleep(n) if type(n) ~= "number" or n < 0 then bad("sleep needs seconds (a number, 0 or more)") end
  local e = vp.now() + n repeat local l = e - vp.now() if l > 0 then vp.sleep(l) end R.checksig(R.cur) until vp.now() >= e end
M.env = setmetatable({}, {
  __index = function(_, k) local v = R.cur.vars[k] return v and v.x and v.v ~= nil and tostring(v.v) or nil end,
  __newindex = function(_, k, v)
    if type(k) ~= "string" or not k:find("^[%a_][%w_]*$") then
      bad("env: " .. (type(k) == "string" and "'" .. k .. "'" or tostring(k)) .. " is not a variable name")
    end
    if v == nil then R.cur.vars[k] = nil return end
    v = scalar(v, "env." .. k) R.set(R.cur, k, v) R.cur.vars[k].x = true end,
  __pairs = function() local t = {} for k, v in pairs(R.cur.vars) do if v.x and v.v ~= nil then t[k] = tostring(v.v) end end return next, t end})

-- the environment of a dsh script (lib/rt/dsh.lua builds on it) ---------------------------------
local function out(fd)
  local f = {}
  function f:write(...)
    local t = table.pack(...)
    for i = 1, t.n do
      if type(t[i]) ~= "string" and type(t[i]) ~= "number" then
        error("bad argument #" .. i .. " to 'write'", 2)
      end t[i] = tostring(t[i])
    end
    local ok, e = vp.write(fd, table.concat(t)) if not ok then R.checksig(R.cur) error("write error: " .. tostring(e), 2) end return f end
  function f:flush() return f end function f:setvbuf() return true end function f:close() return nil, "cannot close standard file" end return f end
local function guard(ok, ...) if not ok and control((...)) then error((...), 0) end return ok, ... end
-- E: what the dsh runtime and its block halves (new(d, E, M, S)) take from here; generated code never sees it
function M.environment(S, args)
  local E = {sh = P, env = M.env}
  E.pcall = function(...) return guard(pcall(...)) end   -- lets control (exit, signals) through
  E.io = {stdout = out(1), stderr = out(2)}
  E.os = {getenv = function(n) return M.env[n] end,
    exit = function(n) R.throw("exit", n == nil and 0 or n == true and 0 or n == false and 1 or math.tointeger(n) or 1) end}
  return E end

-- run a compiled file; ends the jobs; returns the exit status
-- onExit { e -> … } (spec/10-dsh.md): blocks run once when the script ends, last registered first,
-- for any reason but SIGKILL. A failing block is reported and the next one runs; a second signal skips the rest; their
-- commands share one budget of EXITBUDGET seconds. The script's status stays what it was.
local SIGNAME = {[1] = "SIGHUP", [2] = "SIGINT", [3] = "SIGQUIT", [15] = "SIGTERM"}
local function runexit(c, hs, ok, er, name)
  local st, sg = 0, nil
  if not ok then st = 1
    if type(er) == "table" then
      if er.k == "exit" then st = er.n or 0 elseif er.k == "sig" then st, sg = 128 + er.n, SIGNAME[er.n] or "SIG" .. er.n
      elseif er.k == "cmd" and er.status and er.status ~= 0 then st = er.status end end end
  c.exiting, c.deadline = true, c.deadline or vp.now() + EXITBUDGET
  for i = #hs, 1, -1 do
    M.cleanstate.n = M.cleanstate.n + 1
    local okh, eh = pcall(hs[i], st, sg)
    M.cleanstate.n = math.max(0, M.cleanstate.n - 1)
    if not okh then
      if control(eh) then break end               -- a second signal: the rest is skipped
      eh = R.need("dsh").luaerr(eh, name) local okm, text = pcall(tostring, eh) vp.write(2, "onExit: " .. (okm and text or "error") .. "\n") end
  end
  c.exiting, c.deadline = nil, nil
end
-- call traces (spec/10-dsh.md "Call traces") ------------------------------------
-- A trace is {e = the error, fr = frames}, innermost first: {line, line defined, parameters ("v": a lambda's vararg),
-- function id, top level, the first parameter's name}, {gap = true} where calls are left out, or {sep = line, never =
-- bool} after the frames of an async task the error came through (where it started; never awaited). M.capture
-- reads this state's frames (from dshcore's traced)
-- the levels read at the inner and at the outer end of a deep stack; of each stack after the first; the most rows
local TRIN, TROUT, TSIN, TSOUT, TRMAX = 100, 40, 20, 10, 240
-- capture(e, flags, [thread, line]...): the stacks of the tasks e came through (a thread that failed in its own code, or
-- false, or the frames a task kept, flag 4), each with the line where the task started, then this one (flags: 1 without
-- its top level, 2 not at all, 4 give the frames back)
function M.capture(e, fl, ...)
  local c = ctxs[R.cur] if not c or not c.chunk then return end
  local chunk, gi, gl = c.chunk, debug.getinfo, debug.getlocal
  local fr, ids, nid = {}, {}, 0
  local function row(r) if #fr < TRMAX then fr[#fr + 1] = r end end
  -- the levels of co (or of this thread, counted from stack's caller) from l0 to the last
  local function stack(co, l0, nin, nout, notop)
    -- d: how many calls deeper than stack's own body the caller of info is (first is called from walk)
    local function info(l, w, d) if co then return gi(co, l, w) end return gi(l + 2 + d, w) end
    local function first(l) if co then return gl(co, l, 1) end return gl(l + 3, 1) end
    local lo, hi = l0, l0 + 1 while info(hi, "l", 0) do lo = hi hi = hi * 2 end
    while lo < hi do local m = (lo + hi) // 2 if info(m, "l", 0) then lo = m + 1 else hi = m end end
    local n = hi - 1
    local function walk(a, b) for l = a, b do local i = info(l, "Slfu", 1)
        if i and i.source == chunk and i.currentline > 0 and not (notop and i.what == "main") then
          local id = ids[i.func] if not id then nid = nid + 1 id = nid ids[i.func] = id end
          local v = i.isvararg and i.nparams == 0
          row{i.currentline, i.linedefined, v and "v" or i.nparams, id, i.what == "main", i.nparams > 0 and first(l) or nil} end end end
    if n - l0 + 1 <= nin + nout then walk(l0, n) else walk(l0, l0 + nin - 1) row{gap = true} walk(n - nout + 1, n) end end
  fl = fl or 0
  local k, a = select("#", ...), {...}
  for i = 1, k - 1, 2 do local co = a[i]
    if type(co) == "thread" then stack(co, 0, i > 1 and TSIN or TRIN, i > 1 and TSOUT or TROUT)
    -- the frames a task kept of its own code (flag 4 below): its ids stay apart from the new ones
    elseif type(co) == "table" then for _, r in ipairs(co) do row(r) end nid = nid + #co end
    -- a line below 0: the task's failure ended the task that started it, which never awaited it
    local ln = math.type(a[i + 1]) == "integer" and a[i + 1] or 0
    row{sep = ln < 0 and -ln or ln, never = ln < 0 or fl & 2 ~= 0 and i + 2 > k - 1} end
  if fl & 2 == 0 then stack(nil, 1, k > 1 and TSIN or TRIN, k > 1 and TSOUT or TROUT, fl & 1 ~= 0) end
  c.trace = {e = e, fr = fr}
  -- flag 4: the trace is a task's part, kept with the task (dshcore M.traced)
  if fl & 4 ~= 0 then return fr end end
-- the trace of er, the error that ended the script, as lines after its message; nil when it has no function in it.
-- The names come from the compiler's map on the code's last line (lib/fe_dsh.lua fnmark): "line.parameters.first.name"
local function tracelines(c, er, code, name)
  local t = c.trace c.trace = nil
  local off = os.getenv("DSH_NOTRACE")
  if not t or not rawequal(t.e, er) or (off and off ~= "" and off ~= "0") then return end
  local fns = {}
  local m = code:match(".*%-%-dsh:fns:([%w_.,]*)")
  if m then for k, first, nm in m:gmatch("(%d+%.%w+%.)([%w_]*)%.([%w_]*)") do fns[k .. first] = nm end end
  local out, named, pend, pkey, pfid = {}, false, nil, nil, nil
  for _, f in ipairs(t.fr) do
    if f.gap then out[#out + 1] = "  ..." pend, pkey = nil, nil
  elseif f.sep then
    out[#out + 1] = "  in the task started at " .. name .. ":" .. f.sep .. (f.never and ", never awaited" or ", awaited at:") pend, pkey = nil, nil
    elseif f[5] then out[#out + 1] = "  at " .. name .. ":" .. (pend or f[1]) pend, pkey = nil, nil
    else local key = f[2] .. "." .. f[3] .. "." .. (f[3] ~= "v" and f[6] or "") local nm = fns[key]
      -- a frame of the compiler's own (an if or when as a value, a try body): its line is the more exact one
      if nm == nil then pend = pend or f[1]
      -- another function with the same key, not a call of the same one: the compiler's own, in that function (never
      -- one that takes ..., a lambda that uses it)
      elseif key == pkey and f[4] ~= pfid and f[3] ~= "v" then pfid = f[4]
      else out[#out + 1] = "  at " .. (nm == "" and "lambda" or nm) .. " (" .. name .. ":" .. (pend or f[1]) .. ")"
        named, pend, pkey, pfid = true, nil, key, f[4] end end end
  if not named then return end
  -- recursion: a line said again is counted
  local o, last, n = {}, nil, 0
  local function flush() if n > 0 then o[#o + 1] = "  (" .. n .. " more of the line above)" n = 0 end end
  for _, l in ipairs(out) do if l == last then n = n + 1 else flush() o[#o + 1] = l last = l end end
  flush()
  return table.concat(o, "\n") end
-- register a block (dsh.lua's d.onExit): false outside a script (the prompt); an error once the script is ending
function M.onexit(f) local c = ctx() if c.exiting then return nil end if not c.onexit then return false end c.onexit[#c.onexit + 1] = f return true end
function M.ending() return ctx().exiting end
-- exit() or a signal unwinds the main body: its finally blocks and then the onExit blocks share one budget of
-- EXITBUDGET seconds, counted from here
-- The budget bounds commands (finish) and, through a count hook, a finally block's own code: past it the block fails
-- (M.cleanuphook: on while a block runs); the hook also takes signals as the strand's own hook does, so a second one ends it
function M.unwinding() local c = ctx()
  if not c.onexit or c.deadline then return end
  local dl = vp.now() + EXITBUDGET c.deadline = dl
  debug.sethook(function()
    local m = vp.mask(0) vp.mask(m)
    if m == 0 then R.checksig(R.cur) end
    if M.cleanstate.n > 0 and vp.now() > dl then M.cleanstate.n = 0 error(budgetmsg, 0) end end, "", 1000) end
-- how many cleanup blocks run now (dshcore's finctl, runexit); the hook fails the innermost once the budget is spent
M.cleanstate = {n = 0}
-- a script's last work (dsh.lua: its owned objects), after its tasks and onExit blocks, on every way it ends: false at
-- the prompt, which has no end
function M.atend(f) local c = ctx() if not c.atend then return false end c.atend[#c.atend + 1] = f return true end
-- run when the script's body has ended, before its jobs are waited for and its onExit blocks run: f(ok, err)
function M.bodyend(f) local c = ctx() if not c.atend then return false end c.bodyend = c.bodyend or {} c.bodyend[#c.bodyend + 1] = f return true end
-- run them, last first, each under pcall: -> the first error
local function drainend(c, prev) local l = c.atend c.atend = prev local first
  if l then for i = #l, 1, -1 do local ok, e = pcall(l[i]) if not ok and first == nil then first = e end end end
  return first end
-- Lua's refusal to load the generated code (its limits) in dsh words; R.check (--check) says it too
function M.loaderr(e)
  if e:find("too many local variables", 1, true) then
    return (e:match("^(.-:%d+: )") or "") .. "too many names in one function (more than 200); split it into smaller functions"
  end
  if e:find("registers", 1, true) then
    return (e:match("^(.-:%d+: )") or "") .. "this expression is too large with the names around it; move part of it into a val or a function"
  end
  return e end
-- the signals that the reference programs take although they were ignored as they started
local TAKEN = {ninja = {[1] = true, [2] = true, [15] = true}, just = {[1] = true, [2] = true, [3] = true, [15] = true}}
function M.main(S, code, name, args, envname)
  local c = ctx() c.chunk = "@" .. name R.dirty = true
  local f, e
  -- an environment that is not audited for untrusted code (`untrusted` in its module) is refused; dsh runs in this state (level 2, spec/10-dsh.md)
  envname = envname or "dsh"
  if vp.untrusted() and not R.need(envname).untrusted then
    vp.write(2, name .. ": " .. envname .. " scripts cannot run untrusted yet (a policy is set)\n")
    return 2
  end
  local prevend = c.atend c.atend = {}
  f, e = load(code, c.chunk, "t", R.need(envname).environment(S, args, M))
  if not f then vp.write(2, M.loaderr(e) .. "\n") drainend(c, prevend) return 2 end
  -- HUP, INT and TERM become Lua errors, so that <close> runs and commands are ended; afterwards the process dies from
  -- the signal. QUIT too where files are made: the unfinished ones are deleted. One that was ignored as the program
  -- started stays so (nohup); a script's INT is taken nevertheless, and what ninja and just take whatever they inherit
  local taken = {}
  local always = not S.sub and TAKEN[envname] or {}
  local maker = envname == "make" or envname == "ninja"
  S.cleansup = maker
  vp.nohold(maker)
  for n in pairs(always) do
    S.traps[n] = nil
    vp.trapmask(n, false, false)
  end
  for _, n in ipairs(S.sub and {} or (maker or always[3]) and {1, 2, 3, 15} or {1, 2, 15}) do
    if S.traps[n] ~= "" and (always[n] or not R.startign(S, n) or n == 2 and not maker and envname ~= "python") then
      taken[#taken + 1] = n
      vp.realtrap(n, "h")
    end
  end
  local function restore(e)
    for _, n in ipairs(taken) do vp.realtrap(n, "d") end
    vp.nohold(false)
    if #taken > 0 and type(e) == "table" and e.k == "sig" then vp.kill(S.pid, e.n) end end
  local dsh = envname == "dsh"
  local prevexit = c.onexit c.onexit = {}
  -- a stack overflow is raised wherever the stack ran out: the script's line is the place to name
  local ok, er = xpcall(f, function(e)
    if dsh and type(e) == "string" and e:find("stack overflow", 1, true) and not e:find("^" .. name:gsub("%p", "%%%0") .. ":%d+: ") then
      local w = where() if w then
        e = w .. ": stack overflow"
      end
    end
    if dsh then R.need("dsh").traced(e) end return e end, table.unpack(args))
  if c.bodyend then
    local l = c.bodyend c.bodyend = nil
    for i = #l, 1, -1 do
      local okb, eb = pcall(l[i], ok, er)
      if not okb and ok then
        ok, er = false, eb
      end
    end
  end
  -- the end of the script: the onExit blocks run first, so that onExit { srv.kill() }
  -- ends a server; then the jobs still running are waited for when the body came to its end (a failure counts), and
  -- killed on every other end: exit(n), an error, a signal
  local st
  -- the script's own failure, told once
  local function tell()
    if not ok and not control(er) then st = type(er) == "table" and er.k == "cmd" and er.status or 1
      local shown = dsh and R.need("dsh").luaerr(er, name) or er
      -- Lua's bare "not enough memory" (its handler does not run, so no line is known): the script, and the limit
      -- an account hit, else what ran out
      if dsh and er == "not enough memory" then
        collectgarbage() shown = name .. ": "
            .. (vp.memwhy() or "not enough memory: a value grew past what the process may allocate (its address space limit, ulimit -v)")
      end
      local okm, text = pcall(tostring, shown) vp.write(2, (okm and text or "error") .. "\n")
      if envname == "dsh" then local okt, tr = pcall(tracelines, c, er, code, name) if okt and tr then vp.write(2, tr .. "\n") end end end end
  -- on exit(n), an error or a signal each job still running is ended and named, one line each
  local function killall(say)
    local list = {}
    for i = #c.jobs, 1, -1 do
      local j = c.jobs[i]
      list[#list + 1] = j
      if say and not j.done and not R.hungup then   -- (after a hangup one that ignores it goes on)
        local st = j.P.stages and j.P.stages[1]
        vp.write(2, (j.where or name) .. ": the job " .. (st and st.name and "'" .. st.name .. "' " or "")
            .. "was still running and is ended, as the script ends\n")
      end
    end
    endjobs(list, true)
  end
  tell()
  local hs = c.onexit
  if #hs > 0 then runexit(c, hs, ok, er, name) end
  c.deadline = nil
  latedetached(c)
  -- every job that is not detached is waited for; all are, then the first failure counts
  if ok then
    local first
    while #c.jobs > 0 do local j = c.jobs[1] local ok2, e2 = pcall(j.wait, j)
      if not ok2 then if control(e2) then first = e2 break end
        if not j.done then j.done = true forget(j) end
        if type(e2) == "table" then e2.where = j.where end first = first or e2 end end
    if first then ok, er = false, first tell() end
    killall()
  else killall(true) end
  if c.caps then for j in pairs(c.caps) do unspool(j.P) end c.caps = nil end   -- waited jobs whose stdout nobody read
  c.onexit = prevexit
  do
    local e = drainend(c, prevend)
    if e ~= nil and ok then
      ok, er, st = false, e, 1
      local okm, text = pcall(tostring, R.need("dsh").luaerr(e, name)) vp.write(2, (okm and text or "error") .. "\n")
    end
  end
  restore(er)
  if ok then return 0 end
  if control(er) then error(er, 0) end
  return st ~= 0 and st or 1 end
-- one line of a prompt: the environment lives on, jobs stay, an error ends only the line. -> true, values | false, status
function M.unit(S, code, name, E)
  local c = ctx() c.chunk = "@" .. name R.dirty = true
  local f, e = load(code, "@" .. name, "t", E)
  if not f then vp.write(2, e .. "\n") return false, 2 end
  local r = table.pack(xpcall(f, function(e)
    if type(e) == "string" and e:find("stack overflow", 1, true) then
      local w = where() if w then
        e = w .. ": stack overflow"
      end
    end return e
  end))
  if r[1] then return true, table.pack(table.unpack(r, 2, r.n)) end
  local er = r[2] if control(er) then error(er, 0) end
  er = R.need("dsh").luaerr(er, name)           -- the prompt of dsh is the one caller
  local okm, text = pcall(tostring, er) vp.write(2, (okm and text or "error") .. "\n")
  local st = type(er) == "table" and er.k == "cmd" and er.status or 1
  return false, st ~= 0 and st or 1 end
function M.builtin(n) return BUILTIN[n] end
function M.jobcount() return #ctx().jobs end
M.P = P
M.types = {C = C, J = J, err = ErrMT, K = K}     -- for runtimes that hand these objects to their scripts (lib/rt/dsh.lua)
return M
