-- SPDX-License-Identifier: MIT
-- tstream.lua: the pull protocol over table chunks (spec/05 "Stream"). MIT
-- Pure. Loaded through tstore.all(need): require-free, T is the namespace {store, stream, ops, codec, fmt}.
-- A stream s: s.schema (one for its whole life), s.nx(want) -> a chunk of 1 to want rows, or nil at the end; s.cl()
-- -> nil or the first close error, never raises, any number of times.
--   - want is 1 or more (default 256). A source that holds more than want rows slices and keeps the rest, so
--     1 <= n <= want always (this module enforces it for every stream made with P.new).
--   - after the end, an error or a close, nx returns nil; an error closes the stream and every source under it.
--   - a source performs no per-row effect beyond want rows (reading a file a block ahead is allowed).
--   - filter may raise its upstream demand to min(256, max(2 * want, 32)) after a pull that gave fewer rows than it
--     asked for; take without a filter never does (tableops).
--   - one consumer, one pass.
-- Ownership: the closing state lives in s.closer, a token that holds no reference to the
-- stream. A frontend's owner registry keeps the closer (closed at the run's end, or on a signal), never the stream,
-- so a stream the script drops is collected, and its __gc closes it. closer:close() closes its sources' closers too.
-- A stream cannot cross a strand (vp.xtype refusal naming toTable()); a Table can (tstore).
return function(T)
  local S = T.store
  local P = {}
  local type, pcall, error, setmetatable, ipairs = type, pcall, error, setmetatable, ipairs
  P.WANT = 256
  local STREAM = {}
    P.STREAM = STREAM
  local vp = rawget(_G, "vp")
  if vp and vp.xtype then
    vp.xtype(STREAM, false, "a TableStream cannot cross to a strand (it holds an open source): read it into a Table first with toTable()")
  end

  -- the closer: cl (the source's own close, or nil) and the closers of the streams it reads
  local CLOSER = {}
  CLOSER.__index = CLOSER
  function CLOSER.close(c)
    if c.closed then return c.err end
    c.closed = true
    local first
    if c.cl then local ok, e = pcall(c.cl) if not ok then first = e elseif e ~= nil and e ~= true then first = e end end
    for _, u in ipairs(c.ups) do local e = u:close() if first == nil then first = e end end
    c.err = first c.cl = nil
    return first
  end
  -- P.new(schema, nx, cl, ups): a stream over a source. nx(want) -> chunk or nil (it may give more than want: the
  -- rest is kept here); cl() closes the source (may raise or return an error); ups: the streams it reads.
  -- A pending schema (spec/05 "Stream"): schema is a resolver,
  -- a function() -> the schema, called once at the first read of s.schema (the stream's own nx reads it when it
  -- needs it); its result is kept, and its error too: closed then, and raised again by every later s.schema or nx
  local function resolve(s)
    local r = rawget(s, "resolver")
    if r == nil then local e = rawget(s, "rerr") if e ~= nil then error(e, 0) end return nil end
    s.resolver = nil
    local ok, v = pcall(r)
    if not ok then s.rerr = v s.rest = nil s.closer:close() error(v, 0) end
    s.schema = v
    return v
  end
  STREAM.__index = function(s, k) if k == "schema" then return resolve(s) end return nil end
  function P.new(schema, nx, cl, ups)
    local closer = setmetatable({cl = cl, ups = {}}, CLOSER)
    if ups then for i, u in ipairs(ups) do closer.ups[i] = u.closer end end
    local s = setmetatable({src = nx, closer = closer, done = false}, STREAM)
    if type(schema) == "function" then s.resolver = schema else s.schema = schema end
    -- the shape of spec/05: s.nx(want), s.cl() (fields, not methods)
    s.nx = function(want) return STREAM.next(s, want) end
    s.cl = function() return STREAM.close(s) end
    return s
  end
  function P.isstream(x) return getmetatable(x) == STREAM end
  -- a stream whose schema is not known yet (not resolved, or its resolve failed)
  function P.pending(s) return getmetatable(s) == STREAM and rawget(s, "schema") == nil end
  -- the schema of src for an operator that keeps it: the schema itself, or a resolver reading src's
  function P.schemaof(src) if P.pending(src) then return function() return src.schema end end return src.schema end
  -- P.defer(build, ups): a pending stream over build() -> the real stream, called once when this one is first read or
  -- asked its schema (an operator that needs the columns of a pending input). Closing it before then calls nothing
  function P.defer(build, ups)
    local real
    local d
    d = P.new(function()
      real = build()
      d.closer.ups[#d.closer.ups + 1] = real.closer
      return real.schema end,
      function(w) if real == nil then local _ = d.schema end return real.nx(w) end, nil, ups)
    return d
  end
  -- a stream that is closed or has ended lets go of its source (P.of's Table, a reader's buffers): s.src = nil
  function STREAM.close(s) s.done = true s.rest = nil s.src = nil return s.closer:close() end
  STREAM.__gc = function(s) s.closer:close() end
  local function pull(s, want)
    local c = s.src(want)
    while c ~= nil and c.n == 0 do c = s.src(want) end
    return c
  end
  -- rows held back: s.rest, a chunk whose rows from s.roff + 1 on are still to give (no copy until they are given)
  function STREAM.next(s, want)
    local re = rawget(s, "rerr") if re ~= nil then error(re, 0) end
    if s.done then return nil end
    want = want or P.WANT
    if want < 1 then want = 1 end
    local c, off = s.rest, s.roff or 0
    if c then s.rest = nil s.roff = nil
    else
      local ok, r = pcall(pull, s, want)
      if not ok then s.done = true s.src = nil s.closer:close() error(r, 0) end
      c, off = r, 0
      if c == nil then s.done = true s.src = nil s.closer:close() return nil end
    end
    local left = c.n - off
    if left > want then s.rest = c s.roff = off + want return S.slice(c, off + 1, want) end
    if off > 0 then return S.slice(c, off + 1, left) end
    return c
  end
  -- give rows k.. of chunk c (one this stream gave) back: the next nx starts with them
  function P.unread(s, c, k) if k <= c.n then s.rest = c s.roff = k - 1 end end

  -- P.openfd(open, ...): open(...) -> a descriptor, or nil, message, errno. Out of descriptors (EMFILE, ENFILE), the
  -- streams the script dropped may still hold some: a full collection closes them (their __gc), then one retry.
  -- Every source that opens a descriptor for a stream opens it through this (T2's sources too)
  local EMFILE, ENFILE = 24, 23
  function P.openfd(open, ...)
    local fd, m, e = open(...)
    if fd == nil and (e == EMFILE or e == ENFILE) then collectgarbage() collectgarbage() fd, m, e = open(...) end
    return fd, m, e
  end
  -- a stream over a Table (nothing to close)
  function P.of(t)
    local k, chunks = 0, t.chunks
    return P.new(t.schema, function() k = k + 1 return chunks[k] end)
  end
  -- a stream of rows made one at a time: nextrow() -> a positional row or nil. Pulls want rows, no more
  function P.generate(schema, nextrow, cl)
    local over = false
    return P.new(schema, function(want)
      if over then return nil end
      local rows, n = {}, 0
      while n < want do local r = nextrow() if r == nil then over = true break end n = n + 1 rows[n] = r end
      if n == 0 then return nil end
      return S.mkchunk(schema, rows, n)
    end, cl)
  end
  -- every row: for c, i in P.rows(s) do ... end (closes s at the end or on an error of the loop body's pull)
  function P.rows(s, want)
    local c, i = nil, 0
    return function()
      i = i + 1
      if c == nil or i > c.n then c = s.nx(want or P.WANT) i = 1 if c == nil then return nil end end
      return c, i
    end
  end
  -- narrow an any column whose cells (nulls and missing aside) are all of one plain type; more (optional): {tag ->
  -- type} for boxed cells too (dsh: date -> datetime, bin -> bytes, fs -> filesize, dur -> duration; a bytes,
  -- filesize or duration column holds the payload, not the box, so its rows are new). A chunk a Table holds is never
  -- written to: S.reschema gives a new one over its rows (spec/05)
  local KIND = {integer = "int", float = "float"}
  local UNBOX = {bytes = "s", filesize = "n", duration = "n"}
  local function narrow(schema, chunks, more)
    local ch, any = {}, false
    for j = 1, schema.n do
      if schema.types[j] == "any" then
        local ty
        for _, c in ipairs(chunks) do
          for i = 1, c.n do
            local v = c[i][j]
            if v ~= nil and v ~= S.MISSING then
              local t = type(v)
              local k = t == "number" and KIND[math.type(v)] or t == "boolean" and "bool" or t == "string" and "string" or (more and t == "table"
                  and more[v.t]) or false
              if not k or (ty and ty ~= k) then ty = false break end ty = k
            end
          end
          if ty == false then break end
        end
        if ty then ch[j] = ty any = true end
      end
    end
    if not any then return chunks, schema end
    local s2 = S.retype(schema, ch)
    local bin = {} for j, ty in pairs(ch) do if UNBOX[ty] then bin[#bin + 1] = j end end
    local out = {}
    for k, c in ipairs(chunks) do
      if #bin == 0 then out[k] = S.reschema(c, s2)
      else
        local rows = {}
        for i = 1, c.n do
          local r = S.row(c, i)
          for _, j in ipairs(bin) do
            local v = r[j]
            if type(v) == "table" then
              r[j] = v[UNBOX[ch[j]]]
            end
          end rows[i] = r
        end
        out[k] = S.mkchunk(s2, rows, c.n)
      end
    end
    return out, s2
  end
  -- read a stream into a Table (closing it); small chunks are packed again up to the caps. narrow: see above
  function P.collect(s, narrowit, more)
    if S.istable(s) then return s end
    local b, out = S.builder(s.schema), {}
    local ok, e = pcall(function()
      while true do
        local c = s.nx(S.ROWS)
        if c == nil then break end
        -- a chunk at least half full is taken as it is (a view keeps its pins); smaller ones are packed again. Rows of
        -- a chunk that is charged (a Table's, or a view of one) are shared: the new chunk pins it
        if c.n >= S.ROWS // 2 or c.b >= S.BYTES // 2 then
          local f = b:finish() if f then out[#out + 1] = f end
          out[#out + 1] = c
        else
          local par = S.charged(c) and c or nil
          for i = 1, c.n do local f = b:add(c[i], par) if f then out[#out + 1] = f end end
        end
      end
      local f = b:finish() if f then out[#out + 1] = f end
    end)
    local ce = s.cl()
    if not ok then error(e, 0) end
    if ce ~= nil then error(ce, 0) end
    local schema = s.schema
    if narrowit then out, schema = narrow(schema, out, more) end
    return S.table(schema, out)
  end

  -- canonical records <-> tables ----------------------------------------------------------------------------------
  local function isrec(v) return type(v) == "table" and v.t == "rec" end
  P.isrec = isrec
  function P.rec(keys, vals) return {t = "rec", k = keys or {}, v = vals or {}} end
  -- a Table from a list of records (canonical {t = "list", n, ...} or a plain array): the schema is the union of the
  -- keys in order of first appearance; an absent cell is missing; types: {name -> type} (default any, narrowed)
  function P.fromrecords(list, types, more)
    local n = list.n or #list
    local cols, idx = {}, {}
    for i = 1, n do
      local r = list[i]
      if not isrec(r) then S.fail("notrec", "row " .. (i - 1) .. " is not a record") end
      for _, k in ipairs(r.k) do
        if not idx[k] then
          cols[#cols + 1] = k idx[k] = #cols
          if #cols > S.COLS then
            S.fail("cols", "a table has at most " .. S.COLS .. " columns")
          end
        end
      end
    end
    local ty = {} for j, c in ipairs(cols) do ty[j] = types and types[c] or "any" end
    local schema = S.schema(cols, ty)
    local b, out, M = S.builder(schema, types ~= nil), {}, S.MISSING
    for i = 1, n do
      local r, row = list[i], {}
      for j = 1, #cols do row[j] = M end
      for _, k in ipairs(r.k) do row[idx[k]] = r.v[k] end
      local f = b:add(row) if f then out[#out + 1] = f end
    end
    local f = b:finish() if f then out[#out + 1] = f end
    local schema2 = schema
    if not types then out, schema2 = narrow(schema, out, more) end
    return S.table(schema2, out)
  end
  -- one row as a record: a missing cell is no key
  function P.record(c, i)
    local s, row = c.s, c[i]
    local k, v, M = {}, {}, S.MISSING
    for j = 1, s.n do local x = row[j] if x ~= M then k[#k + 1] = s.cols[j] v[s.cols[j]] = x end end
    return {t = "rec", k = k, v = v}
  end
  -- a Table or a stream as a canonical list of records
  function P.torecords(t)
    local s = S.istable(t) and P.of(t) or t
    local o, n = {t = "list"}, 0
    for c, i in P.rows(s) do n = n + 1 o[n] = P.record(c, i) end
    o.n = n
    return o
  end
  return P
end
