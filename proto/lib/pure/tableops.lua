-- SPDX-License-Identifier: MIT
-- tableops.lua: every table operation, once (spec/05 "Operators"). MIT
-- Pure. Loaded through tstore.all(need). Three tiers:
--   row-local, lazy on a stream: select, dropColumns, rename, filter, map, update/upsert/insert, take, drop,
--     takeWhile, explode, pathselect; one driver runs them (no operator has its own chunk loop)
--   whole-table, on a Table (a stream is collected first): sort, distinct, group, transpose, reversed, flatten; join
--     reads its probe side as a stream, with a cursor, so its output per pull is bounded by want
--   cell paths over any value model through an adapter (O.paths(A)): the prototype's code, with the canonical
--     adapter O.CANON; nu values and dsh values bring their own (T5, T4)
-- Not shared, so given by the adapter: closures, the order of values of different kinds (O.cmp is nu 0.117's, the
-- canonical default), key identity for join/group/distinct (O.textkey is nu's: a value's text), error wording.
-- Errors are tstore's {tstore = code, msg} (S.fail), which an adapter rewords.
return function(T)
  local S, P = T.store, T.stream
  local O = {}
  local type, mtype, ipairs, pairs, concat, tostring, huge = type, math.type, ipairs, pairs, table.concat, tostring, math.huge
  local fail = S.fail
  local function M() return S.MISSING end

  local function asstream(x) if S.istable(x) then return P.of(x) end return x end
  local function astable(x) if S.istable(x) then return x end return P.collect(x) end
  O.asstream, O.astable = asstream, astable
  -- the columns of s in an error: a schema from a map { } that read no rows says how to give them
  function O.colhint(s)
    if s.unknown == "map" then return "map { } read no rows, so its columns are not known; give them: map(columns = [\"name\", …]) { … }" end
    if #s.cols == 0 then return "it has no columns" end
    return "the columns are " .. concat(s.cols, ", ") end
  local function colof(s, name)
    local j = s.idx[name]
    if not j then fail("nocol", "no column '" .. tostring(name) .. "'; " .. O.colhint(s)) end
    return j
  end
  O.colof = colof

  -- the row-local driver --------------------------------------------------------------------------------------
  -- O.rowlocal(src, schema2, step, opts) -> stream. step(c, i, emit) reads row i of upstream chunk c and calls
  -- emit(row) for each output row (positional, schema2), or returns false to end the stream (takeWhile).
  -- opts.shares: the output rows are upstream rows (filter, take): an output chunk pins its sources (memory, #6).
  -- opts.ramp: a pull that gave too few rows raises the next upstream demand to min(256, max(2 * want, 32)) (filter)
  function O.rowlocal(src, schema2, step, opts)
    src = asstream(src)
    opts = opts or {}
    local shares, ramp = opts.shares, opts.ramp
    local cur, ci, ended = nil, 0, false
    local pend, pi = {}, 1
    local rows, n, want, parents, pseen, bytes
    -- shared rows: each costs its upstream chunk's average row (the view is charged its array only)
    local function emit(r)
      if shares and cur ~= pseen.last then pseen.last = cur if not pseen[cur] then pseen[cur] = true parents[#parents + 1] = cur end end
      if shares then bytes = bytes + cur.b // cur.n end
      if n < want then n = n + 1 rows[n] = r else pend[#pend + 1] = r end
    end
    local out
    local function nx(w)
      want = w rows, n = {}, 0
      if shares then parents, pseen, bytes = {}, {}, 0 end
      while pi <= #pend and n < want do n = n + 1 rows[n] = pend[pi] pend[pi] = nil pi = pi + 1 end
      if pi > #pend then pend, pi = {}, 1 end
      local pulls = 0
      while n < want and #pend == 0 do
        if cur == nil or ci >= cur.n then
          if ended then break end
          local d = want - n
          if ramp and pulls > 0 then d = math.min(256, math.max(2 * want, 32)) end
          cur, ci = src.nx(d), 0 pulls = pulls + 1
          if cur == nil then ended = true break end
        end
        ci = ci + 1
        if step(cur, ci, emit) == false then ended = true cur = nil src.cl() break end
      end
      if n == 0 then return nil end
      local s2 = rawget(out, "schema") or out.schema
      if shares then return S.gather(s2, rows, parents, bytes) end
      return S.mkchunk(s2, rows, n)
    end
    out = P.new(schema2, nx, nil, {src})
    return out
  end
  local rowlocal = O.rowlocal

  -- columns by name, in the order given; a name twice is an error (the schema says so)
  function O.select(x, names)
    local src = asstream(x)
    local s, map = src.schema, {}
    local types = {}
    for k, nm in ipairs(names) do map[k] = colof(s, nm) types[k] = s.types[map[k]] end
    local s2 = S.schema(names, types)
    return P.new(s2, function(w) local c = src.nx(w) if c == nil then return nil end return S.project(c, map, s2) end, nil, {src})
  end
  function O.dropColumns(x, names)
    local src = asstream(x)
    local s, drop, keep = src.schema, {}, {}
    for _, nm in ipairs(names) do drop[colof(s, nm)] = true end
    for j = 1, s.n do if not drop[j] then keep[#keep + 1] = s.cols[j] end end
    return O.select(src, keep)
  end
  -- rename(x, {old, new, old2, new2, ...}): the rows are shared, only the schema changes
  function O.rename(x, pairs_)
    local src = asstream(x)
    local s = src.schema
    local cols = {} for j = 1, s.n do cols[j] = s.cols[j] end
    for k = 1, #pairs_, 2 do cols[colof(s, pairs_[k])] = pairs_[k + 1] end
    local s2 = S.schema(cols, s.types)
    return P.new(s2, function(w) local c = src.nx(w) if c == nil then return nil end local o = {} for i = 1, c.n do o[i] = c[i] end return S.gather(s2, o, {c}) end, nil, {src})
  end
  -- filter(x, pred): pred(c, i) truthy keeps row i of c
  function O.filter(x, pred)
    local src = asstream(x)
    return rowlocal(src, P.schemaof(src), function(c, i, emit) if pred(c, i) then emit(c[i]) end end, {shares = true, ramp = true})
  end
  function O.take(x, k)
    local src, left = asstream(x), k
    -- take(0) reads nothing; over a pending stream it keeps the source open for its schema (closed at its first read)
    if k <= 0 then
      if P.pending(src) then return P.new(P.schemaof(src), function() src.cl() return nil end, nil, {src}) end
      src.cl() return P.new(src.schema, function() return nil end) end
    return P.new(P.schemaof(src), function(w)
      if left <= 0 then src.cl() return nil end
      local c = src.nx(math.min(w, left)) if c == nil then return nil end
      left = left - c.n return c end, nil, {src})
  end
  function O.drop(x, k)
    local src = asstream(x)
    return rowlocal(src, P.schemaof(src), function(c, i, emit) if k > 0 then k = k - 1 else emit(c[i]) end end, {shares = true, ramp = true})
  end
  function O.takeWhile(x, pred)
    local src = asstream(x)
    return rowlocal(src, P.schemaof(src), function(c, i, emit) if not pred(c, i) then return false end emit(c[i]) end, {shares = true})
  end
  -- map(x, fn, cols): fn(c, i) -> a canonical record (spec/16 §15.1). With cols
  -- (a list of names: columns = or the lambda's shape) the schema is those, types any, and every result has exactly
  -- those keys; without, the stream is pending: its first read (or schema) reads one row and calls fn once, the result
  -- fixes the schema and is the first row given; over no rows the schema has 0 columns, marked unknown = "map".
  -- opts.given: cols came from columns = (named in the key errors)
  function O.map(x, fn, cols, opts)
    local src = asstream(x)
    local given = opts and opts.given
    local s2, idx, inner, first
    local function keys(r)
      if given then
        local what = "map(columns = [" .. concat(s2.cols, ", ") .. "])"
        for _, k in ipairs(r.k) do if not idx[k] then fail("mapkeys", what .. " gave the key '" .. k .. "', which columns = does not name") end end
        if #r.k < s2.n then local seen = {} for _, k in ipairs(r.k) do seen[k] = true end
          for _, k in ipairs(s2.cols) do if not seen[k] then fail("mapkeys", what .. " gave no key '" .. k .. "'; each result has every column columns = names") end end end
      end
      if #r.k ~= s2.n then fail("mapkeys", "map gave the keys " .. concat(r.k, ", ") .. " after " .. concat(s2.cols, ", ")) end
    end
    local function torow(r)
      if not P.isrec(r) then fail("maprec", "map must give a record (a map or a row)") end
      if #r.k ~= s2.n or given then keys(r) end
      local row = {} for _, k in ipairs(r.k) do local j = idx[k] if not j then fail("mapkeys", "map gave the key '" .. k .. "' that its first result did not have (" .. concat(s2.cols, ", ") .. ")") end row[j] = r.v[k] end
      return row
    end
    local function setup(sc) s2 = sc idx = sc.idx inner = rowlocal(src, sc, function(c, i, emit) emit(torow(fn(c, i))) end) end
    if cols then
      setup(S.schema(cols))
      return P.new(s2, function(w) return inner.nx(w) end, nil, {src})
    end
    local st
    st = P.new(function()
      local c = src.nx(1)
      if c == nil then local sc = S.schema({}) sc.unknown = "map" setup(sc) return sc end
      local r = fn(c, 1)
      if not P.isrec(r) then fail("maprec", "map must give a record (a map or a row)") end
      setup(S.schema(r.k))
      first = torow(r)
      return s2 end,
      function(w)
        if inner == nil then local _ = st.schema end
        if first then local r = first first = nil return S.mkchunk(s2, {r}, 1) end
        return inner.nx(w) end, nil, {src})
    return st
  end
  -- update/upsert/insert of a top-level column: v is a constant, or with isfn a function(cell, c, i) -> cell. The
  -- column becomes any when a function sets it. update: the column must exist; insert: it must not; upsert: either
  function O.setcol(x, col, v, mode, isfn)
    local src = asstream(x)
    local s = src.schema
    local j = s.idx[col]
    if mode == "update" and not j then colof(s, col) end
    if mode == "insert" and j then fail("exists", "the column '" .. col .. "' exists already") end
    local cols, types = {}, {}
    for k = 1, s.n do cols[k] = s.cols[k] types[k] = s.types[k] end
    local w = s.n
    if not j then w = w + 1 cols[w] = col types[w] = "any" j = w else types[j] = isfn and "any" or types[j] end
    if not isfn and types[j] ~= "any" then S.checkcell(v, types[j], col) end
    local s2 = S.schema(cols, types)
    local n0 = s.n
    return rowlocal(src, s2, function(c, i, emit)
      local r, o = c[i], {}
      for k = 1, n0 do o[k] = r[k] end
      local old = o[j] if j > n0 then old = nil end
      if old == S.MISSING then old = nil end
      if isfn then o[j] = v(old, c, i) else o[j] = v end
      emit(o) end)
  end
  -- explode(x, col): a list cell gives one row per element (an empty list, none); any other cell is kept
  function O.explode(x, col)
    local src = asstream(x)
    local s = src.schema
    local j = colof(s, col)
    local s2 = s.types[j] == "any" and s or S.retype(s, {[j] = "any"})
    return rowlocal(src, s2, function(c, i, emit)
      local r = c[i] local v = r[j]
      if type(v) == "table" and v.t == "list" then
        for k = 1, v.n do local o = {} for q = 1, s.n do o[q] = r[q] end o[j] = v[k] emit(o) end
      else emit(r) end end)
  end

  -- canonical values: order, text, keys ---------------------------------------------------------------------------
  -- nu 0.117's text of a float in keys (group-by, join): 1.0, 2.25, NaN, inf, -inf
  local function ftext(x)
    if x ~= x then return "NaN" end
    if x == huge then return "inf" elseif x == -huge then return "-inf" end
    if x == math.floor(x) and math.abs(x) < 1e16 then return string.format("%.1f", x) end
    local t = string.format("%.15g", x) if tonumber(t) == x then return t end
    for p = 16, 17 do local t = string.format("%." .. p .. "g", x) if tonumber(t) == x then return t end end
    return string.format("%.17g", x)
  end
  O.ftext = ftext
  -- the civil date of a day count since 1970-01-01 (H. Hinnant's algorithm; no os.date, which level 3 has not)
  local function civil(z)
    z = z + 719468
    local era = (z >= 0 and z or z - 146096) // 146097
    local doe = z - era * 146097
    local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
    local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
    local mp = (5 * doy + 2) // 153
    local d = doy - (153 * mp + 2) // 5 + 1
    local m = mp < 10 and mp + 3 or mp - 9
    return yoe + era * 400 + (m <= 2 and 1 or 0), m, d end
  local function datetext(d)
    local off = d.off or 0
    local w = d.s + off
    local y, mo, dd = civil(w // 86400) local r = w % 86400
    local t = string.format("%04d-%02d-%02dT%02d:%02d:%02d", y, mo, dd, r // 3600, r % 3600 // 60, r % 60)
    if (d.ns or 0) > 0 then t = t .. (string.format(".%09d", d.ns):gsub("0+$", "")) end
    local a = off < 0 and -off or off
    return t .. string.format("%s%02d:%02d", off < 0 and "-" or "+", a // 3600, a % 3600 // 60)
  end
  O.datetext = datetext
  -- a cell's text as nu's keys have it; ty: the column type (int/filesize/duration cells are bare integers)
  local function textkey(v, ty)
    local t = type(v)
    if t == "string" then return v end
    if v == nil or v == S.MISSING then return "" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then
      if mtype(v) == "float" then return ftext(v) end
      if ty == "filesize" then return v .. "b" elseif ty == "duration" then return v .. "ns" end
      return tostring(v) end
    local k = v.t
    if k == "fs" then return v.n .. "b" elseif k == "dur" then return v.n .. "ns" elseif k == "date" then return datetext(v)
    elseif k == "bin" then return v.s end
    return O.nuon(v)
  end
  O.textkey = textkey
  -- a value as nuon text (nested cells in keys, tests)
  local NUWORD = {["true"] = true, ["false"] = true, null = true, NaN = true, inf = true, ["-inf"] = true}
  local function qstr(s)
    -- nu writes a word of letters bare (not one it reads as another value)
    if s:match("^[%a_][%a_%-]*$") and not NUWORD[s] then return s end
    return '"' .. s:gsub('[%c"\\]', function(c) local m = {['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\t'] = '\\t', ['\r'] = '\\r'} return m[c] or string.format("\\u%04x", c:byte()) end) .. '"'
  end
  O.qstr = qstr
  function O.nuon(v, ty)
    local t = type(v)
    if v == nil then return "null" end
    if t == "boolean" then return tostring(v) end
    if t == "string" then return ty == "bytes" and O.nuon({t = "bin", s = v}) or qstr(v) end
    if t == "number" then
      if mtype(v) == "float" then local s = ftext(v) return s end
      if ty == "filesize" then return v .. "b" elseif ty == "duration" then return v .. "ns" end
      return tostring(v) end
    if v == S.MISSING then return "null" end
    local k = v.t
    if k == "fs" then return v.n .. "b" elseif k == "dur" then return v.n .. "ns" elseif k == "date" then return datetext(v) end
    if k == "bin" then return "0x[" .. v.s:gsub(".", function(c) return string.format("%02X", c:byte()) end) .. "]" end
    if k == "rec" then local o = {} for i, kk in ipairs(v.k) do o[i] = qstr(kk) .. ": " .. O.nuon(v.v[kk]) end return "{" .. concat(o, ", ") .. "}" end
    if k == "list" then
      local n = v.n or #v
      -- a list of records with the same keys in the same order is written as a table, as nu does
      local tab = n > 0
      local ks = tab and P.isrec(v[1]) and v[1].k
      if not ks then tab = false end
      if tab then for i = 1, n do local r = v[i] if not P.isrec(r) or #r.k ~= #ks then tab = false break end for q = 1, #ks do if r.k[q] ~= ks[q] then tab = false break end end if not tab then break end end end
      if tab then
        local h = {} for q, kk in ipairs(ks) do h[q] = qstr(kk) end
        local rows = {} for i = 1, n do local o = {} for q, kk in ipairs(ks) do o[q] = O.nuon(v[i].v[kk]) end rows[i] = "[" .. concat(o, ", ") .. "]" end
        return "[[" .. concat(h, ", ") .. "]; " .. concat(rows, ", ") .. "]"
      end
      local o = {} for i = 1, n do o[i] = O.nuon(v[i]) end return "[" .. concat(o, ", ") .. "]"
    end
    return "?"
  end
  -- nu 0.117's sort order of kinds: bool < number < string < filesize < duration < date < record < list < binary < null
  local RANK = {boolean = 1, number = 2, string = 3, fs = 4, dur = 5, date = 6, rec = 7, list = 8, bin = 9}
  local TYRANK = {filesize = 4, duration = 5, datetime = 6, bytes = 9}
  local function rank(v, ty)
    if v == nil or v == S.MISSING then return 10 end
    local t = type(v)
    if t == "table" then return RANK[v.t] or 10 end
    return TYRANK[ty] or RANK[t]
  end
  local cmp
  local function num(v) if type(v) == "table" then return v.n end return v end
  -- -1, 0, 1. NaN sorts after every number (and before strings); dates by instant
  function cmp(a, b, ty)
    local ra, rb = rank(a, ty), rank(b, ty)
    if ra ~= rb then return ra < rb and -1 or 1 end
    if ra == 10 then return 0 end
    if ra == 2 or ra == 4 or ra == 5 then
      a, b = num(a), num(b)
      local na, nb = a ~= a, b ~= b
      if na or nb then if na and nb then return 0 end return na and 1 or -1 end
      if a < b then return -1 elseif a > b then return 1 end return 0
    end
    if ra == 1 then if a == b then return 0 end return a and 1 or -1 end
    if ra == 3 or ra == 9 then if type(a) == "table" then a, b = a.s, b.s end if a < b then return -1 elseif a > b then return 1 end return 0 end
    if ra == 6 then
      if a.s ~= b.s then return a.s < b.s and -1 or 1 end
      local x, y = a.ns or 0, b.ns or 0 if x ~= y then return x < y and -1 or 1 end return 0
    end
    if ra == 7 then
      local n = math.min(#a.k, #b.k)
      for i = 1, n do
        local ka, kb = a.k[i], b.k[i]
        if ka ~= kb then return ka < kb and -1 or 1 end
        local c = cmp(a.v[ka], b.v[kb]) if c ~= 0 then return c end
      end
      if #a.k ~= #b.k then return #a.k < #b.k and -1 or 1 end return 0
    end
    if ra == 8 then
      local n = math.min(a.n, b.n)
      for i = 1, n do local c = cmp(a[i], b[i]) if c ~= 0 then return c end end
      if a.n ~= b.n then return a.n < b.n and -1 or 1 end return 0
    end
    return 0
  end
  O.cmp = cmp

  -- whole-table operations ----------------------------------------------------------------------------------------
  local function allrows(t)
    local rows, src, n = {}, {}, 0
    for _, c in ipairs(t.chunks) do for i = 1, c.n do n = n + 1 rows[n] = c[i] src[n] = c end end
    return rows, src, n
  end
  -- rows (shared) into a Table of schema s, in chunks of the caps; each chunk pins the chunks its rows came from
  local function pack(s, rows, srcs, n, parents)
    local out, i = {}, 1
    while i <= n do
      local k, bytes, o, ps, seen = 0, 0, {}, {}, {}
      while i <= n and k < S.ROWS do
        local r = rows[i] local rb = 0 for j = 1, s.n do rb = rb + S.cellbytes(r[j]) end
        if k > 0 and bytes + rb > S.BYTES then break end
        k = k + 1 o[k] = r bytes = bytes + rb
        local p = srcs and srcs[i] if p and not seen[p] then seen[p] = true ps[#ps + 1] = p end
        i = i + 1
      end
      if srcs or parents then out[#out + 1] = S.gather(s, o, srcs and ps or parents, bytes)
      else o.n = k o.s = s o.b = bytes out[#out + 1] = o end
    end
    return S.table(s, out)
  end
  O.pack = pack
  -- one key whose cells are all numbers or all strings (nulls, missing and NaN aside): sorted on the bare values, with
  -- the same order as cmp: NaN after the numbers, null and missing last, each group in input order. -> false when the
  -- column is mixed (cmp's general path then)
  local PERM do local r = rawget(_G, "require") local ok, d = pcall(r or error, "dsort") PERM = ok and type(d) == "table" and d.perm or nil end
  local function fastsort(rows, idx, n, k)
    local j, dir, ty = k[1], k[2], k[3]
    if ty == "datetime" or ty == "bytes" then return false end
    local kind, kv, nans, nulls, m = nil, {}, {}, {}, 0
    local MISS = S.MISSING
    for i = 1, n do
      local v = rows[i][j]
      if v == nil or v == MISS then nulls[#nulls + 1] = i
      elseif v ~= v then nans[#nans + 1] = i
      else
        local t = type(v)
        if t ~= "number" and t ~= "string" then return false end
        if kind == nil then kind = t elseif kind ~= t then return false end
        m = m + 1 idx[m] = i kv[i] = v
      end
    end
    for i = m + 1, n do idx[i] = nil end
    -- dsort.perm (core/mod_sort.c: a stable merge sort in C) when the keys are all integers, all finite floats or all
    -- strings; else Lua's sort with the index as the tie-break
    local perm = PERM and m > 0 and (function() local kd = {} for q = 1, m do kd[q] = kv[idx[q]] end return PERM(kd, dir < 0, m) end)()
    if perm then local o = {} for q = 1, m do o[q] = idx[perm[q]] end for q = 1, m do idx[q] = o[q] end
    elseif dir > 0 then table.sort(idx, function(a, b) local x, y = kv[a], kv[b] if x ~= y then return x < y end return a < b end)
    else table.sort(idx, function(a, b) local x, y = kv[a], kv[b] if x ~= y then return x > y end return a < b end) end
    -- descending (desc = true, not reverse): NaN before the numbers and null first, as cmp * -1 has it
    local tail = dir > 0 and {nans, nulls} or {nulls, nans}
    if dir < 0 then local o = {} for _, g in ipairs(tail) do for _, i in ipairs(g) do o[#o + 1] = i end end for q = 1, m do o[#o + 1] = idx[q] end for q = 1, n do idx[q] = o[q] end
    else for _, g in ipairs(tail) do for _, i in ipairs(g) do m = m + 1 idx[m] = i end end end
    return true
  end
  -- sort(x, keys, opts): keys = {{col, desc = bool}, ...}; stable. opts.cmp(a, b, ty) -> -1/0/1 (the adapter's
  -- order; default O.cmp). opts.reverse: the whole stable result reversed, as nu's sort-by -r does
  function O.sort(x, keys, opts)
    local t = astable(x)
    opts = opts or {}
    local s, cf = t.schema, opts.cmp or cmp
    local ks = {}
    for q, k in ipairs(keys) do local j = colof(s, k[1] or k.col) ks[q] = {j, (k.desc or k[2]) and -1 or 1, s.types[j]} end
    local rows, srcs, n = allrows(t)
    local idx = {} for i = 1, n do idx[i] = i end
    local nk = #ks
    if nk == 1 and not opts.cmp and fastsort(rows, idx, n, ks[1]) then
    else table.sort(idx, function(a, b)
      local ra, rb = rows[a], rows[b]
      for q = 1, nk do local k = ks[q] local c = cf(ra[k[1]], rb[k[1]], k[3]) if c ~= 0 then return c * k[2] < 0 end end
      return a < b end) end
    local r2, s2 = {}, {}
    if opts.reverse then for i = 1, n do r2[i] = rows[idx[n - i + 1]] s2[i] = srcs[idx[n - i + 1]] end
    else for i = 1, n do r2[i] = rows[idx[i]] s2[i] = srcs[idx[i]] end end
    return pack(s, r2, s2, n)
  end
  function O.reversed(x)
    local t = astable(x)
    local rows, srcs, n = allrows(t)
    local r2, s2 = {}, {} for i = 1, n do r2[i] = rows[n - i + 1] s2[i] = srcs[n - i + 1] end
    return pack(t.schema, r2, s2, n)
  end
  -- a row's key text over all columns (distinct): kinds kept apart, so 1 and 1.0 and "1" differ; NaN equals NaN.
  -- keyf(v, ty), when given, is the whole key of a cell (its kind included). Each piece is length-prefixed, so no
  -- text in a cell can pass for a column boundary
  local function rowkey(r, s, keyf)
    local o = {}
    for j = 1, s.n do
      local v = r[j]
      local p
      if keyf then p = keyf(v, s.types[j])
      else local k = type(v) == "table" and (v.t or "") or (v == nil and "n") or (v == S.MISSING and "m") or (mtype(v) or type(v))
        p = k .. ":" .. textkey(v, s.types[j]) end
      o[j] = #p .. ":" .. p
    end
    return concat(o)
  end
  O.rowkey = rowkey
  -- distinct(x, keyf): the first of each set of equal rows, in order
  function O.distinct(x, keyf)
    local t = astable(x)
    local s = t.schema
    local seen, rows, srcs, n = {}, {}, {}, 0
    for _, c in ipairs(t.chunks) do
      for i = 1, c.n do local k = rowkey(c[i], s, keyf) if not seen[k] then seen[k] = true n = n + 1 rows[n] = c[i] srcs[n] = c end end
    end
    return pack(s, rows, srcs, n)
  end
  -- group(x, col, opts) -> keys (in the order each first appears), groups {key -> Table}. opts.key(v, ty) -> the
  -- group's key (default textkey); opts.dropnull: rows whose cell is null or missing are left out (nu's group-by)
  function O.group(x, col, opts)
    local t = astable(x)
    opts = opts or {}
    local s = t.schema
    local j = colof(s, col)
    local kf, ty = opts.key or textkey, s.types[j]
    local order, acc = {}, {}
    for _, c in ipairs(t.chunks) do
      for i = 1, c.n do
        local v = c[i][j]
        if not (opts.dropnull and (v == nil or v == S.MISSING)) then
          local k = kf(v, ty)
          local a = acc[k]
          if not a then a = {rows = {}, srcs = {}, n = 0} acc[k] = a order[#order + 1] = k end
          a.n = a.n + 1 a.rows[a.n] = c[i] a.srcs[a.n] = c
        end
      end
    end
    local groups = {}
    for _, k in ipairs(order) do local a = acc[k] groups[k] = pack(s, a.rows, a.srcs, a.n) end
    return order, groups
  end
  -- transpose(x, names): each column becomes a row {column0 = name, column1 = row 1's cell, ...}; missing is null.
  -- names: the output column names (default column0, column1, ...)
  function O.transpose(x, names)
    local t = astable(x)
    local s = t.schema
    local n = t.n
    local cols = {} for i = 0, n do cols[i + 1] = names and names[i + 1] or ("column" .. i) end
    local s2 = S.schema(cols)
    local rows, _, _ = allrows(t)
    local out = {}
    for j = 1, s.n do
      local r = {s.cols[j]}
      for i = 1, n do local v = rows[i][j] if v == S.MISSING then v = nil end r[i + 1] = v end
      out[j] = r
    end
    return S.fromrows(s2, out)
  end

  -- join: the probe side is read as a stream; the build side is a Table, indexed once (charged as a Table is).
  -- O.join(left, right, lk, rk, how, opts) -> stream. how: inner, left, right, outer (full). Output columns: the left
  -- ones, then the right ones; the right key is left out when both keys have one name (or opts.dropkey). A missing
  -- left side fills with null, its key cell with the right key when that is left out. The adapter's choices (spec/05
  -- "Operators"; defaults are dsh's):
  --   opts.key(v, ty) -> key text (default textkey: nu's, where 1 matches "1", 1 not 1.0, NaN matches NaN; dsh gives
  --     its own, by value)
  --   opts.nulls: true, a null (or missing) key matches null (nu); default: it matches nothing (dsh, provisional)
  --   opts.clash: "suffix", another right column whose name is taken gets "_" appended until free (nu); default: an
  --     error naming the column, raised from the schemas before any row is read (dsh)
  --   opts.dropkey: true, the right key is left out whatever its name (dsh, spec/16 §15.6); default: only when it
  --     has the left key's name (nu keeps `id` in `join $b dept id`)
  --   opts.order: "nu", nu's row order when left is a Table (inner and right run over the right rows, left and outer
  --     over the left ones); default: the left side (the receiver) probes, left-major order
  function O.join(left, right, lk, rk, how, opts)
    opts = opts or {}
    rk = rk or lk
    how = how or "inner"
    if how == "full" then how = "outer" end
    local kf, nulls = opts.key or textkey, opts.nulls == true
    local lstream = not S.istable(left)
    local ls = left.schema
    right = astable(right)
    local rs = right.schema
    local lj, rj = colof(ls, lk), colof(rs, rk)
    local dropk = lk == rk or opts.dropkey == true
    -- a right or outer join fills the left key column from the right key of an unmatched right row: the two must have
    -- one type, or that column would hold a cell of another type (an Int as a duration's nanoseconds, text in an Int column)
    if opts.dropkey == true and (how == "right" or how == "outer") and ls.types[lj] ~= rs.types[rj] then
      fail("jointype", "the key columns have different types (" .. ls.cols[lj] .. " is " .. ls.types[lj] .. ", " .. rs.cols[rj] .. " is " .. rs.types[rj] .. "); a " .. (how == "right" and "right" or "full") .. " join puts both in one column: convert one first, or read both with the same types") end
    local cols, types, rmap, taken = {}, {}, {}, {}
    for j = 1, ls.n do cols[j] = ls.cols[j] types[j] = ls.types[j] taken[ls.cols[j]] = true end
    for j = 1, rs.n do
      local c = rs.cols[j]
      if not (j == rj and dropk) then
        local nm = c
        if taken[nm] and opts.clash ~= "suffix" then fail("joinclash", "both tables have a column '" .. nm .. "'; rename one before the join") end
        while taken[nm] do nm = nm .. "_" end
        taken[nm] = true cols[#cols + 1] = nm types[#cols] = rs.types[j] rmap[#rmap + 1] = {#cols, j}
      end
    end
    local s2 = S.schema(cols, types)
    local lw, NUL = ls.n, {}
    -- a row's cells as they are (a MISSING cell stays missing, spec/16 §15.2); the side a row has no match on is null
    local function out(lr, rr)
      local o = {}
      if lr then for j = 1, lw do o[j] = lr[j] end
      elseif dropk then o[lj] = rr[rj] end
      if rr then for _, m in ipairs(rmap) do o[m[1]] = rr[m[2]] end end
      return o
    end
    -- opts.missing(): called for a key cell the row does not have (dsh: an error); else it is as null
    local miss = opts.missing
    local function key(v, ty) if v == S.MISSING and miss then miss() end if v == nil or v == S.MISSING then return nulls and NUL or nil end return kf(v, ty) end
    -- which side probes: nu's order on two Tables for inner and right
    local probe_right = opts.order == "nu" and not lstream and (how == "inner" or how == "right")
    local build, bj, bty, probe, pj, pty
    if probe_right then build, bj, probe, pj = left, lj, P.of(right), rj else build, bj, probe, pj = right, rj, asstream(left), lj end
    bty, pty = build.schema.types[bj], probe.schema.types[pj]
    local index, brows = {}, {}
    do local n = 0 for _, c in ipairs(build.chunks) do for i = 1, c.n do n = n + 1 brows[n] = c[i]
      local k = key(c[i][bj], bty) if k ~= nil then local b = index[k] if not b then b = {} index[k] = b end b[#b + 1] = n end end end end
    -- the probe side's unmatched rows are kept for outer and for the join named after it; the build side's (the tail)
    -- for outer and for the join named after the build side
    local keepprobe = how == "outer" or (how == "left" and not probe_right) or (how == "right" and probe_right)
    local used = (how == "outer" or (how == "right" and not probe_right) or (how == "left" and probe_right)) and {} or nil
    -- the cursor: probe chunk and row, the match it is at; then (outer) the build rows nothing matched
    local pc, pi, mb, mi, tail = nil, 0, nil, 0, nil
    local function nx(want)
      local rows, n = {}, 0
      while n < want do
        if mb and mi < #mb then
          mi = mi + 1 local br = brows[mb[mi]] if used then used[mb[mi]] = true end
          local pr = pc[pi]
          n = n + 1 rows[n] = probe_right and out(br, pr) or out(pr, br)
        elseif tail then
          tail = tail + 1
          if tail > #brows then break end
          if not used[tail] then n = n + 1 rows[n] = probe_right and out(brows[tail], nil) or out(nil, brows[tail]) end
        else
          mb = nil
          if pc == nil or pi >= pc.n then pc, pi = probe.nx(want), 0
            if pc == nil then if used then tail = 0 else break end end end
          if pc then
            pi = pi + 1
            local k = key(pc[pi][pj], pty)
            local b = k ~= nil and index[k]
            if b then mb, mi = b, 0
            elseif keepprobe then n = n + 1 rows[n] = probe_right and out(nil, pc[pi]) or out(pc[pi], nil) end
          end
        end
      end
      if n == 0 then return nil end
      return S.mkchunk(s2, rows, n)
    end
    return P.new(s2, nx, nil, {probe})
  end

  -- cell paths over an adapter (the prototype's, kept as its 58 nu probes check it) ----------------------------------
  -- A: isrec(x), islist(x); rec() -> r, put(r, k, v) (a new key goes last), get(r, k) -> v, present; keys(r); copyrec(r)
  -- list() -> l, len(l), at(l, i) (1-based), push(l, v); NULL, isnull(v); groupkey(v); isfn(v); call(f, row, old);
  -- fail(code, a). A path is an array of {k = string or integer (a 0-based row), opt = Boolean}.
  function O.paths(A)
    local isrec, islist, rec, put, get, keys, copyrec = A.isrec, A.islist, A.rec, A.put, A.get, A.keys, A.copyrec
    local list, len, at, push, NULL, isnull, afail = A.list, A.len, A.at, A.push, A.NULL, A.isnull, A.fail
    local X = {}
    local function pathname(p) local o = {} for i, e in ipairs(p) do o[i] = tostring(e.k) end return concat(o, ".") end
    X.pathname = pathname
    local function step(v, el)
      local k, opt = el.k, el.opt
      if isnull(v) then if opt then return NULL end afail("nullfield", k) end
      if isrec(v) then
        if type(k) == "number" then if opt then return NULL end afail("recnum", k) end
        local x, ok = get(v, k)
        if not ok then if opt then return NULL end afail("nocol", k) end
        return x
      elseif islist(v) then
        local n = len(v)
        if type(k) == "number" then
          if k < 0 or k >= n then if opt then return NULL end afail("rowidx", n - 1) end
          return at(v, k + 1)
        end
        local o = list()
        for i = 1, n do
          local row = at(v, i)
          if isrec(row) then local x, ok = get(row, k) if not ok then if opt then x = NULL else afail("nocol", k) end end push(o, x)
          elseif opt then push(o, NULL) else afail("nocol", k) end
        end
        return o
      end
      if opt then return NULL end
      afail("nopath", v)
    end
    function X.get(v, path)
      for i = 1, #path do
        if i > 1 and path[i - 1].opt and isnull(v) then return NULL end
        v = step(v, path[i])
      end
      return v
    end
    local function rowidx(paths)
      if #paths == 0 then return false end
      for _, p in ipairs(paths) do if not (#p == 1 and mtype(p[1].k) == "integer") then return false end end
      return true
    end
    function X.select(v, paths)
      local names = {} for i, p in ipairs(paths) do names[i] = pathname(p) end
      local function sel(r)
        if islist(r) then local o = list() for i = 1, len(r) do push(o, sel(at(r, i))) end return o end
        local o = rec() for i, p in ipairs(paths) do put(o, names[i], X.get(r, p)) end return o
      end
      if isrec(v) then return sel(v) end
      if not islist(v) then afail("notable", v) end
      local n = len(v)
      if rowidx(paths) then
        local o = list()
        for _, p in ipairs(paths) do local k = p[1].k if k < 0 or k >= n then afail("rowidx", n - 1) end push(o, at(v, k + 1)) end
        return o
      end
      local o = list()
      for i = 1, n do local r = at(v, i) if not isrec(r) then afail("selnotrec", r) end push(o, sel(r)) end
      return o
    end
    local function rejectp(v, path, idx)
      local el = path[idx] local k = el.k
      if isrec(v) then
        local x, ok = get(v, k)
        if not ok then if el.opt then return v end afail("nocol", k) end
        local r = rec()
        for _, kk in ipairs(keys(v)) do
          if kk ~= k then put(r, kk, (get(v, kk))) elseif idx < #path then put(r, kk, rejectp(x, path, idx + 1)) end
        end
        return r
      elseif islist(v) then
        local n = len(v)
        if type(k) == "number" then
          if k < 0 or k >= n then if el.opt then return v end afail("rowidx", n - 1) end
          local r = list()
          for i = 1, n do if i ~= k + 1 then push(r, at(v, i)) elseif idx < #path then push(r, rejectp(at(v, i), path, idx + 1)) end end
          return r
        end
        local r = list() for i = 1, n do push(r, rejectp(at(v, i), path, idx)) end return r
      end
      afail("noreduce", v)
    end
    function X.reject(v, paths)
      if islist(v) and rowidx(paths) then
        local drop = {} for _, p in ipairs(paths) do drop[p[1].k] = true end
        local o = list() for i = 1, len(v) do if not drop[i - 1] then push(o, at(v, i)) end end
        return o
      end
      if isrec(v) then for _, p in ipairs(paths) do v = rejectp(v, p, 1) end return v end
      if not islist(v) then afail("notable", v) end
      local o = list()
      for i = 1, len(v) do local r = at(v, i) for _, p in ipairs(paths) do r = rejectp(r, p, 1) end push(o, r) end
      return o
    end
    local function setp(v, path, idx, mode, fn)
      if idx > #path then return fn(v, true) end
      local el = path[idx] local k = el.k
      if isrec(v) then
        if type(k) == "number" then afail("recnum", k) end
        local old, ok = get(v, k)
        local r = copyrec(v)
        if not ok then
          if mode == "update" then if el.opt then return v end afail("nocol", k) end
          if idx == #path then put(r, k, fn(NULL, false)) else put(r, k, setp(rec(), path, idx + 1, mode, fn)) end
        else
          if mode == "insert" and idx == #path then afail("exists", k) end
          put(r, k, setp(old, path, idx + 1, mode, fn))
        end
        return r
      elseif islist(v) then
        local n = len(v)
        if type(k) == "number" then
          if mode == "insert" and idx == #path then
            if k > n or k < 0 then afail("rowidx", n) end
            local r = list()
            for i = 1, n + 1 do if i == k + 1 then push(r, fn(NULL, false)) end if i <= n then push(r, at(v, i)) end end
            return r
          end
          if k < 0 or k > n or (k == n and mode == "update") then afail("rowidx", n - 1) end
          local r = list()
          if k == n then for i = 1, n do push(r, at(v, i)) end push(r, fn(NULL, false))
          else for i = 1, n do if i == k + 1 then push(r, setp(at(v, i), path, idx + 1, mode, fn)) else push(r, at(v, i)) end end end
          return r
        end
        local r = list()
        for i = 1, n do local row = at(v, i) if not isrec(row) then afail("rownotrec", k) end push(r, setp(row, path, idx, mode, fn)) end
        return r
      end
      afail("noupdate", v)
    end
    X.setp = function(v, path, mode, fn) return setp(v, path, 1, mode, fn) end
    -- a closure gets the row of a table, or the record itself; a constant is set as it is
    function X.update(v, path, mode, nv)
      local isf = A.isfn(nv)
      local single = not islist(v) or mtype(path[1].k) == "integer"
      if single then
        if isf and not islist(v) then return setp(v, path, 1, mode, function(old) return A.call(nv, v, old) end) end
        return setp(v, path, 1, mode, function(old) if isf then return A.call(nv, old, old) end return nv end)
      end
      local o = list()
      for i = 1, len(v) do
        local row = at(v, i)
        if not isrec(row) then afail("rownotrec", path[1].k) end
        push(o, setp(row, path, 1, mode, function(old) if isf then return A.call(nv, row, old) end return nv end))
      end
      return o
    end
    -- a record cell spread into the row: its keys take the cell's place; a key the row has already is col_key
    local function spread(r, col, x, o)
      for _, kk in ipairs(keys(x)) do
        local name = kk
        if name ~= col and select(2, get(r, name)) then name = col .. "_" .. kk end
        put(o, name, (get(x, kk)))
      end
    end
    function X.explode(v, cols)
      if isrec(v) then local l = list() push(l, v) v = l end
      local o = list()
      for i = 1, len(v) do
        local row = at(v, i)
        if not isrec(row) then push(o, row) else
          local cur = {row}
          for _, key in ipairs(cols) do
            local nxt = {}
            for _, r in ipairs(cur) do
              local x = get(r, key)
              if islist(x) then for j = 1, len(x) do local n = copyrec(r) put(n, key, at(x, j)) nxt[#nxt + 1] = n end
              elseif isrec(x) then
                local n = rec()
                for _, kk in ipairs(keys(r)) do if kk == key then spread(r, key, x, n) else put(n, kk, (get(r, kk))) end end
                nxt[#nxt + 1] = n
              else nxt[#nxt + 1] = r end
            end
            cur = nxt
          end
          for _, r in ipairs(cur) do push(o, r) end
        end
      end
      return o
    end
    -- flatten without columns: lists one level, record cells spread, the one list cell of a row exploded
    local function flatrow(x, o)
      local r = rec() local lc
      for _, k in ipairs(keys(x)) do
        local c = get(x, k)
        if isrec(c) then spread(x, k, c, r)
        else
          if islist(c) then if lc then afail("multilist", k) end lc = k end
          put(r, k, c)
        end
      end
      if not lc then push(o, r) return end
      local l = get(r, lc)
      for j = 1, len(l) do local n = copyrec(r) put(n, lc, at(l, j)) push(o, n) end
    end
    function X.flatten(v)
      if isrec(v) then local o = list() flatrow(v, o) return o end
      local o = list()
      for i = 1, len(v) do
        local x = at(v, i)
        if islist(x) then for j = 1, len(x) do push(o, at(x, j)) end elseif isrec(x) then flatrow(x, o) else push(o, x) end
      end
      return o
    end
    function X.transpose(v, names)
      if isrec(v) then local l = list() push(l, v) v = l end
      local o = list()
      local n = len(v)
      if n == 0 then return o end
      local ks, seen = {}, {}
      for i = 1, n do
        local r = at(v, i)
        if not isrec(r) then afail("notrec", r) end
        for _, k in ipairs(keys(r)) do if not seen[k] then seen[k] = true ks[#ks + 1] = k end end
      end
      local cn = {} for i = 0, n do cn[i] = names and names[i + 1] or ("column" .. i) end
      for _, k in ipairs(ks) do
        local r = rec()
        put(r, cn[0], k)
        for i = 1, n do local x, ok = get(at(v, i), k) if not ok then x = NULL end put(r, cn[i], x) end
        push(o, r)
      end
      return o
    end
    -- group-by: a record of lists, in the order each key first appears; a null key is left out (nu 0.117)
    function X.groupby(v, path)
      local g = rec()
      for i = 1, len(v) do
        local row = at(v, i)
        local x = X.get(row, path)
        if not isnull(x) then
          local k = A.groupkey(x)
          local l, ok = get(g, k)
          if not ok then l = list() put(g, k, l) end
          push(l, row)
        end
      end
      return g
    end
    return X
  end

  -- the canonical adapter: records {t = "rec", k, v}, lists {t = "list", n, ...}, null nil
  local CMSG = {
    nocol = function(k) return "Cannot find column '" .. tostring(k) .. "'" end,
    nullfield = function() return "Cannot access a field of a null value" end,
    recnum = function(k) return "Cannot index a record by number " .. tostring(k) end,
    rowidx = function(n) return "Row number too large (max: " .. n .. ")." end,
    nopath = function() return "Data cannot be accessed with a cell path" end,
    notable = function() return "expected a table or a record" end,
    selnotrec = function() return "select: cannot select columns from a value that is not a record" end,
    rownotrec = function(k) return "Cannot access column '" .. tostring(k) .. "' on a non-record row" end,
    noreduce = function() return "Data cannot be reduced with a cell path" end,
    noupdate = function() return "Data cannot be updated with a cell path" end,
    exists = function(k) return "Column '" .. tostring(k) .. "' already exists" end,
    multilist = function() return "can only flatten one inner list at a time" end,
    notrec = function() return "transpose: expected records" end,
  }
  local function crec() return {t = "rec", k = {}, v = {}} end
  local function cput(r, k, v) local had = false for _, kk in ipairs(r.k) do if kk == k then had = true break end end if not had then r.k[#r.k + 1] = k end r.v[k] = v end
  local function cget(r, k) for _, kk in ipairs(r.k) do if kk == k then return r.v[k], true end end return nil, false end
  O.CANON = {
    isrec = function(x) return type(x) == "table" and x.t == "rec" end,
    islist = function(x) return type(x) == "table" and x.t == "list" end,
    rec = crec, put = cput, get = cget,
    keys = function(r) return r.k end,
    copyrec = function(r) local o = crec() for i, k in ipairs(r.k) do o.k[i] = k o.v[k] = r.v[k] end return o end,
    list = function() return {t = "list", n = 0} end, len = function(l) return l.n end, at = function(l, i) return l[i] end,
    push = function(l, v) local n = l.n + 1 l.n = n l[n] = v end,
    NULL = nil, isnull = function(v) return v == nil or v == S.MISSING end,
    groupkey = function(v) return textkey(v) end,
    isfn = function(v) return type(v) == "function" end,
    call = function(f, row, old) return f(row, old) end,
    fail = function(code, a) fail(code, (CMSG[code] or function() return code end)(a)) end,
  }
  O.C = O.paths(O.CANON)
  -- select by cell paths on a stream (nu's select a b.c on a table): each output column is named by its path
  function O.pathselect(x, paths)
    local src = asstream(x)
    local C = O.C
    local names = {} for i, p in ipairs(paths) do names[i] = C.pathname(p) end
    local s2 = S.schema(names)
    return rowlocal(src, s2, function(c, i, emit)
      local r = P.record(c, i)
      local o = {} for q, p in ipairs(paths) do o[q] = C.get(r, p) end
      emit(o) end)
  end
  -- flatten a Table (nu's flatten, cols: the columns, or all): through records, so the schema is the result's
  function O.flatten(x, cols)
    local recs = P.torecords(astable(x))
    local r = (cols and #cols > 0) and O.C.explode(recs, cols) or O.C.flatten(recs)
    return P.fromrecords(r)
  end
  return O
end
