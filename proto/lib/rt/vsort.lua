-- SPDX-License-Identifier: MIT
-- rt/vsort.lua: nu sorting and grouping. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, mtype, concat, C, def, VT = H.rset, H.mtype, H.concat, H.C, H.def, H.VT
local isclosure, badinput, isrec, isstream, islist, call = H.isclosure, H.badinput, H.isrec, H.isstream, H.islist, H.call
local val, topath, pathstr, stable_sort = H.val, H.topath, H.pathstr, H.stable_sort

-- sorting / grouping -----------------------------------------------------------------------------------
-- natural order: runs of digits compare as numbers (b9 < b10); on equal numbers the first run with fewer leading
-- zeros goes first (x1 < x01 < x001, as nu's natord)
local function natcmp(a, b)
  local i, j, tie = 1, 1, 0
  while i <= #a and j <= #b do
    local da, db = a:match("^%d+", i), b:match("^%d+", j)
    if da and db then
      local x, y = da:gsub("^0+", ""), db:gsub("^0+", "")
      if #x ~= #y then
        return #x < #y and -1 or 1
      end
      if x ~= y then
        return x < y and -1 or 1
      end
      if tie == 0 and #da ~= #db then
        tie = #da < #db and -1 or 1
      end
      i, j = i + #da, j + #db
    else
      local ca, cb = a:sub(i, i), b:sub(j, j)
      if ca ~= cb then
        return ca < cb and -1 or 1
      end
      i, j = i + 1, j + 1
    end
  end
  if i <= #a then
    return 1
  elseif j <= #b then
    return -1
  end
  return tie
end
local function cmpvals(a, b, ic, nat)
  if nat then
    if type(a) == "number" then
      a = mtype(a) == "integer" and tostring(a) or N.fmtfloat_plain(a)
    end
    if type(b) == "number" then
      b = mtype(b) == "integer" and tostring(b) or N.fmtfloat_plain(b)
    end
  end
  if ic and type(a) == "string" and type(b) == "string" then
    a, b = N.recase(a, false), N.recase(b, false)
  end
  if nat and type(a) == "string" and type(b) == "string" then
    return natcmp(a, b)
  end
  -- numbers by IEEE total order (NaN last), the rest by nu's order of values: by type, then by value
  if type(a) == "number" and type(b) == "number" then
    if a ~= a or b ~= b then
      if a ~= a and b ~= b then
        return 0
      end
      return a ~= a and 1 or -1
    end
    return a < b and -1 or (a > b and 1 or 0)
  end
  return N.order(a, b) or 0
end
def("sort", {ins="list", flags={reverse={short="r"}, ["ignore-case"]={short="i"}, values={short="v"}, natural={short="n"}}, out="list"}, function(S, inp, a, f)
  inp = val(inp)
  if isrec(inp) then
    local ks = stable_sort(inp.k, function(x, y)
      if f.values then
        x, y = inp.v[x], inp.v[y]
      end
      return cmpvals(x, y, f["ignore-case"], f.natural) < 0
    end)
    if f.reverse then
      for i = 1, #ks // 2 do
        ks[i], ks[#ks+1-i] = ks[#ks+1-i], ks[i]
      end
    end
    local r = rec()
    for _, k in ipairs(ks) do
      rset(r, k, inp.v[k])
    end
    return r
  end
  inp = N.collect(inp)
  local ic = f["ignore-case"]
  local t = table.move(inp, 1, #inp, 1, {})
  -- nu sorts ascending, then reverses the whole list for -r
  local function done(o)
    if f.reverse then
      local n = #o
      for i = 1, n // 2 do
        o[i], o[n + 1 - i] = o[n + 1 - i], o[i]
      end
    end
    return list(o)
  end
  -- fast path: homogeneous numbers (no NaN) or strings
  do
    local kind
    for i = 1, #t do
      local x = t[i]
      local ty = type(x)
      if (ty ~= "number" and ty ~= "string") or x ~= x then
        kind = false
        break
      end
      if kind == nil then
        kind = ty
      elseif kind ~= ty then
        kind = false
        break
      end
    end
    if kind and not f.natural and not (ic and kind == "string") then
      return done(stable_sort(t, function(x, y)
        return x < y
      end))
    end
  end
  local ty = #t > 0 and N.tyof(inp)
  if ty and ty.k == "tab" then
    -- a table sorts by its common columns, in order
    if #ty.c == 0 then
      throw("expected name", {{"help", "requires a cell path or closure to sort data"}})
    end
    return done(stable_sort(t, function(x, y)
      for _, col in ipairs(ty.c) do
        local c = cmpvals(x.v[col[1]], y.v[col[1]], ic, f.natural)
        if c ~= 0 then
          return c < 0
        end
      end
      return false
    end))
  end
  return done(stable_sort(t, function(x, y)
    return cmpvals(x, y, ic, f.natural) < 0
  end))
end)
-- a stable merge sort (a later item goes first only when lt says it is less), as Rust's: lt need not be an order
local function merge_sort(t, lt)
  local n = #t
  if n < 2 then
    return t
  end
  local src, dst, w = t, {}, 1
  while w < n do
    for lo = 1, n, 2 * w do
      local mid, hi = math.min(lo + w, n + 1), math.min(lo + 2 * w, n + 1)
      local i, j, k = lo, mid, lo
      while i < mid and j < hi do
        if lt(src[j], src[i]) then
          dst[k] = src[j]
          j = j + 1
        else
          dst[k] = src[i]
          i = i + 1
        end
        k = k + 1
      end
      while i < mid do
        dst[k] = src[i]
        i = i + 1
        k = k + 1
      end
      while j < hi do
        dst[k] = src[j]
        j = j + 1
        k = k + 1
      end
    end
    src, dst, w = dst, src, w * 2
  end
  return src
end
-- sort-by --custom: a closure (a, b) says whether a goes before b (anything but true is false); cell paths still
-- compare keys
local function sortcustom(inp, a, f)
  local v = val(inp)
  if not (islist(v) or (type(v) == "table" and v.t == "stream")) then
    badinput(v, "list")
  end
  v = N.collect(v)
  local cmps = {}
  for i, p in ipairs(a) do
    if isclosure(p) then
      cmps[i] = function(x, y)
        return val(p.f(NULL, x, y)) == true and -1 or 1
      end
    else
      local path = topath(p)
      cmps[i] = function(x, y)
        return cmpvals(N.getp(x, path), N.getp(y, path), f["ignore-case"], f.natural)
      end
    end
  end
  local o = merge_sort(table.move(v, 1, #v, 1, {}), function(x, y)
    for _, c in ipairs(cmps) do
      local r = c(x, y)
      if r ~= 0 then
        return r < 0
      end
    end
    return false
  end)
  local n = #o
  if f.reverse then
    for i = 1, n // 2 do
      o[i], o[n + 1 - i] = o[n + 1 - i], o[i]
    end
  end
  return list(o)
end
def("sort-by", {ins="stream", rest="cellpath", flags={
    reverse={short="r"},
    ["ignore-case"]={short="i"},
    natural={short="n"},
    custom={short="c"}
  }, out="list"}, function(S, inp, a, f)
  if #a == 0 then
    N.drain(inp)
    fail("nu::shell::missing_parameter", "Missing parameter: comparator.", "missing parameter: comparator")
  end
  if not islist(inp) and not isstream(inp) then
    badinput(inp, "list or table")
  end
  if f.custom then
    return sortcustom(inp, a, f)
  end
  -- (one row is never compared: its keys are not read, nu)
  if islist(inp) and #inp == 1 then
    return list{inp[1]}
  end
  local r
  r, inp = VT().sortby(S, inp, a, f)
  if r ~= nil then
    return r
  end
  inp = N.collect(val(inp))
  local keyfns = {}
  for i, p in ipairs(a) do
    if isclosure(p) then
      keyfns[i] = function(r)
        return val(call(p, r))
      end
    else
      local path = topath(p)
      keyfns[i] = function(r)
        return N.getp(r, path)
      end
    end
  end
  local ic = f["ignore-case"]
  local t = table.move(inp, 1, #inp, 1, {})
  local pairs_ = {}
  for i = 1, #t do
    local ks = {}
    for j, kf in ipairs(keyfns) do
      ks[j] = kf(t[i])
    end
    pairs_[i] = {t[i], ks, i}
  end
  table.sort(pairs_, function(x, y)
    for j = 1, #keyfns do
      local c = cmpvals(x[2][j], y[2][j], ic, f.natural)
      if c ~= 0 then
        return c < 0
      end
    end
    return x[3] < y[3]
  end)
  -- nu sorts ascending, then reverses the whole list for -r
  local o, n = list(), #pairs_
  for i = 1, n do
    o[i] = pairs_[f.reverse and n + 1 - i or i][1]
  end
  return o
end)
def("uniq", {ins="stream", flags={count={short="c"}, repeated={short="d"}, unique={short="u"}, ["ignore-case"]={short="i"}}, out="list"}, function(S, inp, a, f)
  local r
  r, inp = VT().uniq(S, inp, a, f)
  if r ~= nil then
    return r
  end
  inp = N.collect(val(inp))
  local seen, order, cnt = {}, {}, {}
  for i = 1, #inp do
    local v = inp[i]
    local k = N.key(v, f["ignore-case"])
    if seen[k] == nil then
      seen[k] = v
      order[#order + 1] = k
      cnt[k] = 1
    else
      cnt[k] = cnt[k] + 1
    end
  end
  local o = list()
  for _, k in ipairs(order) do
    if f.repeated and cnt[k] < 2 then
    elseif f.unique and cnt[k] > 1 then
    elseif f.count then
      local r = rec()
      rset(r, "value", seen[k])
      rset(r, "count", cnt[k])
      o[#o + 1] = r
    else
      o[#o + 1] = seen[k]
    end
  end
  return o
end)
-- uniq-by: rows by the values of the columns given, with uniq's flags (-c -d -u -i) and --keep-last (-l: the last row
-- of each, where the first stood)
def("uniq-by", {ins="list", rest="cellpath", flags={
    count={short="c"},
    repeated={short="d"},
    unique={short="u"},
    ["ignore-case"]={short="i"},
    ["keep-last"]={short="l"}
  }, out="list"}, function(S, inp, a, f)
  if #a == 0 then
    fail("nu::shell::missing_parameter", "Missing parameter: columns.", "missing parameter: columns")
  end
  inp = N.collect(val(inp))
  local seen, order, cnt = {}, {}, {}
  for i = 1, #inp do
    local ks = {}
    for j, p in ipairs(a) do
      ks[j] = N.key(N.getp(inp[i], topath(p)), f["ignore-case"])
    end
    local k = concat(ks, "\0")
    if seen[k] == nil then
      order[#order + 1] = k
      cnt[k] = 1
      seen[k] = inp[i]
    else
      cnt[k] = cnt[k] + 1
      if f["keep-last"] then
        seen[k] = inp[i]
      end
    end
  end
  local o = list()
  for _, k in ipairs(order) do
    if f.repeated and cnt[k] < 2 then
    elseif f.unique and cnt[k] > 1 then
    elseif f.count then
      local r = rec()
      rset(r, "value", seen[k])
      rset(r, "count", cnt[k])
      o[#o + 1] = r
    else
      o[#o + 1] = seen[k]
    end
  end
  return o
end)
def("group-by", {ins="stream", rest="cellpath", flags={["to-table"]={}, prune={}}, out="value"}, function(S, inp, a, f)
  -- --to-table: one column per grouper and "items", so a grouper named items or two with one name are refused first
  if f["to-table"] then
    local seen, nc = {}, 0
    for _, gi in ipairs(a) do
      local n
      if isclosure(gi) then
        n = "closure_"..nc
        nc = nc + 1
      else
        n = pathstr(topath(gi))
      end
      if n == "items" then
        throw("grouper arguments can't be named `items`")
      end
      if seen[n] then
        throw("grouper arguments result in colliding column names")
      end
      seen[n] = true
    end
  end
  -- --prune: the grouping cell paths (not closures) are taken out of the rows put in the groups
  local pr
  if f.prune then
    local ps = {}
    for _, gi in ipairs(a) do
      if not isclosure(gi) then
        ps[#ps + 1] = topath(gi)
      end
    end
    if #ps > 0 then
      pr = function(r)
        for _, p in ipairs(ps) do
          r = N.rejectp(r, p)
        end
        return r
      end
    end
  end
  local r
  if not pr then
    r, inp = VT().groupby(S, inp, a, f)
    if r ~= nil then
      return r
    end
  end
  inp = N.collect(val(inp))
  local g = a[1]
  local function put(l, x)
    l[#l + 1] = pr and pr(x) or x
  end
  local function optional(p)
    for _, el in ipairs(p) do
      if el.opt then
        return true
      end
    end
    return p.rootopt
  end
  local keyf
  if #a > 1 then
    -- several groupers: nested records, a null key leaving the row out at that level; --to-table: one column per
    -- grouper (a closure's is closure_N) and the groups by value
    local fs, names, opt, nc = {}, {}, {}, 0
    for i, gi in ipairs(a) do
      if isclosure(gi) then
        fs[i] = function(r)
          return val(call(gi, r))
        end
        names[i] = "closure_"..nc
        nc = nc + 1
      else
        local p = topath(gi)
        opt[i] = optional(p)
        fs[i] = function(r)
          local v = N.getp(r, p, true)
          if v == nil then
            v = NULL
          end
          return v
        end
        names[i] = pathstr(p)
      end
    end
    if f["to-table"] then
      local o, idx = list(), {}
      for _, r in ipairs(inp) do
        local vs, ks = {}, {}
        for i = 1, #fs do
          vs[i] = fs[i](r)
          if opt[i] and vs[i] == NULL then
            goto skiprow
          end
          ks[i] = N.groupkey(vs[i])
        end
        local k = concat(ks, "\0")
        local row = idx[k]
        if not row then
          row = rec()
          for i = 1, #fs do
            rset(row, names[i], vs[i])
          end
          rset(row, "items", list())
          idx[k] = row
          o[#o + 1] = row
        end
        put(row.v.items, r)
        ::skiprow::
      end
      return o
    end
    local top = rec()
    for _, r in ipairs(inp) do
      local node = top
      for i = 1, #fs do
        local v = fs[i](r)
        if v == NULL then
          break
        end
        local k = N.to_str(v)
        local nx = node.v[k]
        if not nx then
          nx = i == #fs and list() or rec()
          rset(node, k, nx)
        end
        if i == #fs then
          put(nx, r)
        end
        node = nx
      end
    end
    return top
  end
  if g == nil then
    -- no grouper: group the values themselves; --to-table keeps them apart by value (1 and "1" are two groups) in
    -- the column "group"
    if f["to-table"] then
      local o, idx = list(), {}
      for i = 1, #inp do
        local x = inp[i]
        local k = N.groupkey(x)
        local row = idx[k]
        if not row then
          row = rec()
          rset(row, "group", x)
          rset(row, "items", list())
          idx[k] = row
          o[#o + 1] = row
        end
        local l = row.v.items
        l[#l + 1] = x
      end
      return o
    end
    keyf = function(r)
      return N.to_str(r)
    end
    local r = rec()
    for _, x in ipairs(inp) do
      if x ~= NULL then
        local k = keyf(x)
        if not r.v[k] then
          rset(r, k, list())
        end
        put(r.v[k], x)
      end
    end
    return r
  elseif isclosure(g) then
    -- a closure's key: its text, or with --to-table its value (1, "1" and true are three groups, as nu does)
    if f["to-table"] then
      local kv = {}
      keyf = function(r)
        local v = val(call(g, r))
        local k = N.groupkey(v)
        kv[k] = v
        return k
      end
      local o, idx = list(), {}
      for i = 1, #inp do
        local k = keyf(inp[i])
        local row = idx[k]
        if not row then
          row = rec()
          rset(row, "closure_0", kv[k])
          rset(row, "items", list())
          idx[k] = row
          o[#o + 1] = row
        end
        put(row.v.items, inp[i])
      end
      return o
    end
    keyf = function(r)
      local v = val(call(g, r))
      if v ~= NULL then
        return N.to_str(v)
      end
    end
  else
    local path = topath(g)
    keyf = function(r)
      return N.to_str(N.getp(r, path))
    end
  end
  local r = rec()
  local orig = {}
  -- a column: without --to-table a null key's rows are left out; with it, groups are kept apart by value (1, 1.0
  -- and "1" are three groups, null one more), as nu 0.117 does
  local path = not isclosure(g) and topath(g)
  if path then
    if f["to-table"] then
      local skipnull = optional(path)
      keyf = function(x)
        local v = N.getp(x, path, true)
        if not skipnull or v ~= NULL then
          return N.groupkey(v)
        end
      end
    else
      keyf = function(x)
        local v = N.getp(x, path, true)
        if v == NULL or v == nil then
          return nil
        end
        return N.to_str(v)
      end
    end
  end
  for i = 1, #inp do
    local k = keyf(inp[i])
    if k ~= nil then
      local l = r.v[k]
      if not l then
        l = list()
        rset(r, k, l)
        orig[k] = isclosure(g) and k or N.getp(inp[i], path)
      end
      put(l, inp[i])
    end
  end
  if f["to-table"] then
    local o = list()
    local kn = (not isclosure(g)) and pathstr(topath(g)) or "closure_0"
    for _, k in ipairs(r.k) do
      local row = rec()
      rset(row, kn, orig[k])
      rset(row, "items", r.v[k])
      o[#o + 1] = row
    end
    return o
  end
  return r
end)


return C
