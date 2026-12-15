-- SPDX-License-Identifier: MIT
-- rt/vtable.lua: the nu adapter over the table store (spec/05 "Tables and table streams", Frontends). MIT
-- nu keeps its values: a list of records stays a list of records. Under them the shared store may hold the rows:
--   a nu stream may carry ts (a table stream, lib/pure/tstream.lua) and tmiss (the columns whose cells may be
--     missing); its nx builds records from the rows, one chunk per pull. A command that reads ts takes the rows
--     without records; once nx has been called, ts is gone (one consumer, one pass)
--   a nu list may carry tb (the Table under it, tstore) and tmiss, so a later table command skips the conversion
-- Cells: nu's values are canonical but for null (NULL here, nil in a cell) and lists (no n here). A value the store
-- does not know (a range, a closure) passes through as it is. Records built from rows share the schema's cols as
-- their key array (records are never changed in place in this runtime).
-- Each command entry V.<cmd>(S, inp, a, f) returns its result, or nil and the input for the command's own code (a
-- form the store does not cover exactly: cell paths, closures as keys, ragged rows where nu works per record).
local N = R.need("value")
local T = R.pure("tstore").all(R.pure)
local S, P, O = T.store, T.stream, T.ops
local NULL, fail, throw, list = N.NULL, N.fail, N.throw, N.list
local MISSING = S.MISSING
local type, mtype, ipairs, concat = type, math.type, ipairs, table.concat
local V = {}
V.T = T

-- cells ------------------------------------------------------------------------------------------------------------
local cin, cout
-- nu value -> canonical cell
function cin(v)
  if type(v) ~= "table" then return v end
  local t = v.t
  if t == "null" then return nil end
  if t == "rec" then
    local k, src, w = v.k, v.v, {}
    for i = 1, #k do local x = src[k[i]] if type(x) == "table" then x = cin(x) end w[k[i]] = x end
    return {t = "rec", k = k, v = w}
  end
  if t == "list" then
    local n = #v local o = {t = "list", n = n}
    for i = 1, n do local x = v[i] if type(x) == "table" then x = cin(x) end o[i] = x end
    return o
  end
  return v
end
-- canonical cell -> nu value
function cout(v)
  if v == nil then return NULL end
  if type(v) ~= "table" then return v end
  local t = v.t
  if t == "rec" then
    local k, src, w = v.k, v.v, {}
    for i = 1, #k do local x = src[k[i]] if x == nil then x = NULL elseif type(x) == "table" then x = cout(x) end w[k[i]] = x end
    return {t = "rec", k = k, v = w}
  end
  if t == "list" then
    local o = list()
    for i = 1, v.n or #v do local x = v[i] if x == nil then x = NULL elseif type(x) == "table" then x = cout(x) end o[i] = x end
    return o
  end
  return v
end
V.cin, V.cout = cin, cout

-- errors: the store's {tstore = code, msg} as nu's
local function nuerr(e)
  if type(e) == "table" and e.tstore then
    if e.tstore == "memory" then fail("nu::shell::out_of_memory", "Out of memory", e.msg) end
    throw(e.msg)
  end
  error(e, 0)
end
local function guard(f, ...)
  local r = table.pack(pcall(f, ...))
  if not r[1] then nuerr(r[2]) end
  return table.unpack(r, 2, r.n)
end
V.guard = guard

-- records <-> rows ---------------------------------------------------------------------------------------------------
-- a function row -> record for a schema
local function recmaker(schema)
  local cols, w = schema.cols, schema.n
  return function(row)
    local v, miss = {}, false
    for j = 1, w do
      local x = row[j]
      if x == MISSING then miss = true
      elseif x == nil then v[cols[j]] = NULL
      elseif type(x) == "table" then v[cols[j]] = cout(x)
      else v[cols[j]] = x end
    end
    if not miss then return {t = "rec", k = cols, v = v} end
    local k = {} for j = 1, w do if row[j] ~= MISSING then k[#k + 1] = cols[j] end end
    return {t = "rec", k = k, v = v}
  end
end
V.recmaker = recmaker

-- a nu list of records -> Table, info {miss = {col -> true}, ragged = rows differ in their keys or key order}; nil
-- when the list is empty or holds a value that is not a record
function V.fromlist(l)
  local n = #l
  if n == 0 then return nil end
  local r1 = l[1]
  if type(r1) ~= "table" or r1.t ~= "rec" then return nil end
  local k1 = r1.k
  local cols, idx = {}, {}
  for j = 1, #k1 do cols[j] = k1[j] idx[k1[j]] = j end
  local w1, ragged = #k1, false
  for i = 2, n do
    local r = l[i]
    if type(r) ~= "table" or r.t ~= "rec" then return nil end
    local k = r.k
    if k ~= k1 then
      if #k ~= w1 then ragged = true end
      for j = 1, #k do
        local c = k[j]
        if not ragged and c ~= k1[j] then ragged = true end
        if not idx[c] then cols[#cols + 1] = c idx[c] = #cols end
      end
    end
  end
  local ok, schema = pcall(S.schema, cols)
  if not ok then return nil end
  local w = #cols
  local b, out = S.builder(schema), {}
  local miss
  for i = 1, n do
    local r = l[i]
    local k, src, row = r.k, r.v, {}
    if ragged then
      for j = 1, w do row[j] = MISSING end
      for q = 1, #k do local c = k[q] local x = src[c] if x == NULL then x = nil elseif type(x) == "table" then x = cin(x) end row[idx[c]] = x end
      if #k < w then miss = miss or {} for j = 1, w do if row[j] == MISSING then miss[cols[j]] = true end end end
    else
      for j = 1, w do local x = src[k[j]] if x == NULL then x = nil elseif type(x) == "table" then x = cin(x) end row[j] = x end
    end
    local c = b:add(row) if c then out[#out + 1] = c end
  end
  local c = b:finish() if c then out[#out + 1] = c end
  return S.table(schema, out), {miss = miss, ragged = ragged}
end

-- a table stream (or Table) -> a nu stream with ts; its records are built one chunk per pull. This is the hook for
-- the structured sources (ls, ps from lib/pure/tsrc.lua, T2): a command returns V.stream(its table stream)
function V.stream(src, miss)
  local st = S.istable(src) and P.of(src) or src
  local mk = recmaker(st.schema)
  local c, i = nil, 0
  local s
  s = N.stream(function()
    s.ts = nil
    if c == nil or i >= c.n then
      i = 0
      local ok, r = pcall(st.nx, P.WANT)
      if not ok then c = nil nuerr(r) end
      c = r
      if c == nil then return nil end
    end
    i = i + 1
    return mk(c[i])
  end, function() s.ts = nil st.cl() end)
  s.ts, s.tmiss = st, miss
  return s
end
-- a Table (or stream, collected) -> a nu list of records carrying tb
function V.list(src, miss)
  local t = S.istable(src) and src or guard(P.collect, src)
  local mk, o, n = recmaker(t.schema), list(), 0
  for _, c in ipairs(t.chunks) do for i = 1, c.n do n = n + 1 o[n] = mk(c[i]) end end
  o.tb, o.tmiss = t, miss
  return o
end

-- the input of a table command: src (a Table or a table stream), info {miss, ragged, list = the nu list it came
-- from}; or nil and the input for the command's own code. collect: a plain nu stream is collected (the commands
-- whose own code collects anyway)
function V.input(inp, collect)
  if type(inp) ~= "table" then return nil, inp end
  local t = inp.t
  if t == "stream" then
    if inp.ts then
      local st = inp.ts
      inp.ts = nil
      return st, {miss = inp.tmiss, ragged = inp.tmiss ~= nil}
    end
    if not collect then return nil, inp end
    inp = N.collect(inp)
    t = "list"
  end
  if t == "list" then
    if inp.tb then return inp.tb, {miss = inp.tmiss, ragged = inp.tmiss ~= nil} end
    local tb, info = V.fromlist(inp)
    if not tb then return nil, inp end
    info.list = inp
    return tb, info
  end
  return nil, inp
end
-- the input has rows in the store already (no conversion needed)
function V.stored(inp) return type(inp) == "table" and ((inp.t == "stream" and inp.ts ~= nil) or (inp.t == "list" and inp.tb ~= nil)) end

-- arguments --------------------------------------------------------------------------------------------------------
-- plain column names from cell-path arguments (one string element, not optional), or nil
local function colnames(a)
  if #a == 0 then return nil end
  local o = {}
  for i, p in ipairs(a) do
    local path
    if type(p) == "string" then o[i] = p
    elseif type(p) == "table" and p.t == "cpv" then
      path = p.path
      if #path ~= 1 or type(path[1].k) ~= "string" or path[1].opt or path.rootopt then return nil end
      o[i] = path[1].k
    else return nil end
  end
  return o
end
V.colnames = colnames
local function dedupe(names) local o, seen = {}, {} for _, n in ipairs(names) do if not seen[n] then seen[n] = true o[#o + 1] = n end end return o end
-- every name is a column without missing cells, else nu's column_not_found
local function need(schema, info, names)
  for _, n in ipairs(names) do if not schema.idx[n] or (info.miss and info.miss[n]) then N.colerr(n) end end
end
local function schemaof(src) return src.schema end
local function missof(info, keep)
  if not info.miss then return nil end
  local o, any = {}, false
  for c in pairs(info.miss) do if keep == nil or keep[c] then o[c] = true any = true end end
  return any and o or nil
end
local function setof(names) local o = {} for _, n in ipairs(names) do o[n] = true end return o end

-- order and keys (nu's) ----------------------------------------------------------------------------------------------
-- sort-by's order of two values: numbers by IEEE order with NaN last, the rest by nu's order of values
local function cmpvals(a, b, ic)
  if ic and type(a) == "string" and type(b) == "string" then a, b = N.recase(a, false), N.recase(b, false) end
  if type(a) == "number" and type(b) == "number" then
    if a ~= a or b ~= b then if a ~= a and b ~= b then return 0 end return a ~= a and 1 or -1 end
    return a < b and -1 or (a > b and 1 or 0)
  end
  if type(a) == "string" and type(b) == "string" then return a < b and -1 or (a > b and 1 or 0) end
  return N.order(cout(a), cout(b)) or 0
end
V.cmpvals = cmpvals

-- the commands -------------------------------------------------------------------------------------------------------
-- select of plain columns on a table: a stream (nu's select streams)
function V.select(S_, inp, a, f)
  local names = not f.optional and colnames(a)
  if not names then return nil, inp end
  local src, info = V.input(inp, true)
  if not src then return nil, info end
  names = dedupe(names)
  need(schemaof(src), info, names)
  return V.stream(guard(O.select, src, names), missof(info, setof(names)))
end
function V.reject(S_, inp, a)
  local names = colnames(a)
  if not names then return nil, inp end
  local src, info = V.input(inp, true)
  if not src then return nil, info end
  names = dedupe(names)
  need(schemaof(src), info, names)
  return V.stream(guard(O.dropColumns, src, names), missof(info))
end
-- rename: positional names or -c {old: new}; a table whose rows all have the same keys in the same order
function V.rename(S_, inp, a, f)
  local src, info = V.input(inp, true)
  if not src then return nil, info end
  if info.ragged then return nil, info.list or V.stream(src, info.miss) end
  local s = schemaof(src)
  local cols = {} for j = 1, s.n do cols[j] = s.cols[j] end
  if f.column then
    local c = f.column
    if type(c) ~= "table" or c.t ~= "rec" then throw("rename: --column expects a record") end
    for _, k in ipairs(c.k) do
      local j = s.idx[k]
      if not j then fail("nu::shell::unsupported_input", "Unsupported input", "The column '"..k.."' does not exist in the input") end
      local nv = c.v[k]
      if type(nv) ~= "string" then throw("rename: the new name of '"..k.."' must be a string") end
      cols[j] = nv
    end
  else
    for i = 1, math.min(#a, s.n) do
      if type(a[i]) ~= "string" then return nil, V.stream(src, info.miss) end
      cols[i] = a[i]
    end
  end
  local seen = {}
  for _, c in ipairs(cols) do if seen[c] then fail("nu::shell::column_defined_twice", "Record field or table column used twice: "..c, "field redefined here") end seen[c] = true end
  local pairs_ = {} for j = 1, s.n do if cols[j] ~= s.cols[j] then pairs_[#pairs_ + 1] = s.cols[j] pairs_[#pairs_ + 1] = cols[j] end end
  if #pairs_ == 0 then return V.stream(src) end
  return V.stream(guard(O.rename, src, pairs_))
end
-- sort-by of plain columns (no closures, no --natural): a list, as nu's
function V.sortby(S_, inp, a, f)
  local names = not f.natural and colnames(a)
  if not names then return nil, inp end
  local src, info = V.input(inp, true)
  if not src then return nil, info end
  local s = schemaof(src)
  need(s, info, names)
  local t = S.istable(src) and src or guard(P.collect, src)
  local ic = f["ignore-case"]
  local keys = {} for i, n in ipairs(names) do keys[i] = {n} end
  local opts = {reverse = f.reverse}
  -- one key whose cells are all numbers or all strings (nulls aside): the store's own sort has nu's order there
  local fast = #names == 1
  if fast then
    local j, kind = s.idx[names[1]], nil
    for _, c in ipairs(t.chunks) do
      for i = 1, c.n do
        local v = c[i][j]
        if v ~= nil then
          local ty = type(v)
          if (ty ~= "number" and ty ~= "string") or (kind and kind ~= ty) then fast = false break end
          kind = ty
        end
      end
      if not fast then break end
    end
    if kind == "string" and ic then fast = false end
  end
  if not fast then opts.cmp = function(x, y) return cmpvals(x, y, ic) end end
  return V.list(guard(O.sort, t, keys, opts), info.miss)
end
-- group-by of a plain column: a record of tables keyed by the key's text, null keys left out; --to-table: rows
-- {column, items} grouped by value, null a group of its own
function V.groupby(S_, inp, a, f)
  -- a plain list keeps the command's own code: its records are put in the groups as they are, which is faster than
  -- building them again from rows
  if not V.stored(inp) then return nil, inp end
  local names = a[1] ~= nil and #a == 1 and colnames(a)
  if not names then return nil, inp end
  local src, info = V.input(inp, true)
  if not src then return nil, info end
  local col = names[1]
  need(schemaof(src), info, names)
  local totable = f["to-table"]
  local key = totable and function(v) return N.groupkey(cout(v)) end or function(v) return N.to_str(cout(v)) end
  local keys, groups = guard(O.group, src, col, {key = key, dropnull = not totable})
  if totable then
    local o = list()
    for i, k in ipairs(keys) do
      local g = groups[k]
      local c = g.chunks[1]
      local r = N.rec() N.rset(r, col, cout(c[1][c.s.idx[col]])) N.rset(r, "items", V.list(g, info.miss))
      o[i] = r
    end
    return o
  end
  local r = N.rec()
  for _, k in ipairs(keys) do N.rset(r, k, V.list(groups[k], info.miss)) end
  return r
end
-- uniq without flags on a table whose rows have one key order: the first of each set of equal rows
function V.uniq(S_, inp, a, f)
  for _ in pairs(f) do return nil, inp end
  local src, info = V.input(inp, true)
  if not src then return nil, info end
  if info.ragged then return nil, info.list or V.list(src, info.miss) end
  return V.list(guard(O.distinct, src, function(v) return N.key(cout(v)) end))
end

-- join: nu 0.117's (spec/05 "nu adapter rules"): keys by their text, null matches null, right columns
-- renamed prefix..name..suffix and then "_" until free, nu's row order
local function badjoin() fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "only table input data is supported") end
local function joinmode(f)
  local m, n = "inner", 0
  for _, x in ipairs{"inner", "left", "right", "outer", "anti"} do if f[x] then m = x n = n + 1 end end
  if n > 1 then fail("nu::shell::unsupported_input", "Unsupported input", "Choose one of: --inner, --left, --right, --outer, --anti") end
  return m
end
local function affix(v)
  if N.isnull(v) then return "" end
  if type(v) ~= "string" then N.noconv(v, "string") end
  return v
end
local function rightfields(row, keys, r, shared, pre, suf)
  for _, k in ipairs(keys) do
    if k ~= shared or row.v[k] == nil then
      local name = pre..k..suf
      while row.v[name] ~= nil do name = name.."_" end
      local v = NULL if r then v = r.v[k] end
      N.rset(row, name, v)
    end
  end
end
-- Join row numbers when the output fields depend on the pair of records.
-- Absent keys never match. Explicit nulls share a key distinct from every text key.
local function raggedjoin(left, right, lt, rt, lk, rk, how, pre, suf)
  local function indexed(t, col, side)
    local j, n, cols = t.schema.idx[col], 0, {"key", side}
    local st = guard(O.map, t, function(c, i)
      n = n + 1
      local x, key = c[i][j]
      if x == nil then key = true elseif x ~= MISSING then key = O.textkey(x) end
      return {t="rec", k=cols, v={key=key, [side]=n}}
    end, cols)
    return guard(P.collect, st)
  end
  local st = guard(O.join, indexed(lt, lk, "left"), indexed(rt, rk, "right"), "key", "key", how,
    {order="nu", key=function(x) return x end})
  local out = list()
  while true do
    local c = guard(st.nx)
    if not c then break end
    for i = 1, c.n do
      local l, r = left[c[i][2]], right[c[i][3]]
      local row = N.rec()
      for _, k in ipairs((l or left[1]).k) do
        local v = NULL
        if l then v = l.v[k] elseif k == lk and lk == rk and r.v[k] ~= nil then v = r.v[k] end
        N.rset(row, k, v)
      end
      rightfields(row, (r or right[1]).k, r, lk == rk and lk, pre, suf)
      out[#out + 1] = row
    end
  end
  return out
end
function V.join(S_, inp, a, f)
  local how = joinmode(f)
  local rt, lk, rk = a[1], a[2], a[3]
  if type(lk) ~= "string" then throw("join: the left column must be a string") end
  if rk ~= nil and type(rk) ~= "string" then throw("join: the right column must be a string") end
  rk = rk or lk
  local right = N.collect(N.val(rt))
  if type(right) ~= "table" or right.t ~= "list" then fail("nu::shell::type_mismatch", "Type mismatch.", "expected table") end
  local left = N.val(inp)
  if left == NULL or left == nil then left = list() end
  -- A filtered table can retain columns from rows that no longer exist.
  local function side(rows, key)
    if type(rows) == "table" and rows.t == "list" and #rows == 0 then return end
    local src, info = V.input(rows, true)
    if not src then badjoin() end
    if src.schema.idx[key] then
      for _, row in ipairs(rows) do if row.v[key] ~= nil then return src, info end end
    end
    N.colerr(key)
  end
  local lt, linfo = side(left, lk)
  local rt_, rinfo = side(right, rk)
  local pre, suf = affix(f.prefix), affix(f.suffix)
  if not rt_ then
    if how == "inner" or how == "right" then return list() end
    return left
  end
  if not lt then
    local out = list()
    if how == "right" or how == "outer" then
      for i, r in ipairs(right) do
        out[i] = N.rec()
        rightfields(out[i], r.k, r, nil, pre, suf)
      end
    end
    return out
  end
  local key = function(v) return O.textkey(v) end
  if how == "anti" then
    local seen = {}
    local rj = rt_.schema.idx[rk]
    for _, c in ipairs(rt_.chunks) do for i = 1, c.n do
      local v = c[i][rj]
      if v ~= MISSING then seen[v == nil and NULL or key(v)] = true end
    end end
    local lj = lt.schema.idx[lk]
    return V.list(guard(O.filter, lt, function(c, i)
      local v = c[i][lj]
      return v == MISSING or not seen[v == nil and NULL or key(v)]
    end), linfo.miss)
  end
  if linfo.ragged or rinfo.ragged then return raggedjoin(left, right, lt, rt_, lk, rk, how, pre, suf) end
  local taken = {} for _, c in ipairs(lt.schema.cols) do taken[c] = true end
  local ren = {}
  for _, c in ipairs(rt_.schema.cols) do
    if not (c == rk and lk == rk) then
      local nm = pre..c..suf
      while taken[nm] do nm = nm.."_" end
      taken[nm] = true
      if nm ~= c then ren[#ren + 1] = c ren[#ren + 1] = nm end
    end
  end
  if #ren > 0 then
    -- Join on the new name if the right key was renamed.
    local rk2 = rk
    for q = 1, #ren, 2 do if ren[q] == rk then rk2 = ren[q + 1] end end
    rt_ = guard(P.collect, guard(O.rename, rt_, ren))
    rk = rk2
  end
  local how2 = how == "outer" and "outer" or how
  local st = guard(O.join, lt, rt_, lk, rk, how2, {order = "nu", nulls = true, clash = "suffix"})
  return V.list(st)
end

-- where on a table stream: the closure sees each row as a record; the rows stay in the store
function V.where(S_, inp, cl, call)
  if not (type(inp) == "table" and inp.t == "stream" and inp.ts) then return nil, inp end
  local src, info = V.input(inp)
  local mk = recmaker(src.schema)
  local st = O.filter(src, function(c, i)
    local r = N.val(call(cl, mk(c[i])))
    if type(r) ~= "boolean" then throw("where: the condition must be a boolean, got "..N.typeof(r)) end
    return r
  end)
  return V.stream(st, info.miss)
end
-- first, take, skip, last, length on a table stream
function V.take(inp, n)
  if not (type(inp) == "table" and inp.t == "stream" and inp.ts) then return nil, inp end
  local src, info = V.input(inp)
  return V.stream(O.take(src, n), info.miss)
end
function V.skip(inp, n)
  if not (type(inp) == "table" and inp.t == "stream" and inp.ts) then return nil, inp end
  local src, info = V.input(inp)
  return V.stream(O.drop(src, n), info.miss)
end
function V.first(inp)
  if not (type(inp) == "table" and inp.t == "stream" and inp.ts) then return nil, inp end
  local src = V.input(inp)
  local c = guard(src.nx, 1)
  src.cl()
  if c == nil then return NULL end
  return recmaker(src.schema)(c[1])
end
function V.length(inp)
  if not V.stored(inp) then return nil end
  if inp.t == "list" then return #inp end
  local src = V.input(inp)
  local n = 0
  while true do local c = guard(src.nx, S.ROWS) if c == nil then break end n = n + c.n end
  return n
end
function V.last(inp, n)
  if not (type(inp) == "table" and inp.t == "stream" and inp.ts) then return nil, inp end
  local src, info = V.input(inp)
  local t = guard(P.collect, src)
  if n == nil then
    if t.n == 0 then return NULL end
    local c, i = S.locate(t, t.n)
    return recmaker(t.schema)(c[i])
  end
  return V.list(guard(O.drop, t, math.max(t.n - n, 0)), info.miss)
end

-- update, upsert, insert of one top-level column on a table: a stream. v: a value, or a closure that gets the row
function V.setcol(S_, inp, a, mode, call)
  -- a plain list keeps the command's own code (a record copied a row is cheaper than a row made a record and back)
  if not V.stored(inp) then return nil, inp end
  local names = colnames({a[1]})
  if not names then return nil, inp end
  local v0 = N.val(inp)
  if type(v0) == "table" and v0.t == "stream" and not v0.ts then v0 = N.collect(v0) end
  if not (type(v0) == "table" and (v0.t == "list" or v0.t == "stream")) then return nil, v0 end
  local src, info = V.input(v0, true)
  if not src then return nil, info end
  local col, nv = names[1], a[2]
  local s = schemaof(src)
  if mode == "update" then need(s, info, names)
  elseif mode == "insert" and s.idx[col] then fail("nu::shell::column_already_exists", "Column already exists", "column '"..col.."' already exists") end
  local st
  if type(nv) == "table" and nv.t == "closure" then
    local mk = recmaker(s)
    st = O.setcol(src, col, function(old, c, i)
      local row = mk(c[i])
      local input = mode == "insert" and row or (old == nil or old == MISSING) and NULL or cout(old)
      local r = N.val(nv.f(input, row))
      if r == nil or r == NULL then return nil end
      return cin(r)
    end, mode, true)
  else
    st = O.setcol(src, col, cin(N.val(nv)), mode, false)
  end
  local miss = missof(info)
  if miss then miss[col] = nil if next(miss) == nil then miss = nil end end
  return V.stream(st, miss)
end

-- to csv / to tsv of rows in the store (a plain list keeps the command's own code): text as that code writes it
function V.tocsv(inp, sep, noheaders, csvq)
  if not V.stored(inp) then return nil end
  local src = V.input(inp)
  local st = S.istable(src) and P.of(src) or src
  local s = st.schema
  local o = {}
  if not noheaders and s.n > 0 then local h = {} for j, k in ipairs(s.cols) do h[j] = csvq(k, sep) end o[1] = concat(h, sep) end
  local w, cols = s.n, s.cols
  while true do
    local c = guard(st.nx, S.ROWS)
    if c == nil then break end
    for i = 1, c.n do
      local r, f = c[i], {}
      for j = 1, w do
        local x = r[j]
        if x == MISSING or x == nil then f[j] = ""
        elseif type(x) == "string" then f[j] = csvq(x, sep)
        else
          if type(x) == "table" and (x.t == "list" or x.t == "rec" or x.t == "stream") then st.cl() throw("Can't convert to string.", {{"help", "the cell '"..cols[j].."' holds a "..N.typeof(cout(x))}}) end
          f[j] = csvq(N.to_str(cout(x)), sep)
        end
      end
      o[#o + 1] = (w == 1 and f[1] == "") and "\"\"" or concat(f, sep)
    end
  end
  st.cl()
  return concat(o, "\n")..(#o > 0 and "\n" or "")
end

-- from csv / from tsv: the store's reader (nu's rules: a row with another field count is an error, empty lines are
-- skipped, numbers inferred). A stream, as nu's. nil when the store refuses the header (nu's quirks: empty or
-- repeated names, stray quotes): the caller falls back to the list reader. A cap of the store (columns, row or line
-- size) is no quirk: untrusted, it is raised, so hostile input cannot pass the caps through the fallback; trusted
-- code keeps the fallback, as real nu has no caps
local CAPS = {cols = true, rowsize = true, linesize = true}
function V.fromcsv(s, sep, noheaders, noinfer)
  if #sep ~= 1 or sep == '"' or sep == "\n" or sep == "\r" then return nil end
  -- trusted, a text longer than the store's line cap goes to the list reader at once (a line may pass the cap, which
  -- would show only after some rows were given)
  if #s > S.MAXSTR and not vp.untrusted() then return nil end
  local ok, st = pcall(T.codec.csv, T.codec.ofstring(s), nil, {sep = sep, header = not noheaders, infer = not noinfer, openquote = true})
  if not ok then
    if type(st) == "table" and CAPS[st.tstore] and vp.untrusted() then nuerr(st) end
    return nil
  end
  -- the reader's errors as nu's
  local nx = st.nx
  local src = P.new(st.schema, function(w)
    local ok2, c = pcall(nx, w)
    if not ok2 then
      if type(c) == "table" and c.tstore == "fields" then
        local line, got, want = c.msg:match("^line (%d+) has (%d+) fields; the header has (%d+)")
        fail("nu::shell::delimiter_error", "Delimiter error", "CSV error: record "..(tonumber(line or 2) - 1).." (line: "..tostring(line).."): found record with "..tostring(got).." fields, but the previous record has "..tostring(want).." fields")
      end
      nuerr(c)
    end
    return c
  end, nil, {st})
  return V.stream(src)
end

-- table: nu 0.117's bordered text (lib/pure/tablefmt.lua), with nu's footer past footer_mode (25) rows
V.FOOTER, V.WIDTH = 25, 80
local function footer(text, rows)
  if rows <= V.FOOTER then return text end
  local ls = {} for l in (text.."\n"):gmatch("(.-)\n") do ls[#ls + 1] = l end
  local sep = 0
  for i = 3, #ls - 1 do if ls[i]:find("^├") then sep = i break end end
  if #ls < 4 or sep == 0 then return text end
  local last = table.remove(ls)
  ls[#ls + 1] = ls[sep]
  for i = 2, sep - 1 do ls[#ls + 1] = ls[i] end
  ls[#ls + 1] = last
  return concat(ls, "\n")
end
-- the text of any value as nu's table prints it; opts.index = false: no index column
function V.render(x, opts)
  opts = opts or {}
  x = N.val(x)
  local F = T.fmt
  local text, rows
  if type(x) == "table" and x.t == "list" then
    local src, info = V.input(x)
    if src then
      local t = S.istable(src) and src or guard(P.collect, src)
      text, rows = guard(F.render, t, {rows = math.max(t.n, 1), index = opts.index, label = t.schema.idx.index, base = opts.base, wrap = V.WIDTH, expand = opts.expand}), t.n
    else
      local c = cin(x)
      if opts.base then
        -- a page of a stream: the index runs on from base
        local rows_ = {} for i = 1, c.n do local tx, ra = F.cell(c[i]) rows_[i] = {{tostring(opts.base + i - 1), true}, {tx, ra}} end
        text = c.n == 0 and guard(F.render, c, {}) or guard(F.box, nil, rows_, {wrap = V.WIDTH})
      else text = guard(F.render, c, {rows = math.max(#x, 1), index = opts.index, wrap = V.WIDTH, expand = opts.expand}) end
      rows = #x
    end
  elseif type(x) == "table" and x.t == "rec" then
    if #x.k == 0 then text, rows = F.box(nil, {{{"empty record"}}}), 0
    else text, rows = guard(F.render, cin(x), {index = opts.index, wrap = V.WIDTH, expand = opts.expand}), 0 end
  elseif type(x) == "table" and x.t == "range" then
    return V.render(N.collect(x), opts)
  else
    return nil
  end
  if F.width(text:match("^[^\n]*")) > V.WIDTH then throw("unsupported: a table wider than "..V.WIDTH.." columns that this nu cannot lay out as nu 0.117 does") end
  return footer(text, rows)
end

return V
