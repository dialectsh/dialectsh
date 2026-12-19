-- SPDX-License-Identifier: MIT
-- rt/vcommon.lua: nu shared command helpers. Loaded by rt/vcmds.lua.

local N = R.need("value")
local NULL, throw, fail, list, rec, rset = N.NULL, N.throw, N.fail, N.list, N.rec, N.rset
local mtype, concat = math.type, table.concat
local C = {}
N.C = C

local function def(name, o, fn)
  o.name = name
  o.fn = fn
  o.ins = o.ins or "any"
  o.pos = o.pos or {}
  C[name] = o
end
-- the table adapter (rt/vtable.lua), loaded on first use: table commands run on the shared store where nu's rules
-- and the store's agree, and otherwise keep their code below
local VT_
local function VT()
  VT_ = VT_ or R.need("vtable")
  return VT_
end
local function isclosure(v)
  return type(v) == "table" and v.t == "closure"
end
-- x cannot be converted to the type ty (help: nu's hint, if any)
local function noconv(x, ty, help)
  fail("nu::shell::cant_convert", "Can't convert to "..ty..".", "can't convert "..N.describe(x).." to "..ty, help)
end
N.noconv = noconv
-- a command given input it does not take (what: nu's list of the input types it does take)
local function badinput(x, what)
  fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "only "..what.." input data is supported", nil, {{"input_type", N.describe(x)}})
end
N.badinput = badinput
local function needclosure(v, who)
  if not isclosure(v) then
    noconv(v, "Closure")
  end
  return v
end
local function needint(v, who)
  if mtype(v) ~= "integer" then
    noconv(v, "int")
  end
  return v
end
-- a range used as row or character positions must be an int range
local function intrange(r)
  if r.fl then
    fail("nu::shell::type_mismatch", "Type mismatch.", "expected an int range")
  end
  return r
end
local function needstr(v, who)
  if type(v) ~= "string" then
    noconv(v, "string")
  end
  return v
end
local function isrec(v)
  return type(v) == "table" and v.t == "rec"
end
local function isstream(v)
  return type(v) == "table" and v.t == "stream"
end
local function islist(v)
  return type(v) == "table" and v.t == "list"
end
-- closure(item) with $in = item
local function call(cl, a, b, c)
  return cl.f(a, a, b, c)
end
local function val(x)
  return N.val(x)
end
local function topath(v)
  if type(v) == "table" and v.t == "cpv" then
    return v.path
  end
  if type(v) == "string" then
    return {{k=v}}
  end
  if mtype(v) == "integer" then
    return {{k=v}}
  end
  throw("expected a cell path, got "..N.typeof(v))
end
N.topath = topath
local function pathstr(p)
  local o = {}
  for i, e in ipairs(p) do
    o[i] = tostring(e.k)
  end
  return concat(o, ".")
end
-- scalar commands map over lists
local function mapover(v, f)
  if isstream(v) then
    return N.map(v, f)
  end
  v = val(v)
  if islist(v) then
    local o = list()
    for i = 1, #v do
      o[i] = f(v[i])
    end
    return o
  end
  return f(v)
end
-- Pull the source outside the protected call. Under do -i only a failed
-- row becomes null, including when a later command pulls it.
local function maprows(S, inp, convert)
  return N.map(inp, function(r)
    if not S.nupipe or S.nuignore_errors ~= S.nupipe then
      return convert(r)
    end
    local ok, v = pcall(convert, r)
    if ok then
      return v
    end
    if type(v) ~= "table" or v.k ~= "err" or v.unsup then
      error(v, 0)
    end
    if S.nupipe.files then
      S.nupipe.files.failed = true
    end
    return NULL
  end)
end
local function stable_sort(t, lt)
  local n = #t
  local idx = {}
  for i = 1, n do
    idx[i] = i
  end
  table.sort(idx, function(a, b)
    if lt(t[a], t[b]) then
      return true
    end
    if lt(t[b], t[a]) then
      return false
    end
    return a < b
  end)
  local o = {}
  for i = 1, n do
    o[i] = t[idx[i]]
  end
  return o
end

local function cachedVT()
  return VT_
end

return {
  N = N, NULL = NULL, throw = throw, fail = fail, list = list,
  rec = rec, rset = rset, mtype = mtype, concat = concat, C = C,
  def = def, VT = VT, cachedVT = cachedVT, isclosure = isclosure, noconv = noconv,
  badinput = badinput, needclosure = needclosure, needint = needint, intrange = intrange, needstr = needstr,
  isrec = isrec, isstream = isstream, islist = islist, call = call, val = val,
  topath = topath, pathstr = pathstr, mapover = mapover, maprows = maprows, stable_sort = stable_sort
}
