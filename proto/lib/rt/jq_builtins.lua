-- SPDX-License-Identifier: MIT
-- rt/jq_builtins.lua: the jq builtins written in Lua (BUILTIN, filled through def and defv), for lib/rt/jq.lua;
-- the jq-defined ones are PRELUDE in jq.lua. The shared names go through J (rt/jq_value.lua). MIT
local J = R.need("jq_value")
local apply_format, arith, arith_own, badpath, BUILTIN = J.apply_format, J.arith, J.arith_own, J.badpath, J.BUILTIN
local cartesian, cmp, concat, ctrunc, ctx, delpaths = J.cartesian, J.cmp, J.concat, J.ctrunc, J.ctx, J.delpaths
local each, emitv, equal, err, ev, floor, getpath = J.each, J.emitv, J.equal, J.err, J.ev, J.floor, J.getpath
local huge, index, kind, M, make_number, msort = J.huge, J.index, J.kind, J.M, J.make_number, J.msort
local negate, newarr, newobj, notpath, NULL, num = J.negate, J.newarr, J.newobj, J.notpath, J.NULL, J.num
local oset, pathapp, paths_of, sanitize_utf8 = J.oset, J.pathapp, J.paths_of, J.sanitize_utf8
local setpath, setpath_own, sort_values, sorted_keys = J.setpath, J.setpath_own, J.sort_values, J.sorted_keys
local split_str, strlen, tdesc, tojson, truthy = J.split_str, J.strlen, J.tdesc, J.tojson, J.truthy
local unpack = J.unpack
---------------------------------------------------------------------------------------------------------------
-- builtins
---------------------------------------------------------------------------------------------------------------
local function def(name, f) BUILTIN[name] = f end
-- simple value builtin: f(input, a1, a2, ...) -> value ; args evaluated as cartesian product
local function defv(name, f)
  BUILTIN[name] = function(n, input, env, k, path, args)
    if #args == 0 then return emitv(k, path, f(input)) end
    -- jq evaluates the last argument in the outer loop for most C builtins; keep it simple: first arg outer
    return cartesian(args, input, env, function(vals) return emitv(k, path, f(input, unpack(vals, 1, #args))) end)
  end
end
M.BUILTIN = BUILTIN

def("empty/0", function() end)
def("select/1", function(n, input, env, k, path, args)
  return ev(args[1], input, env, function(v) if truthy(v) then return k(input, path) end end, nil)
end)
def("not/0", function(n, input, env, k, path) emitv(k, path, not truthy(input)) end)
def("error/0", function(n, input) err(input) end)
def("error/1", function(n, input, env, k, path, args) each(args[1], input, env, function(v) err(v) end) end)
def("path/1", function(n, input, env, k, path, args)
  paths_of(args[1], input, env, function(p) emitv(k, path, p) end)
end)
def("getpath/1", function(n, input, env, k, path, args)
  each(args[1], input, env, function(p)
    if kind(p) ~= "array" then err("Path must be specified as an array") end
    local v = getpath(input, p)
    if badpath(path) then notpath(path.bad) end
    if path then local np = newarr(); for i = 1, #path do np[i] = path[i] end; for i = 1, #p do np[#np + 1] = p[i] end; return k(v, np) end
    k(v)
  end)
end)
defv("setpath/2", function(input, p, v)
  if kind(p) ~= "array" then err("Path must be specified as an array") end
  return setpath(input, p, 1, v)
end)
defv("delpaths/1", function(input, ps)
  if kind(ps) ~= "array" then err("Paths must be specified as an array") end
  return delpaths(input, ps)
end)
def("del/1", function(n, input, env, k, path, args)
  local ps = newarr()
  paths_of(args[1], input, env, function(p) ps[#ps + 1] = p end)
  emitv(k, path, delpaths(input, ps))
end)
def("recurse/0", function(n, input, env, k, path)
  local function rec(v, p)
    k(v, p)
    -- (`..` is recurse(.[]?): nothing below a non-path)
    if badpath(p) then return end
    local kv = kind(v)
    if kv == "array" then for i = 1, #v do rec(v[i], pathapp(p, (i - 1) + 0.0)) end
    elseif kv == "object" then for _, key in ipairs(v.k) do rec(v.v[key], pathapp(p, key)) end end
  end
  rec(input, path)
end)
local function length_of(v)
  local kv = kind(v)
  if kv == "null" then return 0.0 elseif kv == "boolean" then err("boolean (" .. tostring(v) .. ") has no length")
  elseif kv == "number" then
    -- (fabs: a computed -0 is 0)
    if type(v) == "number" then return math.abs(v) end
    -- jv_number_abs: a literal keeps its digits
    if num(v) < 0 then return negate(v) end
    -- (-0 read from JSON: 0, as fabs)
    if num(v) == 0 and v.lit and v.lit:sub(1, 1) == "-" then return negate(v) end
    return v
  elseif kv == "string" then return strlen(v) + 0.0
  elseif kv == "array" then return #v + 0.0 else return #v.k + 0.0 end
end
defv("length/0", length_of)
-- the values of an array or object, as `.[]` gives them
local function values_of(v)
  local kv = kind(v)
  if kv == "array" then return v end
  if kv == "object" then local r = {}; for i, key in ipairs(v.k) do r[i] = v.v[key] end; return r end
  err("Cannot iterate over " .. tdesc(v))
end
-- `add`: one result built in place (arith_own), strings joined once
local function add_all(items)
  local own, acc, parts = { set = {} }, NULL, nil
  for i = 1, #items do
    local x = items[i]
    if parts and type(x) == "string" then parts[#parts + 1] = x
    else
      if parts then acc = concat(parts); parts = nil end
      if type(acc) == "string" and type(x) == "string" then parts = { acc, x }
      else acc = arith_own(own, "+", acc, x) end
    end
  end
  if parts then acc = concat(parts) end
  return acc
end
-- builtin.jq 1.8.2: def from_entries: map({ (.key // .Key // .name // .Name): if has("value") then .value else .Value end }) | add // {};
def("from_entries/0", function(n, input, env, k, path)
  local items, r = values_of(input), newobj()
  for i = 1, #items do
    local x = items[i]
    local key = index(x, "key")
    if not truthy(key) then key = index(x, "Key") end
    if not truthy(key) then key = index(x, "name") end
    if not truthy(key) then key = index(x, "Name") end
    if kind(key) ~= "string" then err("Cannot use " .. tdesc(key) .. " as object key") end
    local kx, hv = kind(x), false
    if kx == "object" then hv = x.v.value ~= nil
    elseif kx ~= "null" then err("Cannot check whether " .. kx .. " has a string key") end
    -- (a false value stays false)
    local v if hv then v = index(x, "value") else v = index(x, "Value") end
    oset(r, key, v)
  end
  return emitv(k, path, r)
end)
-- builtin.jq 1.8.2's fromstream and tostream, without the per-event object copies
def("fromstream/1", function(n, input, env, k, path, args)
  local x, e = NULL, false
  local own = { set = {} }
  return ev(args[1], input, env, function(i)
    if e then x, e, own.set = NULL, false, {} end
    if equal(length_of(i), 2.0) then
      local p = index(i, 0.0)
      e = equal(length_of(p), 0.0)
      if kind(p) ~= "array" then arith("+", newarr({ "x" }), p) end
      x = setpath_own(own, x, p, 1, index(i, 1.0))
    else
      e = equal(length_of(index(i, 0.0)), 1.0)
    end
    if e then return emitv(k, path, x) end
  end, nil)
end)
local function tostream(v, emit)
  local p = {}
  local function walk(x, depth)
    local kx = kind(x)
    local last
    if kx == "array" and #x > 0 then
      for i = 1, #x do p[depth + 1] = (i - 1) + 0.0; walk(x[i], depth + 1) end
      last = (#x - 1) + 0.0
    elseif kx == "object" and #x.k > 0 then
      local keys = table.move(x.k, 1, #x.k, 1, {})
      for _, key in ipairs(keys) do p[depth + 1] = key; walk(x.v[key], depth + 1) end
      last = keys[#keys]
    end
    local pa = newarr({ unpack(p, 1, depth) })
    if last == nil then return emit(newarr({ pa, x })) end
    pa[depth + 1] = last
    return emit(newarr({ pa }))
  end
  walk(v, 0)
end
M.tostream = tostream
def("tostream/0", function(n, input, env, k, path)
  tostream(input, function(e) return emitv(k, path, e) end)
end)
defv("utf8bytelength/0", function(v)
  if kind(v) ~= "string" then err(tdesc(v) .. " only strings have UTF-8 byte length") end
  return #v + 0.0
end)
local function keys_of(v, sorted)
  local kv = kind(v)
  if kv == "object" then return newarr(sorted and sorted_keys(v) or table.move(v.k, 1, #v.k, 1, {})) end
  if kv == "array" then local r = newarr(); for i = 1, #v do r[i] = (i - 1) + 0.0 end; return r end
  err(tdesc(v) .. " has no keys")
end
defv("keys/0", function(v) return keys_of(v, true) end)
defv("keys_unsorted/0", function(v) return keys_of(v, false) end)
defv("has/1", function(v, key)
  local kv, kk = kind(v), kind(key)
  if kv == "object" and kk == "string" then return v.v[key] ~= nil end
  if kv == "array" and kk == "number" then local x = num(key); return x >= 0 and x < #v end
  -- (jq 1.8: null has no keys)
  if kv == "null" then return false end
  err("Cannot check whether " .. kv .. " has a " .. kk .. " key")
end)
defv("type/0", function(v) return kind(v) end)
defv("tostring/0", function(v) return kind(v) == "string" and v or tojson(v) end)
defv("tojson/0", function(v) return tojson(v) end)
-- f_json_parse / f_tonumber: jv_parse_sized (jv_parse stops at a NUL); parse errors become jq errors
local function parse_or_err(text)
  local ok, r = pcall(M.parse_json, text)
  if not ok then
    if type(r) == "table" and r.parse then err(r.parse) end
    error(r, 0)
  end
  return r
end
defv("fromjson/0", function(v)
  if kind(v) ~= "string" then err(tdesc(v) .. " only strings can be parsed") end
  return parse_or_err(v)
end)
defv("tonumber/0", function(v)
  local kv = kind(v)
  if kv == "number" then return v end
  if kv == "string" and not v:find("\0", 1, true) then
    local r = make_number(v)
    if r then return r end
  end
  err(tdesc(v) .. " cannot be parsed as a number")
end)
defv("toboolean/0", function(v)
  if v == true or v == false then return v end
  if v == "true" then return true elseif v == "false" then return false end
  err(tdesc(v) .. " cannot be parsed as a boolean")
end)
defv("ascii_downcase/0", function(v)
  if kind(v) ~= "string" then err("explode input must be a string") end
  return (v:gsub("%u", string.lower))
end)
defv("ascii_upcase/0", function(v)
  if kind(v) ~= "string" then err("explode input must be a string") end
  return (v:gsub("%l", string.upper))
end)
defv("explode/0", function(v)
  if kind(v) ~= "string" then err("explode input must be a string") end
  local r = newarr(); for _, c in utf8.codes(sanitize_utf8(v)) do r[#r + 1] = c + 0.0 end; return r
end)
defv("implode/0", function(v)
  if kind(v) ~= "array" then err("implode input must be an array") end
  local out = {}
  for i = 1, #v do
    if kind(v[i]) ~= "number" or num(v[i]) ~= num(v[i]) then err(tdesc(v[i]) .. " can't be imploded, unicode codepoint needs to be numeric") end
    local d = num(v[i])
    local c = d >= 2^31 and 0x110000 or d <= -2^31 and -1 or ctrunc(d)
    if c > 0x10FFFF or c < 0 or (c >= 0xD800 and c <= 0xDFFF) then c = 0xFFFD end
    out[i] = utf8.char(c)
  end
  return concat(out)
end)
defv("split/1", function(v, sep)
  if kind(v) ~= "string" or kind(sep) ~= "string" then err("split input and separator must be strings") end
  return split_str(v, sep)
end)
-- builtin.jq 1.8.2: def join($x): reduce .[] as $i (null; (if .==null then "" else .+$x end) +
--   ($i | if type=="boolean" or type=="number" then tostring else .//"" end)) // "";
defv("join/1", function(v, sep)
  local items = values_of(v)
  if #items == 0 then return "" end
  local out, simple = {}, type(sep) == "string" or sep == NULL
  local acc
  for i = 1, #items do
    local x, kx = items[i], kind(items[i])
    if kx == "boolean" or kx == "number" then x = tojson(x) elseif kx == "null" then x = "" end
    if simple and type(x) == "string" then out[i] = x
    else
      -- (the general case: jq's additions, for their errors)
      -- (the first item: no separator yet, whatever its type)
      if i > 1 then acc = arith("+", acc or concat(out, sep == NULL and "" or sep, 1, i - 1), sep) else acc = "" end
      acc = arith("+", acc, x)
      for j = i + 1, #items do
        local y, ky = items[j], kind(items[j])
        if ky == "boolean" or ky == "number" then y = tojson(y) elseif ky == "null" then y = "" end
        acc = arith("+", arith("+", acc, sep), y)
      end
      return acc
    end
  end
  return concat(out, sep == NULL and "" or sep)
end)
local function strfn(name, f)
  defv(name, function(v, a)
    if kind(v) ~= "string" then return f(nil, a, v) end
    return f(v, a, v)
  end)
end
local function ltrimstr(v, x)
  if kind(v) ~= "string" or kind(x) ~= "string" then err("startswith() requires string inputs") end
  if v:sub(1, #x) == x then return v:sub(#x + 1) end
  return v
end
local function rtrimstr(v, x)
  if kind(v) ~= "string" or kind(x) ~= "string" then err("endswith() requires string inputs") end
  if #x > 0 and #v >= #x and v:sub(-#x) == x then return v:sub(1, #v - #x) end
  return v
end
local _ = strfn
defv("ltrimstr/1", ltrimstr)
defv("rtrimstr/1", rtrimstr)
defv("trimstr/1", function(v, x) return rtrimstr(ltrimstr(v, x), x) end)
defv("startswith/1", function(v, x)
  if kind(v) ~= "string" or kind(x) ~= "string" then err("startswith() requires string inputs") end
  return v:sub(1, #x) == x
end)
defv("endswith/1", function(v, x)
  if kind(v) ~= "string" or kind(x) ~= "string" then err("endswith() requires string inputs") end
  return #x == 0 or v:sub(-#x) == x
end)
-- jvp_codepoint_is_whitespace
local WSCP = { [0x20] = 1, [0x85] = 1, [0xA0] = 1, [0x1680] = 1, [0x2028] = 1, [0x2029] = 1, [0x202F] = 1, [0x205F] = 1, [0x3000] = 1 }
local function isws(c) return WSCP[c] or (c >= 9 and c <= 13) or (c >= 0x2000 and c <= 0x200A) end
local function trimfn(name, l, r)
  defv(name, function(v)
    if kind(v) ~= "string" then err("trim input must be a string") end
    local cps = {}
    for p, c in utf8.codes(v, true) do cps[#cps + 1] = { p, c } end
    local a, b = 1, #cps
    if l then while a <= b and isws(cps[a][2]) do a = a + 1 end end
    if r then while b >= a and isws(cps[b][2]) do b = b - 1 end end
    if a > b then return "" end
    local e = cps[b + 1] and cps[b + 1][1] - 1 or #v
    return v:sub(cps[a][1], e)
  end)
end
trimfn("trim/0", true, true); trimfn("ltrim/0", true, false); trimfn("rtrim/0", false, true)
defv("sort/0", function(v)
  if kind(v) ~= "array" then err(tdesc(v) .. " cannot be sorted, as it is not an array") end
  return sort_values(v)
end)
-- builtin.jq's `_X_by_impl(map([f]))` on what is not an array: map's error, or (an object) the impl's
local function by_nonarray(input, env, f, what)
  if kind(input) ~= "object" then err("Cannot iterate over " .. tdesc(input)) end
  local keys = newarr()
  for _, key in ipairs(input.k) do
    local ks = newarr()
    ev(f, input.v[key], env, function(x) ks[#ks + 1] = x end, nil)
    keys[#keys + 1] = ks
  end
  err(tdesc(input) .. " and " .. tdesc(keys) .. what)
end
local function by_impl(name, finish)
  def(name, function(n, input, env, k, path, args)
    if kind(input) ~= "array" then by_nonarray(input, env, args[1], " cannot be sorted, as they are not both arrays") end
    local keyed = {}
    for i = 1, #input do
      local ks = newarr()
      ev(args[1], input[i], env, function(x) ks[#ks + 1] = x end, nil)
      keyed[i] = { key = ks, v = input[i], i = i }
    end
    msort(keyed, function(a, b) local c = cmp(a.key, b.key); if c ~= 0 then return c end return a.i - b.i end)
    emitv(k, path, finish(keyed))
  end)
end
by_impl("sort_by/1", function(kd) local r = newarr(); for i, x in ipairs(kd) do r[i] = x.v end; return r end)
by_impl("group_by/1", function(kd)
  local r, cur, last = newarr(), nil, nil
  for _, x in ipairs(kd) do
    if cur and equal(last, x.key) then cur[#cur + 1] = x.v else cur = newarr({ x.v }); r[#r + 1] = cur; last = x.key end
  end
  return r
end)
by_impl("unique_by/1", function(kd)
  local r, last = newarr(), nil
  for i, x in ipairs(kd) do if i == 1 or not equal(last, x.key) then r[#r + 1] = x.v; last = x.key end end
  return r
end)
-- minmax_by: a scan in input order (the first of equal minima, the last of equal maxima)
local function minmax_by(name, is_min)
  def(name, function(n, input, env, k, path, args)
    if kind(input) ~= "array" then by_nonarray(input, env, args[1], " cannot be iterated over") end
    if #input == 0 then return emitv(k, path, NULL) end
    local best, bestkey
    for i = 1, #input do
      local ks = newarr()
      ev(args[1], input[i], env, function(x) ks[#ks + 1] = x end, nil)
      if i == 1 or ((cmp(ks, bestkey) < 0) == is_min) then best, bestkey = input[i], ks end
    end
    emitv(k, path, best)
  end)
end
minmax_by("min_by/1", true)
minmax_by("max_by/1", false)
defv("unique/0", function(v)
  if kind(v) ~= "array" then err(tdesc(v) .. " cannot be sorted, as it is not an array") end
  local s, r = sort_values(v), newarr()
  -- def unique: group_by(.) | map(.[0]): groups of jv_equal keys [x]
  local last
  for i = 1, #s do if i == 1 or not equal(newarr({ s[i] }), last) then r[#r + 1] = s[i]; last = newarr({ s[i] }) end end
  return r
end)
local function minmax(v, want)
  if kind(v) ~= "array" then err(tdesc(v) .. " and " .. tdesc(v) .. " cannot be iterated over") end
  if #v == 0 then return NULL end
  local best = v[1]
  for i = 2, #v do
    local c = cmp(v[i], best)
    if (want < 0 and c < 0) or (want > 0 and c >= 0) then best = v[i] end
  end
  return best
end
defv("min/0", function(v) return minmax(v, -1) end)
defv("max/0", function(v) return minmax(v, 1) end)
defv("reverse_native/0", function(v)
  local kv = kind(v)
  if kv == "string" then local cs = {}; for _, c in utf8.codes(v) do table.insert(cs, 1, utf8.char(c)) end; return concat(cs) end
  if kv == "null" then return newarr() end
  if kv ~= "array" then err("Cannot reverse " .. tdesc(v)) end
  local r = newarr(); for i = #v, 1, -1 do r[#r + 1] = v[i] end; return r
end)
-- jv_contains: below the top level, values of different kinds are simply not contained (jv_equal)
local function contains_in(a, b, depth)
  depth = depth or 0
  if depth > J.MAX_DEPTH then err("Containment check too deep") end
  local ka, kb = kind(a), kind(b)
  if ka ~= kb then return false end
  if ka == "object" then
    for _, key in ipairs(b.k) do
      if a.v[key] == nil or not contains_in(a.v[key], b.v[key], depth + 1) then return false end
    end
    return true
  elseif ka == "array" then
    for j = 1, #b do
      local found = false
      for i = 1, #a do if contains_in(a[i], b[j], depth + 1) then found = true break end end
      if not found then return false end
    end
    return true
  elseif ka == "string" then return a:find(b, 1, true) ~= nil end
  return equal(a, b)
end
-- f_contains: only the top-level kinds must agree (true and false are two kinds there, jq's)
local function contains(a, b)
  if kind(a) ~= kind(b) or (type(a) == "boolean" and a ~= b) then err(tdesc(a) .. " and " .. tdesc(b) .. " cannot have their containment checked") end
  return contains_in(a, b)
end
defv("contains/1", contains)
defv("inside/1", function(v, x) return contains(x, v) end)
-- builtin.jq 1.8.2: def add: add(.[]);
defv("add/0", function(v) return add_all(values_of(v)) end)
-- builtin.jq 1.8.2: _flatten($x): `$x != 0` decides, so a fractional depth never stops
local function flatten(v, depth)
  local items = values_of(v)
  local r = newarr()
  local function f(a, d)
    for i = 1, #a do
      local x = a[i]
      if kind(x) == "array" and not equal(d, 0.0) then f(x, arith("-", d, 1.0)) else r[#r + 1] = x end
    end
  end
  f(items, depth)
  return r
end
defv("flatten/0", function(v) return flatten(v, -1.0) end)
defv("flatten/1", function(v, d)
  if cmp(d, 0.0) < 0 then err("flatten depth must not be negative") end
  return flatten(v, d)
end)
-- range/2: jq's RANGE opcode (numbers only; the first output is $from itself); range/3: builtin.jq's
-- `if $by > 0 then $init|while(. < $upto; . + $by) elif $by < 0 then $init|while(. > $upto; . + $by) else empty end`
local function range(k, path, from, upto, by)
  if by == nil then
    if kind(from) ~= "number" or kind(upto) ~= "number" then err("Range bounds must be numeric") end
    local x, m = num(from), num(upto)
    if x >= m then return end
    emitv(k, path, from)
    x = x + 1
    while x < m do emitv(k, path, x + 0.0); x = x + 1 end
    return
  end
  local dir = cmp(by, 0.0)
  if dir == 0 then return end
  local x = from
  while (dir > 0 and cmp(x, upto) < 0) or (dir < 0 and cmp(x, upto) > 0) do
    emitv(k, path, x); x = arith("+", x, by)
  end
end
def("range/1", function(n, input, env, k, path, args)
  each(args[1], input, env, function(u) range(k, path, 0.0, u) end)
end)
def("range/2", function(n, input, env, k, path, args)
  each(args[1], input, env, function(a) each(args[2], input, env, function(b) range(k, path, a, b) end) end)
end)
def("range/3", function(n, input, env, k, path, args)
  each(args[1], input, env, function(a) each(args[2], input, env, function(b) each(args[3], input, env, function(c) range(k, path, a, b, c) end) end) end)
end)
local function mathfn(name, f)
  defv(name, function(v)
    if kind(v) ~= "number" then err(tdesc(v) .. " number required") end
    local x = num(v)
    local r = f(x)
    -- math.floor & co return Lua integers, which lose the sign of a zero: C's floor(-0.0), ceil(-0.5) are -0
    if math.type(r) == "integer" and r == 0 and (x < 0 or (x == 0 and 1 / x < 0)) then return -0.0 end
    -- not r + 0.0: -0.0 + 0.0 is +0 (sqrt(-0) is -0)
    return r * 1.0
  end)
end
mathfn("floor/0", math.floor); mathfn("ceil/0", math.ceil); mathfn("sqrt/0", math.sqrt); mathfn("fabs/0", math.abs)
-- the rest from the C library (core/mod_jqm.c), as jq's libm.h: NAME/0 on the input, NAME/2 and fma/3 on the
-- arguments (the input is ignored)
local LM = require("jqmath")
for _, name in ipairs({ "log", "log2", "log10", "log1p", "logb", "exp", "exp2", "exp10", "expm1", "significand", "sin",
    "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh", "asinh", "acosh", "atanh", "cbrt", "gamma", "lgamma",
    "tgamma", "erf", "erfc", "j0", "j1", "y0", "y1", "rint", "nearbyint", "round", "trunc" }) do
  mathfn(name .. "/0", LM.f1[name])
end
local function numarg(a) if kind(a) ~= "number" then err(tdesc(a) .. " number required") end return num(a) end
for _, name in ipairs({ "pow", "atan2", "copysign", "drem", "fdim", "fmax", "fmin", "fmod", "hypot", "nextafter",
    "nexttoward", "remainder", "scalb", "scalbln", "ldexp", "jn", "yn" }) do
  local f = LM.f2[name]
  defv(name .. "/2", function(_, a, b) return f(numarg(a), numarg(b)) end)
end
defv("fma/3", function(_, a, b, c) return LM.fma(numarg(a), numarg(b), numarg(c)) end)
local function pair(f) return function(v) local a, b = f(numarg(v)); return newarr({ a, b }) end end
defv("frexp/0", pair(LM.frexp)); defv("modf/0", pair(LM.modf)); defv("lgamma_r/0", pair(LM.lgamma_r))
defv("infinite/0", function() return huge end)
defv("nan/0", function() return 0 / 0 end)
defv("isinfinite/0", function(v) if kind(v) ~= "number" then err(tdesc(v) .. " number required") end local x = num(v); return x == huge or x == -huge end)
defv("isnan/0", function(v) if kind(v) ~= "number" then err(tdesc(v) .. " number required") end local x = num(v); return x ~= x end)
defv("isnormal/0", function(v) if kind(v) ~= "number" then err(tdesc(v) .. " number required") end local x = math.abs(num(v)); return x == x and x ~= huge and x >= 2.2250738585072014e-308 end)
defv("now/0", function() local sec, _, us = vp.wall() return sec + us / 1000000 end)
defv("input_filename/0", function() local f = ctx().filename; if type(f) == "function" then f = f() end return f or NULL end)
defv("builtins/0", function() local r = newarr(); for key in pairs(M.JQ18) do r[#r + 1] = key end; return r end)
-- jv_string_indexes: byte matches, reported as codepoint offsets (jvp_utf8_decode_length steps)
local function strindices(v, x)
  local r = newarr()
  if x == "" then return r end
  local i, lp, n = 1, 1, 0
  while true do
    local a = v:find(x, i, true)
    if not a then break end
    while lp < a do
      local c = v:byte(lp)
      lp = lp + ((c < 0x80) and 1 or (c & 0xE0 == 0xC0) and 2 or (c & 0xF0 == 0xE0) and 3 or 4)
      n = n + 1
    end
    r[#r + 1] = n + 0.0; i = a + 1
  end
  return r
end
defv("_strindices/1", function(v, x)
  if kind(v) ~= "string" then err(tdesc(v) .. " cannot be searched, as it is not a string") end
  if kind(x) ~= "string" then err(tdesc(x) .. " is not a string") end
  return strindices(v, x)
end)
local function indices(v, x)
  local kv, kx = kind(v), kind(x)
  if kv == "null" then return NULL end
  if kv == "string" and kx == "string" then
    if x == "" then return NULL end
    return strindices(v, x)
  end
  if kv == "array" and kx == "array" then return index(v, x) end
  if kv == "array" then return index(v, newarr({ x })) end
  err("Cannot determine indices of " .. tdesc(x) .. " in " .. tdesc(v))
end
defv("indices/1", indices)
defv("index/1", function(v, x) local r = indices(v, x); if r == NULL or #r == 0 then return NULL end return r[1] end)
defv("rindex/1", function(v, x) local r = indices(v, x); if r == NULL or #r == 0 then return NULL end return r[#r] end)
defv("tojson/0", tojson)
defv("env/0", function() return M.environ() end)
defv("halt/0", function() error({ jqerr = NULL, halt = 0 }, 0) end)
def("halt_error/0", function(n, input) error({ jqerr = input, halt = 5 }, 0) end)
def("halt_error/1", function(n, input, env, k, path, args)
  each(args[1], input, env, function(code)
    if kind(code) ~= "number" then err(tdesc(input) .. " halt_error/1: number required") end
    error({ jqerr = input, halt = floor(num(code)) }, 0)
  end)
end)
-- input/inputs (jq 1.7.1 f_input): a parse error of the input is a jq error with the parser's message; at the
-- end of the input, `input` raises "break" (which `inputs` turns into its end)
local function read_input()
  if not ctx().next_input then return nil end
  local ok, v = pcall(ctx().next_input)
  if not ok then
    if type(v) == "table" and v.parse then err(v.parse) end
    error(v, 0)
  end
  return v
end
def("input/0", function(n, input, env, k, path)
  local v = read_input()
  if v == nil then err("break") end
  emitv(k, path, v)
end)
def("inputs/0", function(n, input, env, k, path)
  while true do
    local v = read_input()
    if v == nil then return end
    emitv(k, path, v)
  end
end)
-- debug: the output options without pretty-printing (-S and -a apply); stderr: strings raw, else compact JSON
def("debug/0", function(n, input, env, k, path)
  ctx().err(M.dump(newarr({ "DEBUG:", input }), ctx().debug_opts or { indent = 0 }) .. "\n"); k(input, path)
end)
def("stderr/0", function(n, input, env, k, path)
  ctx().err(kind(input) == "string" and input or tojson(input)); k(input, path)
end)
def("first/1", function(n, input, env, k, path, args)
  local token, got, gv, gp = {}, false, nil, nil
  local ok, e = pcall(ev, args[1], input, env, function(v, p) got, gv, gp = true, v, p; error({ brk = token }, 0) end, path)
  if not ok and not (type(e) == "table" and e.brk == token) then error(e, 0) end
  if got then k(gv, gp) end
end)
def("last/1", function(n, input, env, k, path, args)
  local got, gv, gp = false, nil, nil
  -- (jq's gen_last_1 keeps the value in a variable: not a path)
  ev(args[1], input, env, function(v) got, gv = true, v end, nil)
  if got then emitv(k, path, gv) end
end)
-- Forward the generator's paths, including when nth takes the first remaining item.
def("skip/2", function(n, input, env, k, path, args)
  return each(args[1], input, env, function(count)
    local sign = cmp(count, make_number("0"))
    if sign < 0 then err("skip doesn't support negative count") end
    if sign == 0 then return ev(args[2], input, env, k, path) end
    return ev(args[2], input, env, function(v, p)
      count = arith("-", count, 1.0)
      if count < 0 then return k(v, p) end
    end, path)
  end)
end)
def("limit/2", function(n, input, env, k, path, args)
  each(args[1], input, env, function(lim)
    -- builtin.jq: `if $n > 0 then ... foreach (. - 1) ... elif $n == 0 then empty else error(...)`
    if kind(lim) ~= "number" then
      if cmp(lim, 0.0) <= 0 then err("limit doesn't support negative count") end
      return ev(args[2], input, env, function() arith("-", lim, 1.0) end, nil)
    end
    local max = num(lim)
    if max < 0 or max ~= max then err("limit doesn't support negative count") end
    if max == 0 then return end
    local token, count = {}, 0
    local ok, e = pcall(ev, args[2], input, env, function(v, p)
      count = count + 1
      local ok2, e2 = pcall(k, v, p)
      if not ok2 then error({ passthru = e2 }, 0) end
      if count >= max then error({ brk = token }, 0) end
    end, path)
    if not ok then
      if type(e) == "table" and e.passthru then error(e.passthru, 0) end
      if not (type(e) == "table" and e.brk == token) then error(e, 0) end
    end
  end)
end)
def("isempty/1", function(n, input, env, k, path, args)
  local token, any = {}, false
  local ok, e = pcall(ev, args[1], input, env, function() any = true; error({ brk = token }, 0) end, nil)
  if not ok and not (type(e) == "table" and e.brk == token) then error(e, 0) end
  emitv(k, path, not any)
end)
J.def = def
R.need("jq_regex")
defv("format/1", function(v, f)
  if kind(f) ~= "string" then err(tdesc(f) .. " is not a valid format") end
  return apply_format(f, v)
end)
defv("bsearch/1", function(v, x)
  if kind(v) ~= "array" then err(tdesc(v) .. " cannot be searched from") end
  local lo, hi = 0, #v
  while lo < hi do
    local mid = lo + (hi - lo) // 2
    local c = cmp(x, v[mid + 1])
    if c == 0 then return mid + 0.0 elseif c < 0 then hi = mid else lo = mid + 1 end
  end
  return (-1 - lo) + 0.0
end)
defv("input_line_number/0", function()
  local l = ctx().line
  if type(l) == "function" then l = l() end
  return (l or 0) + 0.0
end)
J.defv = defv
R.need("jq_time")
return J
