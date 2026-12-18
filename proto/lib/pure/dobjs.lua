-- SPDX-License-Identifier: MIT
-- pure/dobjs.lua: objects of dialectsh script that live in its state: databases (db.use { }, db.transaction { }), Bytes,
-- File, async tasks, the prelude objects of the small library, data classes (regclass), hoisted functions and their
-- stubs, D.b. A part of lib/rt/dshcore.lua, which loads it at once, where this code was (part("dobjs", I)), at both
-- levels; I holds the locals of dshcore.lua it uses. Returns CLS and regclass, which the rest of dshcore.lua uses too.
return function(M, I)
local type, select, tostring, getmetatable, setmetatable = type, select, tostring, getmetatable, setmetatable
local rawequal, rawget, concat, mtype, fmt = rawequal, rawget, table.concat, math.type, string.format
local host, where, D, OBJ, fail, failat, islist, ismap, isnum, kind = I.host, I.where, I.D, I.OBJ, I.fail, I.failat, I.islist, I.ismap, I.isnum, I.kind
local newmap, put, room, cindex = I.newmap, I.put, I.room, I.cindex
-- databases (spec/16 §6.7): db.use { } and db.transaction { }, run by the script's state at both levels. ops:
-- close(db),
-- exec(db, line, sql), intx(db) (a transaction is open); at level 3 they cross the bridge, and the trusted side owns
-- every database it opened, so a signal (no finally runs there) still closes it, which rolls back an open transaction
-- the block runs under M.tpcall, so an error out of it keeps its call trace (spec/10 "Call traces")
function M.dbuse(db, f, ops)
  if type(f) ~= "function" then fail("use needs a block: db.use { db -> … }") end
  local r = table.pack(M.tpcall(f, db))
  local ok, e = pcall(ops.close, db)
  if not r[1] then error(r[2], 0) end
  if not ok then error(e, 0) end
  return r[2]
end
-- the task whose transaction block is open on a database, and how deep (weak: the database or its handle)
do
  local TXOWN = setmetatable({}, {__mode = "k"})
  local MAINTASK = {}
  function M.dbtx(db, f, ops)
    if type(f) ~= "function" then fail("transaction needs a block: db.transaction { … }") end
    local cur = M.SCHED and M.SCHED.current() or MAINTASK
    local o = TXOWN[db]
    if o and o.n > 0 and o.task ~= cur then
      fail(
        "db.transaction: the database is in a transaction block of another task, which its statements would join; give each task its own connection (sqlite.open)"
      )
    end
    local line = select(2, where())
    -- inside a transaction (an outer block, or BEGIN in sql { }): a savepoint, rolled back alone
    local nested = ops.intx(db)
    ops.exec(db, line, nested and "SAVEPOINT dialectsh_tx" or "BEGIN")
    if not o or o.n == 0 then
      o = {task = cur, n = 0}
      TXOWN[db] = o
    end
    o.n = o.n + 1
    local r = table.pack(M.tpcall(f))
    o.n = o.n - 1
    local ok, e = r[1], r[2]
    if ok then
      local iok, open = pcall(ops.intx, db)
      if not iok then
        ok, e = false, open
      elseif not open then
        ok, e = pcall(
          failat,
          line,
          "db.transaction: the block ended the transaction itself (COMMIT or ROLLBACK in sql { }); the block commits when it ends and rolls back on an error: throw to roll back"
        )
      end
    end
    if ok then
      local cok, ce = pcall(ops.exec, db, line, nested and "RELEASE dialectsh_tx" or "COMMIT")
      if cok then return r[2] end
      ok, e = false, ce
    end
    local iok, open = pcall(ops.intx, db)
    if iok and open then
      pcall(ops.exec, db, line, nested and "ROLLBACK TO dialectsh_tx; RELEASE dialectsh_tx" or "ROLLBACK")
    end
    error(e, 0)
  end
end
-- Bytes (spec/16 L2): Bytes.of(…); the kind itself is lib/pure/dbytes.lua
do
  local BC = {__name = "Bytes"}
  M.register(BC, {
    name = "Bytes class",
    m = {of = function(_, ...) return M.ext("dbytes").of(...) end},
    arity = {},
    str = function() return "Bytes" end
  })
  D.Bytes = setmetatable({}, BC)
end
-- prelude objects and functions of spec/16 (L5) that come with later packages: each is a name now, and any use of it
-- (a call, a member, a method) says so
-- File (spec/16 §3): File(p), File.createTemp(…), File.createTempDir(…), File.withTempDir { }; the kind itself is
-- lib/pure/dfile.lua. Effects go to M.hostfs(op, …): the trusted runtime (lib/rt/dsh_file.lua), or the bridge at level
-- 3
M.hostfs = function() fail("files are not available here") end
do
  local FC = {__name = "File"}
  FC.__call = function(_, p, ...)
    if select("#", ...) > 0 then fail("File takes one path: File(\"dir\") / \"name\" joins more") end
    return M.ext("dfile").make(p)
  end
  M.register(FC, {
    name = "File class",
    str = function() return "File" end,
    anyopts = false,
    m = setmetatable({}, {
      __index = function(_, k)
        local f = M.ext("dfile").CM[k]
        return f
      end
    }),
    opts = setmetatable({}, {__index = function(_, k) return M.ext("dfile").copts[k] end}),
    hint = function(n)
      return n == "createTempFile" and "; dialectsh script says File.createTemp(prefix = …)" or ""
    end,
    members = function() return {m = M.ext("dfile").CM} end
  })
  D.File = setmetatable({}, FC)
end
-- async tasks (spec/16 §8): lib/pure/dasync.lua over lib/pure/dsched.lua, loaded on first use. The host gives
-- M.hostschedio() and may give M.hostasyncok() (why async is refused here) and M.onsched(sched)
M.dschedlib = function() return host.lib("dsched") end
M.hostschedio = function() fail("async tasks are not available here") end
for n in ("async awaitAll scope withTimeout"):gmatch("%S+") do
  D[n] = function(...) return M.ext("dasync")[n](...) end
end
-- the prelude objects of the small library (spec/16 §6): a name now, its module loaded on first use
-- (lib/pure/drandom.lua,
-- dmath.lua); the object stands for the module's, whose registered members answer
do
  local function lazy(n, get, callable)
    local mt = {__name = n}
    local s = {name = n, str = function() return n end}
    local function real()
      local o = get()
      return o, OBJ[getmetatable(o)]
    end
    -- Only constructors forward calls. Other calls must fail at the script's own call site.
    if callable then
      mt.__call = function(_, ...) return (real())(...) end
    end
    s.m = setmetatable({}, {
      __index = function(_, k)
        local o, rs = real()
        local f = rs.m and rs.m[k]
        if f then return function(_, ...) return f(o, ...) end end
      end
    })
    s.arity = setmetatable({}, {
      __index = function(_, k)
        local _, rs = real()
        return rs.arity and rs.arity[k]
      end
    })
    s.opts = setmetatable({}, {
      __index = function(_, k)
        local _, rs = real()
        return rs.opts and rs.opts[k]
      end
    })
    s.any = function(_, k) return D.get((real()), k) end
    s.member = function(_, k) return M.member((real()), k) end
    s.hint = function(k)
      local _, rs = real()
      return rs.hint and rs.hint(k) or ""
    end
    -- the real module's spec, for the prompt's completion
    s.members = function()
      local _, rs = real()
      return rs
    end
    M.register(mt, s)
    D[n] = setmetatable({}, mt)
  end
  lazy("Random", function() return M.ext("drandom").Random end, true)
  lazy("SecureRandom", function() return M.ext("drandom").SecureRandom end)
  lazy("math", function() return M.ext("dmath") end)
  -- Table (spec/16 §15.3): its sources, lib/pure/dtable.lua
  lazy("Table", function() return M.ext("dtable").Table end)
  -- http, digest, hmac (spec/16 §5, §6.1): lib/pure/dnet.lua; effects through M.hosthttp (lib/rt/dsh_http.lua, or the
  -- bridge)
  lazy("http", function() return M.ext("dnet").http end)
  function D.digest(a, x) return M.ext("dnet").digest(a, x) end
  function D.hmac(a, k, x) return M.ext("dnet").hmac(a, k, x) end
  M.hosthttp = function() fail("http is not available here") end
  function D.uuid() return M.ext("drandom").uuid() end
  function D.uuid7() return M.ext("drandom").uuid7() end
  -- percent-encoding of one URL component (RFC 3986: the unreserved characters stay; a space is %20, '+' is %2B), as
  -- JavaScript's encodeURIComponent. A whole URL is not encoded (its '/', '?' and '&' would be); http's query and form
  -- options encode their parts already
  function D.urlEncode(x, ...)
    if select("#", ...) > 0 then fail("urlEncode takes one value: the text of one URL component") end
    if isnum(x) or type(x) == "boolean" then x = M.shown(x) end
    if type(x) ~= "string" then fail("urlEncode takes text (one URL component), not " .. kind(x)) end
    local _, k = x:gsub("[^A-Za-z0-9%-%._~]", "")
    room(#x + 2 * k, "urlEncode")
    return (x:gsub("[^A-Za-z0-9%-%._~]", function(c) return fmt("%%%02X", c:byte()) end))
  end
  -- the reverse: every %XX becomes its byte; '+' stays '+' (form decoding is not guessed); a '%' without two hex digits
  -- is an error
  function D.urlDecode(x, ...)
    if select("#", ...) > 0 then fail("urlDecode takes one value: the text of one URL component") end
    if type(x) ~= "string" then fail("urlDecode takes text, not " .. kind(x)) end
    local i = x:find("%%")
    while i do
      if not x:sub(i + 1, i + 2):match("^%x%x$") then
        fail("urlDecode: the '%' at offset " .. cindex(x, i) .. " is not followed by two hex digits")
      end
      i = x:find("%%", i + 3)
    end
    return (x:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
  end
  -- isTty("stdin" | "stdout" | "stderr"): whether that stream of the script is a terminal (stdin.isTty() too)
  local TTYFD = {stdin = 0, stdout = 1, stderr = 2}
  function D.isTty(x, ...)
    if select("#", ...) > 0 or TTYFD[x] == nil then
      fail("isTty takes the stream to ask about: isTty(\"stdin\"), isTty(\"stdout\") or isTty(\"stderr\")")
    end
    return M.hoststdin("tty", TTYFD[x])
  end
  -- readSecret(prompt): a line typed at the terminal without echo (a password); the prompt goes to standard error.
  -- Refused when standard input is no terminal: a secret from a pipe or a file is read as text (stdin.readLine())
  function D.readSecret(p, ...)
    if select("#", ...) > 0 then fail("readSecret takes one value: the prompt") end
    if p == nil then p = "" end
    if type(p) ~= "string" then fail("readSecret takes the prompt as text, not " .. kind(p)) end
    return M.hoststdin("secret", p)
  end
  -- cli(args) { … } (lib/dsh/cli.lua): its declarations, the arguments, and the script's print, eprintln and exit
  -- in a task script (spec.tasks) outside a task body, cli takes the options before the first task name and leaves the
  -- rest to the task runner (spec/16 §6.5): d.taskargs, which __d.finish gives it
  function D.cli(spec, argv, print, eprint, exit, d)
    local inside = d and (d.intask or 0) > 0
    local top = spec.tasks and d and not inside
    if inside and argv == d.args then argv = d.B.task.values() end
    local rec, rest = M.ext("dcli").run(spec, argv, print, eprint, exit, top)
    if top then d.taskargs = rest end
    return rec
  end
  -- the host's random bytes (getrandom): lib/rt/dsh.lua, and at level 3 the bridge
  M.hostrandom = function() fail("random numbers are not available here") end
  M.hostu7 = function() fail("uuid7 is not available here") end
  M.hosttoascii = function() fail("toAscii is not available here") end
  -- script: the running script's facts, from the host (M.hostscript() -> {file =, dir =, name =, pid =, ppid =}; level
  -- 3: copied in)
  local SC = {__name = "script"}
  local function fact(k) return function() return M.hostscript()[k] end end
  -- script.file and script.dir are Files (spec/16 §6.3); null for -c and the prompt
  local function ffact(k)
    return function()
      local p = M.hostscript()[k]
      if p == nil then return nil end
      return M.ext("dfile").new(p)
    end
  end
  M.hostscript = function() fail("script is not available here") end
  local SCH = "; script has the properties file, dir, name, pid and ppid"
  M.register(SC, {
    name = "script",
    get = {file = ffact("file"), dir = ffact("dir"), name = fact("name"), pid = fact("pid"), ppid = fact("ppid")},
    any = function(_, k)
      fail("script has no property '" .. tostring(k) .. "'" .. SCH
        .. (k == "path" and "; the file's path is script.file" or ""))
    end,
    hint = function(k)
      return (k == "dir" or k == "file" or k == "name" or k == "pid" or k == "ppid")
          and "; it is a property: write script." .. k
        or SCH
    end,
    str = function() return "script" end
  })
  D.script = setmetatable({}, SC)
end
-- data classes: a record is a map with cls (the name, for messages), cid (the declaration: equality and copy go by it)
-- and
-- the declaration's var fields (CLS[cid].var; the others are read-only). cid is a string the compiler makes unique per
-- declaration in this process, so it crosses to the other level and back unchanged.
local CLS = {}
-- ty: the declared types of the properties (name -> spec), checked when a var property changes and in copy()
local function regclass(cid, vars, ty)
  local c = CLS[cid]
  if c then
    if ty and not c.ty then c.ty = ty end
    return c
  end
  c = {var = {}, vars = vars, ty = ty}
  for f in vars:gmatch("%S+") do c.var[f] = true end
  CLS[cid] = c
  return c
end
M.regclass = regclass
function M.classvars(cid)
  local c = CLS[cid]
  return c and c.vars or ""
end
function D.rec(cls, cid, vars, keys, ...)
  regclass(cid, vars, keys.ty)
  local m = newmap()
  for i, k in ipairs(keys) do put(m, k, (select(i, ...))) end
  m.cls, m.cid = cls, cid
  return m
end
-- a hoisted function that uses top-level vals: a stub until the line that gives the last of them its value has run
local EARLY = setmetatable({}, {__mode = "k"})
-- (the stub and D.define's are the function to a map's method and a declared type: M.fnlike)
function D.early(n, dep, line, fn)
  local e = {fn = fn}
  local function stub(...)
    if e.ok then return e.fn(...) end
    fail("'" .. n .. "' is called before line " .. line .. " has run: it uses '" .. dep
      .. "', which gets its value there")
  end
  EARLY[stub] = e
  return M.fnlike(stub, fn)
end
-- a function of a block named by another before its definition: called before the definition has run, an error
-- (__d.define fills it in: a value taken before is the function afterwards, and === holds)
local LATER = setmetatable({}, {__mode = "k"})
-- (need, np: the arguments a call must give and the parameters, so a declared function type and a map's method see
-- them before the definition has run)
function D.notyet(n, line, need, np, defs)
  local e = {}
  local function stub(...)
    if e.fn then return e.fn(...) end
    fail("'" .. n .. "' is called before its definition" .. (line and " on line " .. line or "") .. " has run")
  end
  LATER[stub] = e
  if need then D.need(stub, need) end
  if np == 1 then D.itl(stub) end
  if defs then D.defs(stub, defs) end
  return stub
end
function D.define(stub, fn)
  LATER[stub].fn = fn
  return M.fnlike(stub, fn)
end
function D.ready(f)
  local e = EARLY[f]
  if e then e.ok = true end
  return f
end
-- the same function before and after: === holds
function D.same(a, b) return rawequal(a, b) and mtype(a) == mtype(b) end
-- 1 === 1.0 is false (Lua's raw equality is by value)
-- null is no Boolean either: a missing key or a misspelled option would be a quiet "no"
function D.b(x)
  if x == true or x == false then return x end
  if x == nil then
    fail("a condition needs a Boolean, not null; write x == true, x ?: false, or x != null")
  end
  fail("a condition needs a Boolean, not " .. kind(x)
    .. (isnum(x) and "; compare it: x != 0" or type(x) == "string" and "; test it: s.isEmpty()"
      or ismap(x) and x.cls and "; test it: x != null" or (islist(x) or ismap(x)) and "; test it: x.isEmpty()" or ""))
end
return {CLS = CLS, regclass = regclass}
end
