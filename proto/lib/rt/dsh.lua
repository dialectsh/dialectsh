-- SPDX-License-Identifier: MIT
-- runtime of dsh scripts: 0-based lists, ordered maps, operators, members, sql blocks. MIT
-- Trusted Lua. Compiled scripts reach it only as `__d` (and the sh library as `__sh`); see lib/fe_dsh.lua, spec/10-dsh.md.
-- The pure part (values, operators, members, JSON, loops, try) is lib/rt/dshcore.lua; level 3 runs it in the script's own state (lib/rt/dsh3.lua).
local R, vp = R, vp
local type, select, tostring, getmetatable, setmetatable, concat, mtype = type, select, tostring, getmetatable, setmetatable, table.concat, math.type
local DB, CURSOR = {__name = "database"}, {__name = "sql cursor"}
local MYSRC = debug.getinfo(1, "S").source
local untrusted = vp.untrusted
local USW, cursoriter
-- the sources of the runtime halves of library blocks (rt_NAME.lua from DSH_BLOCK_PATH): like the runtime's own, they
-- are never the place a message names (DM.failat names the script's line)
local HALVES = {}
-- the script's line, for messages raised here: while a separate state (level 3) runs the script, its line; else this state's
local function where()
  if untrusted() then
    USW = USW or require("usand").where
    local w = USW()
    if w then
      local s, l = w:match("^(.*):(%d+)$")
      if s then
        return s, math.tointeger(l)
      end
    end
  end
  for l = 2, 60 do local i = debug.getinfo(l, "Sl") if not i then return nil end
    if i.what ~= "C" and i.source ~= MYSRC and i.currentline > 0 and not i.source:find("/lib/rt/", 1, true) and not HALVES[i.source] then
      -- the whole name (short_src cuts a long one to "...tail")
      local c = i.source:sub(1, 1) return (c == "@" or c == "=") and i.source:sub(2) or i.short_src, i.currentline end end end
local CORESRC = assert(vp.libread(DSH_LIB .. "/rt/dshcore.lua"))
local M = assert(load(CORESRC, "@" .. DSH_LIB .. "/rt/dshcore.lua", "t"))({where = where, untrusted = untrusted, arity = function(f)
  local i = debug.getinfo(f, "Su") if i.what ~= "Lua" or i.isvararg then
    return nil
  end local n = 0 for j = 1, i.nparams do
    if not debug.getlocal(f, j):find("^__tr%d*$") then
      n = n + 1
    end
  end return n
end, json = function()
  return R.pure("jsontext")
end, lib = function(n)
  return R.pure(n)
end, numtext = function()
  return R.pure("numtext")
end, ucase = function()
  return R.pure("ucase")
end, source = CORESRC, trace = function(e, ...)
  local fr = R.need("sh").capture(e, ...) return fr
end,
  libtext = function(n) return R.readlib("pure/" .. n .. ".lua") end,
  libchunk = function(n, t) return R.loadmain(assert(load(t, "@" .. DSH_LIB .. "/rt/../pure/" .. n .. ".lua", "t"))) end,
  iter = function(_, m) if m == CURSOR then return cursoriter end end})
-- a Rational crosses to a strand as its contents and is interned again there (lib/pure/dshnum.lua loads this file in a
-- state that has not yet)
if vp.xtype then vp.xtype(M.BOX, "dshnum.Rational") end
-- sh.main runs dsh under a policy in this state, or in a state of its own (level 3): spec/10-dsh.md "Untrusted dialectsh"
M.untrusted = "level 2"
local D, kind, str, fail, failat, newlist, newmap, put, tolist, PBOX, MAXSTR, STREAMCLOSE = M.D, M.kind, M.str, M.fail, M.failat, M.newlist, M.newmap,
    M.put, M.tolist, M.PBOX, M.MAXSTR, M.STREAMCLOSE
local MM, lua = D.M, D.lua
M.DB, M.CURSOR = DB, CURSOR
-- the File API's effects and the codecs (spec/16 §3, §4): lib/rt/dsh_file.lua, loaded on first use
local FS
function M.hostfs(op, ...) FS = FS or R.need("dsh_file")(M) return FS(op, ...) end
-- http and the hashes (spec/16 §5, §6.1): lib/rt/dsh_http.lua, loaded on first use
local HT
function M.hosthttp(op, ...) HT = HT or R.need("dsh_http")(M) return HT(op, ...) end
-- async tasks (spec/16 §8): the scheduler (lib/pure/dsched.lua, made by lib/pure/dasync.lua on the first async) waits
-- with vp.waitset. Every blocking wait of the runtime (commands, http) goes through M.hostwait: a fiber suspends, main
-- code with live fibers runs the loop, else it blocks as before. YCO: the coroutines in which level 3 runs a blocking
-- operation of a fiber (lib/rt/dsh3.lua): their waits yield to it
local SCH
M.YCO = setmetatable({}, {__mode = "k"})
local YCO = M.YCO
M.hostschedio = function() return {waitset = vp.waitset, now = vp.now, onsignal = function() R.checksig(R.cur) end,
  reap = function(ids)
    R.reap(ids, 15, 2)
  end, mask = vp.mask, control = function(e)
    return M.control(e) and not (type(e) == "table" and e.k == "cancel")
  end}
end
function M.onsched(s) SCH = s end
M.YCANCEL = {}
function M.hostwait(c)
  if YCO[coroutine.running()] then local a, b, w = coroutine.yield(c) if a == M.YCANCEL then error({k = "cancel", msg = "cancelled"}, 0) end return a, b, w end
  if SCH and SCH.active() then return SCH.wait(c) end
  return vp.waitset(c) end
-- true when a wait with a test (cond.test) can end: a task or the loop of main code with tasks runs it
function M.hostcanwait() return YCO[coroutine.running()] ~= nil or (SCH ~= nil and SCH.active()) end
local FW = {wait = M.hostwait,
  active = function() return YCO[coroutine.running()] ~= nil or (SCH ~= nil and SCH.active()) end,
  infiber = function() local y = YCO[coroutine.running()] if y ~= nil then return y.fiber end return SCH ~= nil and SCH.current() ~= nil end,
  own = function(close)
    local y = YCO[coroutine.running()]
    if y then
      y.owned = y.owned or {} y.owned[#y.owned + 1] = close
      return
    end
    if SCH then
      SCH.own(close)
    end
  end}

-- sqlite ----------------------------------------------------------------------------------
-- SQLite opens every file (database and journal) through hook(): the runtime's open, so a policy sees each one,
-- and the descriptor lives in the strand's own table (core/mod_sqlite.c, VFS "dsh"). Untrusted, the bytes it writes
-- count against the library write budget, as the File API's do.
local SQ
local function sq() if not SQ then SQ = require("dsql")
    SQ.hook(function(path, mode, ask)
      -- ask: the file will not be opened (it is missing, or a link), but the policy is asked first, so its
      -- answer comes before what is there shows
      if ask then
        local ok, e = R.askopen(R.cur, path, mode == "r" and "<" or "<>")
        if e == true then
          return nil, path .. ": denied by policy"
        end
        return true
      end
      local fd, e = R.open(R.cur, path, mode, mode == "r" and "<" or "<>")
      if e == true then return nil, path .. ": denied by policy" end
      if not fd then return nil, path .. ": " .. tostring(e) end
      -- untrusted: the file's writes (database and journal) count against the library write budget (spec/16 §1)
      return fd, untrusted() and R.writelimit() or nil end) end
  return SQ end
function M.hostsqlite(path, mode) return sq().open(path, mode, MAXSTR, R.sqlmemory()) end
local DBM = {}
DB.__index = DBM
DB.__close = function(d) if d.h then d.h:close() d.h = nil end if d.reg then M.disown(d.reg, d) d.reg = nil end end
function DBM.close(d) DB.__close(d) end
function DBM.busyTimeout(d, s)
  if not M.isnum(s) then
    fail("busyTimeout needs seconds")
  end s = M.todouble(s)
  if s < 0 then
    fail("busyTimeout needs seconds")
  end
  if not d.h then
    fail("the database is closed")
  end d.h:busy(math.floor(math.min(s, 3600) * 1000))
end   -- the native side clamps to an hour too
local function intx(d) if not d.h then fail("the database is closed") end return d.h:intx() end
M.register(DB, {name = "database", m = DBM, arity = {close = 0, busyTimeout = 1, use = 1, transaction = 1}, get = {path = function(d)
  return d.path
end, inTransaction = intx}, str = function(d)
  return "database " .. d.path
end})
-- db.function, db.aggregate, db.collation and the other callbacks, db.backup (spec/16 §6.7 "Callbacks")
R.need("dsh_sqlcb")(M, DBM, DB, M.objects[DB].arity)
M.register(CURSOR, {name = "sql cursor"})
local function opendb(path, mode)
  if type(path) ~= "string" then fail("sqlite.open needs a file name") end
  mode = mode or "rwc"
  if mode ~= "r" and mode ~= "rw" and mode ~= "rwc" then fail("sqlite.open: mode is \"r\", \"rw\" or \"rwc\"") end
  local h, e = sq().open(path, mode, MAXSTR, R.sqlmemory())
  if not h then fail("sqlite.open: " .. path .. ": " .. tostring(e)) end
  -- an owned object (spec/16 L3): closed however the script ends, at level 3 too (spec/16 §6.7)
  local d = setmetatable({h = h, path = path}, DB)
  d.reg = M.own(d, function() DB.__close(d) end)
  return d end
-- the elements of x in ($xs), as JSON: scalars only, at most INMAX
local INMAX = 1000000
local function inlist(l, line)
  -- at least this many bytes of JSON text (3 a text with its quotes and comma, 24 another value): past the
  -- connection's length limit SQLite would refuse it, so it is refused before it is made
  local size, lim = 2, sq().restricted() and MAXSTR or 1000000000
  if l.n > INMAX then
    failat(line, "sql: a list of " .. l.n .. " values in IN ( ) is more than " .. INMAX .. "; put them in a table (a temp table) and join it")
  end
  local o = newlist(l.n)
  for i = 1, l.n do local v = l[i] local t = type(v)
    if M.israt(v) then
      if not M.finite(v) then
        failat(line, "sql: IN ( ): element " .. (i - 1) .. ", the fraction " .. M.numstr(v) .. ", has no decimal form; write x.decimal(n) or x.toDouble()")
      end v = M.todouble(v) t = type(v)
    end
    if t == "number" and (v ~= v or v == math.huge or v == -math.huge) then
      failat(line, "sql: IN ( ): element " .. (i - 1) .. " is " .. str(v) .. ", which SQLite cannot hold")
    end
    if not (v == nil or t == "string" or t == "number" or t == "boolean") then
      failat(line, "sql: IN ( ): element " .. (i - 1) .. " is " .. kind(v) .. "; the list holds values (text, numbers, Booleans, null)")
    end
    size = size + (t == "string" and #v + 3 or 24)
    if size > lim then
      failat(line, "sql: the list in IN ( ) is more than " .. (lim % (1 << 20) == 0 and (lim >> 20) .. " MiB" or lim .. " bytes")
          .. " as one JSON text, the most SQLite takes here; put the values in a table (a temp table) and join it")
    end
    -- the list goes to SQLite as one JSON text, which holds only UTF-8 text. utf8.len alone: a pattern scan for
    -- non-ASCII bytes first took five times as long (0.45 s for 60 MB)
    if t == "string" and not utf8.len(v) then
      failat(line, "sql: IN ( ): element " .. (i - 1)
          .. " is text that is not UTF-8, which the list (one JSON text) cannot carry; bind it alone (x = $v), or convert it first")
    end
    o[i] = v end
  return M.tojson(o) end
-- the text of a block: pieces and __d.P(value) boxes -> sql with '?', the values
local function sqltext(db, line, ...)
  if getmetatable(db) ~= DB then fail("sql(db): " .. kind(db) .. " is not a database") end
  if not db.h then fail("sql: the database is closed") end
  local n, text, params, np = select("#", ...), {}, {}, 0
  for i = 1, n do local x = select(i, ...)
    if getmetatable(x) == PBOX then local v = x[1] local t = type(v)
      -- a decimal (0.1, as a REAL reads back) is REAL; a fraction with no decimal form would be rounded quietly
      if M.israt(v) and not M.finite(v) then
        failat(line, "sql: the fraction " .. M.numstr(v)
            .. " has no decimal form, so it cannot be a parameter (SQLite has integers and REAL); write x.decimal(n), x.toDouble(), or x.toString() for TEXT")
      end
      if M.israt(v) then v = M.todouble(v) t = type(v) end
      -- SQLite has no NaN: it would be stored as NULL and read back as null
      if v ~= v then
        failat(line, "sql: parameter " .. (np + 1)
            .. " is NaN, which SQLite stores as NULL (it reads back as null); write null for no value (x != x is true for NaN only)")
      end
      -- x in ($xs): the list is one JSON text, read back by json_each, so the SQL text does not grow with it (spec/16 §6.7)
      if x[2] and M.islist(v) then np = np + 1 params[np] = inlist(v, line) text[#text + 1] = "SELECT value FROM json_each(?)"
      else
        if not (v == nil or t == "string" or t == "number" or t == "boolean") then
          failat(line, "sql: " .. kind(v) .. " cannot be a parameter"
              .. (M.islist(v) and "; a list is a parameter only as the whole of an IN list: x in ($xs)" or ""))
        end
        np = np + 1 params[np] = v text[#text + 1] = "?" end
    else text[#text + 1] = x end end
  return concat(text), params, np end
local function sqlfail(sql, line, msg, off)
  local l = line
  if mtype(off) == "integer" and off >= 0 then
    off = sql:match("^%s*()", off + 1) - 1
    local _, c = sql:sub(1, off):gsub("\n", "") l = line + c
  end
  failat(l, "sql: " .. tostring(msg)) end
-- an INTEGER is an Int (both have 64 bits); a REAL is the exact number of its shortest decimal
-- text (0.1 is the literal 0.1), a Double when that does not fit
local function real(v) if v ~= v or v == math.huge or v == -math.huge then return v end return M.parse(M.numstr(v)) or v end
-- a row: r.name of a missing column is an error
local function rowmap(names, row)
  local m = newmap()
  for c = 1, names.n do
    local v = row[c]
    if mtype(v) == "float" then
      v = real(v)
    end put(m, names[c], v)
  end m.cols = true
  return m
end
local function dupname(names) local seen = {} for c = 1, names.n do local k = names[c] if seen[k] then return k end seen[k] = true end end
local function sqlrun(db, line, ...)
  local sql, params, np = sqltext(db, line, ...)
  local names, rows, e = db.h:exec(sql, params, np)
  if not names then sqlfail(sql, line, rows, e) end
  local out = newlist(#rows)
  out.rows = names.n
  out.dup = dupname(names)
  -- Keep the count for size and the distinct names for scalar(). No row map can represent this result.
  if out.dup then
    local columns = newmap()
    for c = 1, names.n do put(columns, names[c], nil) end
    out.columns = columns
    return out end
  -- each row is dropped once its map is made, so the two are not held whole at once
  for r = 1, #rows do out[r] = rowmap(names, rows[r]) rows[r] = nil end
  return out end
-- db.use { }, db.transaction { } (lib/rt/dshcore.lua M.dbuse, M.dbtx; level 3 runs them in the script's state)
local DBOPS = {close = function(d) DB.__close(d) end, exec = function(d, line, s) sqlrun(d, line or 0, s) end, intx = intx}
function DBM.use(d, f) return M.dbuse(d, f, DBOPS) end
function DBM.transaction(d, f) return M.dbtx(d, f, DBOPS) end
-- for (row in sql { … }): the rows of the last statement one at a time; a break closes the cursor
local function sqlrows(db, line, ...)
  local sql, params, np = sqltext(db, line, ...)
  local names, cur, off = db.h:iter(sql, params, np)
  if not names then sqlfail(sql, line, cur, off) end
  local c = setmetatable({names = names, cur = cur or nil, sql = sql, line = line + select(2, sql:sub(1, off or 0):gsub("\n", ""))}, CURSOR)
  local dup = dupname(names)
  if dup ~= nil then CURSOR.__close(c) failat(c.line, M.dupcol(dup, "a for loop over the rows")) end
  return c end
CURSOR.__close = function(c) if c.cur then c.cur:close() c.cur = nil end end
-- tables (spec/16 §15.3, §15.8; lib/pure/dtable.lua over lib/rt/tsrc.lua) -----------------------------------------
-- The sources and sinks are tsrc's; these are the host's calls the adapter makes (M.host…), the same at level 3, where
-- lib/rt/dsh3.lua hands them streams as handles and the sinks' rows in bounded calls. Their errors are the script's
-- (a store error's text; a SQL error with the block's line)
local TS
local function tsrc() TS = TS or R.need("tsrc") return TS end
local function tsfail(e) if type(e) == "table" and e.tstore then fail(e.msg) end error(e, 0) end
local function tcall(f, ...) local r = table.pack(pcall(f, ...)) if not r[1] then tsfail(r[2]) end return table.unpack(r, 2, r.n) end
-- dsh's text of a datetime cell (RFC 3339, Z for offset 0: spec/16 §15.5), and of a nested cell's dates as tsrc has them
local function dtext(v) return M.ext("ddoc").dtcanon("dt", v.s, v.ns or 0, v.off or 0) end
-- SQLite has no NaN (it would store NULL, which reads back as null): refused, as the sink names the column and row
local function nonan(v) if v ~= v then error("NaN, which SQLite stores as NULL (it reads back as null); write null for no value", 0) end return v end
-- a nested cell's JSON text: dates as dsh writes them (Z for offset 0); a value JSON cannot carry is refused (bytes,
-- NaN, an infinity, text that is not UTF-8), not written as another value (spec/16 §15.8)
local SJ
local function sinkjkind(v)
  local t = type(v)
  if v == nil or v == vp.MISSING then return "null" end
  if t == "boolean" then return "bool" elseif t == "number" then return "number" elseif t == "string" then return "string" end
  local k = v.t
  if k == "rec" then return "map", v.k, function(x) return v.v[x] end end
  if k == "list" then return "list", v.n, function(i) return v[i] end end
  if k == "date" then return "raw", '"' .. dtext(v) .. '"' end
  if k == "fs" then return "raw", tostring(v.n) elseif k == "dur" then return "raw", M.numstr(D.div(v.n, 1000000000)) end
  return nil end
local function sinkjson(v)
  local T = tsrc().T
  local why = T.codec.jbad(v)
  if why then error("a nested cell holds " .. why .. ", which JSON cannot carry", 0) end
  SJ = SJ or T.need("jsontext")
  return SJ.encode(v, sinkjkind) end
local SINKCONV = {datetime = function(v) return dtext(v) end, float = nonan,
  any = function(v)
    local t = type(v)
    if t == "number" then return nonan(v) end
    if t == "table" then if v.t == "date" then return dtext(v) elseif v.t == "rec" or v.t == "list" then return sinkjson(v) end end
    return tsrc().TOSQL.any(v) end}
-- the sink of toSqlite and sql(a = t) { }: open(db, name, cols, types, ifExists) -> an id; add(id, rows) takes
-- positional rows of cells; finish(id) -> rows written; close(id) rolls back what was not finished. Each open sink
-- is owned by the script (its transaction and statement are closed at its end, on a signal or at level 3 when the
-- script's state runs out of memory), and a reused state closes any left (__reset)
local SINKS, nsink = {}, 0
local function sinkclose(id) local h = SINKS[id] if h then SINKS[id] = nil if h.reg then M.disown(h.reg, h) end pcall(h.sk.close) end end
function M.hostsqlsink(op, a, name, cols, types, ie)
  if op == "open" then
    local db = a
    if getmetatable(db) ~= DB then fail("toSqlite: " .. kind(db) .. " is not a database") end
    if not db.h then fail("toSqlite: the database is closed") end
    local T = tsrc().T
    local sc = tcall(T.store.schema, cols, types)
    local sk = tcall(tsrc().sqlsink, db.h, name, sc, {ifExists = ie, conv = SINKCONV})
    nsink = nsink + 1
    local id = nsink
    local h = {sk = sk, s = sc}
    SINKS[id] = h
    h.reg = M.own(h, function() sinkclose(id) end)
    return id end
  local h = SINKS[a]
  if not h then fail("toSqlite: the sink is closed") end
  if op == "schema" then return h.s end
  if op == "add" then local rows = name local n = #rows if n > 0 then tcall(h.sk.add, tsrc().T.store.mkchunk(h.s, rows, n)) end return end
  SINKS[a] = nil
  if h.reg then M.disown(h.reg, h) h.reg = nil end
  if op == "finish" then return tcall(h.sk.finish) end
  h.sk.close() end
-- a state given back to the pool closes the sinks a script left open (the owner's drain closes them first)
R.onreset(function() for id in pairs(SINKS) do sinkclose(id) end end)
-- Table.ls, Table.walk, Table.ps (tsrc: the policy's look and exec events, the held directories); its errors are the
-- store's ({tstore = code, msg, errno}), which the adapter rewords
-- A dry run of ps that answers a status other than 0 is a command failure, as run { ps } gives (status, name ps)
function M.hosttsrc(kind0, o)
  local X = tsrc()
  if kind0 == "ls" then return X.ls(o.path, o.all == true, o.long == true) end
  if kind0 == "walk" then return X.walk(o.path, o.maxDepth == nil and -1 or o.maxDepth, o.type) end
  local ok, st = pcall(X.ps, o.long == true)
  if not ok and type(st) == "table" and st.tstore == "status" and M.CMDERR then
    local f, l = where()
    error(setmetatable({k = "cmd", why = "exit", name = "ps", status = st.status, msg = "the policy answered status "
        .. tostring(st.status), where = f and f .. ":" .. l or nil}, M.CMDERR), 0)
  end
  if not ok then error(st, 0) end
  return st end
-- the rows of a block's last statement as a stream (tsrc's cursor); types: a List or a map, as for CSV
local function luatypes(ty)
  if ty == nil then return nil end
  if M.islist(ty) then local o = {} for i = 1, ty.n do o[i] = ty[i] end return o end
  if getmetatable(ty) == M.MAP then local o = {} for _, k in ipairs(ty.k) do o[k] = ty.v[k] end return o end
  fail("types = is a List of type names or a map from column to type name, not " .. kind(ty)) end
local function sqlstream(db, line, types, ...)
  local sql, params, np = sqltext(db, line, ...)
  local conv = {datetime = function(v, blob) if blob or type(v) ~= "string" then return nil end return M.ext("dtable").textdate(v) end}
  local ok, st = pcall(tsrc().sqlcursor, db.h, sql, params, np, {types = luatypes(types), conv = conv})
  if not ok then
    if type(st) == "table" and st.tstore == "sql" then sqlfail(sql, line, (st.msg:gsub("^sql: ", "")), st.off) end
    tsfail(st) end
  return st end
function cursoriter(c)
  return function()
    if not c.cur then return nil end
    local row, e = c.cur:step()
    if row then return true, rowmap(c.names, row) end
    c.cur = nil
    if e then failat(c.line, "sql: " .. tostring(e)) end
  end, nil, nil, c end

-- objects of the sh library ---------------------------------------------------------------
-- A command is the sh library's, with the answers dsh gives: result() is a map, start() a job, stream() one function.
-- Its failure is a registered object with data properties; a job has wait, kill, detach. Nothing else of them is reachable.
local DC, SQLITE
-- a pipeline's status as bash's pipefail gives it: the stage run() raises for (an earlier one too: make | tee log), else the last one's
local function rstatus(r) local f = r.failed and r.stages and r.stages[r.failed] if f then return f.status, f.signal end return r.status, r.signal end
local function stagesof(l)
  local o = newlist()
  if type(l) == "table" then
    for i, x in ipairs(l) do
      o.n = i o[i] = MM("name", x.name, "status", x.status, "signal", x.signal)
    end
  end
  return o
end
local function shtypes(sh)
  if DC then return end
  local T = sh.types local C, J, ERR = T.C, T.J, T.err
  M.CMDERR = ERR
  local CM = setmetatable({}, {__index = C})
  function CM.result(c)
    local r = C.result(c)
    local st, sg = rstatus(r)
    return MM("stdout", r.stdout, "stderr", r.stderr, "status", st, "signal", sg, "stages", stagesof(r.stages))
  end
  function CM.start(c, pool) if pool ~= nil then fail("start() takes no pool in dialectsh script") end return C.start(c) end
  -- .timeout(null) is no limit, as timeout = null is for http: a cli option left out passes straight in
  function CM.timeout(c, x, b) if x == nil then c.m.timeout = nil return c end return C.timeout(c, x, b) end
  function CM.stream(c, sep) local f, _, _, close = C.stream(c, sep) STREAMCLOSE[f] = close return f end   -- only the function; its closer stays private
  DC = {__index = CM, __name = "command"}
  local verbs = {}
  for w in ("allow ignore timeout capture"):gmatch("%S+") do verbs[w] = function(c, x, b) CM[w](c, lua(x), b) return c end end
  for w in ("cwd env input"):gmatch("%S+") do verbs[w] = function(c, x) CM[w](c, lua(M.textnums(x))) return c end end   -- text: numbers as dsh shows them
  for w in ("run text status ok result start"):gmatch("%S+") do verbs[w] = function(c, x) return CM[w](c, lua(x)) end end
  -- a Sequence of lines (spec/16 §15.3; level 3: lib/rt/dprelude.lua)
  function verbs.stream(c, x) return M.streamseq(CM.stream(c, lua(x))) end
  function verbs.lines(c, x) return D.collect(CM.lines(c, lua(x))) end
  M.register(DC, {name = "command", m = verbs})
  local JR = function(j)
    local r = J.result(j)
    local st, sg = rstatus(r)
    return MM("stdout", r.stdout, "stderr", r.stderr, "status", st, "signal", sg, "stages", stagesof(r.stages))
  end
  M.register(J, {name = "job", hint = function(n)
    if n == "await" or n == "join" or n == "cancel" or n == "get" then
      return "; a job's verbs are wait(), kill(), isDone(), detach(); await() and join() are a task's (async { … })"
    end return ""
  end,
    m = {wait = J.wait, kill = J.kill, detach = J.detach, text = J.text, isDone = J.isDone, lines = function(j, x)
      return D.collect(J.lines(j, lua(x)))
    end, result = JR},
    arity = {wait = 0, kill = 0, detach = 0, text = 0, lines = 1, result = 0, isDone = 0}})
  local function data(k)
    return function(e)
      local v = rawget(e, k)
      local t = type(v)
      if t == "string" or t == "number" or t == "boolean" then
        return v
      end
    end
  end
  local get = {stages = function(e) return stagesof(rawget(e, "stages")) end,
    message = function(e) local nm, msg = rawget(e, "name"), rawget(e, "msg") return (type(nm) == "string" and nm .. ": " or "") .. str(msg) end,
    failures = function(e)
      local f, o = rawget(e, "failures"), newlist()
      if type(f) == "table" then
        for i, x in ipairs(f) do
          if getmetatable(x) == ERR then
            o.n = i o[i] = x
          end
        end
      end
      return o
    end}
  for k in ("status signal name why stage stdout stderr note where"):gmatch("%S+") do get[k] = data(k) end
  get.kind = function() return "command" end   -- like an Error's (spec/10 "Errors"): kind, file, line
  local function at(e) local w = rawget(e, "where") if type(w) == "string" then return w:match("^(.-):(%d+)$") end end
  get.file = function(e) return (at(e)) end
  get.line = function(e) local _, l = at(e) return l and math.tointeger(tonumber(l)) end
  M.register(ERR, {name = "command failure", get = get, str = function(e) local ok, t = pcall(ERR.__tostring, e) return ok and t or "command failure" end})
  local SQM = {open = function(_, path, mode) return opendb(path, mode) end, memory = function() return opendb(":memory:") end}
  SQLITE = {__index = SQM, __name = "sqlite"}
  M.register(SQLITE, {name = "sqlite", m = SQM, str = function() return "sqlite" end})
  M.DC, M.SQLITE = DC, SQLITE
end

-- the small library's host parts (spec/16 §6.1, §6.3) ---------------------------------------
-- n bytes from getrandom(2) (core/mod_sort.c)
function M.hostrandomof(n) return require("dsort").getrandom(n) end
-- sorted() and its kin: the C order when every key is an Int, every one a finite Double, or every one a string
M.sortperm = require("dsort").perm
-- s.toAscii(): the transliteration table of iconv //TRANSLIT (core/translit.c)
M.hosttoascii = require("dtranslit").toascii
-- script.file, dir, name, pid, ppid: the file absolute and resolved (null for -c and the prompt), its directory (the cwd
-- without a file), its name (the file's base name; else $0), the process ids as $$ and $PPID give them
-- file: the resolved path, taken as the script starts (a link changed later does not move it, and no lookup runs later)
function M.scriptfacts(S, args, file)
  local _, pid, _, _, ppid = vp.self()
  local dir = file and (file:match("^(.*)/[^/]*$") or "/") or vp.getcwd()
  if dir == "" then dir = "/" end
  return {file = file, dir = dir, name = file and file:match("[^/]*$") or tostring(args and args[0] or "dialectsh"), pid = pid, ppid = ppid} end

-- env (spec/16 §6.3): toMap() a snapshot sorted by name, remove(name) unsets (its old value, or null), "X" in env, and
-- for ((k, v) in env) over that snapshot. These are calls: env.toMap without () is still the variable toMap
local function envname(n, what) if type(n) ~= "string" then fail(what .. " needs a variable name (a string), not " .. kind(n)) end return n end
local function envmap(e) local ks = {} for k in pairs(e) do ks[#ks + 1] = k end table.sort(ks)
  local m = newmap() for _, k in ipairs(ks) do put(m, k, e[k]) end return m end
M.envmethods = {toMap = envmap, remove = function(e, n) envname(n, "env.remove") local v = e[n] e[n] = nil return v end,
  toTable = function(e) return M.ext("dtable").envtable(envmap(e)) end}
function M.envhas(e, n) return e[envname(n, "'in' env")] ~= nil end
function M.enveach(e) local m = envmap(e) local i = 0 return function() i = i + 1 local k = m.k[i] if k ~= nil then return i, M.entry(k, m.v[k]) end end end

-- one environment per script -------------------------------------------------------------
function M.environment(S, args, sh)
  shtypes(sh)
  local E = sh.environment(S, args)
  -- a new script: what call traces kept of the last one goes (M.traced)
  M.infinish, M.taskerr, M.taskof, M.tasknever = nil, nil, nil, nil
  local P = E.sh
  local inbuf, inpos, ineof = "", 1, false
  -- Return read-ahead to a seekable input before a command inherits it. A pipe keeps its buffer.
  local function command(c)
    local unread = #inbuf - inpos + 1
    if unread > 0 and vp.seek(0, -unread, "cur") then inbuf, inpos = "", 1 end
    return setmetatable(c, DC) end
  -- the sh library as generated code (and block runtimes) see it
  E.sh = setmetatable({cmd = function(...) return command(P.cmd(...)) end, block = function(...) return command(P.block(...)) end}, {__index = P})
  M.register(getmetatable(E.env), {name = "env", any = function(o, n)
    return o[n]
  end, setany = function(o, n, v)
    if M.isnum(v) then
      v = M.argtext(v, "an environment value")
    end o[n] = v
  end, str = function()
    return "env"
  end,
    member = function(o, n)
      if M.envmethods[n] then
        return "()"
      end
      if o[n] ~= nil then
        return ""
      end
    end, m = M.envmethods, arity = {toMap = 0, remove = 1, toTable = 0}, has = M.envhas, each = M.enveach,
    hint = function(n)
      return (n == "get" or n == "getOrDefault") and "; read a variable as env.NAME or env[\"NAME\"] (null when unset): env[\"X\"] ?: default"
          or n == "keys" and "; write env.toMap().keys" or "; env has toMap() and remove(name), and 'in': \"X\" in env"
    end})
  local d = {} for k, v in pairs(D) do d[k] = v end
  local o = E.io.stdout
  M.hostflush = function() o:flush() end
  local defaultdb
  M.hostwrite = function(t) o:write(t) end
  -- a failed write (a full disk, a closed stdout) is the script's error at its line; a signal passes as it is
  local function owrite(...)
    local ok, e = pcall(o.write, o, ...)
    if not ok then
      if type(e) == "string" then
        M.fail((e:gsub("^.-:%d+: ", "")))
      end error(e, 0)
    end
  end
  function d.println(...) local n = select("#", ...) local t = {} for i = 1, n do t[i] = M.shown((select(i, ...))) end owrite(concat(t, " "), "\n") end
  function d.print(...) local n = select("#", ...) local t = {} for i = 1, n do t[i] = M.shown((select(i, ...))) end owrite(concat(t, " ")) end
  local probed   -- the prompt's line that is only a value (xs.size): once per session, how to see it
  function d.probe(v, text) if v ~= nil and type(v) ~= "boolean" and not probed then probed = true o:flush()
      E.io.stderr:write("hint: a line at the prompt does not show its value; " .. (text == "" and "= before an expression shows it (this line has run)"
          or "write = " .. text) .. "\n")
    end
  end
  -- to standard error
  function d.eprintln(...)
    local n = select("#", ...)
    local t = {}
    for i = 1, n do
      t[i] = M.shown((select(i, ...)))
    end o:flush() E.io.stderr:write(concat(t, " "), "\n")
  end
  function d.eprint(...)
    local n = select("#", ...)
    local t = {}
    for i = 1, n do
      t[i] = M.shown((select(i, ...)))
    end o:flush() E.io.stderr:write(concat(t, " "))
  end
  d.env = E.env
  local a = newlist(#args) for i = 1, #args do a[i] = args[i] end d.args = a
  function d.exit(n)
    if n ~= nil and (not M.isint(n) or n < 0 or n > 255) then
      fail("exit needs a status from 0 to 255, not " .. (M.isnum(n) and M.numstr(n) or kind(n)))
    end
    if sh.ending() then
      fail("exit() inside onExit: the script is already ending, with its own status")
    end
    return E.os.exit(n)
  end
  M.unwinding, M.cleanstate = sh.unwinding, sh.cleanstate
  M.hostewrite = function(t) o:flush() E.io.stderr:write(t) end
  function d.onExit(f)
    if type(f) ~= "function" then fail("onExit takes a block: onExit { e -> … } (e.status, e.signal)") end
    if rawget(d.B, "task") and d.B.task.running > 0 then fail("onExit inside a task: register it in the script's body, before the tasks run") end
    local r = sh.onexit(function(st, sg) local e = newmap() put(e, "status", st) put(e, "signal", sg) e.cls, e.cid = "Exit", "exit" return f(e) end)
    if r == nil then fail("onExit inside onExit: the script is already ending") end
    if r == false then fail("onExit works in a script; the prompt has no end to run it at") end end
  function d.glob(p) if M.isnum(p) then p = M.argtext(p) end
    if type(p) == "string" and p:find("**", 1, true) then return M.ext("dfile").globtext(p) end
    return tolist(E.sh.glob(p)) end
  function d.sleep(s) if M.isnum(s) then s = M.finitesecs(M.todouble(s), "sleep") end
    if type(s) == "number" and s >= 0 and SCH and SCH.active() then SCH.wait{ms = s * 1000} return end
    return E.sh.sleep(s) end
  -- async tasks: refused at the prompt and in onExit (spec/16 §8.3); the body's end waits for them (d.finish), any
  -- other end cancels them before the jobs are waited for and onExit runs
  sh.setfiber(FW)
  M.hostasyncok = function()
    if not sh.inscript() then return "async works in a script; at the prompt each line runs on its own" end
    if sh.ending() then return "async inside onExit: the script is already ending" end end
  sh.bodyend(function() if SCH and SCH.nlive > 0 then M.ext("dasync").cancelall() end end)
  -- waitAny(jobs): the first of them to end (design note item 7); polls isDone, sleeping a little longer each round
  function d.waitAny(l)
    if not M.islist(l) or l.n == 0 then fail("waitAny takes a list of jobs: waitAny([a, b])") end
    for i = 1, l.n do
      if getmetatable(l[i]) ~= sh.types.J then
        fail("waitAny: element " .. i .. " is " .. kind(l[i]) .. ", not a job (val j = run { … }.start())")
      end
    end
    local step = 0.002
    for i = 1, l.n do if l[i].detached then fail("waitAny: element " .. i .. " is a detached job: nobody watches it any more") end end
    -- in a task (or main code with tasks) the sleep suspends, so the other tasks go on
    while true do for i = 1, l.n do if sh.types.J.isDone(l[i]) then return l[i] end end d.sleep(step) step = math.min(step * 2, 0.05) end end
  -- the script's standard input, read in this runtime (a buffer above fd 0, read from a position); CRLF ends a line too.
  -- A signal during a read is handled as for a command's stream; a read error is an error, not the end of the input
  local hoststdin, secretheld
  M.hoststdin = function(op, arg)
    -- isTty: whether fd 0, 1 or 2 is a terminal
    if op == "tty" then return vp.isatty(arg) end
    -- readSecret(prompt): one line from the terminal with echo off; the modes come back however the read ends.
    -- At the prompt too: there what was typed or pasted ahead is discarded first, the
    -- editor's unread keys (the session's hook) and the terminal's (TCSAFLUSH), so it never becomes the secret, runs
    -- as a line, or reaches the history; nothing of the read is kept for later either
    if op == "secret" then
      local atprompt = not sh.inscript()
      if not vp.isatty(0) then
        fail("readSecret reads from a terminal, and standard input is not one; give the script its secret another way (env.NAME, or a file only you can read), or read a line of the input: stdin.readLine()")
      end
      -- one task at a time holds the terminal for a secret: another readSecret waits until it is done, so the modes
      -- each one saves and restores are the terminal's own, and its prompt shows when its turn comes
      if secretheld and not M.hostcanwait() then fail("readSecret: another readSecret is reading from the terminal") end
      while secretheld do M.hostwait{test = function() return not secretheld end, what = "readSecret, while another task reads a secret"} end
      local T = require("dtty")
      if atprompt then if R.droptypeahead then R.droptypeahead() end inbuf, inpos, ineof = "", 1, false end
      o:flush() E.io.stderr:write(arg) E.io.stderr:flush()
      secretheld = true
      local before
      local ok, l = pcall(function() before = T.readmode(0, false, true, atprompt) return hoststdin("line") end)
      if before then T.setmode(0, before) end
      if atprompt then inbuf, inpos, ineof = "", 1, false end
      secretheld = false
      E.io.stderr:write("\n") E.io.stderr:flush()
      if not ok then error(l, 0) end
      if l == nil then fail("readSecret: the input ended before a line was typed") end
      return l end
    if not sh.inscript() then fail("stdin is a script's standard input; the prompt has none to give") end
    return hoststdin(op) end
  hoststdin = function(op)
    -- with tasks, a read waits for fd 0 as a suspension point (spec/16 §8.2), and reads only when it has bytes now
    local function ready()
      if not (SCH and SCH.active()) and not YCO[coroutine.running()] then return end
      while true do local r = M.hostwait{fds = {{fd = 0}}, what = "a read of stdin"}
        if r and r[1] then local p = vp.poll({{fd = 0}}, 0) if p and p[1] then return end end end end
    local function more()
      ready()
      local s, e = vp.read(0, 65536)
      if s == nil then R.checksig(R.cur) if e ~= "Interrupted system call" then fail("stdin: " .. tostring(e)) end
      elseif s == "" then ineof = true
      else inbuf = inbuf:sub(inpos) .. s inpos = 1 M.room(#inbuf, "stdin") end end
    if op == "all" then local t = {inbuf:sub(inpos)} local size = #t[1] inbuf, inpos = "", 1
      while not ineof do ready() local s, e = vp.read(0, 65536)
        if s == nil then R.checksig(R.cur) if e ~= "Interrupted system call" then fail("stdin: " .. tostring(e)) end
        elseif s == "" then ineof = true else t[#t + 1] = s size = size + #s M.room(size, "stdin") end end
      return table.concat(t) end
    -- readLine (op "line1") with nothing buffered reads no further than the line's end, as bash's read does, so a
    -- command run after it gets the rest: a file is read ahead and the offset put back, a pipe one byte at a time
    if op == "line1" and inpos > #inbuf and not ineof then
      inbuf, inpos = "", 1
      local function ended(l) if l:byte(-1) == 13 then l = l:sub(1, -2) end return l end
      local at = vp.seek(0, 0, "cur")
      if at then
        while true do ready() local s, e = vp.read(0, 4096)
          if s == nil then R.checksig(R.cur) if e ~= "Interrupted system call" then fail("stdin: " .. tostring(e)) end
          elseif s == "" then ineof = true local l = inbuf inbuf, inpos = "", 1 if l == "" then return nil end return ended(l)
          else local i = s:find("\n", 1, true)
            if i then vp.seek(0, at + i) local l = inbuf .. s:sub(1, i - 1) inbuf, inpos = "", 1 return ended(l) end
            inbuf = inbuf .. s at = at + #s M.room(#inbuf, "stdin") end end end
      local t = {}
      while true do ready() local s, e = vp.read(0, 1)
        if s == nil then R.checksig(R.cur) if e ~= "Interrupted system call" then fail("stdin: " .. tostring(e)) end
        elseif s == "" then ineof = true if not t[1] then return nil end return ended(table.concat(t))
        elseif s == "\n" then return ended(table.concat(t))
        else t[#t + 1] = s if #t % 65536 == 0 then M.room(#t, "stdin") end end end end
    while true do local i = inbuf:find("\n", inpos, true)
      if i then local l = inbuf:sub(inpos, i - 1) inpos = i + 1 if l:byte(-1) == 13 then l = l:sub(1, -2) end return l end
      if ineof then if inpos > #inbuf then return nil end local l = inbuf:sub(inpos) inbuf, inpos = "", 1 return l end
      more() end end
  -- now(), localText (dshcore dates). The local zone is the process's; a script that set env.TZ to another one would get
  -- two answers (its commands see env.TZ), so localText refuses then
  local TZ0 = os.getenv("TZ")
  M.hostwall = vp.wall
  M.hostlocaloff = function(t)
    local v = R.cur.vars.TZ local z = v and v.x and v.v ~= nil and tostring(v.v) or nil
    if z ~= TZ0 then
      M.fail("local time (localText, toEpochLocal) is in the zone dialectsh started in (" .. (TZ0 and "TZ=" .. TZ0 or "no TZ")
          .. "), but the script set " .. (z and "env.TZ = \"" .. z .. "\"" or "env.TZ to null")
          .. ", which its commands see; for that zone ask a command (run { date … }), or work in UTC (utcText, toEpoch with a zone); set env.TZ back for the local zone")
    end
    return vp.localoff(t) end                       -- the offset and the zone's abbreviation (%Z)
  M.hostrandom = M.hostrandomof
  M.hostu7 = require("dsort").u7
  local facts, sfile = nil, S.file and not S.script and vp.realpath(S.file) or nil
  M.hostscript = function() facts = facts or M.scriptfacts(S, args, sfile) return facts end
  d.sqlite = setmetatable({}, SQLITE)
  -- the default database lives as long as the script's state, so it is not an owned object
  local function dbof(db)
    if db == nil then
      if not defaultdb then
        defaultdb = opendb(":memory:") M.disown(defaultdb.reg, defaultdb) defaultdb.reg = nil
      end
      return defaultdb
    end
    return db
  end
  function d.sql(db, line, ...) return sqlrun(dbof(db), line, ...) end
  function d.sqlrows(db, line, ...) return sqlrows(dbof(db), line, ...) end
  -- sql(db) { … }.toTable(types = …), .toStream(…) (spec/16 §15.8)
  function d.sqltable(m, types, db, line, ...) return M.ext("dtable").sqlresult(m, sqlstream(dbof(db), line, types, ...)) end
  -- level 3 (lib/rt/dsh3.lua): the cursor stream, which stays here behind a handle
  function d.sqlstream(db, line, types, ...) return sqlstream(dbof(db), line, types, ...) end
  -- sql(a = t1, b = t2) { … }: a fresh in-memory database, the tables loaded in one transaction each, closed when the
  -- result has been read or the block fails
  function d.sqlover(names, tables, line, ...)
    local TB = M.ext("dtable")
    local db = opendb(":memory:")
    local ok, r = M.tpcall(function(...)
      for i, n in ipairs(names) do TB.load(tables[i], n, db) end
      return TB.sqlresult("toTable", sqlstream(db, line, nil, ...)) end, ...)
    DB.__close(db)
    if not ok then error(r, 0) end
    return r end
  -- the runtime half of a block language: lib/rt/dsh_<name>.lua, new(d, E, M, S), loaded on first use
  local function half(k)
    if vp.libhas(DSH_LIB .. "/rt/dsh_" .. k .. ".lua") then return R.need("dsh_" .. k) end
    if untrusted() then fail("the library block '" .. k .. "' has a runtime half, which does not run untrusted") end
    -- only a name no built-in block has reaches DSH_BLOCK_PATH (R.blockfile: absolute directories, an open event)
    local ok, fn, p = pcall(R.blockfile, "rt_" .. k) if not ok then fail(tostring(fn)) end
    if fn then HALVES["@" .. p] = true return fn() end
    fail("no runtime for the block '" .. k .. "'") end
  d.B = setmetatable({}, {__index = function(t, k) local v = half(k).new(d, E, M, S) rawset(t, k, v) return v end})
  M.regex = function(s) return d.B.re.from(s) end
  -- task(name, deps = …) { }: the options box (spec/16 L1) becomes the map the task engine reads
  local function intask(...) local r = table.pack(...) for i = 1, r.n do local f = r[i] if type(f) == "function" then
      r[i] = function(...) d.intask = (d.intask or 0) + 1 local res = table.pack(M.tpcall(f, ...)) d.intask = d.intask - 1
        if not res[1] then error(res[2], 0) end return table.unpack(res, 2, res.n) end end end return table.unpack(r, 1, r.n) end
  function d.task(name, ...) return d.task0(name, intask(...)) end
  function d.task0(name, o, ...)
    if getmetatable(o) == M.NBOX then
      local m = newmap()
      for _, k in ipairs{"deps", "inputs", "outputs", "desc"} do
        if o[k] ~= nil then
          put(m, k, o[k])
        end
      end
      for k in pairs(o) do if m.i[k] == nil then fail("task " .. str(name) .. ": unknown option '" .. str(k) .. "'") end end o = m end
    return d.B.task.define(name, o, ...) end
  function d.watch(...) return d.B.task.watch(...) end
  function d.test(...) return d.B.task.test(intask(...)) end
  -- emitted on a script's last line
  function d.finish(rest)
    -- the tasks run now: a trace leaves out the top level's line (spec/10 "Call traces")
    M.infinish = true
    if SCH then local e = M.ext("dasync").drain() if e ~= nil then error(e, 0) end end
    if rawget(d.B, "task") then d.B.task.finish(rest or d.taskargs or d.args) end
    M.infinish = nil end
  -- owned objects (spec/16 L3): this script's registry, drained at its end (sh.lua's atend: after tasks and onExit, on
  -- every way out); n3: the count the script's own state drained (level 3). DSH_OWNED shows the count (tests): a
  -- development build only; a release build never reads it
  local owner, prevowner, n3 = M.newowner(), M.owner, 0
  function d.owned(n) if math.type(n) == "integer" and n >= 0 then n3 = n end end
  if sh.atend(function() M.owner = prevowner local k, e = M.drain(owner)
      if not vp.libembedded() and os.getenv("DSH_OWNED") then vp.write(2, "dialectsh: owned objects open at the end: " .. (k + n3) .. "\n") end
      -- wake-ups vp.waitset found only by its safety timeout (spec/16 §8.4; t/dsh/async.sh)
      if not vp.libembedded() and os.getenv("DSH_LOSTWAKE") then vp.write(2, "dialectsh: lostwake " .. vp.counts().lostwake .. "\n") end
      if e ~= nil then error(e, 0) end end) then M.owner = owner end
  d.try = M.try(E.pcall)
  return {__d = d, __sh = E.sh}, E
end
return M
