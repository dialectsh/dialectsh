-- SPDX-License-Identifier: MIT
-- tablefmt.lua: bordered rendering of table values as nu 0.117's table command prints them (the "rounded" style).
-- MIT. Pure. Loaded through tstore.all(need). Reshaped from the prototype's lib/pure/tablefmt.lua.
-- F.box(head, rows, opts) -> text without a final newline: head: column titles (centred; {text, true}: right-aligned)
--   or nil (no title row); rows: arrays of {text, right-aligned?}. A cell with newlines takes several lines.
-- F.render(x, opts) -> text, info: a Table, a stream, a record or a list (canonical values). Pages: opts.from (0-based
--   first row, default 0) and opts.rows (default F.PAGE); info = {from, shown, more} says what was shown and whether
--   rows follow (a stream is read only as far as the page needs, and is not closed: the caller pages on or closes it).
-- opts.index = false: no index column. opts.label: use this column number as row labels when indexing.
-- Caps: opts.cellmax (display columns of a cell, default F.CELLMAX; longer text ends in "…"), opts.width (the
--   terminal; a wider table drops its last columns and adds a "…" column), F.MAXROWS rows a page. opts.wrap: nu's
--   table command's layout to that width (cells wrapped, a "..." column for dropped columns; see F.box).
-- Text of cells: F.cell(v, ty) -> text, right-aligned?
return function(T)
  local S = T.store
  local F = {}
  local concat, rep, type, mtype, tostring, floor = table.concat, string.rep, type, math.type, tostring, math.floor
  F.PAGE, F.CELLMAX, F.MAXROWS = 1000, 1000, 100000
  local WT
  function F.setwidths(t) WT = t end
  local function wtable()
    if WT == nil then
      local ok, w = pcall(T.need, "width")
      WT = ok and type(w) == "table" and (w.ranges or w.RANGES or w) or false
      if WT and type(WT[1]) ~= "table" then WT = false end
    end
    return WT
  end
  local function cpw(c)
    if c < 0x300 then return 1 end
    local t = wtable()
    if not t then
      if c >= 0x1100 and (c <= 0x115F or (c >= 0x2E80 and c <= 0xA4CF) or (c >= 0xAC00 and c <= 0xD7A3) or (c >= 0xF900 and c <= 0xFAFF) or (c >= 0xFF00
          and c <= 0xFF60) or (c >= 0xFFE0 and c <= 0xFFE6) or (c >= 0x1F300 and c <= 0x1FAFF) or (c >= 0x20000 and c <= 0x3FFFD) or c == 0x274E) then
        return 2
      end
      return 1
    end
    local lo, hi = 1, #t
    while lo <= hi do
      local m = (lo + hi) // 2 local r = t[m]
      if c < r[1] then hi = m - 1 elseif c > r[2] then lo = m + 1 else return r[3] end
    end
    return 1
  end
  local function width(s)
    if not s:find("[\128-\255]") then return #s end
    if not utf8.len(s) then return #s end
    local n = 0
    for _, c in utf8.codes(s) do local w = cpw(c) if w > 0 then n = n + w end end
    return n
  end
  F.width = width
  -- s cut to at most w display columns, "…" at the end when cut
  local function cut(s, w)
    if width(s) <= w then return s end
    local o, n = {}, 0
    if not utf8.len(s) then return s:sub(1, w - 1) .. "…" end
    for _, c in utf8.codes(s) do local cw = cpw(c) if n + cw > w - 1 then break end n = n + cw o[#o + 1] = utf8.char(c) end
    return concat(o) .. "…"
  end
  F.cut = cut

  -- cell text ---------------------------------------------------------------------------------------------------
  -- filesize: decimal units, one decimal truncated (1.5 kB), bytes plain (500 B)
  local UNITS = {"kB", "MB", "GB", "TB", "PB", "EB"}
  local function fsize(n)
    local a = n < 0 and -n or n
    if a < 1000 then return tostring(n) .. " B" end
    local u, d = 0, 1
    while u < #UNITS and a >= d * 1000 do u = u + 1 d = d * 1000 end
    local tenths = (a * 10) // d
    return (n < 0 and "-" or "") .. (tenths // 10) .. "." .. (tenths % 10) .. " " .. UNITS[u]
  end
  F.fsize = fsize
  local DUR = {{"wk", 604800 * 10 ^ 9 // 1}, {"day", 86400 * 10 ^ 9 // 1}, {"hr", 3600 * 10 ^ 9 // 1}, {"min", 60 * 10 ^ 9 // 1}, {"sec", 10 ^ 9 // 1},
      {"ms", 10 ^ 6 // 1}, {"µs", 1000}, {"ns", 1}}
  for _, u in ipairs(DUR) do u[2] = math.tointeger(u[2]) end
  local function dur(n)
    if n == 0 then return "0sec" end
    local neg = n < 0 local a = neg and -n or n
    local o = {}
    for _, u in ipairs(DUR) do local k = a // u[2] if k > 0 then o[#o + 1] = k .. u[1] a = a - k * u[2] end end
    return (neg and "-" or "") .. concat(o, " ")
  end
  F.dur = dur
  -- a date as nu shows it: how long ago (now, ns: the time in seconds since the epoch and nanoseconds), to the nearest
  -- second, a half one away from 0. nu counts nanoseconds in 64 bits: past 292 years it drops the rest of a second
  local function ago(d, now, ns)
    local s, n = now - d.s, (ns or 0) - (d.ns or 0)
    local future = s < 0 or s == 0 and n < 0
    if future then s, n = -s, -n end
    if n < 0 then s, n = s - 1, n + 1000000000 end
    if n >= 500000000 and s < 9223372036 then s = s + 1 end
    -- chrono-humanize's steps, as nu 0.117 shows them (checked on /opt/bin/nu)
    local M, H, D = 60, 3600, 86400
    local function many(n, u) return math.max(n, 2) .. " " .. u .. "s" end
    local t
    if s > 547 * D then t = many(s // (365 * D), "year")
    elseif s > 345 * D then t = "a year"
    elseif s > 45 * D then t = many(s // (30 * D), "month")
    elseif s > 29 * D then t = "a month"
    elseif s > 10 * D + 12 * H then t = many(s // (7 * D), "week")
    elseif s > 6 * D + 12 * H then t = "a week"
    elseif s > 36 * H then t = many(s // D, "day")
    elseif s > 22 * H then t = "a day"
    elseif s > 90 * M then t = many(s // H, "hour")
    elseif s > 45 * M then t = "an hour"
    elseif s > 90 then t = many(s // M, "minute")
    elseif s > 45 then t = "a minute"
    elseif s > 10 then t = s .. " seconds"
    else return "now" end
    return future and "in " .. t or t .. " ago"
  end
  F.ago = ago
  local function plural(n, a, b) return n .. " " .. (n == 1 and a or b) end
  local function sametable(v)
    if v.n == 0 then return false end
    local k1 = type(v[1]) == "table" and v[1].t == "rec" and v[1].k
    if not k1 then return false end
    for i = 2, v.n do
      local r = v[i]
      if type(r) ~= "table" or r.t ~= "rec" or #r.k ~= #k1 then
        return false
      end
      for q = 1, #k1 do
        if r.k[q] ~= k1[q] then
          return false
        end
      end
    end
    return true
  end
  -- F.cell(v, ty, opts) -> text, right-aligned
  function F.cell(v, ty, opts)
    local t = type(v)
    if v == nil then return "", false end
    if v == S.MISSING then return "❎", false end
    if t == "string" then
      if ty == "bytes" then v = {t = "bin", s = v} else return v, false end
    elseif t == "boolean" then return tostring(v), false
    elseif t == "number" then
      if ty == "filesize" then return fsize(v), true elseif ty == "duration" then return dur(v), true end
      if mtype(v) == "float" then
        if v ~= v then return "NaN", true elseif v == math.huge then return "inf", true elseif v == -math.huge then return "-inf", true end
        return string.format("%.2f", v), true
      end
      return tostring(v), true
    end
    local k = v.t
    if k == "fs" then return fsize(v.n), true elseif k == "dur" then return dur(v.n), true end
    if k == "date" then
      if opts and opts.now then return ago(v, opts.now, opts.nowns), false end
      local sec, _, us = S.hostwall()
      return ago(v, sec, us * 1000), false
    end
    if k == "bin" then local o = {} for i = 1, #v.s do o[i] = tostring(v.s:byte(i)) end return "[" .. concat(o, ", ") .. "]", false end
    if opts and opts.expand and (k == "rec" or k == "list") and (k == "rec" and #v.k or v.n) > 0 then
      return (F.render(v, {expand = true, now = opts.now, nowns = opts.nowns, rows = F.MAXROWS})), false
    end
    if k == "rec" then return "{record " .. plural(#v.k, "field", "fields") .. "}", false end
    if k == "list" then
      if sametable(v) then return "[table " .. plural(v.n, "row", "rows") .. "]", false end
      return "[list " .. plural(v.n, "item", "items") .. "]", false
    end
    return tostring(v), false
  end

  -- F.wrap(s, w) -> lines of at most w display columns, as nu wraps a cell: spaces fill the line one at a time, a word
  -- that does not fit starts the next line, a word longer than a line is cut where the line ends
  function F.wrap(s, w)
    local out, cur, cw = {}, {}, 0
    local function flush() out[#out + 1] = concat(cur) cur = {} cw = 0 end
    local i = 1
    while i <= #s do
      local sp = s:match("^ +", i)
      if sp then
        for _ = 1, #sp do if cw + 1 > w then flush() end cur[#cur + 1] = " " cw = cw + 1 end
        i = i + #sp
      else
        local wd = s:match("^[^ ]+", i)
        i = i + #wd
        local tw = width(wd)
        if cw + tw <= w then cur[#cur + 1] = wd cw = cw + tw
        elseif tw <= w then flush() cur[#cur + 1] = wd cw = tw
        elseif not utf8.len(wd) then
          for q = 1, #wd do if cw + 1 > w then flush() end cur[#cur + 1] = wd:sub(q, q) cw = cw + 1 end
        else
          for _, c in utf8.codes(wd) do local n = cpw(c) if n < 0 then n = 0 end if cw + n > w then flush() end cur[#cur + 1] = utf8.char(c) cw = cw + n end
        end
      end
    end
    if #cur > 0 or #out == 0 then flush() end
    return out
  end

  -- the box -------------------------------------------------------------------------------------------------------
  local function lines(s)
    if not s:find("\n", 1, true) then
      return {s}
    end
    local o = {}
    for l in (s .. "\n"):gmatch("(.-)\r?\n") do
      o[#o + 1] = l
    end
    return o
  end
  function F.box(head, rows, opts)
    opts = opts or {}
    local cmax = opts.cellmax or F.CELLMAX
    local nc = head and #head or 0
    for _, r in ipairs(rows) do if #r > nc then nc = #r end end
    local w, ht, hr = {}, {}, {}
    for j = 1, nc do local h = head and head[j] if type(h) == "table" then ht[j], hr[j] = h[1], h[2] else ht[j] = h or "" end ht[j] = cut(ht[j], cmax) end
    for j = 1, nc do w[j] = width(ht[j]) end
    -- cells as lines, cut to the cap
    local cl = {}
    for i, r in ipairs(rows) do
      local x = {} cl[i] = x
      for j = 1, nc do
        local c = r[j] local ls = lines(c and c[1] or "")
        for q, l in ipairs(ls) do ls[q] = cut(l, cmax) local n = width(ls[q]) if n > w[j] then w[j] = n end end
        x[j] = ls
      end
    end
    -- the terminal: columns dropped from the right while the table is wider, then a "…" column
    if opts.width then
      local function total(k, more) local n = 1 for j = 1, k do n = n + w[j] + 3 end if more then n = n + 4 end return n end
      local k = nc
      while k > 1 and total(k, k < nc) > opts.width do k = k - 1 end
      if k < nc then
        nc = k + 1 w[nc] = 1 ht[nc] = "…" hr[nc] = false
        for _, x in ipairs(cl) do x[nc] = {"…"} end
      end
    end
    -- nu's layout past the terminal (opts.wrap columns): columns at min(natural, 10) that do not fit are dropped and a
    -- "..." column added; then the widest column (the rightmost of equals) narrows one column at a time and its cells
    -- wrap, words kept whole. A record's key column keeps its width
    local hl = {}
    for j = 1, nc do hl[j] = {ht[j]} end
    if opts.wrap and nc > 0 then
      local W = opts.wrap
      local function total() local n = 1 for j = 1, nc do n = n + w[j] + 3 end return n end
      if total() > W then
        local nat = {} for j = 1, nc do nat[j] = w[j] end
        if opts.kv then
          if nc ~= 2 or W - w[1] - 7 < math.min(w[2], 10) then
            error({tstore = "wrap", msg = "unsupported: a record wider than " .. W
                .. " columns whose keys take most of the width (nu's layout of it is not matched)"}, 0)
          end
          w[2] = W - w[1] - 7
        else
          local function fits(k, trail) local n = 1 for j = 1, k do n = n + math.min(w[j], 10) + 3 end if trail then n = n + 6 end return n <= W end
          local last = nc
          if not fits(nc, false) then
            local k = nc - 1
            while k > 1 and not fits(k, true) do k = k - 1 end
            nc = k + 1 w[nc] = 3 ht[nc] = "..." hr[nc] = false hl[nc] = {"..."}
            for _, x in ipairs(cl) do x[nc] = {"..."} end
            last = k nat[nc] = 3
          end
          while total() > W do
            local m = 1 for j = 2, last do if w[j] >= w[m] then m = j end end
            if w[m] <= 1 then break end
            w[m] = w[m] - 1
          end
        end
        for j = 1, nc do
          if w[j] < nat[j] then
            local function wrapcell(ls, what)
              if #ls > 1 then
                for _, l in ipairs(ls) do
                  if width(l) > w[j] then
                    error({tstore = "wrap", msg = "unsupported: wrapping a multi-line " .. what .. " to fit " .. W
                        .. " columns (nu's wrapping of embedded newlines is not matched)"}, 0)
                  end
                end
                return ls
              end
              return F.wrap(ls[1], w[j])
            end
            hl[j] = wrapcell({ht[j]}, "column title")
            for _, x in ipairs(cl) do x[j] = wrapcell(x[j], "cell") end
          end
        end
      end
    end
    local function rule(l, m, r)
      local o = {} for j = 1, nc do o[j] = rep("─", w[j] + 2) end
      return l .. concat(o, m) .. r
    end
    local out = {rule("╭", "┬", "╮")}
    if head then
      local h = 1 for j = 1, nc do if #hl[j] > h then h = #hl[j] end end
      for q = 1, h do
        local o = {}
        for j = 1, nc do
          local bw = 0 for _, l in ipairs(hl[j]) do if width(l) > bw then bw = width(l) end end
          local t = hl[j][q] or "" local pad = w[j] - bw local l = hr[j] and pad or pad // 2
          o[j] = " " .. rep(" ", l) .. t .. rep(" ", w[j] - l - width(t)) .. " "
        end
        out[#out + 1] = "│" .. concat(o, "│") .. "│"
      end
      out[#out + 1] = rule("├", "┼", "┤")
    end
    for i, r in ipairs(rows) do
      local x = cl[i]
      local h = 1 for j = 1, nc do if #x[j] > h then h = #x[j] end end
      for q = 1, h do
        local o = {}
        for j = 1, nc do
          local c = r[j] local t = x[j][q] or "" local pad = w[j] - width(t)
          if c and c[2] then o[j] = " " .. rep(" ", pad) .. t .. " " else o[j] = " " .. t .. rep(" ", pad) .. " " end
        end
        out[#out + 1] = "│" .. concat(o, "│") .. "│"
      end
    end
    out[#out + 1] = rule("╰", "┴", "╯")
    return concat(out, "\n")
  end

  -- rendering values --------------------------------------------------------------------------------------------
  local P = T.stream
  local function empty() return F.box(nil, {{{"empty list"}}}) end
  function F.render(x, opts)
    opts = opts or {}
    local from, nrows = opts.from or 0, math.min(opts.rows or F.PAGE, F.MAXROWS)
    if type(x) == "table" and x.t == "rec" then
      local rows = {}
      for i, k in ipairs(x.k) do
        local t = F.cell(x.v[k], nil, opts) rows[i] = {{(opts.expand and type(x.v[k]) == "table" and t:find("^╭") and "\n" or "") .. k}, {t, false}}
      end
      return F.box(nil, rows, {cellmax = opts.cellmax, width = opts.width, wrap = opts.wrap, kv = true}), {from = 0, shown = #rows, more = false}
    end
    if type(x) == "table" and x.t == "list" then
      if x.n == 0 then return empty(), {from = 0, shown = 0, more = false} end
      if x.n > 0 and P.isrec(x[1]) then
        local stop = math.min(x.n, from + nrows)
        local page = {t = "list", n = 0}
        for i = from + 1, stop do page.n = page.n + 1 page[page.n] = x[i] end
        local tb = P.fromrecords(page)
        local s, info = F.render(tb, {from = 0, rows = nrows, now = opts.now, nowns = opts.nowns, width = opts.width, wrap = opts.wrap, cellmax = opts.cellmax,
            index = opts.index, base = from, expand = opts.expand})
        info.from, info.more = from, stop < x.n
        return s, info
      end
      local rows = {}
      local stop = math.min(x.n, from + nrows)
      for i = from + 1, stop do local t, r = F.cell(x[i], nil, opts) rows[#rows + 1] = {{tostring(i - 1), true}, {t, r}} end
      return F.box(nil, rows, opts), {from = from, shown = #rows, more = stop < x.n}
    end
    local s, rowsof, more
    local base = opts.base or from
    if S.istable(x) then
      s = x.schema
      local rows = {}
      for i = from + 1, math.min(x.n, from + nrows) do local c, k = S.locate(x, i) rows[#rows + 1] = {c, k} end
      rowsof, more = rows, from + nrows < x.n
    elseif P.isstream(x) then
      s = x.schema
      local rows, skip = {}, from
      while #rows < nrows do
        local c = x.nx(skip > 0 and math.min(skip, P.WANT) or math.min(nrows - #rows + 1, P.WANT))
        if c == nil then break end
        for k = 1, c.n do if skip > 0 then skip = skip - 1 elseif #rows < nrows then rows[#rows + 1] = {c, k} else P.unread(x, c, k) break end end
      end
      rowsof = rows
      if not x.rest and not x.done then local c = x.nx(1) if c then P.unread(x, c, 1) end end
      more = x.rest ~= nil
    else
      return tostring(x), {from = 0, shown = 0, more = false}
    end
    if #rowsof == 0 then return empty(), {from = from, shown = 0, more = false} end
    local label = opts.index ~= false and opts.label
    local head = {}
    if opts.index ~= false then head[1] = {"#", true} end
    for j = 1, s.n do if j ~= label then head[#head + 1] = s.cols[j] end end
    local rows = {}
    for q, rc in ipairs(rowsof) do
      local c, k = rc[1], rc[2]
      local r = {}
      local row = c[k]
      if label then r[1] = {F.cell(row[label], s.types[label], opts), true}
      elseif opts.index ~= false then r[1] = {tostring(base + q - 1), true} end
      for j = 1, s.n do
        if j ~= label then local t, ra = F.cell(row[j], s.types[j], opts) r[#r + 1] = {t, ra} end
      end
      rows[q] = r
    end
    return F.box(head, rows, opts), {from = from, shown = #rows, more = more}
  end
  return F
end
