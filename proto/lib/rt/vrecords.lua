-- SPDX-License-Identifier: MIT
-- rt/vrecords.lua: nu records and tables. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, mtype, concat, C, def, VT = H.rset, H.mtype, H.concat, H.C, H.def, H.VT
local isclosure, noconv, badinput, needstr, isrec, isstream = H.isclosure, H.noconv, H.badinput, H.needstr, H.isrec, H.isstream
local islist, call, val, topath, pathstr, mapover = H.islist, H.call, H.val, H.topath, H.pathstr, H.mapover
local maprows = H.maprows
local slice = R.need("vslice")
local positions, twice = slice.positions, slice.twice

-- records and tables ----------------------------------------------------------------------------------------
-- materialise input, record is a single row
local function rows(inp)
  inp = val(inp)
  if isrec(inp) then
    return inp, true
  end
  return N.collect(inp), false
end
def("get", {ins="any", pos={"cellpath"}, rest="cellpath", flags={optional={short="o"}, ["ignore-case"]={short="i"}}, out="any"}, function(S, inp, a, f)
  if #a == 0 and not f["\0spread"] then
    return inp
  end
  if #a > 1 or f["\0spread"] then
    local o = list()
    if #a == 0 then
      N.close(inp)
      return o
    end
    inp = val(inp)
    local single = {optional=f.optional, ["ignore-case"]=f["ignore-case"]}
    for j = 1, #a do
      o[j] = C.get.fn(S, inp, {a[j]}, single)
    end
    return o
  end
  local path = topath(a[1])
  if f["ignore-case"] then
    -- case-insensitive column lookup
    local lp = {}
    for i, e in ipairs(path) do
      lp[i] = e
    end
    local ok, r = pcall(N.getp, inp, path)
    if ok then
      return r
    end
    throw("unsupported: get --ignore-case beyond exact matches")
  end
  if f.optional then
    local op = {}
    for i, e in ipairs(path) do
      op[i] = {k=e.k, opt=true}
    end
    path = op
  end
  if isstream(inp) then
    local cols = {rootopt=path.rootopt}
    for _, step in ipairs(path) do
      if type(step.k) ~= "string" then
        break
      end
      cols[#cols+1] = step
    end
    if #cols > 0 then
      inp = maprows(S, inp, function(row)
        return N.getp(row, cols)
      end)
    end
    if #cols == #path then
      return inp
    end
    path = {table.unpack(path, #cols+1)}
  end
  return N.getp(val(inp), path)
end)
local function rowpaths(inp, a)
  if not isstream(inp) or inp.ts then
    return false
  end
  for _, p in ipairs(a) do
    local first = topath(p)[1]
    if first and type(first.k) ~= "string" then
      return false
    end
  end
  return true
end
def("select", {ins="any", rest="cellpath", flags={optional={short="o"}}, out="any"}, function(S, inp, a, f)
  if #a == 0 then
    return inp
  end
  local function sel(r)
    if r == NULL and S.nupipe and S.nuignore_errors == S.nupipe then
      return NULL
    end
    if islist(r) then
      local o = list()
      for i = 1, #r do
        o[i] = sel(r[i])
      end
      return o
    end
    local o = rec()
    for _, p in ipairs(a) do
      local path = topath(p)
      if f.optional then
        local q = {}
        for i, el in ipairs(path) do
          q[i] = {k=el.k, opt=true}
        end
        path = q
      end
      local name = pathstr(path)
      local x = N.getp(r, path)
      rset(o, name, x)
    end
    return o
  end
  local wanted, last = {}, -1
  for _, p in ipairs(a) do
    local path = topath(p)
    if #path ~= 1 or mtype(path[1].k) ~= "integer" then
      wanted = nil
      break
    end
    local k = path[1].k
    wanted[k], last = true, math.max(last, k)
  end
  if wanted then
    if isrec(inp) then
      inp = list{inp}
    end
    return positions(inp, last, function(i)
      return wanted[i]
    end)
  end
  if rowpaths(inp, a) then
    return maprows(S, inp, sel)
  end
  local r
  r, inp = VT().select(S, inp, a, f)
  if r ~= nil then
    return r
  end
  local v, single = rows(inp)
  if single then
    return sel(v)
  end
  local o = list()
  for i = 1, #v do
    if not isrec(v[i]) then
      throw("select: cannot select columns from a "..N.typeof(v[i]))
    end
    o[i] = sel(v[i])
  end
  return o
end)
def("reject", {ins="any", rest="cellpath", flags={optional={short="o"}}, out="any"}, function(S, inp, a, f)
  local function rj(r)
    for _, p in ipairs(a) do
      r = N.rejectp(r, topath(p))
    end
    return r
  end
  -- -o: every member of every path is optional
  if f.optional then
    for i, p in ipairs(a) do
      local q = {}
      for j, e in ipairs(topath(p)) do
        q[j] = {k=e.k, opt=true}
      end
      a[i] = {t="cpv", path=q}
    end
  end
  if rowpaths(inp, a) then
    return maprows(S, inp, rj)
  end
  if not f.optional then
    local r
    r, inp = VT().reject(S, inp, a, f)
    if r ~= nil then
      return r
    end
  end
  local v, single = rows(inp)
  -- row indices
  if islist(v) then
    local allint = #a > 0
    for _, p in ipairs(a) do
      local pp = topath(p)
      if not (#pp == 1 and mtype(pp[1].k) == "integer") then
        allint = false
      end
    end
    if allint then
      local drop = {}
      for _, p in ipairs(a) do
        local el = topath(p)[1]
        if el.k >= #v and not el.opt then
          N.beyond(#v)
        end
        drop[el.k] = true
      end
      local o = list()
      for i = 1, #v do
        if not drop[i - 1] then
          o[#o + 1] = v[i]
        end
      end
      return o
    end
  end
  if single then
    return rj(v)
  end
  local o = list()
  for i = 1, #v do
    o[i] = rj(v[i])
  end
  return o
end)
local function updater(mode)
  return function(S, inp, a)
    local r
    r, inp = VT().setcol(S, inp, a, mode, call)
    if r ~= nil then
      return r
    end
    local path, nv = topath(a[1]), a[2]
    local function edit(row)
      return N.setp(row, path, mode, function(old)
        if isclosure(nv) then
          return val(nv.f(mode == "insert" and row or old, row))
        end
        return nv
      end)
    end
    if (isstream(inp) or (S.nuignore_errors and islist(inp))) and (#path == 0 or type(path[1].k) == "string") then
      return maprows(S, inp, edit)
    end
    local function replacement(old)
      if isclosure(nv) then
        return val(call(nv, old == nil and NULL or old))
      end
      return nv
    end
    if isstream(inp) and #path > 0 and mtype(path[1].k) == "integer" then
      local at, rest = path[1].k, table.move(path, 2, #path, 1, {})
      if at < 0 then
        noconv(at, "cell path")
      end
      local insert = mode == "insert" and #rest == 0
      local nx, close = N.iter(inp)
      local i, pending = -1, nil
      return N.stream(function()
        if pending ~= nil then
          local row = pending
          pending = nil
          return row
        end
        i = i + 1
        if i == at and insert and not isclosure(nv) then
          return nv
        end
        local row = nx()
        if row == nil and i <= at then
          if mode == "update" or #rest > 0 then
            N.beyond(i)
          end
          if i < at then
            N.badinsert(i)
          end
          return replacement(NULL)
        end
        if i ~= at then
          return row
        end
        -- An insertion sees the current row and leaves it for the next pull.
        if insert then
          pending = row
        end
        return N.setp(row, rest, mode, replacement)
      end, close)
    end
    local v = val(inp)
    if type(v) == "table" and v.t == "range" then
      v = N.collect(v)
    end
    -- a row number addresses the list itself, a column name each row
    local single = not islist(v) or (#path > 0 and mtype(path[1].k) == "integer")
    if single then
      if isclosure(nv) and not (islist(v)) then
        return edit(v)
      end
      return N.setp(v, path, mode, replacement)
    end
    local o = list()
    for i = 1, #v do
      o[i] = edit(v[i])
    end
    return o
  end
end
for _, m in ipairs{"update", "upsert", "insert"} do
  def(m, {ins="stream", pos={"cellpath", "any"}, out="any"}, updater(m))
end
def("join", {ins="any", pos={"any", "any", "any"}, flags={
    prefix={short="p", val="any"},
    suffix={short="s", val="any"},
    inner={short="i"},
    left={short="l"},
    right={short="r"},
    outer={short="o"},
    anti={short="a"}
  }, out="list"}, function(S, inp, a, f)
  return VT().join(S, inp, a, f)
end)
def("table", {ins="any", flags={
    theme={short="t", val="any"},
    index={short="i", val="any"},
    width={short="w", val="any"},
    expand={short="e"},
    ["expand-deep"]={short="d", val="any"},
    flatten={},
    ["flatten-separator"]={val="any"},
    collapse={short="c"},
    abbreviated={short="a", val="any"},
    list={short="l"},
    icons={short="o"}
  }, out="value"}, function(S, inp, a, f)
  local opts = {}
  for k, v in pairs(f) do
    if k == "index" then
      if v == false then
        opts.index = false
      elseif v ~= true then
        throw("unsupported: table --index "..N.to_str(v))
      end
    elseif k == "theme" and v == "rounded" then
    elseif k == "expand" then
      opts.expand = v
    elseif v ~= nil and v ~= false then
      throw("unsupported: table --"..k)
    end
  end
  local t = VT().render(inp, opts)
  if t == nil then
    return val(inp)
  end
  return t
end)
local function checkrows(v)
  for _, row in ipairs(v) do
    if not isrec(row) then
      badinput(row, "record or table")
    end
  end
end
def("columns", {ins="any", out="list"}, function(S, inp)
  local v = val(inp)
  if isrec(v) then
    local o = list()
    for i, k in ipairs(v.k) do
      o[i] = k
    end
    return o
  end
  v = N.collect(v)
  if islist(v) then
    checkrows(v)
    if #v == 0 then
      return list()
    end
  end
  if islist(v) and #v > 0 and isrec(v[1]) then
    local o, seen = list(), {}
    for _, r in ipairs(v) do
      if isrec(r) then
        for _, k in ipairs(r.k) do
          if not seen[k] then
            seen[k] = true
            o[#o + 1] = k
          end
        end
      end
    end
    return o
  end
  throw("columns: expected a table or record")
end)
def("values", {ins="any", out="list"}, function(S, inp)
  local v = val(inp)
  if isrec(v) then
    local o = list()
    for i, k in ipairs(v.k) do
      o[i] = v.v[k]
    end
    return o
  end
  v = N.collect(v)
  if islist(v) then
    checkrows(v)
    if #v == 0 then
      return list()
    end
  end
  if islist(v) and #v > 0 and isrec(v[1]) then
    -- table: list of columns' values
    -- (every row's columns; a column's values from the rows that have it)
    local o, seen = list(), {}
    for _, r in ipairs(v) do
      if isrec(r) then
        for _, k in ipairs(r.k) do
          if not seen[k] then
            seen[k] = true
            local c = list()
            for i = 1, #v do
              if isrec(v[i]) and v[i].v[k] ~= nil then
                c[#c + 1] = v[i].v[k]
              end
            end
            o[#o + 1] = c
          end
        end
      end
    end
    return o
  end
  throw("values: expected a table or record")
end)
def("wrap", {ins="stream", pos={"string"}, out="stream"}, function(S, inp, a)
  local name = needstr(a[1], "wrap")
  local nx, c = N.iter(inp)
  local single = not (type(inp) == "table" and (inp.t == "list" or inp.t == "stream" or inp.t == "range"))
  if single then
    local r = rec()
    rset(r, name, val(inp))
    return r
  end
  return N.stream(function()
    local v = nx()
    if v == nil then
      return nil
    end
    local r = rec()
    rset(r, name, v)
    return r
  end, c)
end)
def("rename", {ins="any", rest="string", flags={column={short="c", val="any"}}, out="any"}, function(S, inp, a, f)
  local function rn(r)
    if not isrec(r) then
      throw("rename: expected a record or table")
    end
    local o = rec()
    local map = {}
    if f.column then
      local c = f.column
      for _, k in ipairs(c.k) do
        map[k] = c.v[c.k[_]]
      end
    end
    for i, k in ipairs(r.k) do
      local nk = k
      if f.column then
        if map[k] ~= nil then
          nk = map[k]
        end
      elseif a[i] ~= nil then
        nk = a[i]
      end
      if o.v[nk] ~= nil then
        twice(nk)
      end
      rset(o, nk, r.v[k])
    end
    return o
  end
  for _, name in ipairs(a) do
    needstr(name)
  end
  if f.column ~= nil then
    if not isrec(f.column) then
      throw("rename: --column expects a record")
    end
    if #f.column.k == 0 then
      fail("nu::shell::type_mismatch", "Type mismatch.", "rename: --column needs at least one name")
    end
    for _, k in ipairs(f.column.k) do
      if type(f.column.v[k]) ~= "string" then
        fail("nu::shell::type_mismatch", "Type mismatch.", "rename: the new name of '"..k.."' must be a string")
      end
    end
  end
  if isstream(inp) and not inp.ts then
    return maprows(S, inp, rn)
  end
  local r
  r, inp = VT().rename(S, inp, a, f)
  if r ~= nil then
    return r
  end
  local v, single = rows(inp)
  if single then
    return rn(v)
  end
  local o = list()
  for i = 1, #v do
    o[i] = rn(v[i])
  end
  return o
end)
def("transpose", {ins="list", rest="string", flags={
    ["header-row"]={short="r"},
    ["as-record"]={short="d"},
    ["ignore-titles"]={short="i"}
  }, out="any"}, function(S, inp, a, f)
  for _, name in ipairs(a) do
    needstr(name)
  end
  local v = val(inp)
  if isrec(v) then
    v = list{v}
  end
  v = N.collect(v)
  if islist(v) and #v == 0 then
    return list()
  end
  if f["ignore-titles"] then
    throw("unsupported: transpose --ignore-titles")
  end
  local function result(o)
    if f["as-record"] and #o == 1 then
      return o[1]
    end
    return o
  end
  if f["header-row"] then
    local ks = {}
    local cols = {}
    local seen = {}
    for _, r in ipairs(v) do
      if not isrec(r) then
        throw("transpose: expected records")
      end
      for _, k in ipairs(r.k) do
        if not seen[k] then
          seen[k] = true
          cols[#cols + 1] = k
        end
      end
    end
    for i = 1, #v do
      if v[i].v[cols[1]] == nil then
        throw("Header row is incomplete and can't be used")
      end
    end
    local o = list()
    for j = 2, #cols do
      local r = rec()
      for i = 1, #v do
        local h = isrec(v[i]) and v[i].v[cols[1]]
        if h == nil or h == NULL then
          throw("Header row is incomplete and can't be used")
        end
        -- a number or a bool header is its text, as nu does; a list, record or other value is refused
        if type(h) == "number" or type(h) == "boolean" then
          h = N.to_str(h)
        end
        if type(h) ~= "string" then
          throw("Header row needs string headers")
        end
        if r.v[h] == nil then
          rset(r, h, v[i].v[cols[j]] == nil and NULL or v[i].v[cols[j]])
        end
      end
      o[#o + 1] = r
    end
    return result(o)
  end
  local o = list()
  -- columns of the table become rows
  local ks = {}
  local seen = {}
  for i = 1, #v do
    if not isrec(v[i]) then
      throw("transpose: expected records")
    end
    for _, k in ipairs(v[i].k) do
      if not seen[k] then
        seen[k] = true
        ks[#ks + 1] = k
      end
    end
  end
  for _, k in ipairs(ks) do
    local r = rec()
    rset(r, a[1] or "column0", k)
    for i = 1, #v do
      rset(r, a[i + 1] or ("column"..i), v[i].v[k] == nil and NULL or v[i].v[k])
    end
    o[#o + 1] = r
  end
  return result(o)
end)
def("merge", {ins="any", pos={"any"}, out="any"}, function(S, inp, a)
  local x, y = val(inp), a[1]
  if isclosure(y) then
    y = val(y.f(NULL))
  end
  y = val(y)
  if isrec(x) and isrec(y) then
    local r = N.copyrec(x)
    for _, k in ipairs(y.k) do
      rset(r, k, y.v[k])
    end
    return r
  end
  x, y = N.collect(x), N.collect(y)
  if islist(x) and islist(y) then
    checkrows(x)
    checkrows(y)
    local o = list()
    for i = 1, #x do
      local r = N.copyrec(x[i])
      if y[i] then
        for _, k in ipairs(y[i].k) do
          rset(r, k, y[i].v[k])
        end
      end
      o[i] = r
    end
    return o
  end
  throw("merge: expected two records or two tables")
end)
def("compact", {ins="stream", rest="any", flags={empty={short="e"}}, out="stream"}, function(S, inp, a, f)
  local nx, c = N.iter(inp)
  local function isempty(v)
    return v == NULL or (f.empty and (v == "" or (islist(v) and #v == 0) or (isrec(v) and #v.k == 0)))
  end
  -- a record: its empty fields go (those of the columns named, when there are some), and it stays a record
  if isrec(inp) then
    local only
    if #a > 0 then
      only = {}
      for _, col in ipairs(a) do
        only[N.to_str(col)] = true
      end
    end
    local o = rec()
    for _, k in ipairs(inp.k) do
      local v = inp.v[k]
      if not (isempty(v) and (not only or only[k])) then
        rset(o, k, v)
      end
    end
    return o
  end
  return N.stream(function()
    while true do
      local v = nx()
      if v == nil then
        return nil
      end
      local keep = true
      if #a == 0 or not isrec(v) then
        keep = not isempty(v)
      else
        for _, col in ipairs(a) do
          local x = isrec(v) and v.v[N.to_str(col)]
          if x == nil or isempty(x) then
            keep = false
          end
        end
      end
      if keep then
        return v
      end
    end
  end, c)
end)
def("default", {ins="any", pos={"any"}, rest="cellpath", flags={empty={short="e"}}, out="any"}, function(S, inp, a, f)
  local dv, lazy = a[1], f["\0lazy"]
  local function fill(v)
    if v == NULL or v == nil or (f.empty and (v == "" or (islist(v) and #v == 0) or (isrec(v) and #v.k == 0))) then
      if lazy then
        dv, lazy = val(dv.f(NULL)), false
      end
      return dv
    end
    return v
  end
  if #a == 1 then
    if not isstream(inp) then
      return fill(val(inp))
    end
    if not f.empty then
      return inp
    end
    local nx, close = N.iter(inp)
    local first = nx()
    if first == nil then
      N.close(inp)
      return fill(list())
    end
    return N.stream(function()
      if first ~= nil then
        local v = first
        first = nil
        return v
      end
      return nx()
    end, close)
  end
  local paths = {}
  for i = 2, #a do
    paths[i-1] = topath(a[i])
  end
  local function fix(r)
    if not isrec(r) then
      return r
    end
    for _, path in ipairs(paths) do
      r = N.setp(r, path, "upsert", fill)
    end
    return r
  end
  if isstream(inp) then
    return N.map(inp, fix)
  end
  return mapover(inp, fix)
end)
def("is-empty", {ins="any", rest="cellpath", out="value"}, function(S, inp, a)
  if #a > 0 then
    local nx, close = N.iter(inp)
    while true do
      local row = nx()
      if row == nil then
        if close then
          close()
        end
        return true
      end
      for _, p in ipairs(a) do
        if N.getp(row, topath(p)) ~= NULL then
          if close then
            close()
          end
          return false
        end
      end
    end
  end
  local v = val(inp)
  if v == NULL or v == nil then
    return true
  end
  if type(v) == "string" then
    return v == ""
  end
  if islist(v) then
    return #v == 0
  end
  if isrec(v) then
    return #v.k == 0
  end
  if type(v) == "table" and v.t == "range" then
    return false
  end
  return false
end)
def("is-not-empty", {ins="any", rest="cellpath", out="value"}, function(S, inp, a)
  return not C["is-empty"].fn(S, inp, a)
end)
def("find", {ins="stream", rest="any", flags={
    regex={short="r", val="string"},
    invert={short="v"},
    ["ignore-case"]={short="i"}
  }, out="list"}, function(S, inp, a, f)
  -- (--regex takes the pattern; search terms beside it are refused, nu)
  if #a == 0 and f.regex == nil then
    return inp
  end
  local terms = a
  if f.regex ~= nil then
    if #a > 0 then
      fail("nu::shell::incompatible_parameters", "Incompatible parameters.", "cannot use a regex and search terms together")
    end
    terms = {f.regex}
  end
  if (type(inp) == "string" and inp:find("\n", 1, true)) or (type(inp) == "table" and inp.t == "bytes") then
    inp = C.lines.fn(S, inp, {}, {})
  end
  local ms, exact = {}, {}
  for i, t in ipairs(terms) do
    local text = N.to_str(t)
    if f.regex then
      ms[i] = N.reg(f["ignore-case"] and "(?i)"..text or text)
    else
      ms[i] = f["ignore-case"] and N.recase(text, false) or text
      exact[ms[i]] = true
    end
  end
  local ESC = "\27"
  local function hl(s)
    local subject = not f.regex and f["ignore-case"] and N.recase(s, false) or s
    for _, m in ipairs(ms) do
      local out, p = {}, 1
      local function highlight(i, e)
        out[#out + 1] = ESC.."[39m"..s:sub(p, i - 1)..ESC.."[0m"
        out[#out + 1] = ESC.."[41;39m"..s:sub(i, e - 1)..ESC.."[0m"
        p = e
      end
      if f.regex then
        N.rematch(m, s, highlight)
      else
        local init = 1
        while init <= #subject + 1 do
          local i, e = subject:find(m, init, true)
          if not i then
            break
          end
          highlight(i, e + 1)
          init = math.max(i, e) + 1
        end
      end
      if #out > 0 then
        out[#out + 1] = ESC.."[39m"..s:sub(p)..ESC.."[0m"
        return concat(out)
      end
    end
  end
  local function match(x)
    if type(x) == "string" then
      return hl(x)
    end
    if (type(x) == "number" or type(x) == "boolean") and not f.regex then
      return exact[N.to_str(x)]
    end
    if type(x) ~= "table" then
      return hl(N.to_str(x))
    end
  end
  return N.map(inp, function(v)
    local hit, out = false, v
    if isrec(v) then
      out = rec()
      for _, k in ipairs(v.k) do
        local x = v.v[k]
        local h = match(x)
        if h then
          hit = true
        end
        rset(out, k, type(x) == "string" and h or x)
      end
    elseif type(v) ~= "table" then
      local h = match(v)
      if h then
        hit = true
        if type(v) == "string" then
          out = h
        end
      end
    else
      throw("unsupported: find on "..N.typeof(v))
    end
    if f.invert then
      hit, out = not hit, v
    end
    if hit then
      return out
    end
  end)
end)

return {
  checkrows = checkrows
}
