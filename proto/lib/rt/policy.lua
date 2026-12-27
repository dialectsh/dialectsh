-- SPDX-License-Identifier: MIT
-- rt/policy.lua: the policy (__policy: its hooks, events, limits, network list and start-only names), the hooks
-- every command and open passes, the host-fallback gate, guarded opens and the runtime's temp files, and the
-- redirections (R.redirs, R.with). lib/runtime.lua loads it at start, where this code was, so every state has these
-- R functions; it returns the hooks list and the helpers the rest of the runtime shares.
local vp, R = vp, R
local concat, tostring, type = table.concat, tostring, type
local environ = R.environ
-- hooks: every command passes here after expansion, whatever the dialect
R.hooks = {}
-- the policy file fills R.hooks while it loads; then the list is fixed for the process
local hooks = {}
-- R.strictinterp=true in the policy: refuse a script whose foreign interpreter opens it by name
local strictinterp = false
-- R.hostfallback=true in the policy: a call a built-in utility does not support may go to the host's program of that
-- name, asked as an external command with ev.fallback set; without it such a call fails (R.nohost)
local hostfallback = false
-- event kinds (spec/16 §9.1); events: the ones the policy declares
local EVKINDS = {exec = true, open = true, look = true, fs = true, net = true}
local events = {}
-- R.limits (spec/16 §1, §6.7): the number of live strands of untrusted scripts, the memory
-- untrusted code or code under a policy may hold besides the main state (the run account, core/acct.h) and SQLite's
-- part of it, checked at load, kept here (strands and memory: in C), removed from R
local sqlmemory = 256 << 20
local function limitsload(text)
  local l = R.limits
  R.limits = nil
  if not text or l == nil then return end
  if type(l) ~= "table" then
    error(
      "R.limits is a table: R.limits = {memory = 512 << 20, sqlmemory = 256 << 20, strands = 1000}",
      0
    )
  end
  if l.write ~= nil then
    -- never ignored: the author of the policy would believe that it holds
    error("R.limits.write was removed after 0.1.1: it counted what the library wrote, not what commands wrote; limit "
      .. "writes from outside: ulimit -f (the size of each file), a disk quota or a file system of a fixed size", 0)
  end
  for k, v in pairs(l) do
    if k ~= "memory" and k ~= "sqlmemory" and k ~= "strands" then
      error("R.limits: unknown limit '" .. tostring(k) .. "'; the limits are memory, sqlmemory and strands", 0)
    end
    if (k == "memory" or k == "sqlmemory") and (math.type(v) ~= "integer" or v < 0) then
      error("R.limits." .. k .. " is a number of bytes (an integer, 0 or more)", 0)
    end
    if k == "strands" and (math.type(v) ~= "integer" or v < 1 or v > 0x7fffffff) then
      error("R.limits.strands is a number of live strands (an integer, 1 or more)", 0)
    end
  end
  if l.sqlmemory then sqlmemory = l.sqlmemory end
  if l.strands then vp.strandlimit(l.strands) end
  if l.memory then vp.memlimit(l.memory) end
end
-- the bytes SQLite may hold at once for untrusted code or code under a policy, every connection and strand together
function R.sqlmemory() return sqlmemory end
-- R.net (spec/16 §5.3): the declarative network list, checked at load (lib/rt/netpol.lua), kept here, removed from R
local netrules
local function netload(text)
  local t = R.net
  R.net = nil
  if not text or t == nil then return end
  if not events.net then
    error("R.net is set, but \"net\" is not in R.events: declare it, R.events = {\"exec\", \"open\", \"net\"}", 0)
  end
  netrules = R.need("netpol").load(t)
end
function R.netrules() return netrules end
-- R.env = {startonly = {"NAME", "PREFIX*"}} (spec/06): more names a child gets only with our start value, beside
-- the built-in ones; checked at load, handed to C once, removed from R
local function envload(text)
  local t = R.env
  R.env = nil
  if not text or t == nil then return end
  if type(t) ~= "table" then
    error("R.env is a table: R.env = {startonly = {\"MY_PROXY\", \"CORP_*\"}}", 0)
  end
  for k in pairs(t) do
    if k ~= "startonly" then
      error("R.env: unknown key '" .. tostring(k) .. "'; the keys are startonly", 0)
    end
  end
  local s = t.startonly
  if s == nil then return end
  if type(s) ~= "table" then error("R.env.startonly is a list of names: {\"MY_PROXY\", \"CORP_*\"}", 0) end
  local n = 0
  for _ in pairs(s) do n = n + 1 end
  for i = 1, n do
    local x = s[i]
    if type(x) ~= "string" or not x:match("^[%a_][%w_]*%*?$") then
      error(
        x == nil and "R.env.startonly is a list without holes"
          or "R.env.startonly: '" .. tostring(x) .. "' is not a variable name or a prefix ending in *",
        0
      )
    end
  end
  vp.startonly(s)
end
-- how an operation of a kind is treated: "ask" (the hooks), "allow" (without asking) or "deny" (with the reason)
function R.eventmode(kind)
  if not EVKINDS[kind] then error("unknown event kind '" .. tostring(kind) .. "'", 2) end
  if #hooks == 0 then
    if kind == "net" and vp.untrusted() then
      return "deny", "denied: an untrusted session without a policy has no network"
    end
    return "allow"
  end
  if events[kind] then return "ask" end
  if R.trustmode == "cooperative" or kind == "look" then return "allow" end
  return "deny", "denied: the policy does not declare '" .. kind .. "' (R.events)"
end
-- under a policy a call our built-in utility does not support is refused, not handed to the host's program of that
-- name: that program's opens and launches are outside the hooks, so the rules the policy sets for the built-in would
-- not hold (R.hostfallback=true opts in). -> true after the message: the caller fails with status 2
-- the host-fallback gate (lib/rt/fallback.lua): DSH_NOFALLBACK refuses a hand-over too, DSH_FALLBACK_LOG logs each
local function fbenv(n)
  local v = os.getenv(n)
  return v ~= nil and v ~= "" and v ~= "0" and v or nil
end
function R.nohost(S, name, a, why, assigns)
  local refused, host, reason = #hooks > 0 and not hostfallback, nil, nil
  -- untrusted without a policy: the host's nohup or find would start the host's bash and utilities for the command it is
  -- given, where the restricted mode does not reach (lib/rt/starts.lua). R.hostfallback does not change that
  if not refused and vp.untrusted() then
    local starts = R.need("starts")[name]
    refused = starts and (starts == true or starts(S, a, assigns))
    if refused then host, reason = "no", "starts" end
  end
  -- under any policy and untrusted: what ours refuses to make, the host's program would make for an option ours lacks
  if not host and (#hooks > 0 or vp.untrusted()) then
    local makes = R.need("refused")[name]
    if makes and (makes == true or makes(S, a, assigns)) then
      refused, reason = true, "makes"
      if #hooks == 0 then host = "no" end
    end
  end
  if refused then
    why = why or R.need("fallback").why(name, a, assigns)
    vp.write(2, R.need("hints_util").call(S, name, a, why, host, reason))
    return true
  end
  return R.fbgate(S, name, a, why, assigns)
end
-- the gate alone (a hand-over the policy has authorized already). -> true after the message: the caller fails, status 2
function R.fbgate(S, name, a, why, assigns)
  if not fbenv("DSH_NOFALLBACK") and not fbenv("DSH_FALLBACK_LOG") then return false end
  return R.need("fallback").gate(S, name, a, why, assigns)
end
-- the refusal of the level that was removed: what asked for it, and what to write instead. Never a quiet level 2
function R.level3gone(what, use)
  return what .. " (a separate, memory-capped state) was removed after 0.1.1; use " .. use .. ", and limit memory from "
    .. "outside: ulimit -v, a cgroup (systemd-run -p MemoryMax=...) or a container"
end
function __policy(text, name)
  __policy = nil
  if text then
    -- A new strand loads the runtime from cached bytecode. Drop the temporary strings before
    -- the run account has to take on the whole state at once (getstate in core/vp.c).
    collectgarbage()
    local f, e = load(text, "@" .. name, "t")
    if not f then error(e, 0) end
    f()
  end
  local n = 0
  for k, f in pairs(R.hooks) do
    n = n + 1
    if math.type(k) ~= "integer" or type(f) ~= "function" then error("hooks are a list of functions", 0) end
  end
  if text and n == 0 then error("the policy has no hook", 0) end
  -- the level of untrusted code (spec/10-dsh.md): 2 is the only one left, and what a policy without it gets too
  if text and R.dshlevel == 3 then
    error(R.level3gone("R.dshlevel = 3", "R.dshlevel = 2 (or leave it out)"), 0)
  end
  if text and R.dshlevel ~= nil and R.dshlevel ~= 2 then error("R.dshlevel is 2 (or unset)", 0) end
  R.dshlevel = nil
  for i = 1, n do hooks[i] = R.hooks[i] or error("hooks are a list without holes", 0) end
  strictinterp = text ~= nil and R.strictinterp == true
  R.strictinterp = nil
  if text and R.hostfallback ~= nil and type(R.hostfallback) ~= "boolean" then
    error("R.hostfallback is true or false", 0)
  end
  hostfallback = text ~= nil and R.hostfallback == true
  R.hostfallback = nil
  -- the event kinds the hooks understand (spec/16 §9.1): read once, kept here, removed from R; none given is the old
  -- set
  if text and R.events ~= nil then
    if type(R.events) ~= "table" then error("R.events is a list of event kinds", 0) end
    local k = 0
    for _ in pairs(R.events) do k = k + 1 end
    for i = 1, k do
      local e = R.events[i]
      if not EVKINDS[e] then
        error(
          e == nil and "R.events is a list of names, without holes: {\"exec\", \"open\"}"
            or "R.events: unknown event kind '" .. tostring(e) .. "'; the kinds are exec, open, look, fs, net",
          0
        )
      end
      events[e] = true
    end
    -- every command, a builtin too, is an exec event: a list without it would refuse them all
    if not events.exec then
      error("R.events: declare \"exec\": every command is an exec event, and the hooks are asked for it", 0)
    end
  elseif text then
    events.exec, events.open = true, true
  end
  R.events = nil
  limitsload(text)
  netload(text)
  envload(text)
  -- the trust mode is chosen here, once, before any prompt, script or dialect is picked: a policy makes the session
  -- untrusted (no Lua dialect, no dsh prompt, dsh at level 2) unless it says R.cooperative = true: trusted
  -- code runs and the hooks audit what passes R.exec (spec/06). A child loads the same sealed policy: the same choice
  if text then
    local coop = R.cooperative == true
    R.cooperative = nil
    R.trustmode = coop and "cooperative" or "untrusted"
    if not coop then vp.untrusted(true) end
  end
  R.hooks = setmetatable({}, {
    __len = function() return #hooks end,
    __newindex = function() error("policy is fixed", 2) end,
    __metatable = false
  })
end
-- the fields of each event kind (docs/architecture.md, Event fields). A field that the event does not carry this time,
-- or that only
-- another kind has (ev.name on an open), reads as nil, so a hook may test any field of any kind; a name no event has
-- (a misspelt or guessed field: ev.resolved for ev.real) is an error, and a failing hook denies, so the rule fails
-- closed and says why instead of never matching
local EVFIELDS = {
  exec = "kind name argv cmd path real interp fallback ins cwd env", open = "kind path real mode excl tmp utility cwd",
  look = "kind op path real cwd", fs = "kind op path real to toReal mode cwd",
  net = "kind phase method url scheme host port path ip proxy cwd"
}
local EVANY = {}
for k, v in pairs(EVFIELDS) do
  local t = {list = v:gsub(" ", ", ")}
  for f in v:gmatch("%S+") do
    t[f] = true
    EVANY[f] = true
  end
  EVFIELDS[k] = t
end
-- cwd and env are built when a hook looks: the directory, and for an exec the environment the command gets
local function lazy(S, extra, rec)
  return {
    __index = function(t, k)
      local v
      if k == "cwd" then
        v = vp.getcwd()
      elseif k == "env" and t.kind == "exec" then
        -- A shell script run in a strand keeps the shell environment. A process gets childenv's adjustments.
        if rec then
          local kind = rec.unread and "elf" or R.shebang(t.path, rec.head, S)
          if kind ~= "sh" and kind ~= "bash" and kind ~= "text" then
            rec.env = rec.env or R.execenv(S, extra)
            v = vp.childenv(rec.ipath or t.path, nil, rec.env, rec.ifd or rec.fd)
          end
        end
        if not v then
          v = {}
          for _, x in ipairs(environ(S, extra)) do
            local n, y = x:match("^([^=]*)=(.*)$")
            v[n] = y
          end
        end
      else
        local f = EVFIELDS[rawget(t, "kind")]
        if not f or EVANY[k] then return nil end
        local w = debug.getinfo(2, "Sl")
        w = w and w.currentline > 0 and w.short_src .. ":" .. w.currentline .. ": " or ""
        error(
          {
            k = "evfield",
            msg = w .. "the " .. t.kind .. " event has no field '" .. tostring(k) .. "'; its fields are " .. f.list
          },
          0
        )
      end
      rawset(t, k, v)
      return v
    end
  }
end
-- a field no event has is told once per message where the denial itself does not carry the reason
-- (an open by a utility or a redirection, a glob); an exec's and the File API's denials name it already (told)
local hooksaid = {}
-- every hook is asked, each with its own copy; any deny wins, then a status, then the last rewrite
local function hook(S, ev, extra, told, rec)
  if #hooks == 0 then return end
  local mt = lazy(S, extra, rec)
  if not ev.name and ev.argv then ev.name = tostring(ev.argv[1]):match("[^/]*$") end
  local st, av
  for i = 1, #hooks do
    local c = {}
    for k, v in pairs(ev) do c[k] = v end
    if ev.argv then c.argv = table.move(ev.argv, 1, #ev.argv, 1, {}) end
    if ev.ins then c.ins = table.move(ev.ins, 1, #ev.ins, 1, {}) end
    setmetatable(c, mt)
    -- a hook is charged to the run account but never refused for memory (core/acct.h)
    local mf = vp.memforce(true)
    local ok, r = pcall(hooks[i], S, c)
    vp.memforce(mf)
    if not ok then
      if type(r) == "table" and (r.k == "sig" or r.k == "cancel") then error(r, 0) end
      local why = "hook failed: " .. (type(r) == "table" and tostring(r.msg or r.m or r.k) or tostring(r))
      if type(r) == "table" and r.k == "evfield" and not told and ev.kind ~= "exec" and not hooksaid[why] then
        hooksaid[why] = true
        vp.write(2, "dialectsh: policy " .. why .. "\n")
      end
      return {deny = true, why = why}
    end
    if r then
      -- an answer that is not understood is a denial
      local known = type(r) == "table"
        and (r.deny ~= nil or math.type(r.status) == "integer" or (type(r.argv) == "table" and #r.argv > 0))
      if known and r.argv then
        for _, x in ipairs(r.argv) do
          if type(x) ~= "string" or x:find("\0", 1, true) then known = false end
        end
      end
      if not known then return {deny = true, why = "answer not understood"} end
      if r.deny then
        return r
      elseif r.status then
        st = st or r
      elseif r.argv then
        av = r
      end
    end
  end
  return st or av
end
R.hook = hook
-- the File API's events (spec/16 §3.2: open, look, fs; the caller asked R.eventmode first): nil when it may go on,
-- else the text of the denial
function R.fileask(S, ev)
  local em, why = R.eventmode(ev.kind)
  if em == "allow" then return nil end
  if em == "deny" then return why end
  local v = hook(S, ev, nil, true)
  if not v then return nil end
  if v.deny then return "denied by policy" .. (type(v.why) == "string" and ": " .. v.why or "") end
  return "denied: the policy answered a file event with a status or argv (a file event is allowed or denied)"
end

-- open record: with a policy, a path is followed once; the hook sees where it leads and exactly that is opened.
-- nil,true = denied
-- a copy of a descriptor; false when it is closed. No room is an error, never "closed"
local function save(S, n)
  local h, e, no = vp.save(n)
  if h then return h end
  if no == 9 then return false end
  R.die(S or {}, "descriptor " .. n .. ": " .. tostring(e), 2)
end
-- a utility opens a file (called from its thread, in a state of its own): true = denied
function __openhook(path, real, mode, excl)
  local em = R.eventmode("open")
  if em ~= "ask" then return em == "deny" end
  return hook(R.cur or R.newstate(), {
      kind = "open", path = path, real = real, mode = mode, excl = excl or nil, utility = true
    })
    ~= nil
end
-- the event's mode for each open mode of vp.open: x (exclusive) and p (private, new) create, so they are writes; a
-- mode not listed opens for reading and writing (vp.c openm), so it is asked as "<>"; a policy never sees no mode
local OPN = {r = "<", w = ">", a = ">>", C = ">", x = ">", p = ">", ["+"] = "<>"}
local function opmode(m, op) return op or OPN[m] or "<>" end
-- a path that does not resolve (a missing directory, a file where a directory should be): the policy is asked about
-- where it would lead before the failure shows (nil,true when denied), so a denied tree reads as denied throughout;
-- vp.lexreal false (where it leads cannot be told) is refused, nil (the path names nothing) has nothing to ask
local function askfail(S, path, op, e, no)
  local real = vp.lexreal(path)
  if real == false or (real and hook(S, {kind = "open", path = path, real = real, mode = op})) then
    return nil, true
  end
  return nil, e, no
end
-- an open interrupted by a signal (a fifo waiting for its other end): the traps run, then it is tried again (bash)
local function vopen(S, path, m)
  while true do
    local h, e, no = vp.open(path, m)
    if h or no ~= 4 or not S then return h, e, no end
    R.checksig(S)
  end
end
function R.open(S, path, m, op)
  if #hooks == 0 then return vopen(S, path, m) end
  -- a kind the policy does not declare (R.events): refused untrusted, not asked in a cooperative session
  local em = R.eventmode("open")
  if em == "deny" then
    return nil, true
  elseif em == "allow" then
    return vopen(S, path, m)
  end
  op = opmode(m, op)
  -- (an exclusive create never goes through a link: the name itself is asked about, and exists)
  local d, base, real = vp.openrec(path, (m == "x" or m == "p") and "n" or m == "C")
  if d == nil then return askfail(S, path, op, base, real) end
  local okh, v = pcall(hook, S, {
    kind = "open", path = path, real = real or path, mode = op, excl = (m == "x" or m == "p") or nil
  })
  if not okh then
    if d then vp.close(d) end
    error(v, 0)
  end
  if v then
    if d then vp.close(d) end
    return nil, true
  end
  if not d then return vopen(S, path, m) end
  local h, e, no
  if base then
    h, e, no = vp.openat(d, base, m)
  else
    h, e, no = vp.openheld(d, m)
  end
  vp.close(d)
  return h, e, no
end
-- an open event for path with no open after it (op: "<", ">", "<>"); a link there is the name, not its target.
-- true, nil,true when denied, or nil and the reason
function R.askopen(S, path, op)
  if #hooks == 0 then return true end
  op = op or "<>"
  local em = R.eventmode("open")
  if em == "deny" then
    return nil, true
  elseif em == "allow" then
    return true
  end
  local par, bn = path:match("^(.*)/([^/]*)$")
  if not par then
    par, bn = ".", path
  elseif par == "" then
    par = "/"
  end
  local d, e, real = vp.openrec(par)
  if d == nil then return askfail(S, path, op, e) end
  if d then vp.close(d) end
  if hook(S, {kind = "open", path = path, real = (real and real:gsub("/$", "") .. "/" .. bn) or path, mode = op}) then
    return nil, true
  end
  return true
end
-- a utility will remove or replace what is at path (unzip -o, zstd -f, zip's new archive): with a policy, asked first
-- as a write of that name. true, or nil and the reason
function R.askreplace(S, path)
  local ok, e = R.askopen(S, path, ">")
  if e == true then return nil, "Permission denied", 13 end
  return ok, e
end
-- the "dfs" module for code that acts on names a script gives (python's os, shutil and tempfile): under a policy the one
-- that asks (lib/rt/cmdguard.lua)
function R.dfs() return #hooks > 0 and R.need("cmdguard").dfs or require("dfs") end
-- the runtime removes a file by its name (make's target of a failed recipe, a history file's copy): os.remove, under a
-- policy asked as a write of that name, and the entry asked about is what goes
function R.remove(path)
  if #hooks == 0 then return os.remove(path) end
  return R.need("cmdguard").os.remove(path)
end
-- a new file without a name (O_TMPFILE, 0600) in directory dir, open for reading and writing: a descriptor, nil,true
-- when denied, or nil and the reason. With a policy (ask = true: io.tmpfile) the directory is held and asked about
-- once, as an exclusive write {path = dir/, real = where it leads/, mode = ">", excl = true, tmp = true}, and the file
-- is made in the held directory. No name is made, so nothing is removed by name. Under a policy a file system that
-- cannot hold unnamed files is an error, never a named file; without one the runtime's own spool files fall back to a
-- named file removed at once (vp.tmpopen)
local NOTMP = {[95] = true, [21] = true, [22] = true}
function R.opentmp(S, dir, ask)
  local pol = #hooks > 0
  local function bad(e, no)
    if pol and NOTMP[no] then
      return nil, dir .. " cannot hold unnamed files (O_TMPFILE); set TMPDIR to a local file system", no
    end
    return nil, e, no
  end
  local em = pol and ask and R.eventmode("open")
  if em == "deny" then return nil, true end
  if em ~= "ask" then
    local h, e, no = vp.tmpopen(dir, not pol)
    if h then return h end
    return bad(e, no)
  end
  local d, base, real = vp.openrec(dir, true)
  if d == nil then return askfail(S, dir .. "/", ">", base, real) end
  if d == false then return nil, "Not a directory", 20 end
  local okh, v = pcall(hook, S, {
    kind = "open", path = dir:gsub("/*$", "") .. "/", real = real:gsub("/*$", "") .. "/", mode = ">", excl = true,
    tmp = true
  })
  if not okh then
    vp.close(d)
    error(v, 0)
  end
  if v then
    vp.close(d)
    return nil, true
  end
  if base then
    vp.close(d)
    return nil, "No such file or directory", 2
  end
  local h, e, no = vp.tmpopen(d)
  vp.close(d)
  if h then return h end
  return bad(e, no)
end
-- the runtime's own spool file (a funsub's output, a captured job's): a write and a read descriptor of one new file
-- without a name in dir, each with its own offset, made by the runtime and not asked about. nil and the reason
function R.tmpfds(dir)
  local w, e, no = R.opentmp(nil, dir, false)
  if not w then return nil, e, no end
  local r
  r, e, no = vp.openheld(w, "r")
  if not r then
    vp.close(w)
    return nil, e, no
  end
  return w, r
end

-- redirections --------------------------------------------------------------
-- rd: {{fd,op,target}...}; ops: < > >> >| <> <& >& heredoc
-- A closed coprocess end no longer belongs to the job. Its fd may be reused
-- before the job is reaped.
local function closefd(S, fd)
  vp.close(fd)
  if not S.coprocs then return end
  for _, c in ipairs(S.coprocs) do
    if c.r == fd or c.w == fd then
      local index = c.r == fd and 0 or 1
      if index == 0 then c.r = -1 else c.w = -1 end
      local v = S.vars[R.bx.deref(S, c.name)]
      if v and v.coproc == c and v.a then v.a[index] = "-1" end
    end
  end
end

local function allocationError(S, t)
  local name = S.srcfile and S.srcfile ~= "main" and S.srcfile or S.arg0
  vp.write(2, name .. ": redirection error: cannot duplicate fd: Invalid argument\n")
  return nil, t .. ": Invalid argument"
end

-- What a redirection put aside has a number of its own, which a script may name when few descriptors are allowed (below
-- `ulimit -n` 1024 they start in the middle: core/vp.c vp_dupfd). holder: the entry of an undo list, the one being made
-- or one in force, that holds fd. To the script fd is closed then, and makeroom moves it when the script takes the
-- number: undoall takes what the entry says. nil,message: no other number is free, the redirection is refused
local function holder(S, fd, undo)
  if fd < 3 then return end
  for _, e in ipairs(undo or {}) do if e[2] == fd then return e end end
  for _, l in ipairs(S.rdu or {}) do
    for _, e in ipairs(l.u) do if e[2] == fd then return e end end
  end
end
local function makeroom(S, fd, undo)
  local e = holder(S, fd, undo)
  if not e then return true end
  local n, why = vp.save(fd)
  if not n then return nil, fd .. ": " .. tostring(why) end
  vp.close(fd)
  e[2] = n
  return true
end

local function redir1(S, r, undo)
  local fd, op, t = r[1], r[2], r[3]
  if type(t) == "function" then
    local e
    t, e = t(S)
    if t == nil then return nil, e end
  end
  if type(t) == "table" then return nil, "ambiguous redirect" end
  -- nil,message: the word was refused (ambiguous)
  -- (a {var} one's descriptor, found once its word is expanded: see fdvars in rt/bash.lua)
  if type(fd) == "function" then
    local e
    fd, e = fd(S, t, r)
    if not fd then return nil, e end
  end
  -- (bash's >&word, its word expanded only now, after the redirections before it: a number is a descriptor
  -- (blanks around it allowed; none: a bad descriptor), another word a file for the output and the errors)
  if op == ">&?" then
    -- (a number and -: the descriptor moved, bash)
    if t:match("^%s*%d+%s*$") or t:match("^%d+%-$") or t == "-" or t == "" then
      op = ">&"
    else
      local ok, e = redir1(S, {1, ">", t}, undo)
      if not ok then return ok, e end
      return redir1(S, {2, ">&", "1"}, undo)
    end
  end
  local allocationFailed
  if fd >= 512 then return nil, fd .. ": descriptors from 512 are reserved" end
  do
    local so = vp.rlimit(7)
    if so >= 0 then
      -- the open-files limit ulimit set
      local dup = op == "<&" or op == ">&"
      if S.bash and not dup and op ~= "<<" and so <= 3 then
        return nil, tostring(t) .. ": Too many open files"
      end
      if fd >= so and r.vn and r.keep then
        allocationFailed = true
      elseif fd >= so then
        return nil, ((S.bash and dup and t ~= "-" and not t:match("%-$")) and t or fd) .. ": Bad file descriptor"
      end
    end
  end
  do
    local ok, e = makeroom(S, fd, undo)
    if not ok then return nil, e end
  end
  if undo and not r.keep then
    local s = save(R.cur, fd)
    undo[#undo + 1] = {fd, s}
  end
  -- (keep: a {var} descriptor, open after the command)
  if op == "<&" or op == ">&" then
    if S.zsh and t == "p" then
      if not S.zcoproc then return nil, "coprocess: bad file descriptor" end
      t = tostring(op == ">&" and S.zcoproc.w or S.zcoproc.r)
    end
    if t == "-" then
      closefd(S, fd)
      return true
    end
    -- bash: a word written as not one literal names the descriptor redirected when it is bad, but the word for >& on 1
    -- and <& on 0 (r[4]: as written; not a {var}'s)
    local function bad()
      if not S.bash then return t end
      if r[4] and not r.vn and not (op == ">&" and fd == 1 or op == "<&" and fd == 0) then return fd end
      return not r.vn and r[4] or t
    end
    -- bash: >&N- moves N, also when N came from an expansion; - itself must be written
    local mv = S.bash and t:match("^(%d+)%-$")
    if mv and r[4] and not r[4]:match("%-$") then return nil, (r.vn or t) .. ": ambiguous redirect" end
    -- (a number past what a descriptor can be: bad; bash names the one being moved then, else the one it came from)
    if mv then
      local m = math.tointeger(tonumber(mv))
      if not m or m > 2147483647 then return nil, fd .. ": Bad file descriptor" end
      if allocationFailed then return allocationError(S, t) end
      if m == fd then return true end
      if holder(S, m, undo) then return nil, mv .. ": Bad file descriptor" end
      -- (bash puts N back after the command, also when it was moved to a {var}'s)
      if undo and vp.dup2(m, m) then
        undo[#undo + 1] = {m, save(R.cur, m)}
        local ok, e = makeroom(S, fd, undo) -- (the copy may have got the very number)
        if not ok then return nil, e end
      end
      if not vp.dup2(m, fd) then return nil, (S.bash and mv or fd) .. ": Bad file descriptor" end
      closefd(S, m)
      return true
    end
    -- bash: a word other than a number is ambiguous, blanks around one too (none: a bad descriptor); a bad
    -- descriptor is named as its word was written
    local n = tonumber(t:match("^%d+$"))
    if not n then
      -- A malformed descriptor word is a syntax error in noninteractive sh.
      -- A valid number naming a closed descriptor still fails just the command.
      if S.dialect == "sh" and not S.inter then R.die(S, t .. ": bad file descriptor", 2) end
      if not S.bash then return nil, t .. ": bad file descriptor" end
      if t == "" then return nil, bad() .. ": Bad file descriptor" end
      return nil, (r.vn or t) .. ": ambiguous redirect"
    end
    -- (a number past what a descriptor can be: bad; bash names the descriptor redirected, but the word for >& on 1 and
    -- <& on 0)
    if n and (math.type(n) ~= "integer" or n > 2147483647) then
      if not S.bash then return nil, t .. ": bad file descriptor" end
      if t:find("%s") then return nil, t .. ": ambiguous redirect" end
      return nil, ((op == ">&" and fd == 1 or op == "<&" and fd == 0) and (r[4] or t) or fd) .. ": Bad file descriptor"
    end
    if allocationFailed then return allocationError(S, t) end
    if n == fd then
      if not vp.save then
      end
      return true
    end
    local ok, no = nil, 9
    if not holder(S, n, undo) then ok, _, no = vp.dup2(n, fd) end
    if not ok then
      S.rdst = 1
      return nil, bad() .. (no == 24 and ": Too many open files" or ": Bad file descriptor")
    end
    return true
  end
  local h, e
  -- (an empty document: /dev/null, bash)
  if op == "<<" and t == "" and S.bash then
    h, e = vp.open("/dev/null", "r")
  elseif op == "<<" then
    local rr, ww = vp.pipe()
    -- (a pipe when the text fits it, as bash makes: up to its capacity, 64 KiB; one that takes less, never waited on,
    -- gives way to a file)
    local put = rr and #t <= 65536 and vp.nonblock(ww) and (#t == 0 or vp.writesome(ww, t) == #t)
    if put then
      vp.close(ww)
      h = rr
    else
      if rr then
        vp.close(rr)
        vp.close(ww)
      end
      h, e = vp.textfd(t)
    end
  else
    local forceAppend = op == ">>|"
    if forceAppend then op = ">>" end
    if S.restricted and op ~= "<" then return nil, tostring(t) .. ": restricted: cannot redirect output" end
    local m = op == "<" and "r" or op == ">" and S.opts.noclobber and "C" or op == ">>" and "a" or op == "<>" and "+"
      or "w"

    -- (bash: /dev/tcp/HOST/PORT and /dev/udp/HOST/PORT are a connected socket; not under a policy)
    local net, nh, np = nil
    if S.bash then
      net, nh, np = t:match("^/dev/(%l%l%l)/([^/]+)/([^/]+)$")
      if net ~= "tcp" and net ~= "udp" then net = nil end
    end
    if net and #hooks > 0 then
      return nil, t .. ": denied by policy"
    elseif net then
      local _, unres
      h, e, _, unres = vp.inet(nh, np, net == "udp")
      -- (bash tells what failed first: the name, with its line, or the connection, without)
      if unres then
        R.bx.say(S, unres .. ": " .. tostring(e))
        e = "Invalid argument"
      elseif not h and e ~= true and not vp.untrusted() then
        vp.write(2, S.arg0 .. ": connect: " .. tostring(e) .. "\n")
      end
    else
      if S.zsh and S.opts.noclobber then
        if m == "a" and not forceAppend and not vp.stat(t) then
          return nil, t .. ": no such file or directory"
        end
        if m == "C" and R.bx.Z.opt(S, "clobberempty") then
          local st = vp.stat(t)
          -- Avoid truncating data written between the size check and open.
          if st and st.type == "f" and st.size == 0 then m = "a" end
        end
      end
      h, e = R.open(S, t, m, op)
      if not h and t == "" and not S.bash then S.rdst = 1 end
    end
    if e == true then return nil, t .. ": denied by policy" end
    if not h and m == "C" and S.bash and tostring(e):find("exists") then
      e = "cannot overwrite existing file"
    end
  end
  if not h then return nil, t .. ": " .. tostring(e) end
  if allocationFailed then
    vp.close(h)
    return allocationError(S, t)
  end
  if h == fd then
    vp.adopt(fd)
    return true
  end
  local ok
  ok, e = vp.dup2(h, fd)
  vp.close(h)
  if not ok then return nil, fd .. ": " .. tostring(e) end
  return true
end
R.redir1 = redir1
local function undoall(u, launching)
  for i = #u, 1, -1 do
    local f, s = u[i][1], u[i][2]
    if s then
      vp.dup2(s, f)
      vp.close(s)
    else
      vp.close(f)
    end
  end
  if u.helpers and not launching then
    for _, id in ipairs(u.helpers) do vp.wait(id) end
    u.helpers = nil
  end
end
-- redirections in force: R.simple and R.with push their undo lists. In a bash string context (S.sctx, see rt/bash.lua)
-- exit undoes those made at the current function depth before the EXIT trap runs
local function rdpush(S, u, cmd)
  local st = S.rdu
  if not st then
    st = {}
    S.rdu = st
  end
  st[#st + 1] = {u = u, d = S.frames and #S.frames or 0, cmd = cmd}
  return #st
end
local function rdpop(S, n)
  local st = S.rdu
  if st then
    for i = #st, n, -1 do st[i] = nil end
  end
end
-- descriptors of its own (list: their numbers) that this strand keeps while commands of the script run: entries as a
-- redirection's, so that a script which takes such a number moves it (holder), but no exit undoes them. The number of the
-- i-th is entries[i][2] from then on; drop() ends it
function R.rdkeep(S, list)
  local entries = {}
  for i, n in ipairs(list) do entries[i] = {-1, n} end
  local k = rdpush(S, entries)
  S.rdu[k].d = -1
  return entries, function() rdpop(S, k) end
end
-- (all: set -e leaving from inside a function: the calls' own redirections are undone too, not a group's, bash)
function R.exitundo(S, all)
  local st, d = S.rdu, #S.frames
  if not (st and S.sctx and (d == 0 or all)) then return end
  -- inside a function bash keeps them
  for i = #st, 1, -1 do
    local e = st[i]
    if (all and e.cmd) or (not all and e.d == d) then
      undoall(e.u)
      for k = #e.u, 1, -1 do e.u[k] = nil end
    end
  end
end
-- (a failure already told: e false; its status in S.rdst, which R.rdfail takes before the default)
-- (an error raised in expanding a redirection's word is marked inrd: bash contains it in a command it forks)
local function redir1m(S, list, i, undo, multi)
  local okp, ok, e, last
  if multi then
    okp, ok, e, last = pcall(multi.apply, S, list, i, undo, redir1)
  else
    okp, ok, e = pcall(redir1, S, list[i], undo)
  end
  if not okp then
    if type(ok) == "table" then ok.inrd = true end
    error(ok, 0)
  end
  return ok, e, last
end
-- (bash: a redirection's word is expanded without the exemption from set -e of a tested command: < <(false; x)
-- stops at false there, as a substitution in a here-string does under inherit_errexit)
function R.redirs(S, list, undo)
  if S.bash and (S.noerr or 0) > 0 then
    local ne = S.noerr
    S.noerr = 0
    local ok, a, b = pcall(R.redirs0, S, list, undo)
    S.noerr = ne
    if not ok then error(a, 0) end
    return a, b
  end
  return R.redirs0(S, list, undo)
end
-- (after: what follows a redirection made, a {var}'s assignment; false,message: it failed)
function R.redirs0(S, list, undo)
  S.rdst = nil
  local multi = S.zsh and undo and R.bx.Z.opt(S, "multios") and R.need("zsh_multios")
  local i = 1
  while i <= #list do
    local ok, e, last = redir1m(S, list, i, undo, multi)
    if ok and list[i].after then
      local a, m = list[i].after(S)
      if a == false then ok, e = false, m end
    end
    if not ok then
      if e == false then
      elseif S.bash then
        R.bx.say(S, e)
      else
        vp.write(2, R.shpfx(S) .. e .. "\n")
      end
      return false
    end
    i = (last or i) + 1
  end
  return true
end
-- the redirections of a command, u their undo list: -> its place among those in force (rdpop) | nil: one failed, and those
-- before it are undone, as on an error. The list is there while they are made too: what a later one's word runs (`5<${ exec
-- 128>f; }`), or a trap while it waits (`5<fifo`), may name a number that a copy has. Until all are made nothing but this
-- function undoes them
local function redirect(S, list, u, cmd)
  local k = rdpush(S, u, cmd)
  local entry = S.rdu[k]
  local d = entry.d
  entry.d, entry.cmd = -1, nil
  local ok, made = pcall(R.redirs, S, list, u)
  if ok and made then
    entry.d, entry.cmd = d, cmd
    return k
  end
  rdpop(S, k)
  undoall(u)
  S.xtdone = nil
  if not ok then error(made, 0) end
end
-- sh reports 2 for a regular command's file open error. Compound
-- commands, assignments, exec and an empty pathname keep status 1.
function R.rdfail(S, ordinary)
  local n = S.rdst or ((S.bash or ordinary) and 1 or 2)
  S.rdst = nil
  return n
end
-- whole: fn is one process, a ( ): the trap of a signal that comes while it runs waits until the redirections are undone
-- (S.trapdefer), as after a simple command. In a group or a loop its commands run in the shell, and the traps with them
function R.with(S, list, fn, whole)
  -- compound command with redirections
  -- (S.wordless: the redirections of a command of no words, whose failure leaves _ empty before an ERR trap, bash)
  local wl = S.wordless
  S.wordless = nil
  local u = {}
  local k = redirect(S, list, u)
  if not k then
    if wl then
      S.lastarg = nil
      S.pendlast = nil
    end
    local st = R.status(S, R.rdfail(S, true))
    if S.pendjump then R.bx.jumpnow(S) end
    return st
  end
  local td = S.trapdefer
  S.trapdefer = whole or td
  local ok, e = pcall(fn, S)
  S.trapdefer = td
  rdpop(S, k)
  undoall(u)
  if not ok then error(e, 0) end
  if whole then R.checksig(S) end
  -- (a break in ${ } of a redirection's word is taken when the command is done, as a simple command does: it was left
  -- over, and ended the shell at the end of the function around the loop)
  if S.pendjump then R.bx.jumpnow(S) end
  return S.st
end
-- fn with its standard output on w, the write end of a spool file (R.tmpfds) whose read end is r: ok, error, and the
-- numbers of both, which a script in fn may have moved
function R.into(S, w, r, fn)
  local kept
  local ok, e = pcall(R.with, S, {{1, ">&", tostring(w)}}, function(s)
    kept = R.rdkeep(s, {w, r})
    return fn(s)
  end)
  if kept then w, r = kept[1][2], kept[2][2] end
  return ok, e, w, r
end

-- what the rest of the runtime shares: the hooks list (filled in place by __policy, so a reference to it stays
-- right), the helpers, and the two policy switches, read when they are needed (__policy sets them after start)
return {
  hooks = hooks,
  hook = hook,
  fbenv = fbenv,
  save = save,
  NOTMP = NOTMP,
  undoall = undoall,
  redirect = redirect,
  rdpop = rdpop,
  hostfallback = function() return hostfallback end,
  strictinterp = function() return strictinterp end
}
