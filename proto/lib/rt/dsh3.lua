-- SPDX-License-Identifier: MIT
-- untrusted dsh, level 3: the script and the pure runtime (lib/rt/dshcore.lua) run in a state of their own with a memory cap
-- (core/mod_usand.c, lib/rt/dprelude.lua); this is the trusted side, the one function that state can call. MIT
-- Values cross by copy in a tagged form: {L = n, …} list, {M = n, K = keys, V = values, C = class} map, {R, a, b, i} range,
-- {T, v, w} thrown value, {B, v} sql/regex/jq parameter. The runtime's objects stay here; the script holds handles, and reaches
-- them only through the allow-list of level 2 (lib/rt/dsh.lua, M.register), which is the bridge's class table.
-- Functions of the script cross as callables that run in its state (task bodies, watch). spec/10-dsh.md "Untrusted dsh (level 3)".
local US = require("usand")
local R = R
local type, select, getmetatable, setmetatable, pcall, error, pairs, ipairs, mtype = type, select, getmetatable, setmetatable, pcall, error, pairs,
    ipairs, math.type
local pack, unpack = table.pack, table.unpack
local M = {}
local MEM, GRACE, DEEP, NODES = 256 << 20, 0, 40, 1000000      -- GRACE 0: after a signal the script gets no more calls, its loops end at once
local function set(s) local t = {} for w in s:gmatch("%S+") do t[w] = true end return t end
local BLOCKS = {re = set"check get make from", sh = set"check name", awk = set"cmd", jq = set"run", make = set"check load", task = set"values"}
local CMDM, SHF = set"pipe add cwd env input allow ignore timeout capture run text lines status ok result start stream",
    set"cmd block v w wd pat redir env home maybe opts"
local LIBS = {dshcore = "rt/dshcore.lua", jsontext = "pure/jsontext.lua", numtext = "pure/numtext.lua", ucase = "pure/ucase.lua",
    dbytes = "pure/dbytes.lua", dseq = "pure/dseq.lua",
  codec = "pure/codec.lua", drandom = "pure/drandom.lua", dmath = "pure/dmath.lua", dcli = "pure/dcli.lua", dfile = "pure/dfile.lua", dnet = "pure/dnet.lua",
  suggest = "pure/suggest.lua", othername = "pure/othername.lua", dtime = "pure/dtime.lua",
  lamuse = "pure/lamuse.lua",
  -- the parts of rt/dshcore.lua, which it loads at once
  djson = "pure/djson.lua", dlist = "pure/dlist.lua", dmap = "pure/dmap.lua", dstr = "pure/dstr.lua", darith = "pure/darith.lua",
  dops = "pure/dops.lua", dflow = "pure/dflow.lua", dnumm = "pure/dnumm.lua", dobjs = "pure/dobjs.lua", dwide = "pure/dwide.lua",
  dchar = "pure/dchar.lua", dval = "pure/dval.lua"}
-- structured documents and sel (spec/16 §7)
for _, n in ipairs({"yamltext", "tomltext", "xmltext", "selq", "ddoc", "dsel", "dsched", "dasync"}) do LIBS[n] = "pure/" .. n .. ".lua" end
-- tables (spec/16 §15.9): the store, its operators and the dsh adapter run in the script's state
for _, n in ipairs({"tstore", "tstream", "tableops", "tcodec", "tablefmt", "dtable"}) do LIBS[n] = "pure/" .. n .. ".lua" end
-- X: what sh.lua keeps to itself; sh: the sh module
function M.run(X, S, code, chunk, args, sh)
  local DM = R.need("dsh")
  local env, E = DM.environment(S, args, sh)        -- the runtime as level 2 has it: its objects and block halves work for the script
  local d, OBJ, DC = env.__d, DM.objects, DM.DC
  local LIST, MAP, RANGE, THROWN, PBOX, CURSOR = DM.LIST, DM.MAP, DM.RANGE, DM.THROWN, DM.PBOX, DM.CURSOR
  local SELF, OBJMT, ERRMT = {}, {}, {}              -- OBJMT: a table of the state that had a metatable; ERRMT: nothing is copied as a failure
  local self = setmetatable({}, SELF)
  local classes = {[SELF] = "self", [X.W] = "W", [X.PAT] = "W", [X.K] = "closer"}
  for _, m in ipairs(X.opaque) do classes[m] = classes[m] or "X" end
  -- registered types: block halves add theirs
  local function sync()
    for mt, s in pairs(OBJ) do
      if not classes[mt] and not s.cross and not s.anyopts and s.name ~= "Bytes class" then
        classes[mt] = s.name
      end
    end
  end
  sync()
  local FNOK, ITER = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "k"})   -- functions the script may call (a stream, lines); cursors' iterators
  local function enc(x, depth, n)                    -- a value for the script
    local t = type(x)
    if t ~= "table" and t ~= "function" and t ~= "userdata" then return x end
    -- a cell a row does not have (tables): the bridge passes it as itself
    if x == vp.MISSING then return x end
    local m = getmetatable(x)
    if t == "function" then if FNOK[x] then return x end error("a function of the runtime cannot reach the script", 0) end
    depth = (depth or 0) + 1 n = n or {0} n[1] = n[1] + 1
    if depth > DEEP or n[1] > NODES then error("a value is too large or too deep to cross to the script", 0) end
    if m == LIST then
      if x.dup then return {L = x.n, S = x.rows, U = x.dup, K = enc(x.columns, depth, n)} end
      local o = {L = x.n, S = x.rows} for i = 1, x.n do o[i] = enc(x[i], depth, n) end return o end
    if m == MAP then
      local o = {M = #x.k, K = {}, V = {}, C = x.cls, I = x.cid, W = x.cid and DM.classvars(x.cid), S = x.cols, A = x.data}
      for i, k in ipairs(x.k) do
        o.K[i] = enc(k, depth, n) o.V[i] = enc(x.v[k], depth, n)
      end
      return o
    end
    if m == RANGE then return {R = true, a = x.a, b = x.b, i = x.incl, s = x.s} end
    if m == THROWN then return {T = true, v = enc(x.value, depth, n), w = x.where, I = x.id} end
    if m == DM.BOX then return {Q = true, n = x[1], p = x[2], q = x[3]} end
    -- Bytes: a tagged string
    local so = m ~= nil and OBJ[m] if so and so.cross then return so.cross(x) end
    if m ~= nil and not classes[m] then sync() end
    if m ~= nil and classes[m] then return x end
    error("a runtime value cannot reach the script (" .. DM.kind(x) .. ")", 0) end
  local function encall(...)
    local k = select("#", ...)
    if k == 0 then
      return
    end
    local r = pack(...)
    for i = 1, k do
      r[i] = enc(r[i])
    end
    return unpack(r, 1, k)
  end
  local dec
  local function decerr(e) local t = type(e)
    if t ~= "table" then return e end
    local m = getmetatable(e) if m ~= nil and m ~= OBJMT and classes[m] then return e end
    if m == nil and e.T then local ok, v = pcall(dec, e) if ok then return v end end
    return "error" end
  -- a callable of the script, as a function here: arguments cross to it, its results and errors come back
  local function proxy(f) return function(...) local r = pack(f(encall(...)))
      if r[1] then for i = 2, r.n do r[i] = dec(r[i]) end return unpack(r, 2, r.n) end
      error(decerr(r[2]), 0) end end
  local function int(x) if mtype(x) ~= "integer" or x < 0 or x > NODES then error("a value from the script has a bad form", 0) end return x end
  function dec(x, depth)                             -- a value from the script
    local t = type(x)
    if t == "function" then return proxy(x) end
    if t ~= "table" then return x end
    local m = getmetatable(x)
    if m ~= nil then if m ~= OBJMT and classes[m] then return x end error("a value of the script cannot cross", 0) end
    depth = (depth or 0) + 1 if depth > DEEP then error("a value is too deep to cross", 0) end
    if x.L then
      local n = int(x.L)
      local o = DM.newlist(n)
      for i = 1, n do
        o[i] = dec(x[i], depth)
      end
      if mtype(x.S) == "integer" then
        o.rows = x.S
      end
      if type(x.U) == "string" then
        o.dup = x.U
      end
      return o
    end
    if x.M then
      local n, K, V = int(x.M), x.K, x.V
      local o = DM.newmap()
      if type(K) ~= "table" or type(V) ~= "table" then
        error("a value from the script has a bad form", 0)
      end
      for i = 1, n do DM.put(o, dec(K[i], depth), dec(V[i], depth)) end if type(x.C) == "string" then o.cls = x.C
        if type(x.I) == "string" then o.cid = x.I DM.regclass(x.I, type(x.W) == "string" and x.W or "") end end
      if x.S == true then o.cols = true end if x.A == true then o.data = true end return o end
    if x.R then
      if not DM.isint(x.a) or not DM.isint(x.b) then
        error("a value from the script has a bad form", 0)
      end
      if x.s ~= nil and (not DM.isint(x.s) or x.s == 0) then
        error("a value from the script has a bad form", 0)
      end
      return setmetatable({a = x.a, b = x.b, incl = x.i == true, s = x.s}, RANGE) end
    -- I: the script's number for a thrown value that came from it (lib/rt/dprelude.lua encerr), given back as it was
    if x.T then
      return setmetatable({value = dec(x.v, depth), where = type(x.w) == "string" and x.w or nil, id = math.type(x.I) == "integer" and x.I or nil}, THROWN)
    end
    if x.B then return setmetatable({dec(x.v, depth), x.I == true or nil}, PBOX) end
    if x.N then
      local o, K, V = setmetatable({}, DM.NBOX), x.K, x.V
      if type(K) ~= "table" or type(V) ~= "table" or #K > 64 then
        error("a value from the script has a bad form", 0)
      end
      for i, k in ipairs(K) do if type(k) ~= "string" or V[i] == nil then error("a value from the script has a bad form", 0) end o[k] = dec(V[i], depth) end
      if x.Z ~= nil then local Z, z = x.Z, {} if type(Z) ~= "table" or #Z > 64 then error("a value from the script has a bad form", 0) end
        for _, k in ipairs(Z) do
          if type(k) ~= "string" or o[k] ~= nil then
            error("a value from the script has a bad form", 0)
          end z[k] = true
        end DM.NNULL[o] = z
      end
      return o end
    if x.Q then   -- a Rational, rebuilt through this state's constructor: reduced and interned
      if type(x.n) ~= "boolean" or mtype(x.p) ~= "integer" or mtype(x.q) ~= "integer" or x.p < 1 or x.q < 2 then
        error("a value from the script has a bad form", 0)
      end
      local v = DM.ratio(x.n, x.p, x.q) if v == nil then error("a value from the script has a bad form", 0) end return v end
    if x.Y then if type(x.Y) ~= "string" then error("a value from the script has a bad form", 0) end return DM.ext("dbytes").new(x.Y) end
    if x.F then if type(x.F) ~= "string" then error("a value from the script has a bad form", 0) end return DM.ext("dfile").new(x.F) end
    -- a DateTime (lib/pure/ddoc.lua cross): its text, read again here
    if x.Dt then if type(x.Dt) ~= "string" then error("a value from the script has a bad form", 0) end return DM.ext("ddoc").DateTime(x.Dt) end
    error("a value from the script has no kind", 0) end
  local function decall(...)
    local k = select("#", ...)
    if k == 0 then
      return
    end
    local r = pack(...)
    for i = 1, k do
      r[i] = dec(r[i])
    end
    return unpack(r, 1, k)
  end
  local function encerr(e)                           -- an error for the script: control stays as it is, the bridge ends the script with it
    local t = type(e)
    if t == "string" or t == "number" or t == "boolean" then return e end
    local m = getmetatable(e)
    if m == THROWN then local ok, v = pcall(enc, e) return ok and v or "error" end
    if m ~= nil and classes[m] then return e end   -- a command failure: a handle
    local c = DM.caught(e) return type(c) == "string" and c or "error" end
  local O = {}
  function O.lib(n) local p = LIBS[n] if not p then error("no such library", 0) end return R.readlib(p) end
  function O.init() return d.env, d.sqlite, enc(d.args), MEM, (chunk:gsub("^[@=]", "")) end
  function O.write(t) if type(t) ~= "string" then error("bad write", 0) end E.io.stdout:write(t) end
  function O.ewrite(t) if type(t) ~= "string" then error("bad write", 0) end E.io.stdout:flush() E.io.stderr:write(t) end
  function O.str(o) return DM.str(o) end
  function O.get(o, n) return enc(d.get(o, n)) end
  -- "$x.w" in a template: whether the runtime's object has the member w (D.tdot)
  function O.member(o, n) if type(n) ~= "string" then error("bad member", 0) end return DM.member(o, n) end
  function O.set(o, n, v) d.setf(o, n, dec(v)) end
  function O.m(o, n, ...) if type(n) ~= "string" then error("bad method", 0) end return enc(d.m(o, n, decall(...))) end
  -- the methods generated code calls on commands, words and jobs (h:text(), w:add(…)); arguments as __d.lua made them
  -- a stream's closer is owned here too: a signal ends the bridge before the script's own close crosses, and the
  -- script's handle may be collected (__release, run by core/mod_usand.c u_release); either way this side closes it
  local function kclose(k) local r = k.reg k.reg = nil if r then DM.disown(r, k) end k.stop() end
  X.K.__release = kclose
  function O.c(o, n, ...)
    local m = getmetatable(o)
    -- the spool files are the runtime's, outside the policy and unbounded until read: not for an untrusted script yet
    if not (((m == DC and CMDM[n]) or ((m == X.W or m == X.PAT) and n == "add")) or (m == X.J and (n == "wait" or n == "kill" or n == "detach"
        or n == "text" or n == "lines" or n == "result" or n == "isDone"))) then
      error("bad object for '" .. tostring(n) .. "'", 0)
    end
    local r = pack(m.__index[n](o, ...))
    if n == "stream" or n == "lines" then FNOK[r[1]] = true
      local k = n == "stream" and DM.STREAMCLOSE[r[1]] or nil
      if k then k.reg = DM.own(k, function() kclose(k) end) end
      return r[1], k end
    if r.n >= 1 and rawequal(r[1], o) then return self end
    for i = 1, r.n do r[i] = enc(r[i]) end return unpack(r, 1, r.n) end
  function O.p(n, ...) if not SHF[n] then error("no such function", 0) end return enc(env.__sh[n](...)) end
  function O.B(name, fn, ...)
    local allow = BLOCKS[name]
    if not allow then local _ = d.B[name] end         -- a library block: the runtime's own message (its half does not run untrusted)
    if not (allow and allow[fn]) then error("no such block call", 0) end
    local r = pack(d.B[name][fn](decall(...))) sync()
    for i = 1, r.n do r[i] = enc(r[i]) end return unpack(r, 1, r.n) end
  function O.sql(db, line, ...) return enc(d.sql(dec(db), line, decall(...))) end
  function O.sqlrows(db, line, ...) return enc(d.sqlrows(dec(db), line, decall(...))) end
  -- tables (spec/16 §15.9): a source or a SQL cursor stays here as a handle (a "table stream"), owned here, and its
  -- rows cross in pulls of at most 256 rows, 64 KiB and 100,000 nodes; releasing the handle closes it (__release,
  -- run by core/mod_usand.c u_release). A sink takes rows the same size, checked here cell by cell
  -- the store loads here on the first table call, not at the start: this state is charged to the run account
  -- (R.limits.memory), and a script without tables leaves that room to its strands
  local TS_S, TS_P
  local function tsl() if not TS_S then local T = R.need("tsrc").T TS_S, TS_P = T.store, T.stream end end
  local TSH = {__name = "table stream"}
  TSH.__release = function(h) local st, r = h.st, h.reg h.st, h.reg = nil, nil if r then DM.disown(r, h) end if st then st.cl() end end
  DM.register(TSH, {name = "table stream"})
  sync()
  local function tstorefail(f, ...)
    local r = pack(pcall(f, ...))
    if not r[1] then
      local e = r[2]
      if type(e) == "table" and e.tstore then
        DM.fail(e.msg)
      end error(e, 0)
    end
    return unpack(r, 2, r.n)
  end
  local function thandle(st)
    local h = setmetatable({st = st}, TSH)
    h.reg = DM.own(h, function() TSH.__release(h) end)
    local s = st.schema local c, t = {}, {} for j = 1, s.n do c[j] = s.cols[j] t[j] = s.types[j] end
    return h, c, t end
  local function cellcost(v, d) if type(v) ~= "table" then return 1 end local n = 1 d = d or 0 if d > 40 then return n end
    if v.t == "rec" and type(v.k) == "table" then
      for _, k in ipairs(v.k) do
        n = n + 1 + cellcost(v.v[k], d + 1)
      end
    elseif v.t == "list" then
      for i = 1, (mtype(v.n) == "integer" and v.n or 0) do
        n = n + cellcost(v[i], d + 1)
      end
    else
      n = n + 4
    end
    return n end
  function O.tsrc(kind, o)
    if (kind ~= "ls" and kind ~= "walk" and kind ~= "ps") or type(o) ~= "table" then error("bad table source", 0) end
    local oo = {path = type(o.path) == "string" and o.path or nil, all = o.all == true, long = o.long == true,
        maxDepth = mtype(o.maxDepth) == "integer" and o.maxDepth or nil, type = (o.type == "file" or o.type == "dir") and o.type or nil}
    -- out of descriptors (EMFILE, ENFILE): the script's dropped handles may hold them; it collects and asks again once
    local ok, st = pcall(DM.hosttsrc, kind, oo)
    if not ok then if type(st) == "table" and (st.errno == 24 or st.errno == 23) then return "EMFILE" end tstorefail(error, st, 0) end
    return thandle(st) end
  function O.tsql(db, line, types, ...)
    if mtype(line) ~= "integer" then
      error("bad line", 0)
    end
    return thandle(d.sqlstream(dec(db), line, dec(types), decall(...)))
  end
  function O.tmemdb() return enc(getmetatable(d.sqlite).__index.memory()) end
  function O.tnx(h, want)
    if getmetatable(h) ~= TSH then error("not a table stream", 0) end
    tsl()
    local st = h.st if not st then return nil end
    if not (mtype(want) == "integer" and want >= 1 and want <= 256) then want = 256 end
    local c = tstorefail(st.nx, want)
    if c == nil then return nil end
    local w, rows, by, nd = st.schema.n, {}, 0, 0
    for i = 1, c.n do
      local r = c[i] local rb, rn = 0, 1
      for j = 1, w do local v = r[j] rb = rb + TS_S.cellbytes(v) rn = rn + cellcost(v) end
      if i > 1 and (by + rb > 65536 or nd + rn > 100000) then TS_P.unread(st, c, i) break end
      rows[i] = r by = by + rb nd = nd + rn end
    rows.n = #rows
    return rows end
  function O.tclose(h) if getmetatable(h) == TSH then TSH.__release(h) end end
  function O.tsink(op, a, name, cols, types, ie)
    tsl()
    if op == "open" then
      if type(name) ~= "string" or type(cols) ~= "table" or type(types) ~= "table" or #cols ~= #types or #cols > TS_S.COLS then error("bad sink", 0) end
      for j = 1, #cols do if type(cols[j]) ~= "string" or not TS_S.TYPES[types[j]] then error("bad sink", 0) end end
      if ie ~= "fail" and ie ~= "replace" and ie ~= "append" then error("bad sink", 0) end
      return DM.hostsqlsink("open", dec(a), name, cols, types, ie) end
    if mtype(a) ~= "integer" then error("bad sink", 0) end
    if op == "add" then
      local s = DM.hostsqlsink("schema", a)
      if type(name) ~= "table" or #name > 256 then error("bad sink rows", 0) end
      -- the script's cells, checked as a builder checks them (an any column: a canonical value)
      for i = 1, #name do local r = name[i] if type(r) ~= "table" then error("bad sink rows", 0) end
        for j = 1, s.n do local v = r[j] if v ~= nil and v ~= vp.MISSING then tstorefail(TS_S.checkcell, v, s.types[j], s.cols[j]) end end end
      return DM.hostsqlsink("add", a, name) end
    if op == "finish" or op == "close" then return DM.hostsqlsink(op, a) end
    error("bad sink", 0) end
  function O.step(c) if getmetatable(c) ~= CURSOR then error("not a cursor", 0) end
    local f = ITER[c] if not f then f = d.each(c) ITER[c] = f end
    local ok, row = f() if ok then return enc(row) end end
  function O.close(o) local m = getmetatable(o) if m == X.K then kclose(o) elseif m == CURSOR then m.__close(o) end end
  function O.fn(f, ...) if not FNOK[f] then error("not a function of the script", 0) end return f(...) end
  function O.glob(p) return enc(d.glob(dec(p))) end
  function O.sleep(s) d.sleep(dec(s)) end
  function O.stdin(op, arg)
    if op == "tty" then if arg ~= 0 and arg ~= 1 and arg ~= 2 then error("stdin: tty of 0, 1 or 2", 0) end return DM.hoststdin(op, arg) end
    if op == "secret" then if type(arg) ~= "string" then error("stdin: a secret's prompt is text", 0) end return DM.hoststdin(op, arg) end
    if op ~= "line" and op ~= "line1" and op ~= "all" then error("stdin: line, line1, all, tty or secret", 0) end return DM.hoststdin(op) end
  function O.wall() return DM.hostwall() end
  -- the small library (spec/16 §6): random bytes, the script's facts (copied in), 'in' on a handle (env)
  function O.rand(n) if math.type(n) ~= "integer" or n < 0 or n > 65536 then error("rand: a count", 0) end return DM.hostrandom(n) end
  function O.u7(t, r) if math.type(t) ~= "integer" or math.type(r) ~= "integer" then error("u7: integers", 0) end return DM.hostu7(t, r) end
  function O.toascii(s, r, m)
    if type(s) ~= "string" or type(r) ~= "string" or math.type(m) ~= "integer" then
      error("toascii: strings and a length", 0)
    end
    return DM.hosttoascii(s, r, m)
  end
  function O.script() local f = DM.hostscript() return {file = f.file, dir = f.dir, name = f.name, pid = f.pid, ppid = f.ppid} end
  function O.has(o, x) return d.has(o, dec(x)) end
  function O.localoff(t) if math.type(t) ~= "integer" then error("localoff: seconds", 0) end return DM.hostlocaloff(t) end
  function O.exit(n) d.exit(dec(n)) end
  function O.task(...) d.task(decall(...)) end
  function O.test(...) d.test(decall(...)) end
  function O.watch(...) d.watch(decall(...)) end
  function O.finish(rest) if rest == nil then return d.finish() end rest = dec(rest)
    if not DM.islist(rest) then
      error("finish: a list", 0)
    end
    for i = 1, rest.n do
      if type(rest[i]) ~= "string" then
        error("finish: a list of strings", 0)
      end
    end
    d.finish(rest) end
  function O.owned(n) d.owned(n) end
  -- the File API's effects (lib/rt/dsh_file.lua): plain values both ways; the policy is asked there
  function O.fs(op, ...) if type(op) ~= "string" then error("bad file call", 0) end return encall(DM.hostfs(op, decall(...))) end
  -- http and the hashes (lib/rt/dsh_http.lua): plain values both ways; the policy is asked there
  function O.http(op, ...) if type(op) ~= "string" then error("bad http call", 0) end return encall(DM.hosthttp(op, decall(...))) end
  -- async tasks (spec/16 §8.4): a blocking operation of a task runs here in a coroutine of its own (Y[token]); its
  -- waits (DM.hostwait) yield the wait set to O.wait, the one bridge wait of the script's scheduler
  local Y, ynext, YCO = {}, 0, DM.YCO
  local YOPS = {c = true, http = true, stdin = true}
  local function ystep(y, ...)
    local r = pack(coroutine.resume(y.co, ...))
    if coroutine.status(y.co) == "dead" then y.done, y.res = true, r YCO[y.co] = nil return true end
    local c = r[2] y.cond = c y.deadline = c.ms and c.ms >= 0 and vp.now() + c.ms / 1000 or nil
    return false end
  local function yresult(y)
    local r = y.res
    if r[1] then return "done", unpack(r, 2, r.n) end
    local e = r[2]
    -- a command failure names the line of the call that started it, not where the scheduler waited
    if type(e) == "table" and getmetatable(e) == sh.types.err and y.where then e.where = y.where end
    error(e, 0) end
  function O.y(fib, op, ...)
    if not YOPS[op] then error("bad call", 0) end
    local f = O[op]
    local y = {fiber = fib == true, where = US.where()}
    y.co = coroutine.create(function(...) return f(...) end)
    YCO[y.co] = y
    if ystep(y, ...) then return yresult(y) end
    ynext = ynext + 1 Y[ynext] = y
    return "wait", ynext end
  function O.yget(tok) local y = Y[tok] if not y or not y.done then error("bad token", 0) end Y[tok] = nil return yresult(y) end
  function O.now() return vp.now() end
  -- ends the tokens' work: their jobs get one signal and one grace together, then each coroutine unwinds
  local function ycancel(toks)
    local ids, live = {}, {}
    for _, t in ipairs(toks) do local y = Y[t] if y and not y.done then live[#live + 1] = y Y[t] = nil
      if y.cond and y.cond.jobs and not y.cond.keep then for _, id in ipairs(y.cond.jobs) do ids[#ids + 1] = id end end end end
    if #ids > 0 then R.reap(ids, 15, 2) end
    for _, y in ipairs(live) do
      if y.owned then for i = #y.owned, 1, -1 do pcall(y.owned[i]) end end
      for _ = 1, 10 do if y.done then break end ystep(y, DM.YCANCEL) end
      if not y.done then YCO[y.co] = nil coroutine.close(y.co) end end end
  function O.ycancel(...) local t = pack(...) for i = 1, t.n do if mtype(t[i]) ~= "integer" then error("bad token", 0) end end ycancel(t) end
  -- waits until one of the tokens is done or ms have passed: -> "ready", indices | "timeout"
  function O.wait(ms, ...)
    local toks = pack(...)
    if type(ms) ~= "number" then error("bad wait", 0) end
    for i = 1, toks.n do if mtype(toks[i]) ~= "integer" then error("bad token", 0) end end
    local stop = ms >= 0 and vp.now() + ms / 1000 or nil
    local polled = false
    while true do
      -- a wait on a condition of this side (a free connection, dsh_http.lua) goes on once it holds
      for i = 1, toks.n do local y = Y[toks[i]] if y and not y.done and y.cond and y.cond.test and y.cond.test() then ystep(y, {}, {}, "ready") end end
      local ended = {}
      for i = 1, toks.n do local y = Y[toks[i]] if not y or y.done then ended[#ended + 1] = i end end
      if #ended > 0 then return "ready", unpack(ended) end
      local t = vp.now()
      -- one pass at least, so a wait of 0 ms (the script's loop polling) still moves the tokens' work on
      if stop and t >= stop and polled then return "timeout" end
      polled = true
      local fds, jobs, own, dl = {}, {}, {}, stop
      for i = 1, toks.n do local y = Y[toks[i]] local c = y.cond
        if c.fds then for k, x in ipairs(c.fds) do fds[#fds + 1] = x own[#fds] = {y, k} end end
        if c.jobs then for k, x in ipairs(c.jobs) do jobs[#jobs + 1] = x own[-#jobs] = {y, k} end end
        if y.deadline and (not dl or y.deadline < dl) then dl = y.deadline end end
      local ready, done = vp.waitset{fds = fds, jobs = jobs, ms = dl and math.max(0, (dl - t) * 1000) or -1}
      local got = {}
      for i in pairs(ready) do local o = own[i] local g = got[o[1]] or {{}, {}} got[o[1]] = g g[1][o[2]] = ready[i] end
      for i in pairs(done) do local o = own[-i] local g = got[o[1]] or {{}, {}} got[o[1]] = g g[2][o[2]] = true end
      t = vp.now()
      for i = 1, toks.n do local y = Y[toks[i]]
        if got[y] then ystep(y, got[y][1], got[y][2], "ready")
        elseif y.deadline and y.deadline <= t then ystep(y, {}, {}, "timeout") end end end end
  local function guard(ok, ...) if ok then return ... end local e = ... if DM.control(e) then error(e, 0) end error(encerr(e), 0) end
  local function dispatch(op, ...) local f = O[op] if not f then error("no such call", 0) end return guard(pcall(f, ...)) end
  local prelude = R.readlib("rt/dprelude.lua")
  local ok, e, control, _, trace = US.run(dispatch, {[0] = 0}, classes, ERRMT, OBJMT, prelude, "return __d.main(function(__top, ...) " .. code
      .. "\nend, ...)", {}, chunk, MEM, GRACE)
  -- the work of tasks the script did not end (a signal closed the bridge): its jobs end here
  do local l = {} for t in pairs(Y) do l[#l + 1] = t end if #l > 0 then pcall(ycancel, l) end end
  if ok then return end
  if control then error(e, 0) end
  if trace then sh.settrace(e, trace) end
  error(e, 0) end
return M
