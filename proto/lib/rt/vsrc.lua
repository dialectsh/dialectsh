-- SPDX-License-Identifier: MIT
-- rt/vsrc.lua: nu's commands over the table sources (spec/05 "Tables and table streams", Frontends): ls and ps on
-- lib/rt/tsrc.lua (one look a directory listed, one look op "stat" a path named alone or a name a link leads through,
-- nothing read before its look; ps raises exec "ps" with cmd "builtin-table"), and SQLite: open of a database file,
-- query db, into sqlite, schema. nu 0.117's columns, names, order and errors; the rows go to nu as a table stream
-- (rt/vtable.lua V.stream). du and the sys subcommands stay refused (unsupported at compile time). MIT
local N = R.need("value")
local C = N.C
local NULL, throw, fail, list, rec, rset = N.NULL, N.throw, N.fail, N.list, N.rec, N.rset
local mtype, concat, sort = math.type, table.concat, table.sort
local TS = R.need("tsrc")
local VT = R.need("vtable")
local T = TS.T
local S_, P = T.store, T.stream
local dfs = require("dfs")
local function def(name, o, fn) o.name = name o.fn = fn o.ins = o.ins or "none" o.pos = o.pos or {} C[name] = o end

-- paths ------------------------------------------------------------------------------------------------------------
local function cwd(S) return S.cwd or (S.vars.PWD and S.vars.PWD.v) or vp.getcwd() end
local function home(S) local h = S.vars.HOME return h and h.v or vp.homedir() or "~" end
local function tilde(S, p)
  if p == "~" then return home(S) end
  if p:sub(1, 2) == "~/" then return home(S) .. p:sub(2) end
  return p
end
local function comps(p) local o = {} for c in p:gmatch("[^/]+") do o[#o + 1] = c end return o end
-- an absolute path made normal lexically (nu's expand_path_with: "." and ".." by their names, links not resolved)
local function norm(p)
  local o = {}
  for c in p:gmatch("[^/]+") do
    if c == ".." then if #o > 0 then o[#o] = nil end
    elseif c ~= "." then o[#o + 1] = c end
  end
  return "/" .. concat(o, "/")
end
local function absof(base, p) if p:sub(1, 1) ~= "/" then p = base .. "/" .. p end return norm(p) end
-- pathdiff's diff_paths(path, base) of two normal absolute paths: "" when they are equal
local function diffpaths(path, base)
  local a, b = comps(path), comps(base)
  local i = 1
  while i <= #a and i <= #b and a[i] == b[i] do i = i + 1 end
  local o = {}
  for _ = i, #b do o[#o + 1] = ".." end
  for j = i, #a do o[#o + 1] = a[j] end
  return concat(o, "/")
end
local function pjoin(a, b) if a == "" then return b elseif a:sub(-1) == "/" then return a .. b end return a .. "/" .. b end
local function basename(p) if p == "/" then return "/" end return p:match("[^/]*$") end
local function dirname(p) local d = p:match("^(.*)/[^/]*$") if d == nil or d == "" then return "/" end return d end
local function hidden(name) return name:byte(1) == 46 end

-- errors of the sources as nu's
local function notfound(ap) fail("nu::shell::io::not_found", "Not found", "Not found", "'" .. ap .. "' does not exist") end
local function srcerr(e, ap)
  if type(e) == "table" and e.tstore then
    if e.why == "missing" or e.why == "notDirectory" then notfound(ap) end
    if e.why == "denied" then fail("nu::shell::io::permission_denied", "Permission denied", "Permission denied", "'" .. ap .. "': permission denied") end
    if e.tstore == "memory" then fail("nu::shell::out_of_memory", "Out of memory", e.msg) end
    throw(e.msg)
  end
  error(e, 0)
end
local function guard(ap, f, ...)
  local r = table.pack(pcall(f, ...))
  if not r[1] then srcerr(r[2], ap) end
  return table.unpack(r, 2, r.n)
end

-- cells --------------------------------------------------------------------------------------------------------------
local function date(S, s, ns) return N.mkdate(s, ns or 0, N.zoneoff(S, s)) end
local LSTYPE = {f = "file", d = "dir", l = "symlink", p = "pipe", c = "char device", b = "block device", s = "socket"}
local MIME
local function mimeof(name)
  local e = name:match("^.+%.([^.]+)$")
  if not e then return "unknown" end
  MIME = MIME or R.need("vmime")
  return MIME[e:lower()] or "unknown"
end
-- the permission bits as nu writes them (rwxr-xr-x, with s S t T)
local function modestr(m)
  local o = {}
  local function trio(r, w, x, special, ch)
    o[#o + 1] = m & r ~= 0 and "r" or "-"
    o[#o + 1] = m & w ~= 0 and "w" or "-"
    if m & special ~= 0 then o[#o + 1] = m & x ~= 0 and ch or ch:upper() else o[#o + 1] = m & x ~= 0 and "x" or "-" end
  end
  trio(256, 128, 64, 2048, "s") trio(32, 16, 8, 1024, "s") trio(4, 2, 1, 512, "t")
  return concat(o)
end
local NAMES = {}
local function idname(kind, id)
  local k = kind .. id
  local n = NAMES[k]
  if n == nil then n = (kind == "u" and dfs.username(id) or kind == "g" and dfs.groupname(id)) or tostring(id) NAMES[k] = n end
  return n
end
-- ps: a uid with no user name is nothing (nu types the column oneof<string, nothing>); ls shows the number
local function psuser(id)
  local n = NAMES["p" .. id]
  if n == nil then n = dfs.username(id) or NULL NAMES["p" .. id] = n end
  return n
end

-- ls -------------------------------------------------------------------------------------------------------------------
local LS = S_.schema({"name", "type", "size", "modified"})
local LSLONG = S_.schema({"name", "type", "target", "readonly", "mode", "num_links", "inode", "user", "group", "size", "created", "accessed", "modified"})
-- the apparent size of a directory and all below it (ls --du): one look a directory, links not followed
local function dusize(ap)
  local s = guard(ap, TS.walk, ap)
  local n = 0
  local ok, e = pcall(function()
    while true do
      local c = s.nx(S_.ROWS)
      if c == nil then break end
      for i = 1, c.n do n = n + (c[i][4] or 0) end
    end
  end)
  s.cl()
  if not ok then srcerr(e, ap) end
  return n
end
-- one row: name as shown, the facts (pst2), the absolute path, the target of a link
local function lsrow(S, o, name, st, ap, target)
  local ty = LSTYPE[st.type] or "unknown"
  if o.mime and st.type == "f" then ty = mimeof(basename(ap)) end
  local size = st.size
  if o.du and st.type == "d" then size = dusize(ap) end
  local mod = date(S, st.mtime, st.mtime_ns)
  if not o.long then return {name, ty, N.fs(size), mod} end
  return {name, ty, target, st.mode & 146 == 0, modestr(st.mode), st.nlink, st.ino, idname("u", st.uid), idname("g", st.gid),
    N.fs(size), nil, date(S, st.atime or st.mtime, st.atime_ns or 0), mod}
end
-- the name shown for an entry: nu's rules (short, full or absolute, the directory itself, else the prefix as a
-- path from the working directory and the rest)
local function shown(o, here, ap, prefix, absolute)
  if o.short then return basename(ap) end
  if o.full or absolute then return ap end
  if o.directory then local d = diffpaths(ap, here) return d == "" and "." or d end
  return pjoin(diffpaths(prefix, here), ap:sub(#prefix + (prefix == "/" and 1 or 2)))
end
-- the entries of the directory ap (followed), hidden ones with all only: {name, st, target}. soft: nil when ap is
-- missing or no directory (the policy is asked first, so inside a denied tree it reads as denied whatever is there)
local function entries(ap, all, long, soft)
  local ok, d, l = pcall(TS.opendir, ap)
  if not ok then
    local e = d
    if soft and type(e) == "table" and e.tstore == "io" and (e.why == "missing" or e.why == "notDirectory" or e.errno == 40) then return nil end
    srcerr(e, ap)
  end
  local o = {}
  local ok, e = pcall(function()
    for _, x in ipairs(l) do
      local name = x[1]
      if all or not hidden(name) then
        local st = TS.statat(d, name, pjoin(ap, name))
        if st then
          local target
          if long and st.type == "l" then target = d:readlinkat(name) end
          o[#o + 1] = {name = name, st = st, target = target}
        end
      end
    end
  end)
  local real = d:info()
  d:close()
  if not ok then srcerr(e, ap) end
  sort(o, function(a, b) return a.name < b.name end)
  return o, real
end
-- a directory, or a link that leads to one: the link followed through the policy (look op "stat" each name on the way)
-- (h: statpath's hold of ap, closed here)
local function isdirst(st, ap, h)
  if st.type ~= "l" then if h then h:close() end return st.type == "d" end
  local f = guard(ap, TS.statfollow, ap, h and st, h)
  return f ~= nil and f.type == "d"
end

-- globs (nu_glob): * ? [..] within a name, ** for any number of directories (the last one: directories only); a
-- leading dot matched only by a dot (unless --all); links to directories followed; results in path order
local function isglob(s) return s:find("[%*%?%[]") ~= nil end
local function cm(c, name, all)
  if c == "**" then return all or not hidden(name) end
  if isglob(c) then return vp.fnmatch(c, name, all and "" or "p") end
  return c == name
end
-- the pattern P[pi..] can still match below the path R[ri..]
local function viable(Pt, R, pi, ri, all)
  if ri > #R then return pi <= #Pt end
  if pi > #Pt then return false end
  local c = Pt[pi]
  if c == "**" then
    if viable(Pt, R, pi + 1, ri, all) then return true end
    return cm(c, R[ri], all) and viable(Pt, R, pi, ri + 1, all)
  end
  return cm(c, R[ri], all) and viable(Pt, R, pi + 1, ri + 1, all)
end
-- the pattern P[pi..] matches the path R[ri..] whole
local function matches(Pt, R, pi, ri, all)
  if pi > #Pt then return ri > #R end
  local c = Pt[pi]
  if c == "**" then
    if pi == #Pt then
      if ri > #R then return false end
      for j = ri, #R do if not cm(c, R[j], all) then return false end end
      return true
    end
    if matches(Pt, R, pi + 1, ri, all) then return true end
    return ri <= #R and cm(c, R[ri], all) and matches(Pt, R, pi, ri + 1, all)
  end
  return ri <= #R and cm(c, R[ri], all) and matches(Pt, R, pi + 1, ri + 1, all)
end
local function expand(prefix, Pt, all, long)
  local out = {}
  local onstack = {}
  local function walk(dir, R, depth)
    if depth > 4096 then throw("ls: the glob goes deeper than 4096 directories") end
    local ents, real = entries(dir, true, long, depth == 0)
    if ents == nil or onstack[real] then return end
    onstack[real] = true
    for _, e in ipairs(ents) do
      local ap = pjoin(dir, e.name)
      R[#R + 1] = e.name
      local isdir
      if matches(Pt, R, 1, 1, all) then
        if Pt[#Pt] == "**" then isdir = isdirst(e.st, ap) end
        if Pt[#Pt] ~= "**" or isdir then out[#out + 1] = {ap = ap, st = e.st, target = e.target} end
      end
      if viable(Pt, R, 1, 1, all) then
        if isdir == nil then isdir = isdirst(e.st, ap) end
        if isdir then walk(ap, R, depth + 1) end
      end
      R[#R] = nil
    end
    onstack[real] = nil
  end
  walk(prefix, {}, 0)
  return out
end

-- one argument of ls (pat; expand: a bare glob word) -> rows added to rows
local function lsarg(S, o, rows, pat, expand_)
  local here = norm(cwd(S))
  local p = expand_ and tilde(S, pat) or pat
  local absolute = p:sub(1, 1) == "/"
  if expand_ and isglob(p) then
    local cs = comps(p)
    local k = 1
    while k <= #cs and not isglob(cs[k]) do k = k + 1 end
    local pre = concat(cs, "/", 1, k - 1)
    local prefix = absof(here, (absolute and "/" or "") .. pre)
    local Pt = {}
    for j = k, #cs do
      if cs[j] == ".." or (isglob(cs[j]) and cs[j] ~= "**" and (vp.fnmatch(cs[j], ".", "p") or vp.fnmatch(cs[j], "..", "p"))) then
        throw("unsupported: ls of a pattern whose part '" .. cs[j] .. "' names . or ..")
      end
      if cs[j] ~= "." then Pt[#Pt + 1] = cs[j] end
    end
    local hits = expand(prefix, Pt, o.all, o.long)
    if #hits == 0 then fail("nu::shell::error", "No matches found for Expand(\"" .. pat .. "\")", "Pattern, file or folder not found", "no matches found") end
    for _, h in ipairs(hits) do rows[#rows + 1] = lsrow(S, o, shown(o, here, h.ap, prefix, absolute), h.st, h.ap, h.target) end
    return
  end
  local ap = absof(here, p)
  local st, h = guard(ap, TS.statpath, ap)
  if not st then
    if not expand_ and isglob(p) then fail("nu::shell::error", "No matches found for DoNotExpand(\"" .. pat .. "\")", "Pattern, file or folder not found", "no matches found") end
    notfound(ap)
  end
  local target
  if o.long and st.type == "l" then target = h:readlink() end
  if o.directory then h:close() end
  if not o.directory and isdirst(st, ap, h) then
    for _, e in ipairs((entries(ap, o.all, o.long))) do
      local ep = pjoin(ap, e.name)
      rows[#rows + 1] = lsrow(S, o, shown(o, here, ep, ap, absolute), e.st, ep, e.target)
    end
    return
  end
  rows[#rows + 1] = lsrow(S, o, shown(o, here, ap, dirname(ap), absolute), st, ap, target)
end
def("ls", {rest="glob", flags={all={short="a"}, long={short="l"}, ["short-names"]={short="s"}, ["full-paths"]={short="f"}, du={short="d"},
  directory={short="D"}, ["mime-type"]={short="m"}, threads={short="t"}}, out="list"}, function(S, inp, a, f)
  local o = {all = f.all, long = f.long, short = f["short-names"], full = f["full-paths"], du = f.du, directory = f.directory, mime = f["mime-type"]}
  local rows = {}
  if #a == 0 and not o.directory then
    -- the working directory: one look
    local here = norm(cwd(S))
    for _, e in ipairs((entries(here, o.all, o.long))) do
      local ep = pjoin(here, e.name)
      rows[#rows + 1] = lsrow(S, o, shown(o, here, ep, here, false), e.st, ep, e.target)
    end
  elseif #a == 0 then lsarg(S, o, rows, ".", false) end
  for _, v in ipairs(a) do
    if type(v) == "table" and v.t == "glob" then lsarg(S, o, rows, v.p, true)
    elseif type(v) == "string" then lsarg(S, o, rows, v, false)
    else N.noconv(v, "string") end
  end
  return VT.stream(S_.fromrows(o.long and LSLONG or LS, rows))
end)

-- ps -------------------------------------------------------------------------------------------------------------------
local PS = S_.schema({"pid", "ppid", "name", "user", "status", "cpu", "cpu_time", "mem"})
local PSLONG = S_.schema({"pid", "ppid", "name", "user", "status", "cpu", "cpu_time", "mem", "virtual", "private", "command", "exe", "start_time",
  "user_id", "process_group_id", "session_id", "priority", "nice", "threads", "read", "written", "cwd", "environment"})
-- a process's stat line: its name and fields (f[n] is field n of proc(5)), or nil when it ended
local function pstat(d, pid)
  local s = TS.readproc(d, pid .. "/stat", 4096)
  if not s then return nil end
  local comm, rest = s:match("^%d+ %((.*)%) (.*)$")
  if not comm then return nil end
  local f = {}
  local n = 2
  for x in rest:gmatch("%S+") do n = n + 1 f[n] = x end
  return comm, f
end
local function num(f, n) return math.tointeger(tonumber(f[n])) or 0 end
local function link(d, name) local ok, t = pcall(d.readlinkat, d, name) if ok and type(t) == "string" then return t end return nil end
local function psrows(S, long)
  local d, pids, k = guard("/proc", TS.procopen, long)
  if not d then return {} end
  local rows = {}
  local ok, e = pcall(function()
    -- cpu: the share of one core each process used over 100 ms, as nu samples it
    local t0, w0 = {}, vp.now()
    for _, pid in ipairs(pids) do local _, f = pstat(d, pid) if f then t0[pid] = num(f, 14) + num(f, 15) end end
    vp.sleep(0.1)
    local dt = vp.now() - w0
    local boot
    if long then
      local up = TS.readproc(d, "uptime", 128)
      local sec, ms = vp.wall()
      boot = sec + ms / 1000 - (tonumber(up and up:match("^(%S+)")) or 0)
    end
    for _, pid in ipairs(pids) do
      local comm, f = pstat(d, pid)
      local st = f and TS.statat(d, pid, "/proc/" .. pid)
      if st then
        local ticks = num(f, 14) + num(f, 15)
        local cpu = t0[pid] and (ticks - t0[pid]) / k.clk / dt * 100 or 0.0
        local r = {math.tointeger(tonumber(pid)), num(f, 4), comm, psuser(st.uid), TS.STATUS[f[3]] or "Unknown", cpu + 0.0,
          N.dur(ticks * (1000000000 // k.clk)), N.fs(num(f, 24) * k.page)}
        if long then
          local vsize = num(f, 23)
          r[9] = N.fs(vsize)
          local sm = TS.readproc(d, pid .. "/statm", 256)
          local res, shared
          if sm then res, shared = sm:match("^%d+ (%d+) (%d+)") end
          if res and vsize > 0 then r[10] = N.fs((tonumber(res) - tonumber(shared)) * k.page) end
          local cmd = TS.readproc(d, pid .. "/cmdline", TS.PROCMAX)
          cmd = cmd and cmd:gsub("%z+$", ""):gsub("%z", " ") or ""
          r[11] = cmd ~= "" and cmd or comm
          r[12] = link(d, pid .. "/exe")
          local t = boot + num(f, 22) / k.clk
          local whole = math.floor(t)
          r[13] = date(S, whole, math.floor((t - whole) * 1000) * 1000000)
          r[14] = st.uid r[15] = num(f, 5) r[16] = num(f, 6) r[17] = num(f, 18) r[18] = num(f, 19) r[19] = num(f, 20)
          local io = TS.readproc(d, pid .. "/io", 4096)
          if io then r[20] = N.fs(math.tointeger(tonumber(io:match("\nread_bytes: (%d+)"))) or 0) r[21] = N.fs(math.tointeger(tonumber(io:match("\nwrite_bytes: (%d+)"))) or 0) end
          r[22] = link(d, pid .. "/cwd")
          local env = TS.readproc(d, pid .. "/environ", TS.PROCMAX)
          if env then
            local l = {t = "list", n = 0}
            for x in env:gmatch("([^%z]*)%z") do l.n = l.n + 1 l[l.n] = x end
            r[23] = l
          end
        end
        rows[#rows + 1] = r
      end
    end
  end)
  d:close()
  if not ok then srcerr(e, "/proc") end
  return rows
end
def("ps", {flags={long={short="l"}}, out="list"}, function(S, inp, a, f)
  return VT.stream(S_.fromrows(f.long and PSLONG or PS, psrows(S, f.long)))
end)

-- SQLite -------------------------------------------------------------------------------------------------------------
-- every file SQLite opens goes through the runtime's open (the policy sees it), as in lib/rt/dsh.lua
local SQ
-- the errno of the last open that failed (query db falls back to read-only on EACCES)
local lastno
local function sq()
  if SQ then return SQ end
  SQ = require("dsql")
  SQ.hook(function(path, mode, ask)
    if ask then local _, e = R.askopen(R.cur, path, mode == "r" and "<" or "<>") if e == true then return nil, path .. ": denied by policy" end return true end
    local fd, e, no = R.open(R.cur, path, mode, mode == "r" and "<" or "<>")
    if e == true then return nil, path .. ": denied by policy" end
    if not fd then lastno = no return nil, path .. ": " .. tostring(e) end
    if mode == "r" then N.inputfile(R.cur, path, require("dfs").fstat(fd)) end
    return fd, vp.untrusted() and R.writelimit() or nil
  end)
  return SQ
end
local MAXSTR = 1 << 26
local function sqlerr(msg, label) fail("nu::shell::error", msg, label) end
local function opendb(path, mode)
  local h, e = sq().open(path, mode, MAXSTR, R.sqlmemory())
  if not h then sqlerr("Failed to open SQLite database", tostring(e)) end
  return h
end
-- rows of one statement as a Table (h's own queries: the list of tables, schema)
local function rowsof(h, sql, params)
  local names, rows = h:exec(sql, params or {}, params and #params or 0)
  if not names then sqlerr("Failed to execute query", tostring(rows)) end
  return names, rows
end

-- a cell as nu writes it to SQLite: value, isblob. A date is "2026-01-09 10:00:00+01:00" (fraction as chrono's %.f)
local function civil(z)
  z = z + 719468
  local era = z // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  if m <= 2 then y = y + 1 end
  return y, m, d
end
local function datetext(v)
  local off = v.off or 0
  local w = v.s + off
  local day, sec = w // 86400, w % 86400
  local y, m, d = civil(day)
  local ns = v.ns or 0
  local frac = ""
  if ns ~= 0 then
    if ns % 1000000 == 0 then frac = ("%03d"):format(ns // 1000000)
    elseif ns % 1000 == 0 then frac = ("%06d"):format(ns // 1000)
    else frac = ("%09d"):format(ns) end
    frac = "." .. frac
  end
  local a = math.abs(off)
  return ("%04d-%02d-%02d %02d:%02d:%02d%s%s%02d:%02d"):format(y, m, d, sec // 3600, sec % 3600 // 60, sec % 60, frac, off < 0 and "-" or "+", a // 3600, a % 3600 // 60)
end
local function sqlval(v)
  local t = type(v)
  if t ~= "table" then return v end
  local k = v.t
  if k == "bin" then return v.s, true elseif k == "fs" or k == "dur" then return v.n elseif k == "date" then return datetext(v)
  elseif k == "rec" or k == "list" then return N.to_json(VT.cout(v), true) end
  throw("unsupported: a " .. N.typeof(VT.cout(v)) .. " value in SQLite")
end
-- the declared type of a column from its first cell (nu's into sqlite); nil: the cell is null
local function declof(v)
  local t = type(v)
  if v == nil then return nil end
  if t == "boolean" then return "BOOLEAN" elseif t == "string" then return "TEXT" end
  if t == "number" then return mtype(v) == "integer" and "INTEGER" or "REAL" end
  local k = v.t
  if k == "fs" then return "INTEGER" elseif k == "dur" then return "BIGINT" elseif k == "date" then return "DATETIME" elseif k == "bin" then return "BLOB"
  elseif k == "rec" or k == "list" then return "JSONB" end
  return "TEXT"
end

-- the database value: a record of its tables, each read when it is first asked for (a list carrying its Table);
-- db = its path. describe names it SQLiteDatabase, query db and schema take it
local function isdb(v) return type(v) == "table" and v.t == "rec" and v.db ~= nil end
local function parsejson(c, decl)
  for j = 1, #decl do
    local dt = decl[j]:upper()
    if dt == "JSON" or dt == "JSONB" then
      for i = 1, c.n do
        local x = c[i][j]
        if type(x) == "string" then c[i][j] = VT.cin(N.fromjson(x)) end
      end
    end
  end
  return c
end
-- a cursor on h as a table stream whose JSON columns are parsed, closing h when done (own)
local function cursor(h, sql, params, own)
  local ok, st = pcall(TS.sqlcursor, h, sql, params, params.n or #params)
  if not ok then
    if own then h:close() end
    local e = st
    sqlerr("Failed to query SQLite database", type(e) == "table" and e.msg or tostring(e))
  end
  local decl = st.decl or {}
  return P.new(st.schema, function(w)
    local ok2, c = pcall(st.nx, w)
    if not ok2 then sqlerr("Failed to query SQLite database", type(c) == "table" and c.msg or tostring(c)) end
    if c then parsejson(c, decl) end
    return c
  end, function() st.cl() if own then h:close() end end)
end
-- reading opens the file read-only (a 0444 file, a policy that allows reads only), as nu does
local function dbrec(path)
  local h = opendb(path, "r")
  local ok, names, rows = pcall(rowsof, h, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY rowid")
  h:close()
  if not ok then error(names, 0) end
  local r = rec()
  r.db = path
  for _, row in ipairs(rows) do r.k[#r.k + 1] = row[1] end
  local known = {} for _, k in ipairs(r.k) do known[k] = true end
  setmetatable(r.v, {__index = function(t, k)
    if not known[k] then return nil end
    local h2 = opendb(path, "r")
    local l = VT.list(VT.guard(P.collect, cursor(h2, "SELECT * FROM " .. TS.quote(k), {}, true)))
    rawset(t, k, l)
    return l
  end})
  return r
end
local MAGIC = "SQLite format 3\0"
-- open's test of a file's first bytes
function N.issqlite(head) return head:sub(1, #MAGIC) == MAGIC end
function N.opendb(S, p) return dbrec(absof(norm(cwd(S)), p)) end

-- the parameters of query db -p: a list (in order) or a record (by name, :name when the name has no sigil)
local function sqlnames(sql)
  local names, seen, anon = {}, {}, false
  local i, n = 1, #sql
  while i <= n do
    local c = sql:sub(i, i)
    if c == "'" or c == '"' or c == "`" then
      local j = i + 1
      while true do
        local k = sql:find(c, j, true)
        if not k then i = n + 1 break end
        if sql:sub(k + 1, k + 1) == c then j = k + 2 else i = k + 1 break end
      end
    elseif c == "[" then local k = sql:find("]", i + 1, true) i = (k or n) + 1
    elseif c == "-" and sql:sub(i + 1, i + 1) == "-" then local k = sql:find("\n", i, true) i = (k or n) + 1
    elseif c == "/" and sql:sub(i + 1, i + 1) == "*" then local k = sql:find("*/", i + 2, true) i = k and k + 2 or n + 1
    elseif c == "?" then anon = true i = i + 1
    elseif (c == ":" or c == "@" or c == "$") and sql:find("^[%w_]", i + 1) then
      local nm = sql:match("^[%w_]+", i + 1)
      if not seen[c .. nm] then seen[c .. nm] = true names[#names + 1] = c .. nm end
      i = i + 1 + #nm
    else i = i + 1 end
  end
  return names, anon
end
local function param(v)
  v = VT.cin(N.val(v))
  local x, blob = sqlval(v)
  if blob then throw("unsupported: a binary parameter to query db") end
  return x
end
local function params(sql, p)
  local o = {n = 0}
  if p == nil or p == NULL then return o end
  p = N.collect(N.val(p))
  if type(p) == "table" and p.t == "list" then for i = 1, #p do o[i] = param(p[i]) end o.n = #p return o end
  if type(p) == "table" and p.t == "rec" then
    local names, anon = sqlnames(sql)
    if anon then throw("unsupported: query db with both ? and named parameters") end
    local by = {}
    for _, k in ipairs(p.k) do by[k:find("^[:@$]") and k or ":" .. k] = p.v[k] end
    for i, nm in ipairs(names) do
      if by[nm] == nil then sqlerr("Failed to query SQLite database", "Invalid parameter name: " .. nm) end
      o[i] = param(by[nm]) o.n = i
      by[nm] = nil
    end
    local extra = next(by)
    if extra then sqlerr("Failed to query SQLite database", "Invalid parameter name: " .. extra) end
    return o
  end
  fail("nu::shell::cant_convert", "Can't convert to list or record.", "can't convert " .. N.describe(p) .. " to list or record")
end
local function needdb(inp)
  local v = N.val(inp)
  if not isdb(v) then fail("nu::shell::cant_convert", "Can't convert to database.", "can't convert " .. (v == nil and "nothing" or N.describe(v)) .. " to database") end
  return v
end
def("query db", {ins="any", pos={"any"}, flags={params={short="p", val="any"}}, out="list"}, function(S, inp, a, f)
  local db = needdb(inp)
  local sql = a[1]
  if type(sql) ~= "string" then N.noconv(sql, "string") end
  local ps = params(sql, f.params)
  -- read-only unless the statement writes: then the file is opened again for writing
  local h = opendb(db.db, "r")
  -- one statement, as nu's
  local st, e = h:prepare(sql)
  if st and not st:readonly() then
    st:close() h:close()
    lastno = nil
    local h2, e2 = sq().open(db.db, "rw", MAXSTR, R.sqlmemory())
    -- a file that may not be written (0444): opened read-only again, and SQLite's own error says why (as nu)
    if not h2 and lastno == 13 then h2, e2 = opendb(db.db, "r") end
    if not h2 then sqlerr("Failed to open SQLite database", tostring(e2)) end
    h = h2
    st, e = h:prepare(sql)
  end
  if not st then
    h:close()
    sqlerr("Failed to query SQLite database", e == "prepare takes one statement" and "Multiple statements provided" or tostring(e))
  end
  st:close()
  return VT.list(VT.guard(P.collect, cursor(h, sql, ps, true)))
end)
def("schema", {ins="any", out="value"}, function(S, inp)
  local db = needdb(inp)
  local h = opendb(db.db, "r")
  local ok, r = pcall(function()
    local tables = rec()
    local function tbl(cols, rows)
      local o = list()
      for i, row in ipairs(rows) do
        local x = rec()
        for j, c in ipairs(cols) do
          local v = row[j]
          if v == nil then v = "" end
          if type(v) ~= "string" then v = N.to_str(v) end
          rset(x, c, v)
        end
        o[i] = x
      end
      return o
    end
    for _, name in ipairs(db.k) do
      local q = "'" .. name:gsub("'", "''") .. "'"
      local t = rec()
      local _, cs = rowsof(h, "SELECT cid, name, type, \"notnull\", dflt_value, pk FROM pragma_table_info(" .. q .. ")")
      rset(t, "columns", tbl({"cid", "name", "type", "notnull", "default", "pk"}, cs))
      local _, il = rowsof(h, "SELECT name, origin FROM pragma_index_list(" .. q .. ")")
      local cons, idx = {}, {}
      for _, ix in ipairs(il) do
        local iq = "'" .. ix[1]:gsub("'", "''") .. "'"
        local _, ii = rowsof(h, "SELECT seqno, name FROM pragma_index_info(" .. iq .. ")")
        for _, c in ipairs(ii) do
          if ix[2] ~= "c" then cons[#cons + 1] = {ix[1], c[2], ix[2]} end
          idx[#idx + 1] = {ix[1], c[2], c[1]}
        end
      end
      rset(t, "constraints", tbl({"name", "column_name", "origin"}, cons))
      local _, fk = rowsof(h, "SELECT \"from\", \"table\", \"to\" FROM pragma_foreign_key_list(" .. q .. ")")
      rset(t, "foreign_keys", tbl({"column_name", "ref_table", "ref_column"}, fk))
      rset(t, "indexes", tbl({"name", "column_name", "seqno"}, idx))
      rset(tables, name, t)
    end
    local o = rec()
    rset(o, "tables", tables)
    return o
  end)
  h:close()
  if not ok then error(r, 0) end
  return r
end)

-- into sqlite: the rows appended to the table (made from the first row's types when it is not there)
local DECLT = {INTEGER = "int", REAL = "float", TEXT = "string", BOOLEAN = "bool", DATETIME = "datetime", BIGINT = "duration", BLOB = "bytes", JSONB = "any"}
local DECLOF = {int = "INTEGER", float = "REAL", string = "TEXT", bool = "BOOLEAN", datetime = "DATETIME", duration = "BIGINT", bytes = "BLOB", any = "JSONB", filesize = "INTEGER"}
def("into sqlite", {ins="any", pos={"any"}, flags={["table-name"]={short="t", val="any"}}, out="none"}, function(S, inp, a, f)
  local file = a[1]
  if type(file) ~= "string" then N.noconv(file, "string") end
  local name = f["table-name"] or "main"
  if type(name) ~= "string" then N.noconv(name, "string") end
  local v = N.val(inp)
  if type(v) == "table" and v.t == "rec" then v = list({v}) end
  local src, info = VT.input(v, true)
  if not src then
    if type(info) == "table" and info.t == "list" and #info == 0 then src = nil
    else N.badinput(info, "table and record") end
  end
  if src and info.ragged then throw("unsupported: into sqlite of rows with different columns") end
  local path = absof(norm(cwd(S)), file)
  N.checkoutput(S, path)
  local h = opendb(path, "rwc")
  if not src then h:close() return NULL end
  local st = S_.istable(src) and P.of(src) or src
  local ok, e = pcall(function()
    local first = st.nx(P.WANT)
    local s = st.schema
    local types, warned = {}, false
    for j = 1, s.n do
      local d = first and declof(first[1][j])
      if not d then d = "TEXT" if not warned and first then warned = true
        N.write(S.nuerr or 2, "Warning: The first row contains a null value, which has an unknown SQL type. Null values will be assumed to be TEXT columns. If this is undesirable, you can create the table first with your desired schema.\n") end end
      types[j] = d == "INTEGER" and (type(first[1][j]) == "table" and "filesize" or "int") or DECLT[d]
    end
    local conv = {}
    for t in pairs(DECLOF) do conv[t] = sqlval end
    local sink = TS.sqlsink(h, name, S_.schema(s.cols, types), {ifExists = "append", conv = conv, decl = DECLOF})
    local ok2, e2 = pcall(function()
      if first then sink.add(first) end
      while true do local c = st.nx(P.WANT) if not c then break end sink.add(c) end
      sink.finish()
    end)
    if not ok2 then sink.close() error(e2, 0) end
  end)
  st.cl()
  h:close()
  if not ok then
    if type(e) == "table" and e.tstore then
      local m = e.msg:gsub("^sql: ", ""):gsub("^toSqlite: ", "")
      sqlerr(e.tstore == "sql" and m:find("no column named") and "Failed to prepare SQLite statement" or "Failed to insert into SQLite database", m)
    end
    error(e, 0)
  end
  return NULL
end)

-- describe and to nuon of the database value, as nu's custom value
local desc = C["describe"].fn
C["describe"].fn = function(S, inp, ...) if isdb(inp) then return "SQLiteDatabase" end return desc(S, inp, ...) end
local tonuon = C["to nuon"].fn
C["to nuon"].fn = function(S, inp, ...)
  if isdb(inp) then fail("nu::shell::unsupported_input", "Unsupported input", "custom values are currently not nuon-compatible") end
  return tonuon(S, inp, ...)
end
return true
