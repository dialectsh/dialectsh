-- SPDX-License-Identifier: MIT
-- dtable.lua: the dialectsh script adapter of the table store (spec/16 §15; spec/05 "Tables and table streams"). MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dtable")), in the script's own state at level 3 too. The
-- store, the pull protocol, the operators and the codecs are lib/pure/tstore.lua and its parts (M.purelib); this file
-- is what a dsh script sees of them:
--   Table      the store's Table itself (tstore's TABLE), registered here; read any number of times
--   TableStream the protocol's stream itself (tstream's STREAM); read once (s.used names the first reader)
--   Row        {c = chunk, i = index}, the ROW metatable below; immutable, valid after the loop (D9)
-- Cells are canonical (spec/05 "The cell domain"); a dsh value enters a cell only through tocell and leaves only
-- through fromcell (the number boundary, spec/16 §15.4). Errors of the store ({tstore = code, msg}) are reworded here.
local type, select, getmetatable, setmetatable, pcall, error, ipairs, pairs, tostring, concat, mtype, huge =
  type, select, getmetatable, setmetatable, pcall, error, ipairs, pairs, tostring, table.concat, math.type, math.huge
local pack, unpack = table.pack, table.unpack
-- a Row crosses a strand as its chunk and index, rebuilt with this metatable there (D13): registered when the module
-- loads, so a state that only receives one (vp.xtype's loader, R.pure("dtable")) knows it
local ROW = {__name = "Row", __ext = "dtable"}
local vp = rawget(_G, "vp")
if vp and vp.xtype then vp.xtype(ROW, "dtable.Row") end
return function(M)
  local fail, kind, str, isint, newlist, newmap, put = M.fail, M.kind, M.str, M.isint, M.newlist, M.newmap, M.put
  local D = M.D
  local S = M.purelib("tstore")
  local T = S.all(M.purelib)
  -- a JSON integer in a row is read as parseJson reads it: past 64 bits it is refused, not rounded to a Double. A
  -- number with a point or an exponent is a Double cell when the Double keeps it (its digits read back the same); a
  -- whole one past 2^53 (9007199254740993.0) stays the Int parseJson gives; else it is refused as parseJson refuses it
  do local mk = T.codec.JSONMK
    mk.num = function(t) local v, why = M.jnum(t) if v == nil then return nil, why end
      if not t:find("[.eE]") or math.type(v) == "float" then return v end
      if math.type(v) == "integer" and (v > 9007199254740992 or v < -9007199254740992) then return v end
      local d = tonumber(t) + 0.0 local a, b = M.dnorm(t) local c, e = M.dnorm(M.numstr(d))
      if a == c and b == e then return d end
      return nil, "the number " .. t .. " cannot be kept exactly in a table cell (a Double keeps about 17 digits; it would be " .. M.numstr(d)
          .. "); read it with parseJsonLines() to keep it exact, or quote it in the document"
    end
  end
  local P, O = T.stream, T.ops
  -- level 3: no vp, so no vp.MISSING; the script's state gets a value of its own for a cell a row does not have
  if S.MISSING == nil then S.setmissing(M.MISSING or setmetatable({}, {__name = "missing"})) end
  local MISSING = S.MISSING
  local TABLE, STREAM = S.TABLE, P.STREAM
  local function istable(x) return getmetatable(x) == TABLE end
  local function isstream(x) return getmetatable(x) == STREAM end
  local function isrow(x) return getmetatable(x) == ROW end
  local DOC
  local function ddoc() DOC = DOC or M.ext("ddoc") return DOC end
  local BY
  local function dbytes() BY = BY or M.ext("dbytes") return BY end
  local function isdt(x) local e = M.EXT.ddoc return e ~= nil and getmetatable(x) == e.DTM end
  local function isbytes(x) local e = M.EXT.dbytes return e ~= nil and getmetatable(x) == e.BYTES end
  -- row i of chunk c as a record whose cells keep their meaning outside their typed column: a filesize, duration or
  -- bytes cell boxed (an any column holds the box; narrowing gives the type back)
  local BOXOF = {filesize = "fs", duration = "dur"}
  local function rowrec(c, i)
    local r, s = P.record(c, i), c.s
    for j = 1, s.n do local ty = s.types[j]
      local b = BOXOF[ty]
      if b or ty == "bytes" then local k = s.cols[j] local v = r.v[k]
        if b and mtype(v) == "integer" then r.v[k] = {t = b, n = v} elseif ty == "bytes" and type(v) == "string" then r.v[k] = {t = "bin", s = v} end end end
    return r end

  -- errors --------------------------------------------------------------------------------------------------------
  -- the store's errors become the script's (with its line); anything else (a lambda's error, control) passes as it is
  -- the store's errors as dsh's; past the memory limit the message names SQLite, where a larger table belongs (spec/05 "Memory")
  local MEMHINT = "; a table larger than that belongs in SQLite: s.toSqlite(db, \"name\") streams it there, and sql(db) { … } queries it"
  local function storefail(e) if type(e) == "table" and e.tstore then fail(e.tstore == "memory" and e.msg .. MEMHINT or e.msg) end error(e, 0) end
  local function guard(f) return function(...) local r = pack(pcall(f, ...)) if not r[1] then storefail(r[2]) end return unpack(r, 2, r.n) end end
  local function plural(n, a, b) return n .. " " .. (n == 1 and a or b) end
  local NINE = "int float bool string bytes filesize duration datetime any"

  -- the number boundary: cells into dsh values (spec/16 §15.4) ---------------------------------------------------
  -- a float: the exact number of its shortest decimal, as a SQLite REAL in sql { } (lib/rt/dsh.lua real); -0.0 stays
  -- the Double, for its sign, as parseJson keeps it
  local function real(v) if v ~= v or v == huge or v == -huge or (v == 0 and 1 / v < 0) then return v end return M.parse(M.numstr(v)) or v end
  -- integer nanoseconds as seconds, exact
  local function secs(n)
    local s, r = n // 1000000000, n % 1000000000
    if r == 0 then return s end
    return D.add(s, D.div(r, 1000000000)) end
  local anyval
  -- a list or record of a cell: a list or map read from data (no member properties, as parseJson's)
  local function nested(v, col, d)
    if d >= S.DEPTH then fail("column " .. col .. ": a cell nests deeper than " .. S.DEPTH .. " levels") end
    if v.t == "list" then local l = newlist(v.n) for i = 1, v.n do l[i] = anyval(v[i], col, d + 1) end return l end
    local m = newmap() m.data = true for _, k in ipairs(v.k) do put(m, k, anyval(v.v[k], col, d + 1)) end return m end
  function anyval(v, col, d)
    local t = type(v)
    if t == "string" or t == "boolean" or v == nil then return v end
    if t == "number" then if mtype(v) == "integer" then return v end return real(v) end
    if v == MISSING then return nil end
    local k = v.t
    if k == "bin" then return dbytes().new(v.s) end
    if k == "fs" then return M.int64(v.n, "column " .. col) end
    if k == "dur" then return secs(v.n) end
    if k == "date" then return ddoc().dtfromcell(v) end
    if k == "rec" or k == "list" then return nested(v, col, d or 0) end
    fail("column " .. col .. ": a cell of an unknown kind")
  end
  local FROM = {
    int = function(v, col) if mtype(v) == "integer" then return v end return anyval(v, col) end,
    float = function(v, col) if mtype(v) == "float" then return real(v) end return anyval(v, col) end,
    bool = function(v) return v end, string = function(v) return v end,
    bytes = function(v) if type(v) == "string" then return dbytes().new(v) end return anyval(v) end,
    duration = function(v, col) if mtype(v) == "integer" then return secs(v) end return anyval(v, col) end,
    datetime = function(v, col) if type(v) == "table" and v.t == "date" then return ddoc().dtfromcell(v) end return anyval(v, col) end,
    any = anyval}
  FROM.filesize = FROM.int
  local function fromcell(v, ty, col) if v == nil then return nil end return (FROM[ty] or anyval)(v, col) end
  -- a value read from a Row: its lists and maps (fresh from the cell) marked read-only at every depth (M.ROMSG)
  local LISTMT, MAPMT
  local function ro(v)
    local m = getmetatable(v)
    if m == nil then return v end
    LISTMT = LISTMT or getmetatable(newlist()) MAPMT = MAPMT or getmetatable(newmap())
    if m == LISTMT then v.ro = true for i = 1, v.n do ro(v[i]) end
    elseif m == MAPMT then v.ro = true for _, k in ipairs(v.k) do ro(v.v[k]) end end
    return v end

  -- dsh values into cells ------------------------------------------------------------------------------------------
  local tocell
  local function fracfail(v, col)
    fail((col and "column " .. col .. ": " or "") .. "the fraction " .. M.numstr(v)
        .. " has no decimal form, so a table cell cannot hold it; write x.toDouble() for a float, or x.toString() for text")
  end
  -- a dsh value as a cell of an any column (or a typed one, which the builder checks); col names it in errors
  function tocell(v, col, d)
    local t = type(v)
    if v == nil or t == "string" or t == "boolean" then return v end
    if t == "number" then
      if mtype(v) == "float" or isint(v) then return v end
      if not M.finite(v) then fracfail(v, col) end
      return M.todouble(v) end
    local m = getmetatable(v)
    if m == M.BOX then if not M.finite(v) then fracfail(v, col) end return M.todouble(v) end
    d = d or 0
    if d >= S.DEPTH then fail("column " .. col .. ": the value nests deeper than " .. S.DEPTH .. " levels") end
    if m == M.LIST then local o = {t = "list", n = v.n} for i = 1, v.n do o[i] = tocell(v[i], col, d + 1) end return o end
    if m == M.MAP then
      local k, vv = {}, {}
      for i, key in ipairs(v.k) do
        if type(key) ~= "string" then fail("column " .. col .. ": a map in a cell has string keys only, not " .. kind(key)) end
        k[i] = key vv[key] = tocell(v.v[key], col, d + 1) end
      return {t = "rec", k = k, v = vv} end
    if isdt(v) then return ddoc().dttocell(v, "column " .. col) end
    if isbytes(v) then return {t = "bin", s = v.s} end
    if m == ROW then return rowrec(v.c, v.i) end
    local ef = M.EXT.dfile
    if ef and m == ef.FILE then fail("column " .. col .. ": a File cannot be a cell; write f.path for its text") end
    fail("column " .. col .. ": " .. kind(v) .. " cannot be a cell")
  end
  -- a dsh value for a column of a given type (types =, update of a typed column): converted where the type says how
  local TOTYPE = {
    int = function(v, col) if not isint(v) then fail("column " .. col .. " is int, and " .. str(v) .. " is not an Int") end return v end,
    float = function(v, col)
      if not M.isnum(v) then
        fail("column " .. col .. " is float, and " .. str(v) .. " is not a number")
      end
      if not M.finite(v) then
        fracfail(v, col)
      end
      return M.todouble(v)
    end,
    bool = function(v, col) if type(v) ~= "boolean" then fail("column " .. col .. " is bool, and " .. str(v) .. " is not a Boolean") end return v end,
    string = function(v, col) if type(v) ~= "string" then fail("column " .. col .. " is string, and " .. kind(v) .. " is not a String") end return v end,
    bytes = function(v, col) if not isbytes(v) then fail("column " .. col .. " is bytes, and " .. kind(v) .. " is not Bytes") end return v.s end,
    duration = function(v, col)
      if not M.isnum(v) then fail("column " .. col .. " is a duration (seconds), and " .. kind(v) .. " is not a number") end
      local ok, n = pcall(function()
        if isint(v) then if v > 9223372035 or v < -9223372035 then error("far", 0) end return v * 1000000000 end
        if M.israt(v) then local e = D.mul(v, 1000000000) if isint(e) then return e end end
        local x = M.todouble(v)
        if x ~= x or x == huge or x == -huge then error("far", 0) end
        local i = math.tointeger(math.floor(x * 1e9 + 0.5)) if not i then error("far", 0) end return i end)
      if not ok then fail("column " .. col .. ": " .. str(v) .. " seconds is not a duration (NaN, an infinity, or past 64 bits of nanoseconds)") end
      return n end,
    datetime = function(v, col)
      if not isdt(v) then
        fail("column " .. col .. " is datetime, and " .. kind(v) .. " is not a DateTime")
      end
      return ddoc().dttocell(v, "column " .. col)
    end}
  TOTYPE.filesize = TOTYPE.int
  local function totyped(v, ty, col) if v == nil then return nil end local f = TOTYPE[ty] if f then return f(v, col) end return tocell(v, col) end

  -- text into typed cells (types = on CSV, TSV and SQL results; spec/16 §15.3) -------------------------------------
  local function decsecs(s)
    local sg, ip, fp = s:match("^([+-]?)(%d*)%.?(%d*)$")
    if not sg or ip .. fp == "" or #fp > 9 then return nil end
    local n = math.tointeger(tonumber(ip == "" and "0" or ip))
    if not n or n > 9223372035 then return nil end
    n = n * 1000000000 + math.tointeger(tonumber((fp .. "000000000"):sub(1, 9)))
    return sg == "-" and -n or n end
  local FROMTEXT = {
    int = function(s) local i = s:match("^[+-]?%d+$") and tonumber(s) if math.type(i) == "integer" then return i end end,
    float = function(s)
      local x = M.numshape(s) and tonumber(s) or (s == "NaN" and 0 / 0) or ((s == "inf" or s == "Infinity") and huge) or ((s == "-inf"
          or s == "-Infinity") and -huge) or nil
      if x then
        return math.type(x) == "integer" and (x == 0 and s:find("^%s*%-") and -0.0 or x * 1.0) or x
      end
    end,
    bool = function(s) if s == "true" then return true elseif s == "false" then return false end end,
    string = function(s) return s end, bytes = function(s) return s end, any = function(s) return s end,
    duration = decsecs,
    datetime = function(s)
      local ok, dt = pcall(ddoc().DateTime, s) if not ok then return nil end
      local f = ddoc().dtfields(dt) if f.k ~= "dt" then return nil end
      return {t = "date", s = f.s, ns = f.ns, off = f.off} end}
  FROMTEXT.filesize = FROMTEXT.int
  local WHAT = {int = "an int", float = "a float", bool = "a bool (true or false)", filesize = "a filesize (integer bytes)",
      duration = "a duration (seconds, up to nine decimals)", datetime = "an RFC 3339 date-time with an offset"}
  -- a cell that came as text or a plain SQLite value, as the column's type
  local function convcell(v, ty, col, row, what)
    if v == nil or v == MISSING or ty == "any" or ty == "string" and type(v) == "string" then return v end
    local t = type(v)
    if t == "string" then
      if v == "" and ty ~= "bytes" then return nil end
      local x = FROMTEXT[ty](v)
      if x == nil then fail(what .. ": row " .. row .. ", column " .. col .. ": '" .. (#v > 40 and v:sub(1, 37) .. "..." or v) .. "' is not " .. WHAT[ty]) end
      return x end
    if (ty == "int" or ty == "filesize") and mtype(v) == "integer" then return v end
    if ty == "float" and t == "number" then return v + 0.0 end
    if ty == "bool" and t == "boolean" then return v end
    if ty == "bool" and mtype(v) == "integer" and (v == 0 or v == 1) then return v == 1 end
    if ty == "duration" and t == "number" then local ok, n = pcall(TOTYPE.duration, mtype(v) == "float" and v or v, col) if ok then return n end end
    fail(what .. ": row " .. row .. ", column " .. col .. ": " .. tostring(v) .. " is not " .. (WHAT[ty] or ty))
  end
  -- types = (a List of type names in column order, or a map from column name to type name) -> {j -> type}
  local function typesopt(ty, s, what)
    if ty == nil then return nil end
    local out = {}
    local function name(t, where)
      if type(t) ~= "string" or not S.TYPES[t] then
        fail(what .. ": types = " .. where .. " is " .. (type(t) == "string" and "'" .. t .. "'" or kind(t)) .. ", not a column type: " .. NINE)
      end
      return t end
    if M.islist(ty) then
      if ty.n ~= s.n then
        fail(what .. ": types = gives " .. plural(ty.n, "type", "types") .. " for " .. plural(s.n, "column", "columns") .. " (" .. concat(s.cols, ", ") .. ")")
      end
      for j = 1, ty.n do out[j] = name(ty[j], "[" .. (j - 1) .. "]") end
      return out end
    if getmetatable(ty) == M.MAP then
      for _, k in ipairs(ty.k) do
        local j = type(k) == "string" and s.idx[k]
        if not j then fail(what .. ": types = names the column " .. str(k) .. ", which the table does not have; its columns are " .. concat(s.cols, ", ")) end
        out[j] = name(ty.v[k], "[" .. k .. "]") end
      return out end
    fail(what .. ": types = is a List of type names or a map from column to type name, not " .. kind(ty))
  end
  -- a stream with some columns converted to their types (the rows are the source's own, converted in place: a CSV or
  -- SQL source's chunks are fresh)
  local function retyped(st, tys, what)
    if not tys or next(tys) == nil then return st end
    local s = st.schema
    local ch = {} for j, t in pairs(tys) do if s.types[j] ~= t then ch[j] = t end end
    if next(ch) == nil then return st end
    local s2 = S.retype(s, ch)
    local row = 0
    return P.new(s2, function(w)
      local c = st.nx(w) if c == nil then return nil end
      for i = 1, c.n do row = row + 1 local r = c[i] for j, t in pairs(ch) do r[j] = convcell(r[j], t, s.cols[j], row, what) end end
      c.s = s2 return c end, nil, {st})
  end

  -- narrowing: a column built from dsh values has the one type its non-null cells all have (spec/16 §15.4); tstream
  -- narrows the plain kinds, and with TAGTY datetime and bytes too
  local TAGTY = {date = "datetime", bin = "bytes", fs = "filesize", dur = "duration"}
  local function collect(st, narrow) return (P.collect(st, narrow, TAGTY)) end
  -- level 3 (no vp here): a dropped stream is closed at the next table operation, not in its finalizer, where a call
  -- across the bridge must not run; the script's end closes the rest (its owned tokens)
  local PEND = {}
  local function flush() if #PEND > 0 then local p = PEND PEND = {} for _, c in ipairs(p) do c:close() end end end
  if not vp then STREAM.__gc = function(s) PEND[#PEND + 1] = s.closer end end
  -- a stream whose rows are behind the bridge (level 3: a handle of lib/rt/dsh3.lua): pull(h, want) -> rows or nil
  local function remote(h, cols, types, pull, close)
    local s = S.schema(cols, types)
    local over = false
    return P.new(s, function(want)
      if over then return nil end
      local rows = pull(h, want)
      if rows == nil then over = true return nil end
      return S.mkchunk(s, rows, rows.n or #rows) end,
      function() if not over then over = true end local hh = h h = nil if hh then close(hh) end end) end

  -- ownership (spec/05 "Ownership"): a stream over a source with a close is owned by the script through a token that
  -- holds its closer, never the stream, so a dropped stream is collected (its __gc closes it) and the drain at the
  -- script's end closes the rest
  local function own(st)
    local closer = st.closer
    local tok = {}
    local reg = M.own(tok, function() closer:close() end)
    local cl0 = closer.cl
    closer.cl = function() M.disown(reg, tok) if cl0 then return cl0() end end
    return st
  end

  -- Rows ------------------------------------------------------------------------------------------------------------
  local function row(c, i) return setmetatable({c = c, i = i}, ROW) end
  local function cols(s) if #s.cols == 0 then return "none" end return concat(s.cols, ", ") end
  local function rowget(r, n, strict)
    local c = r.c local s = c.s
    local j = s.idx[n]
    if not j then if strict then fail("the row has no column '" .. tostring(n) .. "'; its columns are " .. cols(s)) end return nil end
    local v = c[r.i][j]
    if v == MISSING then
      if strict then
        fail("the row has no cell '" .. n .. "' (its source left it out); r[\"" .. n .. "\"] gives null for it")
      end
      return nil
    end
    return ro(fromcell(v, s.types[j], n))
  end
  local function rowmap(c, i)
    local s, src = c.s, c[i]
    local m = newmap() m.data = true
    for j = 1, s.n do local v = src[j] if v ~= MISSING then put(m, s.cols[j], fromcell(v, s.types[j], s.cols[j])) end end
    return m end
  local RM = {}
  local function noargs(n, ...) if select("#", ...) > 0 then fail(n .. "() takes no arguments") end end
  function RM.columns(r, ...) noargs("columns", ...) local s = r.c.s local l = newlist(s.n) for j = 1, s.n do l[j] = s.cols[j] end return l end
  function RM.toMap(r, ...) noargs("toMap", ...) return rowmap(r.c, r.i) end
  function RM.toList(r, ...)
    noargs("toList", ...)
    local s, src = r.c.s, r.c[r.i]
    local l = newlist(s.n)
    for j = 1, s.n do
      local v = src[j]
      if v ~= MISSING then
        l[j] = fromcell(v, s.types[j], s.cols[j])
      end
    end
    return l
  end
  -- r.copy(size = 0) and r.copy(["first name": "x"]): both reach here as one map
  function RM.copy(r, ch, ...)
    if select("#", ...) > 0 or getmetatable(ch) ~= M.MAP then
      fail("copy takes the cells to change: r.copy(size = 0), or r.copy([\"first name\": \"x\"]) for a name that is no identifier")
    end
    local s, src = r.c.s, r.c[r.i]
    local o, ty = {}, nil
    for j = 1, s.n do o[j] = src[j] end
    for _, k in ipairs(ch.k) do
      local j = type(k) == "string" and s.idx[k]
      if not j then fail("copy: the row has no column " .. str(k) .. "; its columns are " .. cols(s)) end
      local v = ch.v[k]
      local t = s.types[j]
      if t ~= "any" then local ok, cv = pcall(totyped, v, t, k) if ok then o[j] = cv else ty = ty or {} ty[j] = "any" o[j] = tocell(v, k) end
      else o[j] = tocell(v, k) end
    end
    local s2 = ty and S.retype(s, ty) or s
    return row(S.mkchunk(s2, {o}, 1), 1) end
  local function rowstr(r)
    local s, src = r.c.s, r.c[r.i]
    local o = {}
    for j = 1, s.n do local v = src[j] if v ~= MISSING then o[#o + 1] = s.cols[j] .. ": " .. str(fromcell(v, s.types[j], s.cols[j])) end end
    return "Row(" .. concat(o, ", ") .. ")" end
  M.register(ROW, {name = "Row", m = RM, arity = {columns = 0, toMap = 0, toList = 0},
    any = function(r, n) return rowget(r, n, true) end,
    idx = function(r, k)
      if type(k) ~= "string" then
        fail("a Row is indexed by a column name (r[\"name\"]), not " .. kind(k))
      end
      return rowget(r, k, false)
    end,
    has = function(r, k) if type(k) ~= "string" then return false end local j = r.c.s.idx[k] return j ~= nil and r.c[r.i][j] ~= MISSING end,
    member = function(r, w) if r.c.s.idx[w] then return "" end if RM[w] then return "()" end return nil end,
    eq = function(a, b)
      if not isrow(b) then return false end
      local sa, sb = a.c.s, b.c.s
      if sa.n ~= sb.n then return false end
      for j = 1, sa.n do if sa.cols[j] ~= sb.cols[j] then return false end
        local x, y = a.c[a.i][j], b.c[b.i][j]
        if (x == MISSING) ~= (y == MISSING) then return false end
        if x ~= MISSING and not M.eqv(fromcell(x, sa.types[j], sa.cols[j]), fromcell(y, sb.types[j], sb.cols[j])) then return false end end
      return true end,
    str = rowstr, json = "; write r.toMap().toJson()", noarg = "a Row is not a command argument; write r.name for a cell",
    hint = function(n)
      if n == "keys" or n == "size" then
        return "; on a Row r." .. n .. " is the column '" .. n .. "' (r.columns() gives the names)"
      end
      return ""
    end})

  -- reading streams and tables -----------------------------------------------------------------------------------
  -- the stream an operation reads: a Table gives a fresh one (nothing to close); a TableStream is taken (read once)
  local function take(x, what)
    flush()
    if istable(x) then return P.of(x) end
    if x.used then fail("a TableStream is read once, and this one was read already (by " .. x.used .. "); keep its rows with toTable() to read them again") end
    x.used = what
    return x end
  -- the result of a row-local operation: a Table for a Table, the lazy stream for a stream
  local function result(x, st, narrow) if istable(x) then return collect(st, narrow) end return st end
  local function fn(f, what) if type(f) ~= "function" then fail(what .. " needs a function { … }") end return f end
  local function count(n, what) if not isint(n) or n < 0 then fail(what .. " needs a count (an integer, 0 or more), not " .. str(n)) end return n end
  local function colname(n, what) if type(n) ~= "string" then fail(what .. " needs a column name (a string), not " .. kind(n)) end return n end
  local function colof(s, n, what)
    colname(n, what)
    local j = s.idx[n]
    if not j then
      fail(what .. ": no column '" .. n .. "'; " .. O.colhint(s))
    end
    return j
  end
  -- an operation that needs its input's columns (spec/16 §15.1): build(st) checks
  -- them and makes the result; on a pending stream it runs at the result's first read or schema (P.defer)
  local function lazyop(x, what, build, narrow)
    local st = take(x, what)
    if not istable(x) and P.pending(st) then return P.defer(function() return build(st) end, {st}) end
    return result(x, build(st), narrow) end
  -- names given as arguments, or one List of them
  local function names(what, ...)
    local a = pack(...)
    if a.n == 1 and M.islist(a[1]) then local l = a[1] a = {n = l.n} for i = 1, l.n do a[i] = l[i] end end
    for i = 1, a.n do colname(a[i], what) end
    return a end
  -- the options box of a call, and the rest
  local function opts(name, npos, ...)
    local n = select("#", ...) local a = pack(...) local f, box
    if n > 0 and type(a[n]) == "function" then f = a[n] n = n - 1 end
    if n > 0 and getmetatable(a[n]) == M.NBOX then box = a[n] n = n - 1 end
    if npos and n > npos then
      fail(name .. " takes " .. (npos == 0 and "no arguments" or npos == 1 and "one argument" or npos .. " arguments") .. ", not " .. n)
    end
    return box or {}, f, n, a end
  local function bool(v, what) if v ~= nil and type(v) ~= "boolean" then fail(what .. " is true or false, not " .. kind(v)) end return v end

  local M2 = {}
  -- row-local, lazy on a stream ------------------------------------------------------------------------------------
  function M2.filter(x, f, ...) fn(f, "filter") local st = take(x, "filter")
    return result(x, O.filter(st, function(c, i) return D.b(f(row(c, i))) end)) end
  function M2.takeWhile(x, f) fn(f, "takeWhile") local st = take(x, "takeWhile")
    return result(x, O.takeWhile(st, function(c, i) return D.b(f(row(c, i))) end)) end
  function M2.take(x, n) count(n, "take") return result(x, O.take(take(x, "take"), n)) end
  function M2.drop(x, n) count(n, "drop") return result(x, O.drop(take(x, "drop"), n)) end
  -- map { }: a Row or a map for each row; the first result fixes the schema
  local function maprec(v, first)
    if isrow(v) then return rowrec(v.c, v.i) end
    if getmetatable(v) == M.MAP and not v.cid then
      local k, vv = {}, {}
      for i, key in ipairs(v.k) do
        if type(key) ~= "string" then
          fail("map { }: a column name is a string, not " .. kind(key))
        end k[i] = key vv[key] = tocell(v.v[key], key)
      end
      return {t = "rec", k = k, v = vv} end
    fail("map { } gives a Row or a map for each row, not " .. kind(v) .. (first and "" or "")
        .. "; for one column write t.column(\"name\"), for a List t.toList().map { … }")
  end
  -- the columns of map(columns = [...]): a List of names, none twice, none empty
  local function mapcols(cs)
    if not M.islist(cs) then fail("map: columns = is a List of names, not " .. kind(cs)) end
    local l, seen = {}, {}
    for i = 1, cs.n do local c = cs[i]
      if type(c) ~= "string" then fail("map: columns = is a List of names (strings), and element " .. (i - 1) .. " is " .. kind(c)) end
      if c == "" then fail("map: columns = has an empty name") end
      if seen[c] then fail("map: columns = names '" .. c .. "' twice") end
      seen[c] = true l[i] = c end
    return l end
  -- map { }, map(columns = [...]) { }, and the compiler's form with the lambda's shape (__d.tmap): "same" (the input's
  -- columns) or a list of names; columns = wins over the shape; neither: the first result's keys (a pending stream)
  local function tmap(x, shape, ...)
    local o, f, n = opts("map", 0, ...)
    if n > 0 then fail("map takes a block: map { … }, or map(columns = [\"a\", …]) { … }") end
    fn(f, "map")
    for k in pairs(o) do if k ~= "columns" then fail("map has no option '" .. tostring(k) .. "'; its options are columns") end end
    local cs = o.columns ~= nil and mapcols(o.columns) or nil
    local g = function(c, i) return maprec(f(row(c, i))) end
    if cs then local st = take(x, "map") return result(x, O.map(st, g, cs, {given = true}), true) end
    if shape == "same" then
      return lazyop(x, "map", function(st) local l = {} for j, c in ipairs(st.schema.cols) do l[j] = c end return O.map(st, g, l) end, true) end
    local st = take(x, "map")
    return result(x, O.map(st, g, shape), true) end
  -- (a stored lambda: the shape the compiler saw on it, M.lshape)
  function M2.map(x, ...) local k = select("#", ...) local f = k > 0 and select(k, ...)
    return tmap(x, type(f) == "function" and M.lshape and M.lshape(f) or nil, ...) end
  function M2.select(x, ...) local ns = names("select", ...)
    return lazyop(x, "select", function(st) for i = 1, ns.n do colof(st.schema, ns[i], "select") end return O.select(st, ns) end) end
  function M2.dropColumns(x, ...) local ns = names("dropColumns", ...)
    return lazyop(x, "dropColumns", function(st) for i = 1, ns.n do colof(st.schema, ns[i], "dropColumns") end return O.dropColumns(st, ns) end) end
  function M2.rename(x, a, b, ...)
    if select("#", ...) > 0 then fail("rename takes two names: rename(\"old\", \"new\")") end
    colname(b, "rename") colname(a, "rename")
    return lazyop(x, "rename", function(st) colof(st.schema, a, "rename")
      if a ~= b and st.schema.idx[b] then fail("rename: the column '" .. b .. "' exists already") end
      return O.rename(st, {a, b}) end) end
  -- update(col) { v, row -> }, upsert(col) { row -> }, insert(col) { row -> }, or a plain value
  local function setcol(x, mode, col, v, ...)
    if select("#", ...) > 0 then fail(mode .. " takes a column and a value or a block: " .. mode .. "(\"col\") { … }") end
    colname(col, mode)
    return lazyop(x, mode, function(st)
      local s = st.schema
      local j = s.idx[col]
      if mode == "update" and not j then fail("update: no column '" .. col .. "'; " .. O.colhint(s)) end
      if mode == "insert" and j then
        fail("insert: the column '" .. col .. "' exists already; change it with update(\"" .. col .. "\") { } or upsert(\"" .. col .. "\") { }")
      end
      local r
      if type(v) == "function" then
        local f = v
        if mode == "update" then r = O.setcol(st, col, function(old, c, i) return tocell(f(ro(fromcell(old, s.types[j], col)), row(c, i)), col) end, mode, true)
        else r = O.setcol(st, col, function(_, c, i) return tocell(f(row(c, i)), col) end, mode, true) end
        return r end
      -- a plain value: the column keeps its type when the value is of it
      local ty = j and s.types[j] or "any"
      local ok, cv = pcall(totyped, v, ty, col)
      if ok and ty ~= "any" then r = O.setcol(st, col, cv, mode, false)
      else cv = tocell(v, col) r = O.setcol(st, col, function() return cv end, mode, true) end
    return r end, true) end
  function M2.update(x, col, v, ...) return setcol(x, "update", col, v, ...) end
  function M2.upsert(x, col, v, ...) return setcol(x, "upsert", col, v, ...) end
  function M2.insert(x, col, v, ...) return setcol(x, "insert", col, v, ...) end
  function M2.explode(x, col)
    colname(col, "explode")
    return lazyop(x, "explode", function(st)
      colof(st.schema, col, "explode") return O.explode(st, col)
    end, true)
  end
  -- on a stream, lazy: chunk by chunk, the first chunk's flattened records fix the schema (read at the first read or
  -- schema: the stream is pending); a later record with a key the first ones did not have is an error naming
  -- toTable() (D12's JSON Lines rule)
  local function flatstream(st)
    local C = O.C
    local recs = function(c) local l = {t = "list", n = c.n} for i = 1, c.n do l[i] = rowrec(c, i) end return C.flatten(l) end
    local first, s2
    local row = 0
    local function rows(l)
      local out, idx = {}, s2.idx
      for i = 1, l.n do local r = l[i] local o = {} for j = 1, s2.n do o[j] = MISSING end
        for _, k in ipairs(r.k) do local j = idx[k]
          if not j then
            fail("flattenColumns: row " .. (row + i - 1) .. " has the column '" .. k
                .. "', which the first rows of the stream did not have; s.toTable().flattenColumns() reads every row first")
          end
          o[j] = r.v[k] end
        out[i] = o end
      row = row + l.n
      return S.mkchunk(s2, out, l.n) end
    local fs
    fs = P.new(function()
      local c = st.nx(P.WANT)
      first = c and recs(c) or {t = "list", n = 0}
      local cs, seen = {}, {}
      for i = 1, first.n do for _, k in ipairs(first[i].k) do if not seen[k] then seen[k] = true cs[#cs + 1] = k end end end
      s2 = S.schema(cs)
      return s2 end,
      function(want)
        if s2 == nil then local _ = fs.schema end
        if first then local l = first first = nil if l.n > 0 then return rows(l) end end
        local c = st.nx(want) if c == nil then return nil end
        return rows(recs(c)) end, nil, {st})
    return fs end
  function M2.flattenColumns(x, ...) noargs("flattenColumns", ...)
    local st = take(x, "flattenColumns")
    if istable(x) then
      local l, n = {t = "list"}, 0
      for _, c in ipairs(x.chunks) do for i = 1, c.n do n = n + 1 l[n] = rowrec(c, i) end end
      l.n = n
      return P.fromrecords(O.C.flatten(l), nil, TAGTY) end
    return flatstream(st) end

  -- whole-table operations ----------------------------------------------------------------------------------------
  local function whole(x, what)
    if isstream(x) then
      fail(what .. " needs the whole table, and a TableStream is read once: write s.toTable()." .. what
          .. "(…) (toTable() reads the whole stream into memory)")
    end
    return x end
  -- the dsh order of a sort column (spec/16 §15.1): MISSING is an error; null last (first descending); NaN after
  -- every number; one kind of value per column (numbers, strings or DateTimes with an offset)
  local KN = {integer = "an integer", float = "a Double", string = "a string", boolean = "a Boolean"}
  local function sortcheck(t, j, what)
    local s = t.schema
    local col = s.cols[j]
    local k0, n, boxed = nil, 0, false
    for _, c in ipairs(t.chunks) do
      for i = 1, c.n do
        n = n + 1
        local v = c[i][j]
        if v == MISSING then
          fail(what .. ": column '" .. col .. "' is missing in row " .. (n - 1) .. " (its source left it out), so the rows have no order")
        end
        if v ~= nil then
          local k = type(v)
          if k == "number" then
            k = "number"
          elseif k == "table" then
            k = v.t
            if k == "fs" or k == "dur" then
              k = "number" boxed = true
            end
          end
          if k == "date" then local f = v if f.off == nil then k = "ldate" end end
          if k0 == nil then k0 = k elseif k ~= k0 then
            local a, b = c[i][j], nil
            fail(what .. ": column '" .. col .. "' holds " .. (k0 == "number" and "a number" or k0 == "string" and "a string" or k0 == "date"
                and "a DateTime" or "a " .. k0) .. " and " .. (k == "number" and "a number" or k == "string" and "a string" or k == "date"
                and "a DateTime" or k == "boolean" and "a Boolean" or "a " .. tostring(k)) .. " (row " .. (n - 1)
                .. "); '<' compares two numbers, two strings or two DateTimes")
          end
        end
      end
    end
    if k0 ~= nil and k0 ~= "number" and k0 ~= "string" and k0 ~= "date" then
      fail(what .. ": column '" .. col .. "' holds " .. (k0 == "boolean" and "Booleans" or k0 == "bin" and "Bytes" or k0 == "rec" and "maps"
          or k0 == "list" and "lists" or k0) .. ", which have no order")
    end
    return boxed
  end
  -- a boxed filesize or duration of an any column as the number dsh shows (bytes; seconds)
  local function unbox(v)
    if type(v) ~= "table" then return v end
    if v.t == "fs" then return v.n end
    if v.t == "dur" then if v.n % 1000000000 == 0 then return v.n // 1000000000 end return v.n / 1e9 end
    return v end
  local function boxcmp(a, b, ty) if ty == "any" then a, b = unbox(a), unbox(b) end return O.cmp(a, b, ty) end
  local function orderby(x, desc, what, ...)
    local t = whole(x, what)
    local ks = names(what, ...)
    if ks.n == 0 then fail(what .. " needs a column: " .. what .. "(\"size\")") end
    local keys, boxed = {}, false
    for q = 1, ks.n do local j = colof(t.schema, ks[q], what) if sortcheck(t, j, what) then boxed = true end keys[q] = {ks[q], desc} end
    return O.sort(t, keys, boxed and {cmp = boxcmp} or nil) end
  function M2.orderBy(x, ...) return orderby(x, false, "orderBy", ...) end
  function M2.orderByDescending(x, ...) return orderby(x, true, "orderByDescending", ...) end
  -- the rows of a Table with their chunks (for the lambda sorts and groups)
  local function allrows(t)
    local rows, srcs, n = {}, {}, 0
    for _, c in ipairs(t.chunks) do
      for i = 1, c.n do
        n = n + 1 rows[n] = c[i] srcs[n] = c
      end
    end
    return rows, srcs, n
  end
  local function sortedby(x, f, desc, what)
    local t = whole(x, what) fn(f, what)
    local rows, srcs, n = allrows(t)
    local keys, idx = {}, {}
    local k = 0
    for _, c in ipairs(t.chunks) do for i = 1, c.n do k = k + 1 local key = f(row(c, i))
      if key == nil then fail(what .. ": the selector gives null at index " .. (k - 1) .. "; null has no order") end
      keys[k] = key idx[k] = k end end
    local lt = M.keylt
    table.sort(idx, function(a, b)
      local x1, y1 = keys[a], keys[b]
      if desc then if lt(y1, x1) then return true elseif lt(x1, y1) then return false end
      else if lt(x1, y1) then return true elseif lt(y1, x1) then return false end end
      return a < b end)
    local r2, s2 = {}, {} for i = 1, n do r2[i] = rows[idx[i]] s2[i] = srcs[idx[i]] end
    return O.pack(t.schema, r2, s2, n) end
  function M2.sortedBy(x, f) return sortedby(x, f, false, "sortedBy") end
  function M2.sortedByDescending(x, f) return sortedby(x, f, true, "sortedByDescending") end
  -- groupBy("col") and groupBy { }: a map from key to Table, keys in order of first appearance
  local function keyok(v, col, what, lam)
    if v == nil then
      fail(what .. ": " .. (lam and "the selector gives null" or "column '" .. col .. "' is null")
          .. ", and a map key cannot be null; leave those rows out first: filter { it[\"" .. (col or "…") .. "\"] != null }")
    end
    local t = type(v)
    if t == "string" or t == "boolean" or M.isnum(v) then return v end
    fail(what .. ": " .. (lam and "the selector gives " or "column '" .. col .. "' holds ") .. kind(v)
        .. ", which cannot be a map key (a string, number or Boolean)" .. (lam and "" or "; give a key: groupBy { it." .. col .. ".text }"))
  end
  function M2.groupBy(x, a, ...)
    local t = whole(x, "groupBy")
    if select("#", ...) > 0 then fail("groupBy takes one column or a block") end
    local s = t.schema
    local getkey
    if type(a) == "function" then getkey = function(c, i) return keyok(a(row(c, i)), nil, "groupBy", true) end
    else local j = colof(s, a, "groupBy")
      getkey = function(c, i)
        local v = c[i][j]
        if v == MISSING then
          fail("groupBy: column '" .. a .. "' is missing in a row (its source left it out); leave those rows out first: filter { \"" .. a .. "\" in it }")
        end
        return keyok(fromcell(v, s.types[j], a), a, "groupBy") end end
    local out, acc, order = newmap(), {}, {}
    for _, c in ipairs(t.chunks) do for i = 1, c.n do
      local k = getkey(c, i)
      local key = M.keyof and M.keyof(k, "groupBy") or k
      local g = acc[key] if not g then g = {k = k, rows = {}, srcs = {}, n = 0} acc[key] = g order[#order + 1] = key end
      g.n = g.n + 1 g.rows[g.n] = c[i] g.srcs[g.n] = c end end
    for _, key in ipairs(order) do local g = acc[key] put(out, g.k, O.pack(s, g.rows, g.srcs, g.n)) end
    return out end
  -- distinct: rows equal by dialectsh's == (dkey below); a NaN equals nothing, so each row with one is kept
  local dkey
  function M2.distinct(x, ...) noargs("distinct", ...) local nans = 0
    return O.distinct(whole(x, "distinct"), function(v, ty) return dkey(v, ty, function() nans = nans + 1 return "N" .. nans end) end) end
  function M2.transpose(x, ...) noargs("transpose", ...) return O.transpose(whole(x, "transpose")) end
  function M2.reversed(x, ...) noargs("reversed", ...) return O.reversed(whole(x, "reversed")) end

  -- joins (spec/16 §15.6): the receiver probes, other is the build side; keys by dsh's == except null and NaN
  -- integer nanoseconds as the key of the seconds a duration cell is in dsh (r.d == 1 for one second)
  local function durkey(n) if n % 1000000000 == 0 then return "n" .. (n // 1000000000) end return "f" .. string.format("%.17g", n / 1e9) end
  -- a cell's key by dialectsh's ==: 1 and 1.0 alike, an instant whatever its offset, a map's keys in any order, lists
  -- and maps element by element; text length-prefixed, so no text passes for a boundary. nan(): what a NaN gives
  -- (nil for a join, where it equals nothing; a new key each time for distinct)
  function dkey(v, ty, nan)
    local t = type(v)
    if v == nil then return "z" end
    if v == MISSING then return "m" end
    if t == "string" then return (ty == "bytes" and "y" or "s") .. #v .. ":" .. v end
    if t == "boolean" then return v and "bt" or "bf" end
    if t == "number" then
      if v ~= v then return nan and nan() end
      if mtype(v) == "float" then local i = v == math.floor(v) and math.tointeger(v) if i then return "n" .. i end return "f" .. string.format("%.17g", v) end
      if ty == "duration" then return durkey(v) end
      return "n" .. v end
    local k = v.t
    if k == "date" then return (v.off and "d" or "L") .. v.s .. ":" .. (v.ns or 0) end
    if k == "bin" then return "y" .. #v.s .. ":" .. v.s end
    if k == "fs" then return "n" .. v.n end
    if k == "dur" then return durkey(v.n) end
    if k == "list" then local o = {"l", v.n, "("}
      for i = 1, v.n do local e = dkey(v[i], nil, nan) if e == nil then return nil end o[#o + 1] = #e .. ":" .. e end
      o[#o + 1] = ")" return concat(o) end
    if k == "rec" then local ks = {} for i, kk in ipairs(v.k) do ks[i] = kk end table.sort(ks)
      local o = {"r", #ks, "("}
      for _, kk in ipairs(ks) do local e = dkey(v.v[kk], nil, nan) if e == nil then return nil end o[#o + 1] = #kk .. ":" .. kk .. #e .. ":" .. e end
      o[#o + 1] = ")" return concat(o) end
    return "j" .. O.nuon(v)
  end
  local function joinkey(v, ty) return dkey(v, ty, nil) end
  local HOW = {join = "inner", leftJoin = "left", rightJoin = "right", fullJoin = "outer"}
  local function join(x, what, other, key, ok2, ...)
    if not istable(other) then
      fail(what .. ": the other side is a Table, not " .. kind(other) .. (isstream(other) and "; read it first with toTable()" or ""))
    end
    local o, _, n = opts(what, 3, key, ok2, ...)
    local okey = o.otherKey
    if n >= 2 and ok2 ~= nil and getmetatable(ok2) ~= M.NBOX then okey = ok2 end
    if okey == nil then okey = key end
    colname(key, what) colname(okey, what)
    local rs = other.schema
    if not rs.idx[okey] then
      fail(what .. ": the other table has no column '" .. okey .. "'; " .. (rs.unknown and O.colhint(rs) or "its columns are " .. cols(rs)))
    end
    local function missing() fail(what .. ": a key cell is missing (its source left it out); the key column '" .. key .. "' must be there in every row") end
    return lazyop(x, what, function(st)
      local ls = st.schema
      colof(ls, key, what)
      -- a column of other (but its key) that the receiver has: found from the two schemas, before any row is read
      for _, c in ipairs(rs.cols) do
        if c ~= okey and ls.idx[c] then
          fail(what .. ": both tables have a column '" .. c .. "'; rename or drop it first: other.rename(\"" .. c
              .. "\", \"…\"), other.dropColumns(\"" .. c .. "\"), or select(…)")
        end
      end
      return O.join(st, other, key, okey, HOW[what], {key = joinkey, missing = missing, dropkey = true}) end) end
  for w in pairs(HOW) do M2[w] = function(x, ...) return join(x, w, ...) end end

  -- terminal operations --------------------------------------------------------------------------------------------
  -- every row of x as a Row, through body(nextrow); a stream is closed however it ends
  local function rows(x, what, body)
    local st = take(x, what)
    local c, i = nil, 0
    local function nextrow()
      i = i + 1
      if c == nil or i > c.n then c = st.nx(P.WANT) i = 1 if c == nil then return nil end end
      return row(c, i) end
    local ok, r = pcall(body, nextrow)
    local ce = st.cl()
    if not ok then storefail(r) end
    if ce ~= nil then storefail(ce) end
    return r end
  local function opt(f, what) if f ~= nil then fn(f, what) end return f end
  function M2.first(x, f) opt(f, "first") return rows(x, "first", function(nx) while true do local r = nx()
      if r == nil then fail(f and "first: no row matches" or "first: the table is empty; firstOrNull() gives null") end
      if not f or D.b(f(r)) then return r end end end) end
  function M2.firstOrNull(x, f)
    opt(f, "firstOrNull")
    return rows(x, "firstOrNull", function(nx)
      while true do
        local r = nx() if r == nil then
          return nil
        end if not f or D.b(f(r)) then
          return r
        end
      end
    end)
  end
  function M2.count(x, f) opt(f, "count")
    if istable(x) and not f then return x.n end
    return rows(x, "count", function(nx)
      local k = 0 while true do
        local r = nx() if r == nil then
          return k
        end if not f or D.b(f(r)) then
          k = k + 1
        end
      end
    end)
  end
  function M2.any(x, f)
    opt(f, "any")
    return rows(x, "any", function(nx)
      while true do
        local r = nx() if r == nil then
          return false
        end if not f or D.b(f(r)) then
          return true
        end
      end
    end)
  end
  function M2.forEach(x, f) fn(f, "forEach") rows(x, "forEach", function(nx) while true do local r = nx() if r == nil then return end f(r) end end) end
  function M2.fold(x, init, f)
    fn(f, "fold")
    return rows(x, "fold", function(nx)
      local a = init while true do
        local r = nx() if r == nil then
          return a
        end a = f(a, r)
      end
    end)
  end
  function M2.sumOf(x, f)
    fn(f, "sumOf")
    return rows(x, "sumOf", function(nx)
      return M.sumpull(function()
        local r = nx() if r == nil then
          return nil
        end return true, r
      end, f, "sumOf")
    end)
  end
  function M2.column(x, n, ...) if select("#", ...) > 0 then fail("column takes one name") end
    local s = x.schema local j = colof(s, n, "column") local ty = s.types[j]
    local st = take(x, "column")
    local l = newlist()
    local ok, e = pcall(function() for c, i in P.rows(st) do local v = c[i][j] l.n = l.n + 1 if v ~= MISSING then l[l.n] = fromcell(v, ty, n) end end end)
    st.cl()
    if not ok then storefail(e) end
    return l end
  function M2.toList(x, ...) noargs("toList", ...)
    local st = take(x, "toList")
    local l = newlist()
    local ok, e = pcall(function() for c, i in P.rows(st) do l.n = l.n + 1 l[l.n] = rowmap(c, i) end end)
    st.cl()
    if not ok then storefail(e) end
    return l end
  function M2.columns(x, ...) noargs("columns", ...) local s = x.schema local l = newlist(s.n) for j = 1, s.n do l[j] = s.cols[j] end return l end
  function M2.types(x, ...) noargs("types", ...) local s = x.schema local l = newlist(s.n) for j = 1, s.n do l[j] = s.types[j] end return l end
  function M2.toTable(x, ...) noargs("toTable", ...) if istable(x) then return x end return collect(take(x, "toTable"), true) end
  function M2.toStream(x, ...) noargs("toStream", ...) if isstream(x) then return x end return P.of(x) end

  -- text and files (spec/16 §15.7) ---------------------------------------------------------------------------------
  -- seconds of a duration cell as decimal text, up to nine fraction digits
  local function dursecs(n)
    local neg = n < 0 if neg then n = -n end
    local s, f = n // 1000000000, n % 1000000000
    local t = tostring(s) if f ~= 0 then t = t .. (string.format(".%09d", f):gsub("0+$", "")) end
    return (neg and "-" or "") .. t end
  local function ftext(v)
    if v ~= v then
      return "NaN"
    elseif v == huge then
      return "Infinity"
    elseif v == -huge then
      return "-Infinity"
    end
    return M.numstr(real(v))
  end
  -- a cell's text in CSV and TSV: the value r.x gives (a filesize integer bytes, a duration seconds, a datetime its
  -- text); a nested cell is an error naming toJsonLines()
  local function celltext(v, ty, col, row0)
    if v == nil or v == MISSING then return "" end
    local t = type(v)
    if t == "string" then return v end
    if t == "boolean" then return tostring(v) end
    if t == "number" then
      if mtype(v) == "float" then return ftext(v) end
      if ty == "duration" then return dursecs(v) end
      return tostring(v) end
    local k = v.t
    if k == "date" then return ddoc().dtcanon("dt", v.s, v.ns or 0, v.off or 0) end
    if k == "fs" then return tostring(v.n) elseif k == "dur" then return dursecs(v.n) elseif k == "bin" then return v.s end
    fail("column " .. col .. ", row " .. row0 .. ": a " .. (k == "rec" and "map" or "list") .. " cannot be written as CSV; write JSON lines: toJsonLines()") end
  local function quoter(sep)
    local pat = "[" .. (sep:match("%W") and "%" .. sep or sep) .. '"\r\n]'
    return function(s) if s:find(pat) then return '"' .. s:gsub('"', '""') .. '"' end return s end end
  local function sepof(o, what)
    local sep = o.sep == nil and "," or o.sep
    if type(sep) ~= "string" or #sep ~= 1 or sep == '"' or sep == "\n" or sep == "\r" then
      fail(what .. ": sep = is one character, not a quote or a line end (" .. str(sep) .. ")")
    end
    return sep end
  -- a writer of CSV records: head() -> the header line, line(c, i, n) -> row i of chunk c (n: its number) as one record
  local function csvwriter(s, sep)
    local q = quoter(sep)
    local w = s.n
    local conv = {}
    for j = 1, w do local ty, col = s.types[j], s.cols[j]
      if ty == "string" then conv[j] = function(v) if v == nil or v == MISSING then return "" end return q(v) end
      elseif ty == "int" then conv[j] = function(v, n) if mtype(v) == "integer" then return tostring(v) end return celltext(v, ty, col, n) end
      else conv[j] = function(v, n) return q(celltext(v, ty, col, n)) end end end
    local f = {}
    return function() local h = {} for j = 1, w do h[j] = q(s.cols[j]) end return concat(h, sep) end,
      function(c, i, n)
        local r = c[i]
        for j = 1, w do
          f[j] = conv[j](r[j], n)
        end
        if w == 1 and f[1] == "" then
          return '""'
        end
        return concat(f, sep, 1, w)
      end
    end
  -- JSON lines: one object a row, the cells as r.x gives them (a duration seconds, a datetime its text); a string that
  -- is not UTF-8 is an error naming the column, the row and toCsv
  local JT
  local function jlwriter(s)
    JT = JT or M.purelib("jsontext")
    local function jk(v)
      local t = type(v)
      if v == nil then return "null" end
      if t == "boolean" then return "bool" elseif t == "string" then return "string" end
      if t == "number" then return "raw", (mtype(v) == "float" and M.numstr(real(v)) or tostring(v)) end
      local k = v.t
      if k == "rec" then return "map", v.k, function(x) return v.v[x] end end
      if k == "list" then return "list", v.n, function(i) return v[i] end end
      if k == "date" then return "raw", '"' .. ddoc().dtcanon("dt", v.s, v.ns or 0, v.off or 0) .. '"' end
      if k == "fs" then return "raw", tostring(v.n) elseif k == "dur" then return "raw", dursecs(v.n) end
      if k == "dsec" then return "raw", v.n end
      return nil end
    return function(c, i, n)
      local r = c[i] local k, vv = {}, {}
      for j = 1, s.n do local x = r[j]
        if x ~= MISSING then
          local ty, col = s.types[j], s.cols[j]
          if type(x) == "string" and (ty == "bytes" or not utf8.len(x)) then
            fail("toJsonLines: column " .. col .. ", row " .. n .. ": " .. (ty == "bytes" and "bytes" or "text that is not UTF-8")
                .. ", which JSON cannot carry; toCsv() writes bytes as they are")
          end
          if type(x) == "table" and x.t == "bin" then
            fail("toJsonLines: column " .. col .. ", row " .. n .. ": bytes, which JSON cannot carry; toCsv() writes bytes as they are")
          end
          if mtype(x) == "float" and (x ~= x or x == huge or x == -huge) then
            fail("toJsonLines: column " .. col .. ", row " .. n .. ": " .. ftext(x) .. ", which JSON cannot carry")
          end
          if type(x) == "table" and (x.t == "rec" or x.t == "list") then
            local why = T.codec.jbad(x)
            if why then
              fail("toJsonLines: column " .. col .. ", row " .. n .. ": a nested cell holds " .. why .. ", which JSON cannot carry")
            end
          end
          if ty == "duration" and mtype(x) == "integer" then x = {t = "dsec", n = dursecs(x)} end
          k[#k + 1] = col vv[col] = x end end
      local ok, t = pcall(JT.encode, {t = "rec", k = k, v = vv}, jk)
      if not ok then fail("toJsonLines: row " .. n .. ": " .. (type(t) == "table" and (t.m or "?") or tostring(t))) end
      return t end end
  -- the records of x as text pieces through out(text); kind csv, tsv or jsonl
  local function writeall(x, kind, o, what, out)
    local st = take(x, what)
    local s = st.schema
    local line, head
    if kind == "jsonl" then line = jlwriter(s)
    else head, line = csvwriter(s, kind == "tsv" and "\t" or sepof(o, what)) end
    local ok, e = pcall(function()
      if head and bool(o.header, what .. ": header") ~= false then out(head() .. "\n") end
      local n = 0
      while true do
        local c = st.nx(S.ROWS) if c == nil then break end
        local t = {}
        for i = 1, c.n do t[i] = line(c, i, n) n = n + 1 end
        out(concat(t, "\n") .. "\n")
      end end)
    local ce = st.cl()
    if not ok then storefail(e) end
    if ce ~= nil then storefail(ce) end end
  local TEXTWAY = {toCsv = "writeCsv(f), csvLines()", toTsv = "writeTsv(f), tsvLines()", toJsonLines = "writeJsonLines(f)", render = "print()"}
  local function textof(x, kind, what, ...)
    if isstream(x) then
      fail(what .. "() gives all the text at once, and a TableStream is read once: write it as it comes with " .. TEXTWAY[what] .. ", or s.toTable()."
          .. what .. "() (toTable() reads the whole stream into memory)")
    end
    local o = opts(what, 0, ...)
    local acc, n = {}, 0
    writeall(x, kind, o, what, function(t)
      n = n + #t if n > M.MAXSTR then
        fail(what .. ": the text would be longer than " .. M.MAXSTR .. " bytes; write it to a file: " .. TEXTWAY[what]:match("^[^,]+"))
      end acc[#acc + 1] = t
    end)
    return concat(acc) end
  function M2.toCsv(x, ...) return textof(x, "csv", "toCsv", ...) end
  function M2.toTsv(x, ...) return textof(x, "tsv", "toTsv", ...) end
  function M2.toJsonLines(x, ...) return textof(x, "jsonl", "toJsonLines", ...) end
  -- written through useWriter's path: atomic, the write budget, the policy's open event (lib/pure/dfile.lua)
  local function writefile(x, kind, what, f, ...)
    local o = opts(what, 0, ...)
    local ef = M.ext("dfile")
    if type(f) == "string" then f = ef.make(f) end
    if not ef.isfile(f) then fail(what .. " takes a File or a path, not " .. M.kind(f)) end
    local st = isstream(x) and x or nil
    local ok, e = pcall(D.m, f, "useWriter", function(w) writeall(x, kind, o, what, function(t) D.m(w, "print", t) end) end)
    if not ok then if st and not st.used then st.cl() end error(e, 0) end end
  function M2.writeCsv(x, f, ...) return writefile(x, "csv", "writeCsv", f, ...) end
  function M2.writeTsv(x, f, ...) return writefile(x, "tsv", "writeTsv", f, ...) end
  function M2.writeJsonLines(x, f, ...) return writefile(x, "jsonl", "writeJsonLines", f, ...) end
  -- csvLines(), tsvLines(): a Sequence of records, the header first
  local function lines(x, kind, what, ...)
    local o = opts(what, 0, ...)
    local st = take(x, what)
    local head, line = csvwriter(st.schema, kind == "tsv" and "\t" or sepof(o, what))
    local hd = bool(o.header, what .. ": header") ~= false
    local c, i, n = nil, 0, 0
    local SQ = M.ext("dseq")
    local src = SQ.source(function()
      if hd then hd = false return true, head() end
      i = i + 1
      if c == nil or i > c.n then local ok, r = pcall(st.nx, P.WANT) if not ok then storefail(r) end c, i = r, 1 if c == nil then return nil end end
      n = n + 1 return true, line(c, i, n - 1) end, isstream(x) and function() st.cl() end or nil)
    return SQ.seq(src) end
  function M2.csvLines(x, ...) return lines(x, "csv", "csvLines", ...) end
  function M2.tsvLines(x, ...) return lines(x, "tsv", "tsvLines", ...) end
  -- the bordered table (lib/pure/tablefmt.lua's box), the cells as dsh shows them
  local function cellshow(v, ty, col)
    if v == nil then return "", false end
    if v == MISSING then return "❎", false end
    local t = type(v)
    if t == "number" then return (mtype(v) == "float" and ftext(v) or (ty == "duration" and dursecs(v) or tostring(v))), true end
    if t == "string" and ty ~= "bytes" then return v, false end
    if t == "table" and v.t == "date" then return ddoc().dtcanon("dt", v.s, v.ns or 0, v.off or 0), false end
    if t == "table" and (v.t == "rec" or v.t == "list") then return (T.fmt.cell(v, ty)), false end
    local ok, s = pcall(function() return str(fromcell(v, ty, col)) end)
    return ok and s or "?", false end
  local function box(s, rows0, base)
    local head = {{"#", true}}
    for j = 1, s.n do head[j + 1] = s.cols[j] end
    local rs = {}
    for q, rc in ipairs(rows0) do
      local c, k = rc[1], rc[2]
      local r = {{tostring(base + q - 1), true}}
      local src = c[k]
      for j = 1, s.n do local t, ra = cellshow(src[j], s.types[j], s.cols[j]) r[j + 1] = {t, ra} end
      rs[q] = r end
    if #rs == 0 then return T.fmt.box(nil, {{{"empty table"}}}) end
    return T.fmt.box(head, rs) end
  function M2.render(x, ...) noargs("render", ...)
    if isstream(x) then
      fail("render() gives all the text at once, and a TableStream is read once: print() writes it as it comes, or s.toTable().render() (toTable() reads the whole stream into memory)")
    end
    if x.n > T.fmt.MAXROWS then
      fail("render: the table has " .. x.n .. " rows, more than " .. T.fmt.MAXROWS .. " shown at once; print() pages, or take(n) first")
    end
    local rs = {} for i = 1, x.n do local c, k = S.locate(x, i) rs[i] = {c, k} end
    local t = box(x.schema, rs, 0)
    if #t > M.MAXSTR then fail("render: the text would be longer than " .. M.MAXSTR .. " bytes; print() writes it page by page") end
    return t end
  -- print(): page by page (F.PAGE rows a box), on a stream as the rows come
  function M2.print(x, ...) noargs("print", ...)
    local st = take(x, "print")
    local page, base, any = {}, 0, false
    local function flush()
      if #page == 0 and any then return end
      M.hostwrite(box(st.schema, page, base) .. "\n") any = true base = base + #page page = {} end
    local ok, e = pcall(function()
      for c, i in P.rows(st) do page[#page + 1] = {c, i} if #page >= T.fmt.PAGE then flush() end end
      flush() end)
    st.cl()
    if not ok then storefail(e) end end

  -- conversions and SQLite (spec/16 §15.8) -------------------------------------------------------------------------
  -- toSqlite(db, name, ifExists = "fail" | "replace" | "append") and the tables of sql(a = t) { }: the host's sink
  -- (lib/rt/tsrc.lua: one transaction, one prepared statement, the declared types), fed canonical cells in calls of at
  -- most 256 rows, 64 KiB and 100,000 nodes (the level-3 bridge's bounds)
  local function nodes(v) if type(v) ~= "table" then return 1 end local n = 1
    if v.t == "rec" then
      for _, k in ipairs(v.k) do
        n = n + 1 + nodes(v.v[k])
      end
    elseif v.t == "list" then
      for i = 1, v.n do
        n = n + nodes(v[i])
      end
    else
      n = n + 3
    end
    return n end
  local function sink(x, h, what)
    local st = take(x, what)
    local s = st.schema
    local ok, e = pcall(function()
      while true do
        local c = st.nx(256) if c == nil then break end
        local batch, by, nd = {}, 0, 0
        for i = 1, c.n do
          local r = c[i]
          local rb, rn = 0, 1
          for j = 1, s.n do local v = r[j] rb = rb + S.cellbytes(v) if type(v) == "table" then rn = rn + nodes(v) else rn = rn + 1 end end
          if #batch > 0 and (by + rb > 65536 or nd + rn > 100000) then M.hostsqlsink("add", h, batch) batch, by, nd = {}, 0, 0 end
          batch[#batch + 1] = r by = by + rb nd = nd + rn
        end
        if #batch > 0 then M.hostsqlsink("add", h, batch) end
      end end)
    local ce = st.cl()
    if not ok then return false, e end
    if ce ~= nil then return false, ce end
    return true end
  local function tosink(x, db, name, ie, what)
    if x.schema.n == 0 and x.schema.unknown then fail(what .. ": the table has no columns, and a SQLite table needs one; " .. O.colhint(x.schema)) end
    local h = M.hostsqlsink("open", db, name, x.schema.cols, x.schema.types, ie)
    local ok, e = sink(x, h, what)
    if not ok then M.hostsqlsink("close", h)
      -- the sink's messages say toSqlite; sql(name = t) names itself
      if what ~= "toSqlite" then
        if type(e) == "table" and type(e.msg) == "string" then e.msg = e.msg:gsub("toSqlite: row", what .. ": row", 1)
        elseif type(e) == "string" then e = e:gsub("toSqlite: row", what .. ": row", 1) end end
      storefail(e) end
    M.hostsqlsink("finish", h) end
  function M2.toSqlite(x, db, name, ...)
    local o = opts("toSqlite", 0, ...)
    if type(name) ~= "string" or name == "" then fail("toSqlite needs a database and a table name: t.toSqlite(db, \"name\")") end
    local ie = o.ifExists or "fail"
    if ie ~= "fail" and ie ~= "replace" and ie ~= "append" then fail("toSqlite: ifExists is \"fail\", \"replace\" or \"append\", not " .. str(ie)) end
    if isstream(x) and x.used then take(x, "toSqlite") end
    tosink(x, db, name, ie, "toSqlite") end

  -- the Table and TableStream types ----------------------------------------------------------------------------------
  local function tstr(t) return "Table(" .. plural(t.n, "row", "rows") .. (t.schema.n > 0 and ": " .. cols(t.schema) or "") .. ")" end
  local function sstr(s)
    return "TableStream(" .. (P.pending(s) and "columns known at the first read" or cols(s.schema)) .. ")" .. (s.used and " (read)" or "")
  end
  local GM = {}
  for k, f in pairs(M2) do GM[k] = guard(f) end
  local SM2 = {}
  for k, f in pairs(GM) do SM2[k] = f end
  -- for (r in x): a Row each pass; a stream is closed on break, return or an error (the loop's closing value)
  local CL = {__close = function(c) if c.st then c.st.cl() end end}
  local function each(x)
    local st = take(x, "a for loop")
    local c, i, k = nil, 0, 0
    return function()
      i = i + 1
      if c == nil or i > c.n then local ok, r = pcall(st.nx, P.WANT) if not ok then storefail(r) end c, i = r, 1 if c == nil then return nil end end
      k = k + 1 return k, row(c, i) end, nil, nil, setmetatable({st = isstream(x) and st or nil}, CL) end
  local OPTS = {toCsv = {"header", "sep"}, toTsv = {"header"}, writeCsv = {"header", "sep"}, writeTsv = {"header"}, csvLines = {"header", "sep"},
      tsvLines = {"header"},
    toSqlite = {"ifExists"}, join = {"otherKey"}, leftJoin = {"otherKey"}, rightJoin = {"otherKey"}, fullJoin = {"otherKey"}, map = {"columns"}}
  local ARITY = {filter = 1, takeWhile = 1, take = 1, drop = 1, map = 2, rename = 2, explode = 1, flattenColumns = 0, sortedBy = 1, sortedByDescending = 1,
    distinct = 0, transpose = 0, reversed = 0, first = 1, firstOrNull = 1, count = 1, any = 1, forEach = 1, fold = 2, sumOf = 1, column = 1, toList = 0,
    columns = 0, types = 0, toTable = 0, toStream = 0, render = 0, print = 0}
  local WHOLE = {orderBy = 1, orderByDescending = 1, sortedBy = 1, sortedByDescending = 1, groupBy = 1, distinct = 1, transpose = 1, reversed = 1}
  -- t.x: a Table's one property is size; a column name gets the way to its cells
  local function tany(x, n)
    local what = istable(x) and "a Table" or "a TableStream"
    if n == "size" then fail("a TableStream has no property 'size': it is read once and does not know its size; s.count(), or s.toTable().size") end
    if GM[n] then fail(what .. "'s " .. n .. " is a method: write ." .. n .. "()") end
    if x.schema.idx[n] then
      fail(what .. " has no property '" .. n .. "'; '" .. n .. "' is a column: its cells are " .. (istable(x) and "t.column(\"" .. n
          .. "\")" or "s.column(\"" .. n .. "\")") .. ", a row's is r." .. n)
    end
    fail(what .. " has no property '" .. n .. "'") end
  local function tmember(x, w)
    if w == "size" and istable(x) then
      return ""
    end
    if GM[w] then
      return "()"
    end
    if x.schema.idx[w] then
      return ""
    end
    return nil
  end
  local TMAP = guard(tmap)
  M.register(TABLE, {name = "Table", m = GM, tmap = TMAP, opts = OPTS, arity = ARITY, each = each, str = tstr,
    get = {size = function(t) return t.n end},
    idx = function(t, i)
      i = M.parse and (mtype(i) == "float" and math.tointeger(i) or i) or i
      if not isint(i) then fail("a Table's index is an integer (a row), not " .. kind(i)) end
      if i < 0 or i >= t.n then fail("index " .. i .. " is out of range (size " .. t.n .. ")") end
      local c, k = S.locate(t, i + 1) return row(c, k) end,
    member = tmember, any = tany,
    json = "; write t.toJsonLines(), or t.toList().toJson()",
        noarg = "a Table is not a command argument; feed a command its text: run { … }.input(t.toTsv(header = false))",
    hint = function(n)
      if n == "sortBy" then
        return "; a Table is sorted by orderBy(\"col\") or sortedBy { }"
      end
      if n == "toSequence" or n == "asSequence" then
        return "; write t.toStream()"
      end
      return ""
    end})
  M.register(STREAM, {name = "TableStream", m = SM2, tmap = TMAP, opts = OPTS, arity = ARITY, each = each, str = sstr, member = tmember, any = tany,
    json = "; write s.writeJsonLines(f), or s.toTable().toJsonLines()",
        noarg = "a TableStream is not a command argument; write s.writeTsv(f), or s.toTable().toTsv()",
    hint = function(n)
      if n == "size" then return "; a TableStream is read once and does not know its size: s.count(), or s.toTable().size" end
      return "" end})

  -- sources (spec/16 §15.3) -------------------------------------------------------------------------------------------
  local function rec(v, i, what)
    if isrow(v) then return rowrec(v.c, v.i) end
    if getmetatable(v) ~= M.MAP then fail(what .. ": element " .. i .. " is " .. kind(v) .. ", not a map") end
    local k, vv = {}, {}
    for q, key in ipairs(v.k) do
      if type(key) ~= "string" then
        fail(what .. ": element " .. i .. " has the key " .. str(key) .. "; a column name is a string")
      end k[q] = key vv[key] = v.v[key]
    end
    return {k = k, v = vv} end
  -- Table.of(listOfMaps, types = null): the union of the keys in order of first appearance
  local function of(list, ...)
    local o = opts("of", 0, ...)
    if not M.islist(list) then fail("Table.of takes a list of maps, not " .. kind(list)) end
    local recs, ccols, idx = {}, {}, {}
    for i = 1, list.n do local r = rec(list[i], i - 1, "Table.of") recs[i] = r
      for _, k in ipairs(r.k) do if not idx[k] then ccols[#ccols + 1] = k idx[k] = #ccols end end end
    local s0 = S.schema(ccols)
    local tys = typesopt(o.types, s0, "Table.of")
    local s = s0 if tys then local t2 = {} for j = 1, s0.n do t2[j] = tys[j] or "any" end s = S.schema(ccols, t2) end
    local b, out = S.builder(s, tys ~= nil), {}
    for i = 1, list.n do
      local r, rw = recs[i], {}
      for j = 1, s.n do rw[j] = MISSING end
      for _, k in ipairs(r.k) do local j = idx[k] local v = r.v[k]
        if isrow(list[i]) then
          rw[j] = s.types[j] ~= "any" and v ~= nil and totyped(fromcell(v, "any", k), s.types[j], k) or v
        elseif s.types[j] ~= "any" then
          rw[j] = totyped(v, s.types[j], k)
        else
          rw[j] = tocell(v, k)
        end
      end
      local f = b:add(rw) if f then out[#out + 1] = f end
    end
    local f = b:finish() if f then out[#out + 1] = f end
    local t = S.table(s, out)
    if tys then
      -- the columns types = does not name keep the inferred type
      local rest = false for j = 1, s.n do if not tys[j] then rest = true end end
      if not rest then return t end
    end
    return collect(P.of(t), true) end
  -- CSV, TSV, JSON Lines over a block source rd() (and its close)
  local function csvopts(o, what, tsv)
    local hdr = bool(o.header, what .. ": header")
    local cs = o.columns
    if cs ~= nil then if not M.islist(cs) then fail(what .. ": columns = is a List of names, not " .. kind(cs)) end
      local l = {} for i = 1, cs.n do l[i] = colname(cs[i], what .. ": columns =") end cs = l end
    if hdr == false and cs == nil then
      fail(what .. ": header = false needs the column names: columns = [\"a\", \"b\"] (for lists of fields, parseCsvRows())")
    end
    return {sep = tsv and "\t" or sepof(o, what), header = hdr, columns = cs} end
  -- a reader's errors from the codec (a line past the cap, a bad quote) name the reader
  local function named(st, what)
    local nx0 = st.src
    st.src = function(w) local ok, c = pcall(nx0, w)
      if not ok then
        if type(c) == "table" and c.tstore and type(c.msg) == "string" and c.msg:sub(1, #what + 1) ~= what .. ":" then
          c.msg = what .. ": " .. c.msg
        end error(c, 0)
      end
      return c end
    return st end
  local function csvstream(rd, cl, o, what, tsv)
    local co = csvopts(o, what, tsv)
    local ok, st = pcall(T.codec.csv, rd, cl, co)
    if not ok then
      if type(st) == "table" and st.tstore == "header" then fail(what .. ": " .. st.msg .. "; for a file without a header write header = false") end
      if type(st) == "table" and st.tstore and type(st.msg) == "string" then fail(what .. ": " .. st.msg) end
      storefail(st) end
    return retyped(named(st, what), typesopt(o.types, st.schema, what), what) end
  local function jlstream(rd, cl, o, what)
    local cs = o.columns
    if cs ~= nil then
      if not M.islist(cs) then
        fail(what .. ": columns = is a List of names, not " .. kind(cs))
      end
      local l = {}
      for i = 1, cs.n do
        l[i] = colname(cs[i], what .. ": columns =")
      end cs = l
    end
    local ok, st = pcall(T.codec.jsonl, rd, cl, {columns = cs})
    if not ok then if type(st) == "table" and st.tstore and type(st.msg) == "string" then fail(what .. ": " .. st.msg) end storefail(st) end
    -- a later row with a new key names the key and the reader that widens (D12)
    local nx0 = st.src
    st.src = function(w) local ok2, c = pcall(nx0, w)
      if not ok2 then
        if type(c) == "table" and c.tstore == "jsonkey" then
          fail(what .. ": " .. (c.msg:match("^(.-); give") or c.msg) .. "; read the whole text with Table.fromJsonLines(text), which takes every key")
        end error(c, 0)
      end
      return c end
    return named(st, what) end
  local function text(s, what)
    if type(s) ~= "string" then
      fail(what .. " reads text (a String), not " .. kind(s) .. (M.ext("dfile").isfile(s) and "; for a file write f.read" .. what:match("from(%a+)")
          .. "Table()" or ""))
    end
    return s
  end
  local function fromcsv(s, tsv, ...)
    local what = tsv and "Table.fromTsv" or "Table.fromCsv"
    local o = opts(what, 0, ...)
    return collect(csvstream(T.codec.ofstring(text(s, what)), nil, o, what, tsv)) end
  -- Table.fromJsonLines(text): every row read, so a later new key widens the schema (as Table.of)
  -- every record of a block source rd(), a line at a time; the records are charged as they are read (a budget
  -- token, released once the Table holds them), so a large input is refused before it is all in memory; cl (the
  -- source's close, or nil) runs however it ends
  local function jlrecords(rd, cl, what)
    local tok
    local ok, r = pcall(function()
      tok = S.budget(0)
      local list, n, line, buf, p = {n = 0}, 0, 0, "", 1
      local function one(l)
        line = line + 1
        if l:find("%S") then
          local ok2, v = pcall(T.codec.decode, l)
          if not ok2 then fail(what .. ": line " .. line .. ": " .. (type(v) == "table" and (v.m or "?") or tostring(v))) end
          if not P.isrec(v) then fail(what .. ": line " .. line .. " is not a JSON object") end
          local okb, m = tok:add(S.cellbytes(v) + 40)
          if not okb then error({tstore = "memory", msg = what .. ": " .. tostring(m)}, 0) end
          n = n + 1 list[n] = v end end
      while true do
        local b = rd()
        if b == nil then break end
        buf = p > #buf and b or buf:sub(p) .. b p = 1
        while true do
          local e = buf:find("\n", p, true)
          if not e then break end
          one(buf:sub(p, e - 1)) p = e + 1
        end
        if #buf - p + 1 > S.MAXSTR then fail(what .. ": line " .. (line + 1) .. " is longer than " .. S.MAXSTR .. " bytes") end
      end
      if p <= #buf then one(buf:sub(p)) end
      buf = nil
      list.n = n
      return P.fromrecords(list, nil, TAGTY) end)
    if cl then cl() end
    if tok then tok:release() end
    if not ok then if type(r) == "table" and r.tstore then storefail(r) end error(r, 0) end
    return r end
  local function fromjl(s, ...)
    local o = opts("Table.fromJsonLines", 0, ...)
    text(s, "Table.fromJsonLines")
    if o.columns ~= nil then return collect(jlstream(T.codec.ofstring(s), nil, o, "Table.fromJsonLines")) end
    return jlrecords(T.codec.ofstring(s), nil, "Table.fromJsonLines") end
  -- the readers of a File and of a Sequence of lines: the lines' Sequence is the block source (its close is owned)
  local function shut(src) local r = src.reg if r then src.reg = nil local c = M.disown(r, src) if c then c() end end end
  local function seqsource(sq, what)
    local SQ = M.ext("dseq")
    if getmetatable(sq) ~= SQ.SEQ then fail(what .. " reads a Sequence of lines, not " .. kind(sq)) end
    if sq.used then
      fail("a Sequence is read once, and this one was read already (by " .. sq.used .. "); keep its elements with toList() to read them again")
    end
    sq.used = what
    local pull, src = sq.pull, sq.src
    return T.codec.lines(function()
      local ok, v = pull() if ok then
        if type(v) ~= "string" then
          fail(what .. ": the Sequence gives " .. kind(v) .. ", not lines of text")
        end return v
      end
    end),
      function() shut(src) end end
  -- a File's text in blocks as read (decoded), so the CSV reader finds the line ends itself: a quoted CR or CRLF
  -- in a cell stays as it is, as fromCsv(readText()) keeps it
  local function blocksource(f, codec, what)
    local sq = M.ext("dfile").lineblocks(f, codec)
    sq.used = what
    local pull, src = sq.pull, sq.src
    -- pieces gathered up to a block, so a small file is read to its end (and its descriptor given back) at the first
    -- call, as the lines' source did
    return function()
      local o, b = {}, 0
      while b < T.codec.BLOCK do local ok, v = pull() if not ok then break end o[#o + 1] = v b = b + #v end
      if #o == 0 then return nil end
      return concat(o) end, function() shut(src) end end
  local function streamof(rd, cl, kindn, o, what)
    local st
    if kindn == "jsonl" then st = jlstream(rd, cl, o, what) else st = csvstream(rd, cl, o, what, kindn == "tsv") end
    return own(st) end
  -- seq.csvStream(…) and the others (lib/pure/dseq.lua)
  local function seqstream(sq, kindn, what, ...)
    local o = opts(what, 0, ...)
    local rd, cl = seqsource(sq, what)
    return streamof(rd, cl, kindn, o, what) end
  -- f.csvStream(codec, …): the File's lines in blocks (lineSequence's path: the policy's open, the codec)
  local function filestream(f, kindn, what, ...)
    local o, _, n, a = opts(what, 1, ...)
    local codec = n >= 1 and a[1] or nil
    if codec ~= nil and o.codec ~= nil then fail(what .. ": the codec is given twice (as an argument and as codec =)") end
    codec = codec or o.codec
    local rd, cl = blocksource(f, codec, what)
    return streamof(rd, cl, kindn, o, what) end
  local function fileread(f, kindn, what, ...)
    local o = opts(what, 0, ...)
    local rd, cl = blocksource(f, nil, what)
    -- every row read: a later new key widens, as Table.fromJsonLines
    if kindn == "jsonl" and o.columns == nil then return jlrecords(rd, cl, what) end
    return collect(streamof(rd, cl, kindn, o, what)) end

  -- Table.ls, Table.walk, Table.ps: the sources of lib/rt/tsrc.lua (T2), through the host (M.hosttsrc: the policy's
  -- look and exec events, the held directories; at level 3 a stream handle)
  local function tsrc(kindn, what, ...)
    local o0, _, n, a = opts(what, kindn == "ps" and 0 or 1, ...)
    local o = {}
    if kindn ~= "ps" then
      local p = n >= 1 and a[1] or o0.path
      if n >= 1 and o0.path ~= nil then fail(what .. ": the path is given twice (as an argument and as path =)") end
      if p == nil then if kindn == "walk" then fail("Table.walk needs a directory: Table.walk(\"src\")") end p = "." end
      local ef = M.ext("dfile") if ef.isfile(p) then p = p.p end
      if type(p) ~= "string" then fail(what .. " takes a path (a String or a File), not " .. kind(p)) end
      o.path = p end
    if kindn == "ls" then o.all = bool(o0.all, what .. ": all") o.long = bool(o0.long, what .. ": long")
    elseif kindn == "ps" then o.long = bool(o0.long, what .. ": long")
    else
      local d = o0.maxDepth
      if d ~= nil and not (isint(d) and d >= -1) then fail("Table.walk: maxDepth is a depth (an Int, -1 for no limit), not " .. str(d)) end
      local t = o0.type
      if t ~= nil and t ~= "file" and t ~= "dir" then fail("Table.walk: type is \"file\" or \"dir\", not " .. str(t)) end
      o.maxDepth, o.type = d, t end
    flush()
    local st = M.hosttsrc(kindn, o)
    if st.closer and st.closer.cl then return own(st) end
    return st end
  local CM = {of = guard(of),
    fromCsv = guard(function(s, ...) return fromcsv(s, false, ...) end), fromTsv = guard(function(s, ...) return fromcsv(s, true, ...) end),
    fromJsonLines = guard(fromjl),
    ls = guard(function(...) return tsrc("ls", "Table.ls", ...) end), walk = guard(function(...) return tsrc("walk", "Table.walk", ...) end),
    ps = guard(function(...) return tsrc("ps", "Table.ps", ...) end)}
  local TC = {__name = "Table"}
  M.register(TC, {name = "Table class", str = function() return "Table" end,
    m = setmetatable({}, {__index = function(_, k) local f = CM[k] if f then return function(_, ...) return f(...) end end end}),
    opts = {of = {"types"}, fromCsv = {"sep", "header", "columns", "types"}, fromTsv = {"header", "columns", "types"}, fromJsonLines = {"columns"},
      ls = {"path", "all", "long"}, walk = {"path", "maxDepth", "type"}, ps = {"long"}},
    hint = function(n) if n == "fromList" or n == "from" then return "; dialectsh script says Table.of(listOfMaps)" end return "" end})
  local TableClass = setmetatable({}, TC)

  -- the File, Sequence and env forms (lib/pure/dfile.lua, lib/pure/dseq.lua, lib/rt/dsh.lua call these)
  local FILEM = {
    readCsvTable = function(f, ...) return fileread(f, "csv", "readCsvTable", ...) end,
    readTsvTable = function(f, ...) return fileread(f, "tsv", "readTsvTable", ...) end,
    readJsonLinesTable = function(f, ...) return fileread(f, "jsonl", "readJsonLinesTable", ...) end,
    csvStream = function(f, ...) return filestream(f, "csv", "csvStream", ...) end,
    tsvStream = function(f, ...) return filestream(f, "tsv", "tsvStream", ...) end,
    jsonLinesStream = function(f, ...) return filestream(f, "jsonl", "jsonLinesStream", ...) end}
  for k, f in pairs(FILEM) do FILEM[k] = guard(f) end
  local SEQM = {
    csvStream = guard(function(s, ...) return seqstream(s, "csv", "csvStream", ...) end),
    tsvStream = guard(function(s, ...) return seqstream(s, "tsv", "tsvStream", ...) end),
    jsonLinesStream = guard(function(s, ...) return seqstream(s, "jsonl", "jsonLinesStream", ...) end)}
  -- env.toTable(): name, value, sorted by name
  local function envtable(m)
    local s = S.schema({"name", "value"}, {"string", "string"})
    local rs = {} for i, k in ipairs(m.k) do rs[i] = {k, m.v[k]} end
    return S.fromrows(s, rs) end
  -- sql(db) { }.toTable(), .toStream() (lib/rt/dsh.lua): the cursor stream, owned; a Table narrowed
  local function sqlresult(m, st)
    if st.closer and st.closer.cl then own(st) end
    if m == "toStream" then return st end
    return collect(st, true) end
  -- sql(name = x) { }: x into the table name of db (a TableStream is read into a Table first)
  local function load(x, name, db)
    local what = "sql(" .. name .. " = …)"
    if isstream(x) then x = collect(take(x, what)) end
    if not istable(x) then fail(what .. " takes a Table or a TableStream, not " .. kind(x)) end
    local s, low = x.schema, {}
    if s.n == 0 then fail(what .. ": the table has no columns, and a SQLite table needs one" .. (s.unknown and "; " .. O.colhint(s) or "")) end
    for j = 1, s.n do local l = s.cols[j]:lower()
      if low[l] then fail(what .. ": the columns '" .. low[l] .. "' and '" .. s.cols[j] .. "' are one name to SQLite, which ignores case; rename one") end
      low[l] = s.cols[j] end
    tosink(x, db, name, "fail", what) end
  -- a datetime cell from RFC 3339 text with an offset, or nil (types = "datetime" on SQLite text)
  local function textdate(v) local ok, c = pcall(FROMTEXT.datetime, v) if ok then return c end return nil end

  return {Table = TableClass, is = function(x, k)
    if k == "Table" then
      return istable(x)
    elseif k == "TableStream" then
      return isstream(x)
    end return isrow(x)
  end,
    FILEM = FILEM, SEQM = SEQM, envtable = envtable, sqlresult = guard(sqlresult), textdate = textdate, remote = remote, flush = flush,
        collect = collect, load = guard(load), guard = guard,
    fromcell = fromcell, tocell = tocell, totyped = totyped, ROW = ROW, istable = istable, isstream = isstream, take = take,
    sqlopen = function(t) return t.schema end}
end
