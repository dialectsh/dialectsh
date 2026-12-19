-- SPDX-License-Identifier: MIT
-- rt/vmath.lua: nu math. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, throw, fail, list, rec, rset = H.N, H.throw, H.fail, H.list, H.rec, H.rset
local mtype, C, def, noconv, badinput, needint = H.mtype, H.C, H.def, H.noconv, H.badinput, H.needint
local isrec, isstream, islist, val, topath, pathstr = H.isrec, H.isstream, H.islist, H.val, H.topath, H.pathstr
local mapover, stable_sort = H.mapover, H.stable_sort

-- math ---------------------------------------------------------------------------------------------------
local function numlist(inp, who)
  local v = val(inp)
  if type(v) == "table" and v.t == "range" then
    v = N.collect(v)
  end
  if isrec(v) then
    local o = list()
    for _, k in ipairs(v.k) do
      o[#o + 1] = v.v[k]
    end
    return o, v
  end
  if not islist(v) then
    if type(v) == "number" then
      return list{v}
    end
    throw(who..": expected a list of numbers, got "..N.typeof(v))
  end
  return v
end
local function columnwise(who, f)
  return function(S, inp, a)
    local v = val(inp)
    if type(v) == "table" and v.t == "range" then
      v = N.collect(v)
    end
    if who == "math avg" and #a == 0 then
      if type(v) == "number" then
        return v + 0.0
      end
      if type(v) == "table" and (v.t == "fs" or v.t == "dur") then
        return v
      end
    end
    if #a > 0 then
      if isrec(v) then
        for _, p in ipairs(a) do
          v = N.setp(v, topath(p), "update", function(x)
            x = N.collect(x)
            return f(islist(x) and x or list{x})
          end)
        end
        return v
      end
      if not islist(v) then
        badinput(v, "record or table")
      end
      local r = rec()
      for _, p in ipairs(a) do
        local path, values = topath(p), list()
        for i, row in ipairs(v) do
          if not isrec(row) then
            badinput(row, "record or table")
          end
          values[i] = N.getp(row, path)
        end
        rset(r, pathstr(path), f(values))
      end
      return r
    end
    -- Only a list of records aggregates by column. Extrema compare mixed values directly.
    local records = islist(v) and isrec(v[1])
    if islist(v) then
      for _, row in ipairs(v) do
        if isrec(row) ~= records then
          if who == "math max" or who == "math min" then
            return f(v)
          end
          badinput(row, records and "record or table" or "list of scalars")
        end
      end
    end
    if records then
      local r, keys, seen = rec(), {}, {}
      for i = 1, #v do
        for _, k in ipairs(v[i].k) do
          if not seen[k] then
            seen[k] = true
            keys[#keys + 1] = k
          end
        end
      end
      for _, k in ipairs(keys) do
        local c = list()
        for i = 1, #v do
          local row = v[i]
          if isrec(row) and row.v[k] ~= nil then
            c[#c + 1] = row.v[k]
          end
        end
        rset(r, k, f(c))
      end
      return r
    end
    if isrec(v) then
      local r = rec()
      for _, k in ipairs(v.k) do
        local x = v.v[k]
        if type(x) == "table" and x.t == "range" then
          x = N.collect(x)
        end
        rset(r, k, f(islist(x) and x or list{x}))
      end
      return r
    end
    if not islist(v) then
      throw(who..": expected a list, got "..N.typeof(v))
    end
    return f(v)
  end
end
local function sum(l, who)
  if #l == 0 then
    fail("nu::shell::unsupported_input", "Unsupported input", "Empty input")
  end
  local acc = l[1]
  if type(acc) ~= "number" and not (type(acc) == "table" and (acc.t == "dur" or acc.t == "fs")) then
    throw("math "..who..": unsupported input "..N.typeof(acc))
  end
  for i = 2, #l do
    acc = N.OPS["+"](acc, l[i])
  end
  return acc
end
def("math sum", {ins="list", out="value"}, columnwise("math sum", function(l)
  return sum(l, "sum")
end))
def("math product", {ins="list", out="value"}, columnwise("math product", function(l)
  if #l == 0 then
    fail("nu::shell::unsupported_input", "Unsupported input", "Empty input")
  end
  local acc = 1
  for i = 1, #l do
    acc = N.OPS["*"](acc, l[i])
  end
  return acc
end))
def("math avg", {ins="list", out="value"}, columnwise("math avg", function(l)
  if #l == 0 then
    fail("nu::shell::unsupported_input", "Unsupported input", "Empty input")
  end
  local s = sum(l, "avg")
  if type(s) == "table" then
    return N.OPS["/"](s, #l)
  end
  return s / #l
end))
local function minmax(who, lt)
  return columnwise(who, function(l)
    if #l == 0 then
      fail("nu::shell::unsupported_input", "Unsupported input", "Empty input")
    end
    local best = l[1]
    for i = 2, #l do
      if lt(N.order(l[i], best) or 0) then
        best = l[i]
      end
    end
    return best
  end)
end
def("math min", {ins="list", out="value"}, minmax("math min", function(c)
  return c < 0
end))
def("math max", {ins="list", out="value"}, minmax("math max", function(c)
  return c > 0
end))
def("math median", {ins="list", out="value"}, columnwise("math median", function(l)
  if #l == 0 then
    fail("nu::shell::unsupported_input", "Unsupported input", "Empty input")
  end
  local t = stable_sort(table.move(l, 1, #l, 1, {}), function(x, y)
    return N.cmp(x, y) < 0
  end)
  local n = #t
  if n % 2 == 1 then
    return t[(n + 1) // 2]
  end
  -- even: the mean of the middle two; a number is a float, a filesize or duration its unit (truncated, as nu)
  local x, y = t[n // 2], t[n // 2 + 1]
  if type(x) == "table" and type(y) == "table" and x.t == y.t and (x.t == "dur" or x.t == "fs") then
    local m = N.OPS["+"](x, y).n
    return {t = x.t, n = m >= 0 and m // 2 or -((-m) // 2)}
  end
  if type(x) ~= "number" or type(y) ~= "number" then
    badinput(type(x) ~= "number" and x or y, "numeric")
  end
  return (x + 0.0 + y) / 2
end))
-- variance over numbers, filesizes or durations (one kind; nu takes their int value); unit is that kind or nil
local function typeof_key(v)
  return N.typeof(v).."\0"..N.key(v)
end
local function variance(l, sample)
  if #l == 0 then
    fail("nu::shell::unsupported_input", "Unsupported input", "Empty input")
  end
  local unit = type(l[1]) == "table" and (l[1].t == "fs" or l[1].t == "dur") and l[1].t or nil
  local x = {}
  for i = 1, #l do
    local e = l[i]
    if unit then
      if type(e) ~= "table" or e.t ~= unit then
        badinput(e, "numeric")
      end
      x[i] = e.n
    elseif type(e) ~= "number" then
      badinput(e, "numeric")
    else
      x[i] = e
    end
  end
  l = x
  -- (floats: an integer sum may wrap)
  local s = 0.0
  for i = 1, #l do
    l[i] = l[i] + 0.0
    s = s + l[i]
  end
  local m, v = s / #l, 0
  for i = 1, #l do
    v = v + (l[i] - m) ^ 2
  end
  local d = sample and #l - 1 or #l
  if d == 0 then
    fail("nu::shell::unsupported_input", "Unsupported input", "Empty input")
  end
  return v / d, unit
end
def("math variance", {ins="list", flags={sample={short="s"}}, out="value"}, function(S, inp, a, f)
  return columnwise("math variance", function(l)
    return (variance(l, f.sample))
  end)(S, inp, a)
end)
def("math stddev", {ins="list", flags={sample={short="s"}}, out="value"}, function(S, inp, a, f)
  return columnwise("math stddev", function(l)
    local v, unit = variance(l, f.sample)
    v = math.sqrt(v)
    if unit then
      return {t=unit, n=math.tointeger(v // 1) or 0}
    end
    return v
  end)(S, inp, a)
end)
def("math mode", {ins="list", out="list"}, columnwise("math mode", function(l)
  local cnt, first, best = {}, {}, 0
  for i = 1, #l do
    local e = l[i]
    if e == e then
      local k = typeof_key(e)
      if not cnt[k] then
        cnt[k] = 0
        first[#first + 1] = e
      end
      cnt[k] = cnt[k] + 1
      if cnt[k] > best then
        best = cnt[k]
      end
    end
  end
  local o = list()
  for _, v in ipairs(first) do
    if cnt[typeof_key(v)] == best then
      o[#o + 1] = v
    end
  end
  return list(stable_sort(o, function(x, y)
    return (N.order(x, y) or 0) < 0
  end))
end))
local function unary(who, f)
  local units = who == "abs" or who == "floor" or who == "ceil" or who == "round"
  local function one(x, fl, a)
    if units and type(x) == "table" and (x.t == "fs" or x.t == "dur") then
      if fl.precision ~= nil then
        throw("math round: --precision requires numbers")
      end
      if who == "abs" then
        return {t=x.t, n=f(x.n, fl, a)}
      end
      return x
    end
    if type(x) ~= "number" then
      throw("math "..who..": expected a number, got "..N.typeof(x))
    end
    return f(x, fl, a)
  end
  return function(S, inp, a, fl)
    if #a > 0 and C["math "..who].rest then
      return mapover(inp, function(row)
        if not isrec(row) then
          badinput(row, "record")
        end
        for _, p in ipairs(a) do
          row = N.setp(row, topath(p), "update", function(x)
            return one(x, fl, a)
          end)
        end
        return row
      end)
    end
    if isstream(inp) then
      return N.map(inp, function(x)
        return one(x, fl, a)
      end)
    end
    local v = val(inp)
    if (units or who == "sqrt") and type(v) == "table" and v.t == "range" then
      return N.map(v, function(x)
        return one(x, fl, a)
      end)
    end
    if isrec(v) then
      local r = rec()
      for _, k in ipairs(v.k) do
        rset(r, k, one(v.v[k], fl, a))
      end
      return r
    end
    return mapover(v, function(x)
      return one(x, fl, a)
    end)
  end
end
def("math abs", {ins="stream", out="value"}, unary("abs", function(x)
  if x == math.mininteger then
    fail("nu::shell::operator_overflow", "Operator overflow.", "absolute value operation overflowed")
  end
  return math.abs(x)
end))
def("math floor", {ins="stream", out="value"}, unary("floor", function(x)
  return mtype(x) == "integer" and x or math.floor(x)
end))
def("math ceil", {ins="stream", out="value"}, unary("ceil", function(x)
  return mtype(x) == "integer" and x or math.ceil(x)
end))
local function domain(msg)
  fail("nu::shell::unsupported_input", "Unsupported input", msg)
end
def("math ln", {ins="stream", out="value"}, unary("ln", function(x)
  if not (x > 0) then
    domain("'ln' undefined for values outside the open interval (0, Inf).")
  end
  return math.log(x)
end))
def("math exp", {ins="stream", out="value"}, unary("exp", function(x)
  return math.exp(x)
end))
def("math log", {ins="stream", pos={"any"}, out="value"}, unary("log", function(x, fl, a)
  local b = a[1]
  if type(b) ~= "number" then
    throw("math log: expected a numeric base")
  end
  if not (b > 0 and b ~= 1 and b - b == 0) then
    domain("Base has to be a finite number greater than 0 and not equal to 1")
  end
  if not (x > 0) then
    domain("'math log' undefined for values outside the open interval (0, Inf).")
  end
  return math.log(x, b) + 0.0
end))
def("math sqrt",{ins="stream", out="value"}, unary("sqrt", function(x)
  if x < 0 then
    domain("Can't square root a negative number")
  end
  return math.sqrt(x)
end))
def("math round", {ins="stream", flags={precision={short="p", val="any"}}, out="value"}, unary("round", function(x, f)
  local p = f.precision
  if mtype(x) == "float" and (x ~= x or x == math.huge or x == -math.huge) then
    domain("cannot round non-finite number")
  end
  local function rnd(y)
    if y >= 0 then
      return math.floor(y + 0.5)
    end
    return -math.floor(-y + 0.5)
  end
  if p ~= nil then
    p = needint(p, "math round")
    local m, y = 10.0 ^ p, x * 10.0 ^ p
    if y >= 0 then
      return (math.floor(y + 0.5) + 0.0) / m
    end
    return -(math.floor(-y + 0.5) + 0.0) / m
  end
  if mtype(x) == "integer" then
    return x
  end
  local r = rnd(x)
  if mtype(r) ~= "integer" then
    r = r ~= r and 0 or (r > 0 and math.maxinteger or math.mininteger)
  end
  return r
end))
for _, op in ipairs{"abs", "ceil", "floor", "round", "sqrt", "avg", "sum", "product", "median", "min", "max", "mode", "variance", "stddev"} do
  C["math "..op].rest = "cellpath"
  if op == "abs" or op == "ceil" or op == "floor" or op == "round" or op == "sqrt" then
    C["math "..op].cellupdate = true
  end
end
def("seq", {ins="none", rest="any", out="stream"}, function(S, inp, a)
  for _, x in ipairs(a) do
    if type(x) ~= "number" then
      noconv(x, "float")
    end
  end
  local from, step, to
  if #a == 1 then
    from, step, to = a[1], 1, a[1]
  elseif #a == 2 then
    from, step, to = a[1], 1, a[2]
  elseif #a == 3 then
    from, step, to = a[1], a[2], a[3]
  else
    throw("seq: expected 1-3 arguments")
  end
  if step == 0 then
    fail("nu::shell::incorrect_value", "Incorrect value.", "increment cannot be 0")
  end
  -- Check each indexed value against the bound, without accumulating rounding error.
  if mtype(from) == "float" or mtype(to) == "float" then
    step = step + 0.0
  end
  local i = 0
  return N.stream(function()
    local cur = from + i * step
    if step > 0 and (cur > to or cur < from) or step < 0 and (cur < to or cur > from) then
      return nil
    end
    i = i + 1
    return cur
  end)
end)

return C
