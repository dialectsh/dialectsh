-- SPDX-License-Identifier: MIT
-- tcodec.lua: streaming CSV, TSV and JSON Lines readers and writers over the table store (design v2 §5, §10; v3
-- notes §5). MIT. Pure: no I/O. Loaded through tstore.all(need).
-- A reader takes a block source rd() -> the next block of bytes or nil at the end (a file read in blocks, a text
-- as one block, a Sequence of lines through C.lines), and cl() to close it; it gives a stream that parses only as
-- many rows as a pull wants (and the rest of the block it holds).
--   CSV, TSV (RFC 4180 quoting both, as nu's from csv/tsv): the header gives the schema (with opts.columns it is
--     checked against them), or opts.columns with header = false; a row with
--     another field count is an error naming its line. Empty lines are skipped. Cells are text unless opts.types
--     ({name -> type} or a positional list: int float bool string; an empty field is null) says otherwise, or
--     opts.infer (nu's from csv: a field that reads as an int or a float is one; the column is any).
--   JSON Lines (D12): the schema is opts.columns, else the keys of the first row; a later row with another key is an
--     error naming columns =; a key absent from a row is missing. Every line is one JSON object; empty lines skipped.
-- Caps: a line (a record, with its quoted newlines) is at most S.MAXSTR bytes; at most S.COLS columns (schema).
-- Writers: C.write(kind, x, out, opts) writes a Table or a stream through out(text) a chunk at a time;
-- C.text(kind, x, opts, max) -> the whole text, at most max bytes (default S.MAXSTR). kind: csv, tsv, jsonl.
return function(T)
  local S, P = T.store, T.stream
  local C = {}
  local find, sub, byte, concat, type, mtype, tostring = string.find, string.sub, string.byte, table.concat, type, math.type, tostring
  local fail = S.fail
  C.BLOCK = 65536

  -- C.append(buf, rd, long) -> buf with the next blocks of rd appended, and true at the end of the input. Blocks with no
  -- line end cannot end the line or record in buf, so they are gathered and joined once, and past S.MAXSTR bytes
  -- long() fails before the join: a long line no longer grows buf a block at a time (a copy of buf per block, all
  -- garbage until the collector runs), which kept two or three times the cap alive
  -- (One block is joined with .., which makes the result at its size; table.concat's buffer can grow to twice it.)
  function C.append(buf, rd, long)
    if #buf > S.MAXSTR then long() end
    local b = rd()
    if b == nil then return buf, true end
    if find(b, "\n", 1, true) then return buf .. b, false end
    local parts, n, size = {buf, b}, 2, #buf + #b
    while true do
      b = rd()
      if b == nil then return concat(parts, "", 1, n), true end
      if size > S.MAXSTR then long() end
      size = size + #b
      n = n + 1 parts[n] = b
      if find(b, "\n", 1, true) then return concat(parts, "", 1, n), false end
    end
  end

  -- block sources ------------------------------------------------------------------------------------------------
  function C.ofstring(s) local done = false return function() if done then return nil end done = true return s end end
  -- lines from an iterator (a Sequence of lines): each gets its newline back; many lines go in one block
  function C.lines(nextline)
    return function()
      local o, n, b = {}, 0, 0
      while b < C.BLOCK do local l = nextline() if l == nil then break end n = n + 1 o[n] = l .. "\n" b = b + #l + 1 end
      if n == 0 then return nil end
      return concat(o)
    end
  end

  -- typed cells from text ------------------------------------------------------------------------------------------
  local function toint(s) if find(s, "^[-+]?%d+$") then local n = tonumber(s) if math.type(n) == "integer" then return n end end return nil end
  local function tofloat(s)
    -- (split at the digits and dots, each part matched alone: linear in the length)
    local m, ex = s:match("^([-+]?[%d.]*)(.*)$")
    if find(m, "%d") and not find(m, "%..*%.") and ((ex == "" and find(m, ".", 1, true)) or find(ex, "^[eE][-+]?%d+$")) then return tonumber(s) + 0.0 end
    return nil
  end
  -- the words a float column also takes
  local WORDS = {nan = 0.0 / 0.0, inf = math.huge, infinity = math.huge, ["-inf"] = -math.huge, ["-infinity"] = -math.huge}
  C.toint, C.tofloat = toint, tofloat
  local CONV = {
    string = function(s) return s end,
    int = function(s) return toint(s) end,
    float = function(s) local f = tofloat(s) if f == nil then local i = toint(s) if i then return i + 0.0 end f = WORDS[s:lower()] end return f end,
    bool = function(s) local l = s:lower() if l == "true" then return true elseif l == "false" then return false end return nil end,
  }
  -- nu's inference: int, then float, else the text
  -- nu (Rust f64): an int past i64, nan, inf and infinity (any case, signed) are floats too
  local function infer(s)
    local i = toint(s) if i then return i end local f = tofloat(s) if f then return f end
    if find(s, "^[-+]?%d+$") then return tonumber(s) + 0.0 end
    local l = s:lower() if byte(l) == 43 then l = sub(l, 2) end
    f = WORDS[l] if f then return f end if l == "-nan" then return 0.0 / 0.0 end
    return s
  end
  C.infer = infer

  -- the CSV record parser ------------------------------------------------------------------------------------------
  -- parser(rd, sep, openq) -> record() -> fields (an array), or nil at the end; line() -> the line the last record began on.
  -- A quoted field the input ends inside is an error; with openq it runs to the end (nu's reader)
  local function parser(rd, sep, openq)
    -- base: the bytes dropped from the front of buf, so base + p is a position in the whole input
    local buf, p, eof, line, at, base = "", 1, false, 0, 0, 0
    local sepb = byte(sep)
    -- a leading UTF-8 BOM (Excel's) is no part of the first column's name, as in nu's from csv and dsh's parseCsv
    local rd0, bom = rd, true
    rd = function() local b = rd0() if bom and b then bom = false if sub(b, 1, 3) == "\239\187\191" then b = sub(b, 4) end end return b end
    local stop = "[" .. (sep:match("%W") and "%" .. sep or sep) .. "\n]"
    local function long() fail("linesize", "line " .. (line + 1) .. " is longer than " .. S.MAXSTR .. " bytes") end
    local function more()
      if eof then return false end
      if p > 1 then base = base + p - 1 buf = sub(buf, p) p = 1 end
      buf, eof = C.append(buf, rd, long)
      return true
    end
    -- an unquoted field: dsh's readers (spec/10, as parseCsv) refuse a quote in it and a CR not followed by LF; nu's
    -- reader (openq) takes them as text. nl: the quoted line ends before it in the record
    local function plain(s, nl)
      if openq or not find(s, '[\r"]') then return s end
      if find(s, "\r", 1, true) then fail("csvcr", "line " .. (line + 1 + nl) .. ": a CR that is not followed by LF") end
      fail("csvquote", "line " .. (line + 1 + nl) .. ": a quote inside an unquoted field (" .. s .. "); quote the field and double the quote: \"5\"\" disk\"")
    end
    -- the general parse at p: fields and the position after the record, or nil when the buffer ends inside it
    local function slow()
      local f, n, q = {}, 0, p
      local nl = 0
      while true do
        local c = byte(buf, q)
        if c == 34 then
          local parts, r = {}, q + 1
          while true do
            local z = find(buf, '"', r, true)
            if not z then
              if not (eof and openq) then return nil end
              local seg = sub(buf, r)
              for _ in seg:gmatch("\n") do nl = nl + 1 end
              parts[#parts + 1] = seg
              n = n + 1 f[n] = concat(parts) return f, #buf + 1, nl
            end
            local seg = sub(buf, r, z - 1)
            for _ in seg:gmatch("\n") do nl = nl + 1 end
            parts[#parts + 1] = seg
            local d = byte(buf, z + 1)
            if d == 34 then parts[#parts + 1] = '"' r = z + 2
            elseif d == nil and not eof then return nil
            else q = z + 1 break end
          end
          n = n + 1 f[n] = concat(parts)
          local d = byte(buf, q)
          if d == sepb then q = q + 1
          elseif d == 10 then return f, q + 1, nl
          elseif d == 13 then
            local e = byte(buf, q + 1)
            if e == nil and not eof then return nil end
            if e == 10 then return f, q + 2, nl elseif e == nil then return f, q + 1, nl end
            fail("csvquote", "line " .. (line + 1) .. ": text after the closing quote of a field")
          elseif d == nil then return f, q, nl
          else fail("csvquote", "line " .. (line + 1) .. ": text after the closing quote of a field") end
        else
          local z = find(buf, stop, q)
          if not z then
            if not eof then return nil end
            local s = sub(buf, q) if byte(s, -1) == 13 then s = sub(s, 1, -2) end
            n = n + 1 f[n] = plain(s, nl) return f, #buf + 1, nl
          end
          local s = sub(buf, q, z - 1)
          if byte(buf, z) == 10 then
            if byte(s, -1) == 13 then s = sub(s, 1, -2) end
            n = n + 1 f[n] = plain(s, nl) return f, z + 1, nl
          end
          n = n + 1 f[n] = plain(s, nl) q = z + 1
          if q > #buf and eof then n = n + 1 f[n] = "" return f, q, nl end
          if q > #buf then return nil end
        end
      end
    end
    -- the fast path, once the field count w is known (w <= 30): one anchored match takes a whole unquoted line
    local FAST, FW
    local function setwidth(w)
      if w < 1 or w > 30 then return end
      local f = "([^" .. (sep:match("%W") and "%" .. sep or sep) .. (openq and '\n"]*)' or '\r\n"]*)')
      local q = {} for j = 1, w do q[j] = f end
      FAST = "^" .. table.concat(q, sep:match("%W") and "%" .. sep or sep) .. (openq and "\n()" or "\r?\n()") FW = w
    end
    local move = table.move
    -- the input ended inside a quoted field
    local function unclosed() fail("csvquote", "the quoted field that starts on line " .. (line + 1) .. " has no closing quote") end
    local function record1()
      if FAST then
        local t = {find(buf, FAST, p)}
        if t[1] then
          local w = FW
          move(t, 3, w + 2, 1)
          local np = t[w + 3] t[w + 1] = nil t[w + 2] = nil t[w + 3] = nil
          local l = t[w] if byte(l, -1) == 13 then t[w] = sub(l, 1, -2) end
          if not (w == 1 and t[1] == "") then line = line + 1 at = line p = np return t end
        end
      end
      while true do
        local e = find(buf, "\n", p, true)
        if e then
          local b0 = byte(buf, p)
          if e == p or (b0 == 13 and e == p + 1) then line = line + 1 p = e + 1
          else
            local l = sub(buf, p, e - 1)
            if not find(l, '"', 1, true) then
              if byte(l, -1) == 13 then l = sub(l, 1, -2) end
              if not openq and find(l, "\r", 1, true) then plain(l, 0) end
              local f, n, q = {}, 0, 1
              while true do
                local s = find(l, sep, q, true)
                if not s then n = n + 1 f[n] = sub(l, q) break end
                n = n + 1 f[n] = sub(l, q, s - 1) q = s + 1
              end
              line = line + 1 at = line p = e + 1
              return f
            end
            local f, np, nl = slow()
            if f then line = line + 1 at = line line = line + nl p = np return f end
            if not more() then unclosed() end
          end
        elseif eof then
          if p > #buf then return nil end
          if sub(buf, p) == "\r" then return nil end
          local f, np, nl = slow()
          if not f then unclosed() end
          line = line + 1 at = line line = line + nl p = np
          return f
        else more() end
      end
    end
    -- a record (its quoted newlines too) is at most S.MAXSTR bytes, however the input came in blocks
    local function record()
      local p0 = base + p
      local f = record1()
      if f and base + p - p0 > S.MAXSTR then fail("linesize", "line " .. at .. " is longer than " .. S.MAXSTR .. " bytes") end
      return f
    end
    return record, function() return at end, setwidth
  end
  C.parser = parser

  -- C.csv(rd, cl, opts) -> stream; opts.sep (default ","), header (default true), columns, types, infer
  function C.csv(rd, cl, opts)
    opts = opts or {}
    local sep = opts.sep or ","
    if #sep ~= 1 or sep == '"' or sep == "\n" or sep == "\r" then fail("csvsep", "the separator must be one character, not a quote or a line end") end
    local record, lineof, setwidth = parser(rd, sep, opts.openquote)
    local ok, cols = pcall(function()
      local cols = opts.columns
      local first = nil
      if opts.header ~= false then
        first = record()
        if first == nil then first = {} end
        if not cols then cols = first
        else
          -- columns = with a header: the header is checked against it (spec/05 "Ragged input")
          local same = #first == #cols
          for j = 1, #cols do if first[j] ~= cols[j] then same = false break end end
          if not same then S.fail("header", "the header is " .. table.concat(first, ", ") .. ", not the columns given (" .. table.concat(cols, ", ") .. ")") end
        end
        first = nil
      else
        if not cols then
          first = record()
          cols = {} for j = 1, first and #first or 0 do cols[j] = "column" .. (j - 1) end
        end
      end
      return {cols, first}
    end)
    if not ok then if cl then pcall(cl) end error(cols, 0) end
    local first = cols[2] cols = cols[1]
    local types, conv = {}, {}
    for j, c in ipairs(cols) do
      local t = opts.types and (opts.types[c] or opts.types[j]) or nil
      if t then
        if not CONV[t] then fail("coltype", "a CSV column can be read as int, float, bool or string, not " .. tostring(t)) end
        types[j] = t conv[j] = t ~= "string" and CONV[t] or nil
      else types[j] = opts.infer and "any" or "string" end
    end
    local schema = S.schema(cols, types)
    local w, inf = #cols, opts.infer
    setwidth(w)
    local function row(f)
      if #f ~= w then fail("fields", "line " .. lineof() .. " has " .. #f .. " fields; the header has " .. w) end
      for j = 1, w do
        local cv = conv[j]
        if cv then
          local s = f[j]
          if s == "" then f[j] = nil
        else
          local v = cv(s)
          if v == nil then
            fail("celltype", "line " .. lineof() .. ", column " .. cols[j] .. ": '" .. s .. "' is not " .. (types[j] == "int" and "an int" or "a " .. types[j]))
          end f[j] = v
        end
        elseif inf then f[j] = infer(f[j]) end
      end
      return f
    end
    return P.new(schema, function(want)
      local rows, n, by = {}, 0, 0
      if first then n = 1 rows[1] = row(first) first = nil end
      while n < want and by < S.BYTES do
        local f = record()
        if f == nil then break end
        n = n + 1 rows[n] = row(f)
      end
      if n == 0 then return nil end
      return S.mkchunk(schema, rows, n)
    end, cl)
  end
  function C.tsv(rd, cl, opts) opts = opts or {} local o = {} for k, v in pairs(opts) do o[k] = v end o.sep = "\t" return C.csv(rd, cl, o) end

  -- JSON Lines -----------------------------------------------------------------------------------------------------
  local J
  local function json() J = J or T.need("jsontext") return J end
  local MK = {
    list = function() return {t = "list", n = 0} end,
    push = function(l, v) local n = l.n + 1 l.n = n l[n] = v end,
    map = function() return {t = "rec", k = {}, v = {}} end,
    put = function(m, k, v)
      if m.v[k] == nil then
        local had = false
        for _, x in ipairs(m.k) do
          if x == k then
            had = true
            break
          end
        end
        if not had then
          m.k[#m.k + 1] = k
        end
      end m.v[k] = v
    end,
    null = nil,
    num = function(t) local i = tonumber(t) if math.type(i) == "integer" then return i end return i + 0.0 end,
    -- a row is an object (level 1), so a cell's own levels start at 2; the store's cap (S.DEPTH levels) holds as it is read
    maxdepth = S.DEPTH + 1, deepmsg = "a cell nests deeper than " .. S.DEPTH .. " levels",
  }
  C.JSONMK = MK
  function C.decode(s) return json().decode(s, MK) end
  -- C.jsonl(rd, cl, opts) -> stream; opts.columns
  function C.jsonl(rd, cl, opts)
    opts = opts or {}
    local buf, p, eof, line = "", 1, false, 0
    local function long() fail("linesize", "line " .. (line + 1) .. " is longer than " .. S.MAXSTR .. " bytes") end
    local function nextline()
      while true do
        local e = find(buf, "\n", p, true)
        if e then
          local l = sub(buf, p, e - 1) p = e + 1 line = line + 1
          if #l > S.MAXSTR then
            fail("linesize", "line " .. line .. " is longer than " .. S.MAXSTR .. " bytes")
          end
          if find(l, "%S") then
            return l
          end
        elseif eof then
          if p > #buf then return nil end
          local l = sub(buf, p) p = #buf + 1 line = line + 1
          if #l > S.MAXSTR then
            fail("linesize", "line " .. line .. " is longer than " .. S.MAXSTR .. " bytes")
          end
          if find(l, "%S") then
            return l
          end
        else
          if p > 1 then buf = sub(buf, p) p = 1 end
          buf, eof = C.append(buf, rd, long)
        end
      end
    end
    local function obj(l)
      local ok, v = pcall(C.decode, l)
      if not ok then fail("json", "line " .. line .. ": " .. (type(v) == "table" and (v.m or "?") .. " (at byte " .. tostring(v.pos) .. ")" or tostring(v))) end
      if not P.isrec(v) then fail("jsonrow", "line " .. line .. " is not a JSON object") end
      return v
    end
    local first
    local ok, e = pcall(function() local l = nextline() first = l and obj(l) end)
    if not ok then if cl then pcall(cl) end error(e, 0) end
    local cols = opts.columns or (first and first.k) or {}
    local schema = S.schema(cols)
    local idx, w, M = schema.idx, schema.n, S.MISSING
    local function row(r)
      local o = {} for j = 1, w do o[j] = M end
      for _, k in ipairs(r.k) do
        local j = idx[k]
        if not j then
          fail("jsonkey", "line " .. line .. " has the key '" .. k
              .. "', which the first row did not have; give every column with columns = (or read the whole file into a Table)")
        end
        o[j] = r.v[k]
      end
      return o
    end
    return P.new(schema, function(want)
      local rows, n, by = {}, 0, 0
      if first then n = 1 rows[1] = row(first) first = nil end
      while n < want do
        local l = nextline()
        if l == nil then break end
        n = n + 1 rows[n] = row(obj(l)) by = by + #l
        if by > S.BYTES then break end
      end
      if n == 0 then return nil end
      return S.mkchunk(schema, rows, n)
    end, cl)
  end

  -- writers --------------------------------------------------------------------------------------------------------
  local ops
  local function O() ops = ops or T.ops return ops end
  -- nu's text of a cell in CSV: floats keep their point (1.0), filesizes as nu shows them; a nested value is an error
  local function celltext(v, ty, col)
    local t = type(v)
    if t == "string" then if ty == "bytes" then fail("cellcsv", "column " .. col .. ": binary cannot be written as CSV") end return v end
    if v == nil or v == S.MISSING then return "" end
    if t == "boolean" then return tostring(v) end
    if t == "number" then if mtype(v) == "float" then return O().ftext(v) end
      if ty == "filesize" or ty == "duration" then return T.fmt.cell(v, ty) end return tostring(v) end
    local k = v.t
    if k == "date" then return O().datetext(v) end
    if k == "fs" then return T.fmt.cell(v.n, "filesize") elseif k == "dur" then return T.fmt.cell(v.n, "duration") end
    fail("cellcsv", "column " .. col .. ": a " .. (k == "rec" and "record" or k == "list" and "list" or "binary") .. " cannot be written as CSV")
  end
  C.celltext = celltext
  local function quoter(sep)
    local pat = "[" .. (sep:match("%W") and "%" .. sep or sep) .. '"\r\n]'
    return function(s) if find(s, pat) then return '"' .. s:gsub('"', '""') .. '"' end return s end
  end
  -- JSON: the kind function for canonical cells (dates as text, filesizes and durations as integers, bytes as a list)
  local function jkind(v)
    local t = type(v)
    if v == nil or v == S.MISSING then return "null" end
    if t == "boolean" then return "bool" elseif t == "number" then return "number" elseif t == "string" then return "string" end
    local k = v.t
    if k == "rec" then return "map", v.k, function(x) return v.v[x] end end
    if k == "list" then return "list", v.n, function(i) return v[i] end end
    if k == "date" then return "raw", '"' .. O().datetext(v) .. '"' end
    if k == "fs" or k == "dur" then return "raw", tostring(v.n) end
    if k == "bin" then local o = {} for i = 1, #v.s do o[i] = tostring(byte(v.s, i)) end return "raw", "[" .. concat(o, ",") .. "]" end
    return nil
  end
  C.jkind = jkind
  -- why a nested cell (a record or list) cannot be JSON text that reads back as itself, or nil: a NaN or an infinity,
  -- bytes, text that is not UTF-8 (a value or a key), nesting past S.DEPTH levels (d: the cell's own level, 0)
  local function jbad(v, d)
    local t = type(v)
    if t == "number" then
      if v ~= v then
        return "NaN"
      elseif v == math.huge then
        return "Infinity"
      elseif v == -math.huge then
        return "-Infinity"
      end
      return nil
    end
    if t == "string" then if not utf8.len(v) then return "text that is not UTF-8" end return nil end
    if t ~= "table" then return nil end
    local k = v.t
    if k == "bin" then return "bytes" end
    if k ~= "rec" and k ~= "list" then return nil end
    d = d or 0
    if d >= S.DEPTH then return "a cell nests deeper than " .. S.DEPTH .. " levels" end
    if k == "rec" then
      for _, kk in ipairs(v.k) do
        if not utf8.len(kk) then
          return "a key that is not UTF-8"
        end
        local e = jbad(v.v[kk], d + 1)
        if e then
          return e
        end
      end
    else for i = 1, v.n do local e = jbad(v[i], d + 1) if e then return e end end end
    return nil
  end
  C.jbad = jbad
  function C.write(kind, x, out, opts)
    opts = opts or {}
    local src = S.istable(x) and P.of(x) or x
    local s = src.schema
    local ok, e = pcall(function()
      if kind == "jsonl" then
        local J = json()
        for c in function() return src.nx(S.ROWS) end do
          local o = {}
          for i = 1, c.n do
            local r = c[i] local k, v = {}, {}
            for j = 1, s.n do
              local x = r[j]
              if x ~= S.MISSING then
                k[#k + 1] = s.cols[j]
                local ty = s.types[j] v[s.cols[j]] = (ty == "bytes" and type(x) == "string") and {t = "bin", s = x} or x
              end
            end
            local ok2, t = pcall(J.encode, {t = "rec", k = k, v = v}, jkind)
            if not ok2 then fail("json", type(t) == "table" and t.m or tostring(t)) end
            o[i] = t
          end
          out(concat(o, "\n") .. "\n")
        end
        return
      end
      local sep = kind == "tsv" and "\t" or (opts.sep or ",")
      local q = quoter(sep)
      if opts.header ~= false then local h = {} for j = 1, s.n do h[j] = q(s.cols[j]) end out(concat(h, sep) .. "\n") end
      -- a text column's cells need only the quoting; others their text first
      local conv, w = {}, s.n
      for j = 1, w do
        local ty, col = s.types[j], s.cols[j]
        if ty == "string" then conv[j] = function(v) if v == nil or v == S.MISSING then return "" end return q(v) end
        elseif ty == "int" then conv[j] = function(v) if mtype(v) == "integer" then return tostring(v) end return celltext(v, ty, col) end
        else conv[j] = function(v) return q(celltext(v, ty, col)) end end
      end
      for c in function() return src.nx(S.ROWS) end do
        local o = {}
        for i = 1, c.n do
          local r, f = c[i], {}
          for j = 1, w do f[j] = conv[j](r[j]) end
          if s.n == 1 and f[1] == "" then f[1] = '""' end
          o[i] = concat(f, sep)
        end
        out(concat(o, "\n") .. "\n")
      end
    end)
    local ce = src.cl()
    if not ok then error(e, 0) end
    if ce ~= nil then error(ce, 0) end
  end
  function C.text(kind, x, opts, max)
    max = max or S.MAXSTR
    local o, n = {}, 0
    C.write(kind, x, function(t)
      n = n + #t if n > max then
        fail("textsize", "the text would be longer than " .. max .. " bytes; write it to a file")
      end o[#o + 1] = t
    end, opts)
    return concat(o)
  end
  -- from text: C.fromtext(kind, s, opts) -> a Table
  function C.fromtext(kind, s, opts)
    local rd = C.ofstring(s)
    local st = kind == "jsonl" and C.jsonl(rd, nil, opts) or kind == "tsv" and C.tsv(rd, nil, opts) or C.csv(rd, nil, opts)
    return P.collect(st, opts and opts.infer)
  end
  return C
end
