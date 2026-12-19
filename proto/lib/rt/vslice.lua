-- SPDX-License-Identifier: MIT
-- rt/vslice.lua: nu slicing and windows. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, NULL, throw, fail, list, rec = H.N, H.NULL, H.throw, H.fail, H.list, H.rec
local rset, mtype, C, def, VT, badinput = H.rset, H.mtype, H.C, H.def, H.VT, H.badinput
local needclosure, needint, intrange, isrec, isstream, islist = H.needclosure, H.needint, H.intrange, H.isrec, H.isstream, H.islist
local call, val, topath = H.call, H.val, H.topath

-- slicing ---------------------------------------------------------------------------------------------
-- the input of a slicing command as nu checks it at run time: an external's bytes are binary (a stream), a
-- list, stream, binary or (where ok) range passes, anything else is nu's only_supports_this_input_type
local function slicein(inp, what, range)
  if type(inp) == "table" then
    local t = inp.t
    if t == "bytes" and not inp.asstring then
      return {t="bin", s=inp.val or N.bytes_all(inp), stream=true}
    end
    if t == "list" or t == "stream" or t == "bin" or (range and t == "range") then
      return inp
    end
  end
  fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "only "..what.." input data is supported")
end
local function needpos(n)
  if n < 0 then
    fail("nu::shell::needs_positive_value", "Negative value passed when positive one is required", "use a positive value")
  end
  return n
end
local function nonzero(n, why)
  if n == 0 then
    fail("nu::shell::incorrect_value", "Incorrect value.", why)
  end
  return n
end
local function take_n(inp, n)
  local nx, c = N.iter(inp)
  local k = 0
  return N.stream(function()
    if k >= n then
      if c then
        c()
        c = nil
      end
      return nil
    end
    local v = nx()
    if v == nil then
      return nil
    end
    k = k + 1
    return v
  end,
    function()
    if c then
      c()
    end
  end)
end
def("first", {ins="stream", pos={"int?"}, out="any"}, function(S, inp, a)
  inp = slicein(inp, "list<any>, binary, and range", true)
  if inp.t == "bin" then
    if a[1] == nil then
      if inp.s == "" then
        return NULL
      end
      return inp.s:byte(1)
    end
    return {t="bin", s=inp.s:sub(1, needpos(needint(a[1], "first"))), stream=inp.stream}
  end
  local ts = inp.t == "stream" and inp.ts
  if a[1] == nil then
    if ts then
      return VT().first(inp)
    end
    local nx, c = N.iter(inp)
    local v = nx()
    if c then
      c()
    end
    if v == nil then
      return NULL
    end
    return v
  end
  local n = needint(a[1], "first")
  if n < 0 then
    fail("nu::shell::needs_positive_value", "Negative value passed when positive one is required", "use a positive value")
  end
  if ts then
    return VT().take(inp, n)
  end
  -- Preserve the eager list shape of a decoded JSON array.
  local files = S.nupipe and S.nupipe.files
  if islist(inp) and files and files.decoded == "list" then
    return N.collect(take_n(inp, n))
  end
  return take_n(inp, n)
end)
C.take = {name="take", ins="stream", pos={"any"}, out="stream", fn=function(S, inp, a)
  inp = slicein(inp, "table, list<any>, binary, and range", true)
  local n = needpos(needint(a[1], "take"))
  if inp.t == "bin" then
    return {t="bin", s=inp.s:sub(1, n), stream=inp.stream}
  end
  if inp.t == "stream" and inp.ts then
    return VT().take(inp, n)
  end
  return take_n(inp, n)
end}
def("last", {ins="any", pos={"any"}, out="any"}, function(S, inp, a)
  inp = slicein(inp, "list<any>, binary, and range", true)
  if inp.t == "bin" then
    if a[1] == nil then
      if inp.s == "" then
        return NULL
      end
      return inp.s:byte(-1)
    end
    local n = needpos(needint(a[1], "last"))
    return {t="bin", s=n == 0 and "" or inp.s:sub(-n), stream=inp.stream}
  end
  if inp.t == "stream" and inp.ts then
    return VT().last(inp, a[1] ~= nil and needpos(needint(a[1], "last")) or nil)
  end
  inp = N.collect(inp)
  if a[1] == nil then
    if #inp == 0 then
      return NULL
    end
    return inp[#inp]
  end
  local n = needpos(needint(a[1], "last"))
  local o = list()
  for i = math.max(1, #inp - n + 1), #inp do
    o[#o + 1] = inp[i]
  end
  return o
end)
def("skip", {ins="stream", pos={"any"}, out="stream"}, function(S, inp, a)
  inp = slicein(inp, "table, binary, and list<any>")
  local n = a[1] == nil and 1 or needpos(needint(a[1], "skip"))
  if inp.t == "bin" then
    return {t="bin", s=inp.s:sub(n + 1), stream=inp.stream}
  end
  if inp.t == "stream" and inp.ts then
    return VT().skip(inp, n)
  end
  local nx, c = N.iter(inp)
  local skipped = false
  return N.stream(function()
    if not skipped then
      skipped = true
      for _ = 1, n do
        if nx() == nil then
          return nil
        end
      end
    end
    return nx()
  end, c)
end)
-- Positions are zero-based. Stop before asking the producer for a row past the last one needed.
local function positions(inp, last, keep)
  if not (islist(inp) or isstream(inp) or type(inp) == "table" and inp.t == "range") then
    badinput(inp, "list or table")
  end
  local nx, close = N.iter(inp)
  local i = -1
  local out = N.stream(function()
    while i < last do
      local v = nx()
      if v == nil then
        return nil
      end
      i = i + 1
      if keep(i) then
        return v
      end
    end
  end, close)
  if islist(inp) then
    return N.collect(out)
  end
  return out
end
def("drop nth", {ins="stream", rest="any", out="list"}, function(S, inp, a)
  local gone, ranges, last = {}, {}, math.huge
  for _, x in ipairs(a) do
    if mtype(x) == "integer" then
      gone[x] = true
    elseif type(x) == "table" and x.t == "range" then
      if x.fl then
        fail("nu::shell::unsupported_input", "Unsupported input", "drop nth: expected int ranges")
      end
      local lo, hi = x.from or 0, x.to
      if lo < 0 or hi and (hi < lo or x.excl and hi == lo) then
        fail("nu::shell::unsupported_input", "Unsupported input", "drop nth: expected increasing row numbers")
      end
      if hi then
        ranges[#ranges + 1] = {lo, x.excl and hi - 1 or hi}
      else
        last = math.min(last, lo - 1)
      end
    else
      throw("drop nth: expected row numbers, got "..N.typeof(x))
    end
  end
  return positions(inp, last, function(i)
    if gone[i] then
      return false
    end
    for _, r in ipairs(ranges) do
      if i >= r[1] and i <= r[2] then
        return false
      end
    end
    return true
  end)
end)
def("drop", {ins="any", pos={"any"}, out="list"}, function(S, inp, a)
  inp = slicein(inp, "table, list<any>, and binary")
  local n = a[1] == nil and 1 or needpos(needint(a[1], "drop"))
  if inp.t == "bin" then
    return N.bin(inp.s:sub(1, math.max(#inp.s - n, 0)))
  end
  inp = N.collect(inp)
  local o = list()
  for i = 1, #inp - n do
    o[i] = inp[i]
  end
  return o
end)
for _, nm in ipairs{"take while", "take until", "skip while", "skip until"} do
  local verb, kind = nm:match("(%a+) (%a+)")
  def(nm, {ins="stream", pos={"closure"}, out="stream"}, function(S, inp, a)
    local cl = needclosure(a[1], nm)
    local nx, c = N.iter(inp)
    local done = false
    return N.stream(function()
      while true do
        local v = nx()
        if v == nil then
          return nil
        end
        if verb == "take" then
          if done then
            return nil
          end
          local r = val(call(cl, v)) == true
          if kind == "until" then
            r = not r
          end
          if r then
            return v
          end
          done = true
          if c then
            c()
            c = nil
          end
          return nil
        else
          if done then
            return v
          end
          local r = val(call(cl, v)) == true
          if kind == "until" then
            r = not r
          end
          if not r then
            done = true
            return v
          end
        end
      end
    end, c)
  end)
end
def("slice", {ins="stream", pos={"any"}, out="list"}, function(S, inp, a)
  local r = a[1]
  if not (type(r) == "table" and r.t == "range") then
    throw("slice: expected a range")
  end
  intrange(r)
  local from, to = r.from or 0, r.to
  if (isstream(inp) or type(inp) == "table" and inp.t == "range") and from >= 0 and (not to or to >= 0) then
    local last = to and (r.excl and to - 1 or to) or math.huge
    return positions(inp, last, function(i)
      return i >= from
    end)
  end
  inp = N.collect(val(inp))
  local n = #inp
  if from < 0 then
    from = n + from
  end
  if to == nil then
    to = n - 1
  elseif to < 0 then
    to = n + to
  end
  if r.excl and r.to ~= nil then
    to = to - 1
  end
  local o = list()
  for i = math.max(from, 0), math.min(to, n - 1) do
    o[#o + 1] = inp[i + 1]
  end
  return o
end)
def("collect", {ins="stream", pos={"closure"}, out="any"}, function(S, inp, a)
  local l = val(inp)
  if not (type(l) == "table" and l.t == "range") then
    l = N.collect(l)
  end
  -- Collecting a fallback after an ignored error cannot complete the failed read.
  N.collectfiles(S.nupipe)
  if a[1] ~= nil then
    return val(needclosure(a[1], "collect").f(l, l))
  end
  return l
end)
def("every", {ins="stream", pos={"any"}, flags={skip={short="s"}}, out="stream"}, function(S, inp, a, f)
  local n = needpos(needint(a[1], "every"))
  local nx, c = N.iter(inp)
  local i = -1
  local keep = not f.skip
  return N.stream(function()
    while true do
      local v = nx()
      if v == nil then
        return nil
      end
      i = i + 1
      if (n == 0 or i % n == 0) == keep then
        return v
      end
    end
  end, c)
end)
def("chunk-by", {ins="stream", pos={"closure"}, out="stream"}, function(S, inp, a)
  local cl = needclosure(a[1], "chunk-by")
  local nx, close = N.iter(inp)
  local group, key
  return N.stream(function()
    while true do
      local item = nx()
      if item == nil then
        local last = group
        group = nil
        return last
      end
      local k = val(call(cl, item))
      if group and N.eq(k, key) then
        group[#group + 1] = item
      else
        local prev = group
        group, key = list{item}, k
        if prev then
          return prev
        end
      end
    end
  end, close)
end)
def("generate", {ins="stream", pos={"closure", "any"}, out="stream"}, function(S, inp, a)
  local cl = needclosure(a[1], "generate")
  local state = a[2]
  local nx, close
  if not N.isnull(inp) then
    nx, close = N.iter(inp)
    if N.isnull(state) then
      state = nil
    end
  elseif state == nil then
    state = NULL
  end
  local done = false
  return N.stream(function()
    while not done do
      local r
      if nx then
        local item = nx()
        if item == nil then
          done = true
          return nil
        end
        r = val(cl.f(NULL, item, state))
      else
        r = val(cl.f(state, state))
      end
      if not isrec(r) then
        done = true
        return nil
      end
      if r.v.next ~= nil then
        state = r.v.next
      else
        done = true
      end
      if r.v.out ~= nil then
        return r.v.out
      end
    end
  end, close)
end)
def("length", {ins="stream", out="value"}, function(S, inp)
  if inp == nil or inp == NULL then
    return 0
  end
  if type(inp) == "table" and inp.t == "list" then
    return #inp
  end
  if type(inp) == "table" and inp.t == "stream" and inp.ts then
    return VT().length(inp)
  end
  if type(inp) == "table" and inp.t == "bin" then
    return #inp.s
  end
  if type(inp) == "table" and (inp.t == "stream" or inp.t == "range") then
    local nx, c = N.iter(inp)
    local n = 0
    while nx() ~= nil do
      n = n + 1
    end
    if c then
      c()
    end
    return n
  end
  throw("Command does not support "..N.describe(val(inp)).." input.")
end)
def("reverse", {ins="any", out="list"}, function(S, inp)
  if type(inp) == "table" and inp.t == "bytes" then
    throw("unsupported: reverse of an external's output")
  end
  if not (type(inp) == "table" and (inp.t == "list" or inp.t == "stream")) then
    slicein(NULL, "list<any>")
  end
  inp = N.collect(inp)
  local o = list()
  for i = #inp, 1, -1 do
    o[#o + 1] = inp[i]
  end
  return o
end)
def("append", {ins="stream", pos={"any"}, out="stream"}, function(S, inp, a)
  local nx, c = N.iter(inp)
  local second, state = nil, 1
  local extra = a[1]
  return N.stream(function()
    if state == 1 then
      local v = nx()
      if v ~= nil then
        return v
      end
      state = 2
      second = N.iter(extra)
    end
    return second()
  end, c)
end)
def("prepend", {ins="stream", pos={"any"}, out="stream"}, function(S, inp, a)
  local first, nx, c = N.iter(a[1]), nil, nil
  nx, c = N.iter(inp)
  local state = 1
  return N.stream(function()
    if state == 1 then
      local v = first()
      if v ~= nil then
        return v
      end
      state = 2
    end
    return nx()
  end, c)
end)
-- flatten, after nu's flat_value: a record cell spreads its columns into the row (a clashing name becomes
-- parent_child), a list cell gives one row per item, and with --all a table cell gives one row per inner record
local function twice(k)
  fail("nu::shell::column_defined_twice", "Record field or table column used twice: "..k, "field redefined here")
end
local function flat_value(cols, item, all)
  if islist(item) then
    return item
  end
  if not isrec(item) then
    return {item}
  end
  local want = {}
  for _, c in ipairs(cols) do
    want[c] = true
  end
  local function need(k)
    return #cols == 0 or want[k]
  end
  local function allrecs(l)
    for j = 1, #l do
      if not isrec(l[j]) then
        return false
      end
    end
    return true
  end
  local retained = {}
  for _, k in ipairs(item.k) do
    local x = item.v[k]
    local will = (isrec(x) and need(k)) or (islist(x) and all and allrecs(x) and need(k))
    if not will then
      retained[k] = true
    end
  end
  local reserved = {}
  for _, k in ipairs(item.k) do
    local x = item.v[k]
    if isrec(x) and need(k) then
      for _, c in ipairs(x.k) do
        if retained[c] then
          reserved[k.."_"..c] = true
        end
      end
    end
  end
  local out = rec()
  local function put(r, k, v)
    if r.v[k] ~= nil then
      twice(k)
    end
    rset(r, k, v)
  end
  local inner
  for idx, k in ipairs(item.k) do
    local x = item.v[k]
    if isrec(x) then
      if need(k) then
        for _, c in ipairs(x.k) do
          local name = (out.v[c] ~= nil or retained[c] or reserved[c]) and k.."_"..c or c
          put(out, name, x.v[c])
        end
      else
        put(out, k, x)
      end
    elseif islist(x) then
      if need(k) and inner then
        throw("can only flatten one inner list at a time. tried flattening more than one column with inner lists... but is flattened already")
      end
      if all and allrecs(x) then
        if need(k) then
          inner = {kind="rows", recs=x, col=k, at=idx - 1}
        else
          put(out, k, x)
        end
      elseif #cols > 0 then
        if want[k] then
          inner = {kind="entries", items=x, col=k, at=idx - 1}
        else
          put(out, k, x)
        end
      else
        inner = {kind="entries", items=x, col=k, at=idx - 1}
      end
    else
      put(out, k, x)
    end
  end
  if not inner then
    return {out}
  end
  local o = {}
  if inner.kind == "entries" then
    for _, e in ipairs(inner.items) do
      local r, i = rec(), 0
      for _, k in ipairs(out.k) do
        if i == inner.at then
          put(r, inner.col, e)
        end
        put(r, k, out.v[k])
        i = i + 1
      end
      if i == inner.at then
        put(r, inner.col, e)
      end
      o[#o + 1] = r
    end
  else
    for _, ir in ipairs(inner.recs) do
      local r, i = rec(), 0
      local function spread()
        for _, c in ipairs(ir.k) do
          put(r, (r.v[c] ~= nil or out.v[c] ~= nil) and inner.col.."_"..c or c, ir.v[c])
        end
      end
      for _, k in ipairs(out.k) do
        if i == inner.at then
          spread()
        end
        put(r, k, out.v[k])
        i = i + 1
      end
      if i == inner.at then
        spread()
      end
      o[#o + 1] = r
    end
  end
  return o
end
def("flatten", {ins="stream", rest="cellpath", flags={all={}}, out="list"}, function(S, inp, a, f)
  local cols = {}
  for i, p in ipairs(a) do
    cols[i] = tostring(topath(p)[1].k)
  end
  if isstream(inp) then
    local nx, close = N.iter(inp)
    local batch, i = {}, 1
    return N.stream(function()
      while i > #batch do
        local row = nx()
        if row == nil then
          return nil
        end
        batch, i = flat_value(cols, row, f.all), 1
      end
      i = i + 1
      return batch[i - 1]
    end, close)
  end
  inp = N.collect(val(inp))
  if isrec(inp) then
    inp = list{inp}
  end
  local o = list()
  for i = 1, #inp do
    for _, r in ipairs(flat_value(cols, inp[i], f.all)) do
      o[#o + 1] = r
    end
  end
  return o
end)
-- Keep only the previous window. Skip any gap on demand so early close does not pull another row.
local function windows(inp, n, stride, remainder)
  local nx, close = N.iter(inp)
  local prev, eof
  local out = N.stream(function()
    local w = list()
    if prev then
      if stride < #prev then
        table.move(prev, stride + 1, #prev, 1, w)
      end
      for i = #prev + 1, stride do
        if eof or nx() == nil then
          return nil
        end
      end
    end
    while #w < n and not eof do
      local x = nx()
      if x == nil then
        eof = true
      else
        w[#w + 1] = x
      end
    end
    if #w == 0 or (#w < n and not remainder) then
      return nil
    end
    prev = w
    return w
  end, close)
  if isstream(inp) then
    return out
  end
  return N.collect(out)
end
def("window", {ins="stream", pos={"any"}, flags={stride={short="s", val="any"}, remainder={short="r"}}, out="list"}, function(S, inp, a, f)
  local n = nonzero(needpos(needint(a[1], "window")), "use a value other than 0")
  local st = f.stride == nil and 1 or nonzero(needpos(needint(f.stride, "window")), "use a value other than 0")
  return windows(inp, n, st, f.remainder)
end)
def("chunks", {ins="any", pos={"any"}, out="list"}, function(S, inp, a)
  -- binary: chunks of bytes
  if type(inp) == "table" and inp.t == "bin" then
    local n = nonzero(needpos(needint(a[1], "chunks")), "`chunk_size` cannot be zero")
    local o = list()
    if n > 0 then
      for i = 1, #inp.s, n do
        o[#o + 1] = N.bin(inp.s:sub(i, i + n - 1))
      end
    end
    return o
  end
  local n = nonzero(needpos(needint(a[1], "chunks")), "`chunk_size` cannot be zero")
  return windows(inp, n, n, true)
end)

return {
  needpos = needpos, positions = positions, twice = twice
}
