-- SPDX-License-Identifier: MIT
-- tstore.lua: the table store (Lua chunks), behind the store interface (spec/05 "Store"). MIT
-- Pure: no runtime, no IO; it runs in the script's state at level 3 too. Operators and adapters reach chunks only
-- through this interface, so a later C store can stand behind the same calls (the store test set, t/table/store.lua,
-- is what any store must pass).
--   schema: immutable {n, cols = {names}, idx = {name -> j}, types = {type}}; S.schema(cols, types) checks it
--   chunk: immutable {n = rows, s = schema, b = payload bytes, [1..n] = positional rows}; a row is an array of s.n
--     cells (its width is the schema's, never #row). 1 to ROWS rows and at most BYTES of payload, except that one
--     larger row travels alone
--   Table: {schema, chunks, n, at = {first row of each chunk}}, immutable, metatable S.TABLE; it crosses strands as a
--     copy rebuilt with its metatable (vp.xtype "tstore.Table", decision D13)
-- Cells are canonical (design §4): int and filesize Lua integers, duration integer nanoseconds, float a Lua float,
-- bool, string and bytes Lua strings, datetime {t = "date", s, ns, off}; any: those, or boxes {t = "bin", s},
-- {t = "fs", n}, {t = "dur", n}, {t = "date", ...}, {t = "rec", k = {names}, v = {name -> cell}}, {t = "list", n, ...}.
-- null is nil in every column; a cell the row does not have is S.MISSING (vp.MISSING, a light userdata).
local S = {}
local mtype, type, concat, floor = math.type, type, table.concat, math.floor
local vp = rawget(_G, "vp")

S.MISSING = vp and vp.MISSING or nil
-- level 3 (no vp in the script's state): the adapter gives the value the bridge passes for vp.MISSING
function S.setmissing(m) S.MISSING = m end
-- caps (design §2, §3, §9.3)
S.ROWS, S.BYTES, S.COLS, S.NAMELEN, S.DEPTH, S.MAXSTR = 4096, 1 << 20, 2000, 1024, 40, 1 << 26
S.TYPES = {int = true, float = true, bool = true, string = true, bytes = true, filesize = true, duration = true, datetime = true, any = true}

-- errors: plain text the adapters may catch and reword (a table {tstore = code, msg = text})
local function fail(code, msg) error({tstore = code, msg = msg}, 0) end
S.fail = fail
function S.errmsg(e) if type(e) == "table" and e.tstore then return e.msg end return e end

-- memory (spec/05 "Memory"). vp.membudget(n) gives a token holding n bytes, released
-- when it is collected or closed; it charges only in the level-2 main state (elsewhere the state's allocator is
-- charged already) and a refusal has collected garbage and tried once more. Tokens never sit inside a chunk (the
-- strand copier refuses userdata): CHARGE maps each charged chunk to its token, weakly, so the release comes when
-- the last chunk of a charge is gone. A chunk that shares rows with others (slice, pick, gather, collect: the rows
-- are the same tables) pins them (PIN, an ephemeron table: chunk -> parent or list of parents), so a parent is never
-- released while a view still holds its rows; a view of charged chunks is charged its own array only. Without
-- vp.membudget (the script's state at level 3, whose own cap covers it) charging costs nothing
local CHARGE = setmetatable({}, {__mode = "k"})
local PIN = setmetatable({}, {__mode = "k"})
S.PIN = PIN
local NOBUDGET = {add = function() return true end, release = function() end}
-- a token holding n bytes; refused: an error naming the limit (the account's message)
function S.budget(n)
  local mb = vp and vp.membudget
  if not mb then return NOBUDGET end
  local tok, m = mb(n or 0)
  if not tok then fail("memory", m or "not enough memory for the table") end
  return tok
end
-- every row of c is held by a charged chunk
local function charged(c)
  if CHARGE[c] then return true end
  local p = PIN[c] if p == nil then return false end
  if p.s then return charged(p) end
  for _, q in ipairs(p) do if not charged(q) then return false end end
  return true
end
S.charged = charged
-- charge chunks (a materialised result) to one token -> bytes charged; charged ones and views of them cost their
-- array only
function S.charge(chunks)
  local n, new = 0, {}
  for _, c in ipairs(chunks) do
    if not CHARGE[c] then n = n + (PIN[c] ~= nil and charged(c) and 8 * c.n + 40 or c.b) new[#new + 1] = c end
  end
  if #new == 0 then return 0 end
  local tok = S.budget(n)
  for _, c in ipairs(new) do CHARGE[c] = tok end
  return n
end

-- schemas -------------------------------------------------------------------------------------------------------
local function checkname(c)
  if type(c) ~= "string" then fail("colname", "a column name must be a string, not " .. type(c)) end
  if c == "" then fail("colname", "a column name cannot be empty") end
  if #c > S.NAMELEN then fail("colname", "a column name is longer than " .. S.NAMELEN .. " bytes") end
  if c:find("\0", 1, true) then fail("colname", "a column name cannot hold a NUL byte") end
end
function S.schema(cols, types)
  local n = #cols
  if n > S.COLS then fail("cols", "a table has at most " .. S.COLS .. " columns, not " .. n) end
  local idx, ty, cs = {}, {}, {}
  for j = 1, n do
    local c = cols[j] checkname(c)
    if idx[c] then fail("dupcol", "the column '" .. c .. "' is named twice") end
    idx[c] = j cs[j] = c
    local t = types and types[j] or "any"
    if not S.TYPES[t] then fail("coltype", "no column type '" .. tostring(t) .. "' (int float bool string bytes filesize duration datetime any)") end
    ty[j] = t
  end
  return {n = n, cols = cs, idx = idx, types = ty}
end
-- the same schema with some types changed: {[j] = type}
function S.retype(s, ch) local t = {} for j = 1, s.n do t[j] = ch[j] or s.types[j] end return S.schema(s.cols, t) end

-- cells -----------------------------------------------------------------------------------------------------------
-- payload bytes of a cell, for the chunk cap and accounting (an estimate: 8 a scalar, strings by their length)
local function cellbytes(v, d)
  local t = type(v)
  if t == "string" then return 8 + #v end
  if t ~= "table" then return 8 end
  d = d or 0 if d >= S.DEPTH then return 8 end
  local k = v.t
  if k == "bin" then return 8 + #v.s elseif k == "rec" then local n = 16 for _, kk in ipairs(v.k) do n = n + 8 + #kk + cellbytes(v.v[kk], d + 1) end return n
  elseif k == "list" then local n = 16 for i = 1, v.n or #v do n = n + cellbytes(v[i], d + 1) end return n end
  return 24
end
S.cellbytes = cellbytes
local function isdate(v)
  return type(v) == "table" and v.t == "date" and mtype(v.s) == "integer" and mtype(v.ns or 0) == "integer" and (v.ns or 0) >= 0 and (v.ns
      or 0) <= 999999999 and mtype(v.off or 0) == "integer"
end
-- a canonical value of an any column (depth-checked); nil when fine, else why
local function badany(v, d)
  local t = type(v)
  if v == nil or t == "boolean" or t == "number" or t == "string" or v == S.MISSING then return nil end
  if t ~= "table" then return "a " .. t .. " cannot be a cell" end
  if d >= S.DEPTH then return "a cell nests deeper than " .. S.DEPTH .. " levels" end
  local k = v.t
  if k == "bin" then return type(v.s) ~= "string" and "a bytes box without bytes" or nil end
  if k == "fs" or k == "dur" then return mtype(v.n) ~= "integer" and "a " .. k .. " box without an integer" or nil end
  if k == "date" then return not isdate(v) and "a malformed datetime" or nil end
  if k == "rec" then
    if type(v.k) ~= "table" or type(v.v) ~= "table" then return "a malformed record" end
    for _, kk in ipairs(v.k) do
      if type(kk) ~= "string" then
        return "a record key must be a string"
      end
      local e = badany(v.v[kk], d + 1)
      if e then
        return e
      end
    end
    return nil end
  if k == "list" then
    if mtype(v.n) ~= "integer" then return "a list box without n" end
    for i = 1, v.n do local e = badany(v[i], d + 1) if e then return e end end
    return nil end
  return "a table cannot be a cell"
end
-- a cell against its column type: nil when fine, else why
local CHECK = {
  int = function(v) return mtype(v) ~= "integer" and "an int" or nil end,
  filesize = function(v) return mtype(v) ~= "integer" and "a filesize (integer bytes)" or nil end,
  duration = function(v) return mtype(v) ~= "integer" and "a duration (integer nanoseconds)" or nil end,
  float = function(v) return mtype(v) ~= "float" and "a float" or nil end,
  bool = function(v) return type(v) ~= "boolean" and "a bool" or nil end,
  string = function(v) return type(v) ~= "string" and "a string" or nil end,
  bytes = function(v) return type(v) ~= "string" and "bytes" or nil end,
  datetime = function(v) return not isdate(v) and "a datetime" or nil end,
}
function S.checkcell(v, ty, col)
  if v == nil or v == S.MISSING then return end
  local e
  if ty == "any" then
    e = badany(v, 0)
  else
    local f = CHECK[ty] e = f(v) e = e and ("column '" .. col .. "' holds " .. e .. ", not " .. (type(v) == "table" and (v.t or "a table") or type(v)))
  end
  if e then fail("cell", ty == "any" and ("column '" .. col .. "': " .. e) or e) end
end

-- builder: rows in, capped chunks out. b:add(row, parent) -> a full chunk or nil (parent: see seal); b:finish() -> the last chunk or nil.
-- checked: every cell is checked against its column type (adapters set it; trusted sources do not)
function S.builder(s, checked)
  local b = {}
  local cur, n, bytes = {}, 0, 0
  local w, types, cols = s.n, s.types, s.cols
  local ROWS, BYTES = S.ROWS, S.BYTES
  -- parent: the chunk row is shared with (collect, rows of another chunk): the chunk made pins it
  local ps, pseen = {}, {}
  local function seal()
    local c = cur c.n = n c.s = s c.b = bytes cur, n, bytes = {}, 0, 0
    if #ps > 0 then PIN[c] = #ps == 1 and ps[1] or ps ps, pseen = {}, {} end
    return c end
  function b.add(_, row, parent)
    local rb = 0
    for j = 1, w do local v = row[j] if checked then S.checkcell(v, types[j], cols[j]) end rb = rb + cellbytes(v) end
    if rb > S.MAXSTR then fail("rowsize", "a row is larger than " .. S.MAXSTR .. " bytes") end
    local out
    if n > 0 and (n >= ROWS or bytes + rb > BYTES) then out = seal() end
    n = n + 1 cur[n] = row bytes = bytes + rb
    if parent and not pseen[parent] then pseen[parent] = true ps[#ps + 1] = parent end
    return out
  end
  function b.finish() if n == 0 then return nil end return seal() end
  return b
end
-- one chunk from rows (operators' slices, the readers' rows); bytes computed, and a row larger than S.MAXSTR refused
-- as the builder refuses it
local function mk(s, rows, n)
  local by = 0
  for i = 1, n do local r, rb = rows[i], 0 for j = 1, s.n do rb = rb + cellbytes(r[j]) end
    if rb > S.MAXSTR then fail("rowsize", "a row is larger than " .. S.MAXSTR .. " bytes") end
    by = by + rb end
  rows.n = n rows.s = s rows.b = by return rows
end
S.mkchunk = mk

-- chunk access ------------------------------------------------------------------------------------------------------
function S.n(c) return c.n end
function S.schemaof(c) return c.s end
function S.get(c, i, j) return c[i][j] end
-- a fresh positional row
function S.row(c, i) local r, w, src = {}, c.s.n, c[i] for j = 1, w do r[j] = src[j] end return r end
-- the stored row itself (read only): what operators use to avoid a copy
function S.rowref(c, i) return c[i] end
-- cells i0 .. i0+n-1 of column j as one array (a level-3 store bounds and splits this)
function S.col(c, j, i0, n) local o = {} for k = 0, n - 1 do o[k + 1] = c[i0 + k][j] end return o end
-- slice and pick share the rows of c: the result pins c
-- (a view's bytes are its share of c's: it is charged its array only while c's rows are)
function S.slice(c, i0, n)
  if i0 == 1 and n >= c.n then return c end
  local o = table.move(c, i0, i0 + n - 1, 1, {}) o.n = n o.s = c.s o.b = c.b * n // c.n PIN[o] = c return o end
-- c with schema s2 (narrowing): c itself when no Table holds it, else a new chunk over the same rows that pins c.
-- Nothing writes to a chunk a Table holds (spec/05: nothing writes to a chunk after finish)
function S.reschema(c, s2)
  if CHARGE[c] == nil then c.s = s2 return c end
  local o = table.move(c, 1, c.n, 1, {}) o.n = c.n o.s = s2 o.b = c.b PIN[o] = c return o end
-- rows by an index list
function S.pick(c, sel) local o = {} for k = 1, #sel do o[k] = c[sel[k]] end o = mk(c.s, o, #sel) PIN[o] = c return o end
-- a chunk of schema s whose rows are rows of other chunks (sort, distinct, group): pins every chunk in parents.
-- bytes: the rows' size when the caller has it
function S.gather(s, rows, parents, bytes)
  local o
  if bytes then o = rows o.n = #rows o.s = s o.b = bytes else o = mk(s, rows, #rows) end
  PIN[o] = #parents == 1 and parents[1] or parents return o end
-- columns by an index list (map[j2] = j of c), into schema s2 (default: those columns). v1: the rows are new arrays
-- of the same cells, charged for them: the memory rule's other branch (spec/05 "The store" has a projection share its
-- owner's rows through the map and pin the owner instead; operators read c[i][j] directly, which a map would break)
function S.project(c, map, s2)
  if not s2 then local cs, ts = {}, {} for k = 1, #map do cs[k] = c.s.cols[map[k]] ts[k] = c.s.types[map[k]] end s2 = S.schema(cs, ts) end
  local o, w = {}, #map for i = 1, c.n do local r, src = {}, c[i] for k = 1, w do r[k] = src[map[k]] end o[i] = r end return mk(s2, o, c.n) end
function S.bytes(c) return c.b end

-- tables ----------------------------------------------------------------------------------------------------------
local TABLE = {}
TABLE.__index = TABLE
S.TABLE = TABLE
-- the dsh adapter that registers it (lib/rt/dshcore.lua loads it for a Table that came from a strand first)
TABLE.__ext = "dtable"
-- a Table copied to another state (a strand, or its result back) is charged there
TABLE.__xrebuild = function(t) S.charge(t.chunks) end
if vp and vp.xtype then vp.xtype(TABLE, "tstore.Table") end
function S.table(s, chunks)
  local at, n = {}, 0
  for k, c in ipairs(chunks) do at[k] = n + 1 n = n + c.n end
  -- a Table is materialised: its rows are charged (a no-op for chunks charged already)
  S.charge(chunks)
  return setmetatable({schema = s, chunks = chunks, n = n, at = at}, TABLE)
end
function S.istable(x) return getmetatable(x) == TABLE end
-- row i of a table -> chunk, index in it (nil past the end)
function S.locate(t, i)
  if i < 1 or i > t.n then return nil end
  local at, lo, hi = t.at, 1, #t.at
  while lo < hi do local m = (lo + hi + 1) // 2 if at[m] <= i then lo = m else hi = m - 1 end end
  return t.chunks[lo], i - at[lo] + 1
end
function S.bytesof(t) local n = 0 for _, c in ipairs(t.chunks) do n = n + c.b end return n end
-- a table from positional rows (tests, small results)
function S.fromrows(s, rows, checked)
  local b, cs = S.builder(s, checked), {}
  for i = 1, #rows do local c = b:add(rows[i]) if c then cs[#cs + 1] = c end end
  local c = b:finish() if c then cs[#cs + 1] = c end
  return S.table(s, cs)
end

-- the modules over this store, loaded on first use through need (R.pure, or the level-3 loader of pure modules), which tcodec and tablefmt also use for jsontext and width:
-- S.all(need) -> {store, stream, ops, codec, fmt}
local FILES = {stream = "tstream", ops = "tableops", codec = "tcodec", fmt = "tablefmt"}
local ALL
function S.all(need)
  if ALL then return ALL end
  ALL = setmetatable({store = S, need = need}, {__index = function(t, k)
    local f = FILES[k] if not f then
      return nil
    end local m = need(f)(t) rawset(t, k, m) return m
  end})
  return ALL
end
return S
