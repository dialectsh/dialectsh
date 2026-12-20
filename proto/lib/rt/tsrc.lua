-- SPDX-License-Identifier: MIT
-- tsrc.lua: the table sources and sinks of the runtime (spec/05 "Tables and table streams", spec/16 §15.3, §15.8,
-- §15.10): ls, walk, ps and env as streams on the store (lib/pure/tstore.lua), the SQLite cursor and the SQLite
-- insert sink. MIT. Trusted (dfs, dsql, the policy); the frontends' adapters (dsh, nu) name them and convert cells.
--   M.ls(path, all, long) -> stream      name type size modified [mode uid gid nlink ino target]
--   M.walk(path, maxDepth, type) -> stream  path name type size modified depth
--   M.ps(long) -> stream                 pid ppid name status mem virtual cputime [user start command]
--   M.env(S) -> Table                    name value
--   M.sqlcursor(h, sql, params, np, opts) -> stream   the rows of the text's last statement
--   M.sqlsink(h, name, schema, opts) -> sink; M.tosqlite(h, name, x, opts) -> rows written
--   M.types(cols, types) -> one type name a column (the types = rule)
-- Errors are tables {tstore = code, msg = text}: io (with why and errno), policy, status (with status), sql (with
-- off), and the store's codes; a signal raises the runtime's own error. Every descriptor is opened through P.openfd.
local R, vp = R, vp
local type, tostring, pcall, error, ipairs, pairs = type, tostring, pcall, error, ipairs, pairs
local mtype, concat, sort, floor = math.type, table.concat, table.sort, math.floor
local dfs = require("dfs")
local T = R.pure("tstore").all(R.pure)
local S, P = T.store, T.stream
local M = {}
M.T = T
local ENOENT, EACCES, ENOTDIR, ELOOP, ESRCH, ESTALE, ENAMETOOLONG = 2, 13, 20, 40, 3, 116, 36
local WHY = {[ENOENT] = "missing", [EACCES] = "denied", [1] = "denied", [ENOTDIR] = "notDirectory"}
local function fail(code, msg, extra)
  local e = {tstore = code, msg = msg}
  if extra then for k, v in pairs(extra) do e[k] = v end end
  error(e, 0)
end
M.fail = fail
local function iofail(path, msg, no) fail("io", path .. ": " .. tostring(msg), {why = WHY[no] or "other", errno = no}) end

-- the policy (spec/16 §15.10) ------------------------------------------------------------------------------------
local function cur() return R.cur or R.newstate() end
-- the look event of a directory: nothing, or a policy failure
local function look(path, real, op)
  if R.eventmode("look") == "allow" then return end
  local d = R.fileask(cur(), {kind = "look", op = op or "dir", path = path, real = real})
  if d then fail("policy", path .. ": " .. d, {why = "policy", errno = EACCES}) end
end
-- a path that does not resolve: its look asked where it would lead (vp.lexreal nil: the path names nothing, refused
-- alike whatever exists; false: where it leads cannot be told, refused)
local function lexlook(path, op)
  local r = vp.lexreal(path)
  if r == false then fail("policy", path .. ": denied by policy", {why = "policy", errno = EACCES}) end
  if r then look(path, r, op) end
end
-- hold a directory to list, its look asked (a path that does not resolve: asked where it would lead first)
local function holddir(path)
  local plain = R.eventmode("look") == "allow"
  local h, msg, no = P.openfd(dfs.hold, path, true, plain)
  if not h then
    if not plain and (no == ENOENT or no == ENOTDIR or no == ELOOP or no == ENAMETOOLONG) then
      lexlook(path)
      -- the last name may be a link that leads nowhere: where it would lead is asked too, link by link
      M.statfollow(path)
    end
    iofail(path, msg, no)
  end
  if not plain then local ok, e = pcall(look, path, (h:info())) if not ok then h:close() error(e, 0) end end
  return h
end
-- the held directory itself (one descriptor) of a hold, the hold closed
local function dirof(h, path)
  local d, msg, no = P.openfd(h.dir, h)
  h:close()
  if not d then iofail(path, msg, no) end
  return d
end
local function listof(d, path)
  local l, msg, no = P.openfd(d.list, d)
  if not l then iofail(path, msg, no) end
  return l
end
-- poll for a signal (once a directory)
local function poll() R.checksig(R.cur or {}) end
-- for a frontend's own listing (nu's ls and its globs): the held directory and its entries {name, type}, one look
-- asked (the caller closes d; d:statat(name) and d:readlinkat(name) read the entries)
function M.opendir(path)
  poll()
  local d = dirof(holddir(path), path)
  local ok, l = pcall(listof, d, path)
  if not ok then d:close() error(l, 0) end
  return d, l
end
-- one entry, not followed: its facts (pst2) and the hold (the caller closes it; h:readlink() for a link), one look
-- (op "stat") asked; nil when it does not exist
function M.statpath(path)
  local plain = R.eventmode("look") == "allow"
  local h, msg, no = P.openfd(dfs.hold, path, false, plain)
  if not h then
    if not plain and (no == ENOENT or no == ENOTDIR or no == ELOOP or no == ENAMETOOLONG) then lexlook(path, "stat") end
    if no == ENOENT or no == ENOTDIR then return nil end
    iofail(path, msg, no)
  end
  if not plain then local ok, e = pcall(look, path, (h:info()), "stat") if not ok then h:close() error(e, 0) end end
  local st, m2, n2 = h:stat(true)
  if not st then h:close() if n2 == ENOENT or n2 == ENOTDIR then return nil end iofail(path, m2, n2) end
  return st, h
end
-- an entry followed through its links: the facts where it ends, nil when nothing is there. Under a policy each name
-- on the way is asked (look op "stat") before it is read, so a link into a denied tree reads as denied whatever is
-- there (missing, a file or a directory); a denial names path. st, h: statpath's answer for path, if already asked
-- (h is closed here)
function M.statfollow(path, st0, h0)
  if R.eventmode("look") == "allow" then
    if h0 then h0:close() end
    local h, msg, no = P.openfd(dfs.hold, path, true, true)
    if not h then iofail(path, msg, no) end
    local st, m2, n2 = h:stat(false)
    h:close()
    if not st then if n2 == ENOENT or n2 == ENOTDIR or n2 == ELOOP then return nil end iofail(path, m2, n2) end
    return st
  end
  local p = path
  for _ = 1, 40 do
    local ok, st, h = true, st0, h0
    if st0 then st0, h0 = nil, nil else ok, st, h = pcall(M.statpath, p) end
    if not ok then
      if type(st) == "table" and st.tstore == "policy" and p ~= path then st.msg = path .. st.msg:sub(#p + 1) end
      error(st, 0)
    end
    if not st then return nil end
    if st.type ~= "l" then h:close() return st end
    local t, msg, no = h:readlink()
    local real = (h:info())
    h:close()
    if not t then iofail(path, msg, no) end
    if t:byte(1) == 47 then p = t
    else
      local dir = real:match("^(.*)/[^/]*$")
      p = (dir == nil or dir == "") and "/" .. t or dir .. "/" .. t
    end
  end
  return nil
end

-- cells -----------------------------------------------------------------------------------------------------------
local TYPE = {f = "file", d = "dir", l = "symlink", p = "fifo", c = "char", b = "block", s = "socket"}
M.TYPEWORDS = TYPE
local function date(s, ns)
  local off = 0
  local ok, o = pcall(vp.localoff, s) if ok and mtype(o) == "integer" then off = o end
  return {t = "date", s = s, ns = ns or 0, off = off}
end
M.date = date
local LSCOLS = {"name", "type", "size", "modified"}
local LSTYPES = {"string", "string", "filesize", "datetime"}
local LONGCOLS = {"mode", "uid", "gid", "nlink", "ino", "target"}
local LONGTYPES = {"string", "int", "int", "int", "int", "string"}
local function schemaof(cols, types, morec, moret)
  local c, t = {}, {}
  for i, x in ipairs(cols) do c[i] = x t[i] = types[i] end
  if morec then for i, x in ipairs(morec) do c[#c + 1] = x t[#t + 1] = moret[i] end end
  return S.schema(c, t)
end
M.LS = schemaof(LSCOLS, LSTYPES)
M.LSLONG = schemaof(LSCOLS, LSTYPES, LONGCOLS, LONGTYPES)
-- one entry's cells from its stat (and, long, its link target)
local function lsrow(name, st, long, d)
  local r = {name, TYPE[st.type] or "other", st.size, date(st.mtime, st.mtime_ns)}
  if long then
    local target
    if st.type == "l" then target = d:readlinkat(name) end
    r[5] = ("%o"):format(st.mode) r[6] = st.uid r[7] = st.gid r[8] = st.nlink r[9] = st.ino r[10] = target
  end
  return r
end
-- a stream from a row function: nextrow() -> row or nil, at most want rows and S.BYTES a pull
-- partial: a failure after some rows of a chunk gives those rows first and raises on the next pull (walk, as File.walk:
-- a consumer sees every entry read before the failure, whatever the chunk size)
local function rowstream(schema, nextrow, cl, partial)
  local over, err = false, nil
  return P.new(schema, function(want)
    if err then local e = err err = nil error(e, 0) end
    if over then return nil end
    local rows, n = {}, 0
    while n < want do
      local r
      if partial then
        local ok, x = pcall(nextrow)
        if not ok then
          if n == 0 then error(x, 0) end
          over, err = true, x
          break
        end
        r = x
      else r = nextrow() end
      if r == nil then over = true break end
      n = n + 1 rows[n] = r
    end
    if n == 0 then return nil end
    return S.mkchunk(schema, rows, n)
  end, cl)
end
-- a stat of an entry that may be gone: nil when it vanished, else the facts or an error
local function statat(d, name, path)
  local st, msg, no = d:statat(name)
  if st then return st end
  if no == ENOENT or no == ENOTDIR then return nil end
  iofail(path, msg, no)
end

-- ls (one look for the directory: D3, D4) --------------------------------------------------------------------------
function M.ls(path, all, long)
  path = path or "."
  local d = dirof(holddir(path), path)
  local ok, l = pcall(listof, d, path)
  if not ok then d:close() error(l, 0) end
  local i, schema = 0, long and M.LSLONG or M.LS
  return rowstream(schema, function()
    while true do
      i = i + 1
      local e = l[i]
      if not e then return nil end
      local name = e[1]
      if all or name:byte(1) ~= 46 then
        local st = statat(d, name, path)
        if st then return lsrow(name, st, long, d) end
      end
    end
  end, function() d:close() end)
end

-- walk: at most 2 directory descriptors open (the one read and the one entered), whatever the depth -------------
-- The names still to visit are a stack of frames (charged), not open directories. A child is entered by name below
-- the directory being read, never through a link (O_NOFOLLOW) and only if it is still the directory its stat saw
-- (device and inode); the walk climbs back through "..", checked the same way, so it never looks a path up again.
M.WALK = schemaof({"path", "name", "type", "size", "modified", "depth"}, {"string", "string", "string", "filesize", "datetime", "int"})
M.MAXDEPTH = 1000
local function join(a, b) if a:sub(-1) == "/" then return a .. b end return a .. "/" .. b end
local function basename(p) local q = p:gsub("/+$", "") if q == "" then return "/" end return q:match("[^/]*$") end
function M.walk(path, maxd, want)
  path = path or "."
  maxd = maxd or -1
  if want ~= nil and want ~= "file" and want ~= "dir" then fail("arg", "walk: type is \"file\" or \"dir\", not " .. tostring(want)) end
  local h = holddir(path)
  local st0, msg, no = h:stat(false)
  if not st0 then h:close() iofail(path, msg, no) end
  -- type filters on the entry's own type (find -type): "file" is a regular file, "dir" a directory, a link neither
  local function wanted(t) return want == nil or (want == "dir" and t == "d") or (want == "file" and t == "f") end
  local function row(p, name, st, depth) return {p, name, TYPE[st.type] or "other", st.size, date(st.mtime, st.mtime_ns), depth} end
  local root = row(path, basename(path), st0, 0)
  -- maxDepth 0: the root's row only, as File.walk (nothing listed)
  if st0.type ~= "d" or maxd == 0 then
    h:close()
    local done = not wanted(st0.type)
    return rowstream(M.WALK, function() if done then return nil end done = true return root end)
  end
  local tok = S.budget(0)
  -- cur: the directory being read (the top frame's); enter: a child whose row was given, to enter on the next pull
  local cur, stack, enter, started = nil, {}, nil, false
  local function close() if cur then cur:close() cur = nil end stack = {} tok:release() end
  local function charge(l)
    local n = 64 + 40 * #l for _, e in ipairs(l) do n = n + #e[1] + 24 end
    local ok, m = tok:add(n)
    if not ok then fail("memory", "walk: " .. tostring(m)) end
    return n
  end
  local function push(d, p, depth, dev, ino)
    poll()
    local l = listof(d, p)
    stack[#stack + 1] = {l = l, i = 0, p = p, depth = depth, dev = dev, ino = ino, real = (d:info()), bytes = charge(l)}
  end
  local function start()
    started = true
    local d = dirof(h, path)
    cur = d
    push(d, path, 0, st0.dev, st0.ino)
  end
  -- enter the child directory e = {name, p, depth, dev, ino} of the top frame
  local function down(e)
    local fr = stack[#stack]
    if e.depth > M.MAXDEPTH then fail("depth", e.p .. ": walk: deeper than " .. M.MAXDEPTH .. " directories") end
    look(e.p, join(fr.real, e.name))
    local d, msg2, no2 = P.openfd(cur.sub, cur, e.name, e.dev, e.ino)
    -- gone, or replaced (by a link too) since its stat: not entered
    if not d then
      if no2 == ENOENT or no2 == ENOTDIR or no2 == ELOOP or no2 == ESTALE then return end
      iofail(e.p, msg2, no2)
    end
    cur:close() cur = d
    push(d, e.p, e.depth, e.dev, e.ino)
  end
  -- leave the top frame for its parent
  local function up()
    local fr = stack[#stack]
    stack[#stack] = nil
    local held = tok.held and tok:held() or 0
    if held > 0 then tok:add(-math.min(held, fr.bytes)) end
    local pa = stack[#stack]
    if not pa then cur:close() cur = nil return end
    local d, msg2, no2 = P.openfd(cur.sub, cur, "..", pa.dev, pa.ino)
    if not d then
      if no2 == ESTALE then fail("io", fr.p .. ": walk: the directory was moved while it was walked", {why = "other", errno = no2}) end
      iofail(pa.p, msg2, no2)
    end
    cur:close() cur = d
  end
  local function nextrow()
    if not started then start() if wanted("d") then return root end end
    while true do
      if enter then local e = enter enter = nil down(e) end
      local fr = stack[#stack]
      if not fr then return nil end
      fr.i = fr.i + 1
      local e = fr.l[fr.i]
      if not e then up()
      else
        local name = e[1]
        local p = join(fr.p, name)
        local st = statat(cur, name, p)
        if st then
          local isdir = st.type == "d"
          local depth = fr.depth + 1
          if isdir and (maxd < 0 or depth < maxd) then enter = {name = name, p = p, depth = depth, dev = st.dev, ino = st.ino} end
          if wanted(st.type) then return row(p, name, st, depth) end
        end
      end
    end
  end
  local s = rowstream(M.WALK, nextrow, close, true)
  -- the hold is closed with the stream too when it was never read
  local c0 = s.closer.cl
  s.closer.cl = function() if not started then h:close() end return c0() end
  return s
end

-- ps: /proc held once and read relative to it; gated by the exec event alone (D3, N13) ----------------------------
M.PS = schemaof({"pid", "ppid", "name", "status", "mem", "virtual", "cputime"}, {"int", "int", "string", "string", "filesize", "filesize", "duration"})
M.PSLONG = schemaof({"pid", "ppid", "name", "status", "mem", "virtual", "cputime"}, {"int", "int", "string", "string", "filesize", "filesize", "duration"},
  {"user", "start", "command"}, {"string", "datetime", "string"})
local STATUS = {R = "Running", S = "Sleeping", D = "Disk sleep", Z = "Zombie", T = "Stopped", t = "Tracing", X = "Dead", x = "Dead",
  K = "Wakekill", W = "Waking", P = "Parked", I = "Idle"}
M.STATUS = STATUS
local PROCMAX = 1 << 20
-- the policy's answer: nil to go on, or a status (a dry run)
local function execask(argv, cmd)
  if #R.hooks == 0 then return nil end
  local d = R.hook(cur(), {kind = "exec", argv = argv, cmd = cmd})
  if not d then return nil end
  if d.deny then fail("policy", argv[1] .. ": denied by policy" .. (type(d.why) == "string" and ": " .. d.why or ""), {why = "policy", errno = EACCES}) end
  if d.status then return d.status end
  fail("policy", argv[1] .. ": denied by policy: a table source cannot be rewritten", {why = "policy", errno = EACCES})
end
M.execask = execask
-- a file of /proc: its text, or nil when the process ended (or hides from us: hidepid); another failure raises
local function readproc(d, name, max)
  local s, msg, no = P.openfd(d.readat, d, name, max)
  if s then return s end
  if no == ENOENT or no == ESRCH or no == EACCES then return nil end
  iofail("/proc/" .. name, msg, no)
end
-- one process from its stat line (and, long, its cmdline and owner), or nil when it ended meanwhile
local function procrow(d, pid, long, k)
  local s = readproc(d, pid .. "/stat", 4096)
  if not s then return nil end
  local comm, rest = s:match("^%d+ %((.*)%) (.*)$")
  if not comm then return nil end
  local f = {} for x in rest:gmatch("%S+") do f[#f + 1] = x end
  -- f[1] is field 3 of proc(5): field n is f[n - 2]
  local num = function(n) return math.tointeger(tonumber(f[n - 2])) or 0 end
  local cpu = (num(14) + num(15)) * (1000000000 // k.clk)
  local r = {math.tointeger(tonumber(pid)), num(4), comm, STATUS[f[1]] or f[1], num(24) * k.page, num(23), cpu}
  if long then
    local st = statat(d, pid, "/proc/" .. pid)
    if not st then return nil end
    local user = k.users[st.uid]
    if user == nil then user = dfs.username(st.uid) or tostring(st.uid) k.users[st.uid] = user end
    local t = num(22)
    local whole = t // k.clk
    local cmd = readproc(d, pid .. "/cmdline", PROCMAX)
    if cmd == nil then return nil end
    cmd = cmd:gsub("%z+$", ""):gsub("%z", " ")
    if cmd == "" then cmd = comm end
    r[8] = user r[9] = date(k.btime + whole, (t % k.clk) * (1000000000 // k.clk)) r[10] = cmd
  end
  return r
end
M.readproc, M.statat, M.PROCMAX = readproc, statat, PROCMAX
-- the exec event asked, /proc held: d (the caller closes it), the pids in order, k {clk, page, users, btime}; nil
-- when the policy answered status 0 (a dry run: no processes)
function M.procopen(long)
  local st = execask({"ps"}, "builtin-table")
  if st == 0 then return nil end
  if st then fail("status", "ps: the policy answered status " .. st, {status = st}) end
  local h, msg, no = P.openfd(dfs.hold, "/proc", true, true)
  if not h then iofail("/proc", msg, no) end
  local d = dirof(h, "/proc")
  local ok, l = pcall(listof, d, "/proc")
  if not ok then d:close() error(l, 0) end
  local pids = {}
  for _, e in ipairs(l) do if e[1]:find("^%d+$") then pids[#pids + 1] = e[1] end end
  sort(pids, function(a, b) return #a < #b or (#a == #b and a < b) end)
  local clk, page = dfs.sysconf()
  local k = {clk = clk, page = page, users = {}, btime = 0}
  if long then local stat = readproc(d, "stat", PROCMAX) k.btime = stat and math.tointeger(tonumber(stat:match("\nbtime (%d+)"))) or 0 end
  return d, pids, k
end
function M.ps(long)
  local schema = long and M.PSLONG or M.PS
  local d, pids, k = M.procopen(long)
  if not d then return P.new(schema, function() return nil end) end
  local i = 0
  return rowstream(schema, function()
    while true do
      i = i + 1
      local pid = pids[i]
      if not pid then return nil end
      local r = procrow(d, pid, long, k)
      if r then return r end
    end
  end, function() d:close() end)
end

-- env -----------------------------------------------------------------------------------------------------------
M.ENV = schemaof({"name", "value"}, {"string", "string"})
-- S: the state whose environment (what a command started now gets), or a list of "name=value"
function M.env(S0)
  local list = (type(S0) == "table" and S0[1] ~= nil and type(S0[1]) == "string") and S0 or R.environ(S0 or cur())
  local rows = {}
  for _, kv in ipairs(list) do local n, v = kv:match("^([^=]*)=(.*)$") if n then rows[#rows + 1] = {n, v} end end
  sort(rows, function(a, b) return a[1] < b[1] end)
  return S.fromrows(M.ENV, rows)
end

-- types = (spec/16 §15.3): a list in column order, or a map from column name to type ------------------------------
local NAMES = "int float bool string bytes filesize duration datetime any"
local function tyname(t, where)
  if not S.TYPES[t] then
    fail("coltype", where .. ": unknown type " .. (type(t) == "string" and "'" .. t .. "'" or tostring(t)) .. "; the types are " .. NAMES)
  end
  return t
end
-- -> types[j] for every column: the given type, else dflt
function M.types(cols, types, dflt)
  local o = {}
  for j = 1, #cols do o[j] = dflt or "any" end
  if types == nil then return o end
  if type(types) ~= "table" then fail("coltype", "types = is a list of type names or a map from column name to type name") end
  local n = 0 for _ in pairs(types) do n = n + 1 end
  if n == #types then
    if n ~= #cols then fail("coltype", "types = has " .. n .. " type names for " .. #cols .. " columns") end
    for j = 1, n do o[j] = tyname(types[j], "types = [" .. (j - 1) .. "]") end
    return o
  end
  local idx = {} for j, c in ipairs(cols) do idx[c] = j end
  for c, t in pairs(types) do
    local j = idx[c]
    if not j then fail("coltype", "types = names the column '" .. tostring(c) .. "', which is not one of the columns: " .. concat(cols, ", ")) end
    o[j] = tyname(t, "types = [" .. c .. "]")
  end
  return o
end

-- dates as text (a datetime column read from SQLite) ----------------------------------------------------------------
local function days(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end
-- "2026-01-01T10:00:00.5+02:00", "2026-01-01 10:00:00Z", "…+0200" -> a datetime cell, or nil. A text without an offset
-- ("2026-01-01", "2026-01-01 10:00:00") is nil (spec/16 §15.5: no instant), unless utc is true (a frontend that reads
-- it as UTC asks: nu)
function M.parsedate(s, utc)
  if type(s) ~= "string" then return nil end
  local y, mo, d, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
  if not y then return nil end
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  if mo < 1 or mo > 12 or d < 1 or d > 31 then return nil end
  local h, mi, se, ns, off = 0, 0, 0, 0, 0
  if rest == "" and not utc then return nil end
  if rest ~= "" then
    local hh, mm, tail = rest:match("^[T t](%d%d):(%d%d)(.*)$")
    if not hh then return nil end
    h, mi = tonumber(hh), tonumber(mm)
    local ss, t2 = tail:match("^:(%d%d)(.*)$")
    if ss then se = tonumber(ss) tail = t2 end
    local fr, t3 = tail:match("^[.,](%d+)(.*)$")
    if fr then ns = tonumber((fr .. "000000000"):sub(1, 9)) tail = t3 end
    tail = tail:gsub("^ ", "")
    if tail == "" and not utc then return nil end
    if tail == "Z" or tail == "z" then off = 0
    elseif tail ~= "" then
      local sg, oh, om = tail:match("^([+-])(%d%d):?(%d%d)$")
      if not sg then sg, oh = tail:match("^([+-])(%d%d)$") om = "00" end
      if not sg then return nil end
      off = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sg == "-" and -1 or 1)
    end
    if h > 23 or mi > 59 or se > 60 then return nil end
  end
  return {t = "date", s = days(y, mo, d) * 86400 + h * 3600 + mi * 60 + se - off, ns = ns, off = off}
end

-- the SQLite cursor (spec/16 §15.8): the rows of the text's last statement, n a pull ------------------------------
-- What a typed column takes from SQLite (dsh's forms; opts.conv[type] replaces one: fn(v, isblob) -> cell or nil, why)
local function whole(v)
  if mtype(v) == "integer" then
    return v
  end
  if mtype(v) == "float" and v == floor(v) and v >= -2^63 and v < 2^63 then
    return math.tointeger(v)
  end
  return nil
end
local FROMSQL = {
  int = function(v) return whole(v) end,
  float = function(v) if type(v) == "number" then return v + 0.0 end return nil end,
  bool = function(v) if v == 0 or v == 1 then return v == 1 end if v == "true" or v == "false" then return v == "true" end return nil end,
  string = function(v, blob) if type(v) == "string" and not blob then return v end return nil end,
  bytes = function(v) if type(v) == "string" then return v end return nil end,
  filesize = function(v) return whole(v) end,
  -- dsh: a duration is REAL seconds in SQLite (§15.8)
  duration = function(v) if type(v) == "number" then return math.tointeger(floor(v * 1e9 + 0.5)) end return nil end,
  datetime = function(v, blob) if blob then return nil end return M.parsedate(v) end,
}
M.FROMSQL = FROMSQL
local function sqlkind(v, blob)
  if blob then
    return "a BLOB"
  end
  local t = mtype(v)
  return t == "integer" and "an INTEGER" or t == "float" and "a REAL" or "a TEXT"
end
local function shown(v) local s = tostring(v) if #s > 40 then s = s:sub(1, 40) .. "…" end return s end
function M.sqlcursor(h, sql, params, np, opts)
  opts = opts or {}
  local names, c, off = h:iter(sql, params or {}, np or 0)
  if not names then fail("sql", tostring(c), {off = off}) end
  local cols, seen = {}, {}
  for j = 1, names.n do
    local nm = names[j]
    if seen[nm] then if c then c:close() end fail("sqlcol", "sql: two result columns are named '" .. nm .. "'; name one of them with AS") end
    seen[nm] = true cols[j] = nm
  end
  local ok, ty = pcall(M.types, cols, opts.types)
  if not ok then if c then c:close() end error(ty, 0) end
  local schema = S.schema(cols, ty)
  local w, conv = #cols, {}
  for j = 1, w do local t = ty[j] if t ~= "any" then conv[j] = opts.conv and opts.conv[t] or FROMSQL[t] end end
  local s
  if not c then s = P.new(schema, function() return nil end) s.decl = names.decl return s end
  local row = 0
  local function nx(want)
    local rows, n, by = {}, 0, 0
    while n < want and by < S.BYTES do
      local r, k = c:step(true)
      if r == nil then if k ~= nil then fail("sql", tostring(k)) end break end
      row = row + 1
      for j = 1, w do
        local v = r[j]
        if v ~= nil then
          local blob = k:byte(j) == 98
          local f = conv[j]
          if f then
            local x = f(v, blob)
            if x == nil then
              local m = "sql: row " .. (row - 1) .. ", column " .. cols[j] .. ": " .. sqlkind(v, blob) .. " value (" .. (blob and #v
                  .. " bytes" or shown(v)) .. ") is not " .. (ty[j] == "int" and "an int" or "a " .. ty[j])
              -- a date-time text with no offset (SQLite's CURRENT_TIMESTAMP, datetime('now')): name the fix if it is UTC
              if ty[j] == "datetime" and not blob and M.parsedate(v, true) then
                m = m .. " (it has no offset; if it is UTC, as SQLite's CURRENT_TIMESTAMP writes it, add one in the query: select " .. cols[j]
                    .. " || 'Z' as " .. cols[j] .. ")"
              end
              fail("celltype", m)
            end
            r[j] = x
          elseif blob then r[j] = {t = "bin", s = v} end
          if type(v) == "string" then by = by + #v end
        end
      end
      n = n + 1 rows[n] = r
    end
    if n == 0 then return nil end
    return S.mkchunk(schema, rows, n)
  end
  s = P.new(schema, nx, function() c:close() end)
  -- decl: the declared type of each column (a frontend that reads JSON columns, nu)
  s.decl = names.decl
  return s
end

-- the SQLite insert sink (toSqlite; the tables of sql(a = t) { }) ----------------------------------------------------
-- One transaction (a savepoint inside one already open), one prepared statement; the table is made on the first
-- rows (or at the end), so an any column can be declared from them. sink:add(chunk), sink:finish() -> rows written,
-- sink:close() (rolls back what was not finished; never raises). Level 3 feeds it in several calls.
local DECL = {int = "INTEGER", float = "REAL", bool = "BOOLEAN", string = "TEXT", bytes = "BLOB", filesize = "INTEGER", duration = "REAL",
    datetime = "DATETIME"}
M.DECL = DECL
local function quote(id) return '"' .. id:gsub('"', '""') .. '"' end
M.quote = quote
local J
local function jsontext(v) J = J or T.need("jsontext") return J.encode(v, T.codec.jkind) end
local function dtext(v) return T.ops.datetext(v) end
-- a cell's SQL value -> value, isblob (dsh's forms: a duration REAL seconds, a date its RFC 3339 text, nested JSON)
local TOSQL = {
  bytes = function(v) return v, true end,
  duration = function(v) return v / 1e9 end,
  datetime = function(v) return dtext(v) end,
}
local function anysql(v)
  local t = type(v)
  if t ~= "table" then return v end
  local k = v.t
  if k == "bin" then return v.s, true elseif k == "fs" then return v.n elseif k == "dur" then return v.n / 1e9 elseif k == "date" then return dtext(v) end
  return jsontext(v)
end
TOSQL.any = anysql
M.TOSQL = TOSQL
-- the declared type of an any column from its first non-null cell
local function anydecl(v)
  local t = type(v)
  if t == "boolean" then return "BOOLEAN" elseif t == "string" then return "TEXT" end
  if t == "number" then return mtype(v) == "integer" and "INTEGER" or "REAL" end
  local k = v.t
  if k == "rec" or k == "list" then
    return "JSONB"
  elseif k == "bin" then
    return "BLOB"
  elseif k == "fs" then
    return "INTEGER"
  elseif k == "dur" then
    return "REAL"
  elseif k == "date" then
    return "DATETIME"
  end
  return ""
end
local function run(h, sql) local names, e = h:exec(sql, {}, 0) if not names then fail("sql", "sql: " .. tostring(e)) end end
-- opts.ifExists: "fail" (default), "replace", "append"; opts.conv[type]: fn(cell) -> value, isblob; opts.decl[type]
function M.sqlsink(h, name, schema, opts)
  opts = opts or {}
  local ife = opts.ifExists or "fail"
  if ife ~= "fail" and ife ~= "replace" and ife ~= "append" then
    fail("arg", "toSqlite: ifExists is \"fail\", \"replace\" or \"append\", not " .. tostring(ife))
  end
  if type(name) ~= "string" or name == "" then fail("arg", "toSqlite: the table name is a non-empty string") end
  if name:find("\0", 1, true) then fail("arg", "toSqlite: the table name holds a NUL byte") end
  local w, low = schema.n, {}
  for j = 1, w do
    local l = schema.cols[j]:lower()
    if low[l] then
      fail("sqlcol", "toSqlite: the columns '" .. low[l] .. "' and '" .. schema.cols[j] .. "' are one name to SQLite, which ignores case; rename one")
    end
    low[l] = schema.cols[j]
  end
  local conv, decl = {}, {}
  for j = 1, w do local t = schema.types[j] conv[j] = opts.conv and opts.conv[t] or TOSQL[t] decl[j] = opts.decl and opts.decl[t] or DECL[t] end
  local sink = {n = 0}
  local st, open, done, sp = nil, false, false, false
  -- an any column's declaration, made here from its first rows: one only when they all agree (a mix of kinds gets
  -- none, so SQLite keeps each value as it is); a later value of another kind would be converted by SQLite (text
  -- "1" to 1, an integer past 2^53 to an inexact REAL), so it is refused instead (anyd: the column's declaration)
  local anyd = {}
  local function begin(first)
    open = true
    sp = h:intx()
    run(h, sp and "SAVEPOINT dsh_tsrc" or "BEGIN")
    local qn = quote(name)
    local names, rows = h:exec("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", {name}, 1)
    if not names then fail("sql", "sql: " .. tostring(rows)) end
    local exists = rows[1] ~= nil
    if exists and ife == "fail" then fail("exists", "toSqlite: the table " .. name .. " exists; ifExists = \"replace\" or \"append\"") end
    if exists and ife == "replace" then run(h, "DROP TABLE " .. qn) exists = false end
    if not exists then
      if w == 0 then fail("arg", "toSqlite: the table " .. name .. " would have no columns, and a SQLite table needs one") end
      local cs = {}
      for j = 1, w do
        local d = decl[j]
        if d == nil then
          d = nil
          if first then for i = 1, first.n do local v = first[i][j] if v ~= nil and v ~= S.MISSING then local d2 = anydecl(v)
            if d == nil then d = d2 elseif d ~= d2 then d = "" break end end end end
          d = d or "" anyd[j] = d
        end
        cs[j] = quote(schema.cols[j]) .. (d ~= "" and " " .. d or "")
      end
      run(h, "CREATE TABLE " .. qn .. " (" .. concat(cs, ", ") .. ")")
    end
    local qs, ph = {}, {}
    for j = 1, w do qs[j] = quote(schema.cols[j]) ph[j] = "?" end
    local e
    st, e = h:prepare(w == 0 and "INSERT INTO " .. qn .. " DEFAULT VALUES" or "INSERT INTO " .. qn .. " (" .. concat(qs, ", ") .. ") VALUES ("
        .. concat(ph, ", ") .. ")")
    if not st then fail("sql", "sql: " .. tostring(e)) end
  end
  function sink.close()
    if done then return end
    done = true
    if st then pcall(st.close, st) st = nil end
    if open then pcall(run, h, sp and "ROLLBACK TO dsh_tsrc; RELEASE dsh_tsrc" or "ROLLBACK") end
  end
  local function guard(f, ...)
    local ok, e = pcall(f, ...)
    if not ok then sink.close() error(e, 0) end
    return e
  end
  local vals, mask = {}, {}
  local function add(c)
    if not open then begin(c) end
    local s = c.s or schema
    for i = 1, c.n do
      local r = c[i]
      for j = 1, w do
        local v = r[j]
        if v == S.MISSING then v = nil end
        local ad = anyd[j]
        if ad and ad ~= "" and v ~= nil then local d2 = anydecl(v)
          if d2 ~= ad and not (ad == "INTEGER" and d2 == "REAL") and not (ad == "BOOLEAN" and d2 == "INTEGER") and not (ad == "REAL" and d2 == "INTEGER"
              and v <= 9007199254740992 and v >= -9007199254740992) then
            fail("cellsql", "toSqlite: row " .. sink.n .. ", column " .. s.cols[j] .. ": " .. (d2 == "" and "this value" or "a " .. d2 .. " value")
                .. " in a column whose first rows made it " .. ad .. ", which SQLite would convert; give the column one kind first (update(\""
                .. s.cols[j] .. "\") { … })")
          end
        end
        local b = false
        if v ~= nil and conv[j] then
          local ok, x, isb = pcall(conv[j], v)
          if not ok then
            fail("cellsql", "toSqlite: row " .. sink.n .. ", column " .. s.cols[j] .. ": " .. S.errmsg(type(x) == "table" and (x.msg or x.m) or x))
          end
          v, b = x, isb
        end
        vals[j] = v mask[j] = b and "b" or "."
      end
      local ok, e = st:run(vals, w, concat(mask, "", 1, w))
      if not ok then fail("sql", "toSqlite: row " .. sink.n .. ": " .. tostring(e)) end
      sink.n = sink.n + 1
    end
  end
  function sink.add(c) if done then fail("closed", "toSqlite: the sink is closed") end guard(add, c) end
  function sink.finish()
    if done then fail("closed", "toSqlite: the sink is closed") end
    guard(function()
      if not open then begin(nil) end
      st:close() st = nil
      run(h, sp and "RELEASE dsh_tsrc" or "COMMIT")
      open = false
    end)
    done = true
    return sink.n
  end
  return sink
end
-- write a Table or a stream into the table name of h (closing the stream) -> rows written
function M.tosqlite(h, name, x, opts)
  local src = S.istable(x) and P.of(x) or x
  local ok, sink = pcall(M.sqlsink, h, name, src.schema, opts)
  if not ok then src.cl() error(sink, 0) end
  local ok2, e = pcall(function()
    while true do local c = src.nx(P.WANT) if not c then break end sink.add(c) end
  end)
  local ce = src.cl()
  if not ok2 then sink.close() error(e, 0) end
  if ce ~= nil then sink.close() error(ce, 0) end
  return sink.finish()
end
return M
