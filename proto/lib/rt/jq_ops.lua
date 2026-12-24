-- SPDX-License-Identifier: MIT
-- rt/jq_ops.lua: operations on jq values for lib/rt/jq.lua: error-message forms, ordering and equality, sorting,
-- arithmetic, indexing and slices, paths (getpath, setpath, delpaths); the shared names go through J
-- (rt/jq_value.lua). MIT
local J = R.need("jq_value")
local acopy, err, floor, kind, LNUM, M, newarr = J.acopy, J.err, J.floor, J.kind, J.LNUM, J.M, J.newarr
local newobj, NULL, num, ocopy, oset = J.newobj, J.NULL, J.num, J.ocopy, J.oset
local sorted_keys, tojson = J.sorted_keys, J.tojson
-- error-message form of a value: jq 1.8 jv_dump_string_trunc into a 30-byte buffer (a long string is first cut to
-- 30 codepoints; the dump keeps its closing delimiter and never ends inside a UTF-8 sequence)
local TRUNC = 30
local function trunc(v)
  if type(v) == "string" and #v > TRUNC then
    local b = utf8.len(v) and utf8.offset(v, TRUNC + 1)
    if b then v = v:sub(1, b - 1) end
  end
  local s = tojson(v)
  if #s <= TRUNC - 1 then return s end
  local c = s:sub(1, 1)
  local delim = (c == '"' and '"') or (c == "[" and "]") or (c == "{" and "}") or ""
  local l = TRUNC - (delim ~= "" and 5 or 4)
  local q, seen = l + 1, 1
  while q > 1 and (s:byte(q) & 0xC0) == 0x80 do q = q - 1; seen = seen + 1 end
  local c0 = s:byte(q)
  local len = c0 < 0x80 and 1 or (c0 >= 0xC2 and c0 < 0xE0) and 2 or (c0 >= 0xE0 and c0 < 0xF0) and 3 or (c0 >= 0xF0 and c0 < 0xF5) and 4 or 0
  if len ~= 0 and len - seen >= 0 then l = q - 1 end
  return s:sub(1, l) .. "..." .. delim
end
local function tdesc(v) return kind(v) .. " (" .. trunc(v) .. ")" end
-- jq 1.8 jv_number_negate: a literal stays a literal (decNumberMinus; minus zero is zero)
local function negate(v)
  if type(v) == "table" and getmetatable(v) == LNUM then
    if not v.lit then return -v.v end
    local l = v.lit
    if not l:find("[1-9]") then return setmetatable({ v = 0.0, lit = l:gsub("^%-", "") }, LNUM) end
    l = l:sub(1, 1) == "-" and l:sub(2) or "-" .. l
    return setmetatable({ v = -v.v, lit = l }, LNUM)
  end
  if type(v) ~= "number" then err(tdesc(v) .. " cannot be negated") end
  return -v
end
M.negate = negate

---------------------------------------------------------------------------------------------------------------
-- ordering, equality
---------------------------------------------------------------------------------------------------------------
local korder = { null = 1, boolean = 2, number = 4, string = 5, array = 6, object = 7 }
-- exact order of two decimal strings (jq 1.7 compares two number literals with decNumberCompare, so
-- 9007199254740992 and 9007199254740993 differ although their doubles are equal)
local function decnorm(s)
  local sign, int, frac, exp = s:match("^(-?)(%d*)%.?(%d*)[eE]?([-+]?%d*)$")
  if not sign then return nil end
  local d = (int .. frac):gsub("^0+", "")
  local e = (tonumber(exp ~= "" and exp or "0") or 0) - #frac
  local t = #d - #(d:gsub("0+$", "")); d = d:sub(1, #d - t); e = e + t
  if d == "" then return 0, 0, "" end
  return sign == "-" and -1 or 1, e + #d, d
end
local function deccmp(x, y)
  local sx, ax, dx = decnorm(x)
  local sy, ay, dy = decnorm(y)
  if not sx or not sy then return 0 end
  if sx ~= sy then return sx < sy and -1 or 1 end
  if sx == 0 then return 0 end
  local c
  if ax ~= ay then c = ax < ay and -1 or 1
  else
    local n = math.max(#dx, #dy); dx = dx .. string.rep("0", n - #dx); dy = dy .. string.rep("0", n - #dy)
    c = dx < dy and -1 or (dx > dy and 1 or 0)
  end
  return sx * c
end
-- jvp_number_cmp: two literals compare by their decimals (9007199254740993 > 9007199254740992 although the
-- doubles are equal); anything else, a computed number included, by the doubles
local function numcmp(a, b)
  local x, y = num(a), num(b)
  if x == y and type(a) == "table" and type(b) == "table" then
    local la, lb = a.lit, b.lit
    if la == lb then return 0 end
    if la and lb then return deccmp(la, lb) end
    if la == false then return x > 0 and 1 or -1 end
    return y > 0 and -1 or 1
  end
  if x < y then return -1 elseif x == y then return 0 end
  return 1
end
local function cmp(a, b, depth)
  depth = depth or 0
  if depth > J.MAX_DEPTH then err("Comparison too deep") end
  local ka, kb = kind(a), kind(b)
  local oa, ob = korder[ka], korder[kb]
  if ka == "boolean" then oa = a and 3 or 2 end
  if kb == "boolean" then ob = b and 3 or 2 end
  if oa ~= ob then return oa < ob and -1 or 1 end
  if ka == "number" then
    -- jv_cmp: a NaN compares as null (below every number, NaN included)
    local x, y = num(a), num(b)
    if x ~= x then return -1 elseif y ~= y then return 1 end
    return numcmp(a, b)
  elseif ka == "string" then return a < b and -1 or (a > b and 1 or 0)
  elseif ka == "array" then
    for i = 1, math.max(#a, #b) do
      if a[i] == nil then return -1 elseif b[i] == nil then return 1 end
      local c = cmp(a[i], b[i], depth + 1); if c ~= 0 then return c end
    end
    return 0
  elseif ka == "object" then
    local sa, sb = sorted_keys(a), sorted_keys(b)
    local c = cmp(newarr(sa), newarr(sb)); if c ~= 0 then return c end
    for _, key in ipairs(sa) do
      c = cmp(a.v[key], b.v[key], depth + 1); if c ~= 0 then return c end
    end
    return 0
  end
  return 0
end
M.cmp = cmp
-- jv_equal: like jv_cmp, except that numbers use jvp_number_cmp alone (nan == nan is false) and an array or object
-- is equal to itself (jv_identical: [nan] as $x | $x == $x is true)
local function equal(a, b, depth)
  depth = depth or 0
  if depth > J.MAX_DEPTH then err("Equality check too deep") end
  if rawequal(a, b) and type(a) == "table" and getmetatable(a) ~= LNUM then return true end
  local ka, kb = kind(a), kind(b)
  if ka ~= kb then return false end
  if ka == "number" then return numcmp(a, b) == 0
  elseif ka == "array" then
    if #a ~= #b then return false end
    for i = 1, #a do if not equal(a[i], b[i], depth + 1) then return false end end
    return true
  elseif ka == "object" then
    if #a.k ~= #b.k then return false end
    for _, key in ipairs(a.k) do
      local y = b.v[key]
      if y == nil or not equal(a.v[key], y, depth + 1) then return false end
    end
    return true
  end
  return a == b
end
M.equal = equal

-- jv_sort: glibc's qsort (a top-down merge sort since glibc 2.39) with jq's comparator (key order, then the
-- original index). Done by hand: the comparator is not a strict order when NaN is involved (jv_cmp: nan < nan),
-- which table.sort rejects, and the merge order then decides the result.
local function msort(items, cmpf)
  local n = #items
  if n < 2 then return items end
  local tmp = {}
  local function rec(lo, cnt)
    if cnt <= 1 then return end
    local n1 = cnt // 2
    local n2 = cnt - n1
    rec(lo, n1); rec(lo + n1, n2)
    local i, j, o = lo, lo + n1, 1
    local iend, jend = lo + n1, lo + cnt
    while i < iend and j < jend do
      if cmpf(items[i], items[j]) <= 0 then tmp[o] = items[i]; i = i + 1 else tmp[o] = items[j]; j = j + 1 end
      o = o + 1
    end
    while i < iend do tmp[o] = items[i]; i = i + 1; o = o + 1 end
    -- the rest of the right run is already in place
    for x = 1, o - 1 do items[lo + x - 1] = tmp[x] end
  end
  rec(1, n)
  return items
end
-- stable sort of values
local function sort_values(list)
  local ent = {}
  for i = 1, #list do ent[i] = { list[i], i } end
  msort(ent, function(x, y) local c = cmp(x[1], y[1]); if c ~= 0 then return c end return x[2] - y[2] end)
  local r = newarr()
  for i = 1, #ent do r[i] = ent[i][1] end
  return r
end

---------------------------------------------------------------------------------------------------------------
-- arithmetic
---------------------------------------------------------------------------------------------------------------
local function deepmerge(a, b, depth)
  depth = depth or 0
  if depth > J.MAX_DEPTH then err("Object merge too deep") end
  local r = ocopy(a)
  for _, key in ipairs(b.k) do
    local x, y = r.v[key], b.v[key]
    if x ~= nil and kind(x) == "object" and kind(y) == "object" then oset(r, key, deepmerge(x, y, depth + 1)) else oset(r, key, y) end
  end
  return r
end
local function split_str(s, sep)
  local r = newarr()
  if s == "" then return r end
  if sep == "" then
    for _, c in utf8.codes(s) do r[#r + 1] = utf8.char(c) end
    return r
  end
  local i = 1
  while true do
    local a, b = s:find(sep, i, true)
    if not a then r[#r + 1] = s:sub(i); break end
    r[#r + 1] = s:sub(i, a - 1); i = b + 1
  end
  return r
end
local function arith(op, a, b)
  local ka, kb = kind(a), kind(b)
  if op == "+" then
    if ka == "null" then return b elseif kb == "null" then return a end
    if ka == kb then
      if ka == "number" then return num(a) + num(b)
      elseif ka == "string" then return a .. b
      elseif ka == "array" then local r = acopy(a); for i = 1, #b do r[#r + 1] = b[i] end; return r
      elseif ka == "object" then local r = ocopy(a); for _, key in ipairs(b.k) do oset(r, key, b.v[key]) end; return r end
    end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be added")
  elseif op == "-" then
    if ka == "number" and kb == "number" then return num(a) - num(b) end
    if ka == "array" and kb == "array" then
      local r = newarr()
      for i = 1, #a do
        local keep = true
        for j = 1, #b do if equal(a[i], b[j]) then keep = false break end end
        if keep then r[#r + 1] = a[i] end
      end
      return r
    end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be subtracted")
  elseif op == "*" then
    if ka == "number" and kb == "number" then return num(a) * num(b) end
    if (ka == "string" and kb == "number") or (ka == "number" and kb == "string") then
      local s, n = a, num(b)
      if ka == "number" then s, n = b, num(a) end
      if n < 0 or n ~= n then return NULL end
      -- jv_string_repeat: an int count, the result under INT_MAX less half a string header
      n = n >= 2^31 - 1 and 2^31 - 1 or floor(n)
      if #s * n >= 2^31 - 1 - 8 then err("Repeat string result too long") end
      return string.rep(s, n)
    end
    if ka == "object" and kb == "object" then return deepmerge(a, b) end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be multiplied")
  elseif op == "/" then
    if ka == "number" and kb == "number" then
      if num(b) == 0 then err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be divided because the divisor is zero") end
      return num(a) / num(b)
    end
    if ka == "string" and kb == "string" then return split_str(a, b) end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be divided")
  elseif op == "%" then
    if ka == "number" and kb == "number" then
      local x, y = num(a), num(b)
      if x ~= x or y ~= y then return 0 / 0 end
      local function toint(z)
        if z ~= z then return 0 end
        if z >= 2^63 then return math.maxinteger elseif z < -2^63 then return math.mininteger end
        return math.tointeger(z >= 0 and floor(z) or -floor(-z))
      end
      local xi, yi = toint(x), toint(y)
      if yi == 0 then err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be divided (remainder) because the divisor is zero") end
      if yi == -1 then return 0.0 end
      return math.fmod(xi, yi) + 0.0
    end
    err(tdesc(a) .. " and " .. tdesc(b) .. " cannot be divided (remainder)")
  end
end

---------------------------------------------------------------------------------------------------------------
-- indexing and paths
---------------------------------------------------------------------------------------------------------------
local function strlen(s) return utf8.len(s) or #s end
-- codepoint-based substring, 0-based [i, j)
local function usub(s, i, j)
  local n = strlen(s)
  if i >= j then return "" end
  local bi = utf8.offset(s, i + 1) or #s + 1
  local bj = (j >= n) and #s + 1 or (utf8.offset(s, j + 1) or #s + 1)
  return s:sub(bi, bj - 1)
end
-- jq 1.7.1 jv_aux.c: jv_get, jv_set, jv_setpath, jv_getpath, jv_delpaths. Numeric indices are clamped to the C int
-- range and truncated toward zero ((int)d): .[-0.5] is .[0], .[-1.5] is .[-1].
local INT_MAX, INT_MIN = 2147483647, -2147483648
local function ctrunc(d) if d >= 0 then return floor(d) end return -floor(-d) end
-- key: the {"start", "end"} object; -> start, end (0-based, [s, e))
local function parse_slice(len, key)
  local s, e = key.v.start, key.v["end"]
  if s == NULL then s = 0.0 end
  if e == NULL then e = len + 0.0 end
  if s == nil or e == nil or kind(s) ~= "number" or kind(e) ~= "number" then
    err("Array/string slice indices must be integers")
  end
  local ds, de = num(s), num(e)
  if ds ~= ds then ds = 0 end
  if ds < 0 then ds = ds + len end
  if ds < 0 then ds = 0 end
  if ds > len then ds = len end
  local start = ds > INT_MAX and INT_MAX or ctrunc(ds)
  if de ~= de then de = len end
  if de < 0 then de = de + len end
  if de < 0 then de = start end
  local en = de > INT_MAX and INT_MAX or ctrunc(de)
  if en > len then en = len end
  -- start rounds down, end rounds up
  if en < len and en < de then en = en + 1 end
  if en < start then en = start end
  return start, en
end
local function index(v, key)
  local kv, kk = kind(v), kind(key)
  if kv == "object" and kk == "string" then local r = v.v[key]; if r == nil then return NULL end return r end
  if kv == "array" and kk == "number" then
    local d = num(key)
    if d ~= d then return NULL end
    if d < INT_MIN then d = INT_MIN elseif d > INT_MAX then d = INT_MAX end
    local n = ctrunc(d)
    if n < 0 then n = #v + n end
    if n < 0 then return NULL end
    local r = v[n + 1]; if r == nil then return NULL end return r
  end
  if (kv == "array" or kv == "string") and kk == "object" then
    local f, t = parse_slice(kv == "string" and strlen(v) or #v, key)
    if kv == "string" then return usub(v, f, t) end
    local r = newarr(); for i = f + 1, t do r[#r + 1] = v[i] end; return r
  end
  -- jv_array_indexes
  if kv == "array" and kk == "array" then
    local r = newarr()
    for ai = 1, #v do
      local idx = -1
      for bi = 1, #key do
        local x = v[ai + bi - 1]
        if x == nil or not equal(x, key[bi]) then idx = -1
        elseif bi == 1 and idx == -1 then idx = ai - 1 end
      end
      if idx > -1 then r[#r + 1] = idx + 0.0 end
    end
    return r
  end
  if kv == "null" and (kk == "string" or kk == "number" or kk == "object") then return NULL end
  err("Cannot index " .. kv .. " with " .. kk .. " (" .. trunc(key) .. ")")
end
M.index = index

-- jv_array_set index checks (Debian's jq 1.7.1 carries the "Array index too large" limit)
local function array_slot(len, k)
  local d = num(k)
  if d ~= d then err("Cannot set array element at NaN index") end
  if d < INT_MIN then d = INT_MIN elseif d > INT_MAX then d = INT_MAX end
  local idx = ctrunc(d)
  if idx < 0 then idx = len + idx end
  if idx < 0 then err("Out of bounds negative array index") end
  if idx > (INT_MAX >> 2) then err("Array index too large") end
  return idx
end
local function jv_set(t, k, v)
  local kt, kk = kind(t), kind(k)
  local isnull = kt == "null"
  if kk == "string" and (kt == "object" or isnull) then
    local r = isnull and newobj() or ocopy(t); oset(r, k, v); return r
  elseif kk == "number" and (kt == "array" or isnull) then
    local r = isnull and newarr() or acopy(t)
    local idx = array_slot(#r, k)
    for j = #r + 1, idx do r[j] = NULL end
    r[idx + 1] = v
    return r
  elseif kk == "object" and (kt == "array" or isnull) then
    if isnull then t = newarr() end
    local f, e = parse_slice(#t, k)
    if kind(v) ~= "array" then err("A slice of an array can only be assigned another array") end
    local r = newarr()
    for j = 1, f do r[#r + 1] = t[j] end
    for j = 1, #v do r[#r + 1] = v[j] end
    for j = e + 1, #t do r[#r + 1] = t[j] end
    return r
  elseif kk == "object" and kt == "string" then err("Cannot update string slices")
  end
  err("Cannot update field at " .. kk .. " index of " .. kt)
end
-- the errors jv_set(root, key, null) raises before jv_setpath descends (non-slice keys)
local function set_check(t, k)
  local kt, kk = kind(t), kind(k)
  if kk == "string" and (kt == "object" or kt == "null") then return end
  if kk == "number" and (kt == "array" or kt == "null") then array_slot(kt == "null" and 0 or #t, k); return end
  err("Cannot update field at " .. kk .. " index of " .. kt)
end
local function setpath(v, path, i, newv)
  if #path > J.MAX_DEPTH then err("Path too deep") end
  if i > #path then return newv end
  local key = path[i]
  if kind(key) == "object" then return jv_set(v, key, setpath(index(v, key), path, i + 1, newv)) end
  local sub = index(v, key)
  set_check(v, key)
  return jv_set(v, key, setpath(sub, path, i + 1, newv))
end
local function getpath(v, path)
  if #path > J.MAX_DEPTH then err("Path too deep") end
  for i = 1, #path do v = index(v, path[i]) end
  return v
end
-- jv_dels: delete the (sorted) keys of one container
local function jv_dels(t, keys)
  local kt = kind(t)
  if kt == "null" or #keys == 0 then return t end
  if kt == "array" then
    local neg, nonneg, starts, ends = {}, {}, {}, {}
    for _, key in ipairs(keys) do
      local kk = kind(key)
      if kk == "number" then
        if num(key) < 0 then neg[#neg + 1] = key else nonneg[#nonneg + 1] = key end
      elseif kk == "object" then
        local s, e = parse_slice(#t, key); starts[#starts + 1] = s; ends[#ends + 1] = e
      else err("Cannot delete " .. kk .. " element of array") end
    end
    local function cint(key)
      local d = num(key)
      if d ~= d then return INT_MIN end
      if d < INT_MIN then d = INT_MIN elseif d > INT_MAX then d = INT_MAX end
      return ctrunc(d)
    end
    local r, len, ni, pi = newarr(), #t, 1, 1
    for i = 0, len - 1 do
      local del = false
      while ni <= #neg do
        local delidx = len + cint(neg[ni])
        if i == delidx then del = true end
        if i < delidx then break end
        ni = ni + 1
      end
      while pi <= #nonneg do
        local delidx = cint(nonneg[pi])
        if i == delidx then del = true end
        if i < delidx then break end
        pi = pi + 1
      end
      for s = 1, #starts do if not del and starts[s] <= i and i < ends[s] then del = true end end
      if not del then r[#r + 1] = t[i + 1] end
    end
    return r
  elseif kt == "object" then
    -- (one pass over the object's keys, however many go)
    local gone = {}
    for _, key in ipairs(keys) do
      if kind(key) ~= "string" then err("Cannot delete " .. kind(key) .. " field of object") end
      gone[key] = true
    end
    local r = newobj()
    local rk, rv, n = r.k, r.v, 0
    for _, key in ipairs(t.k) do
      if not gone[key] then
        n = n + 1
        rk[n], rv[key] = key, t.v[key]
      end
    end
    return r
  end
  err("Cannot delete fields from " .. kt)
end
local function delpaths_sorted(obj, paths, start, from, to)
  local delkeys = {}
  local own = false -- obj is a copy made here: the next change writes into it, or n changes would make n copies
  local i = from
  while i <= to do
    local key = paths[i][start]
    local delkey = #paths[i] == start
    -- (a key equals itself, NaN too: jv_identical)
    local j = i + 1
    while j <= to and equal(key, paths[j][start]) do j = j + 1 end
    if delkey then delkeys[#delkeys + 1] = key
    else
      local sub = index(obj, key)
      if sub ~= NULL then
        local new = delpaths_sorted(sub, paths, start + 1, i, j - 1)
        local kk = kind(key)
        if own and kk == "string" then obj.v[key] = new
        elseif own and kk == "number" then obj[array_slot(#obj, key) + 1] = new
        else
          obj = jv_set(obj, key, new)
          own = true
        end
      end
    end
    i = j
  end
  return jv_dels(obj, delkeys)
end
local function delpaths(v, paths)
  local ps = sort_values(paths)
  for i = 1, #ps do
    if kind(ps[i]) ~= "array" then err("Path must be specified as array, not " .. kind(ps[i])) end
    if #ps[i] > J.MAX_DEPTH then err("Path too deep") end
  end
  if #ps == 0 then return v end
  if #ps[1] == 0 then return NULL end
  return delpaths_sorted(v, ps, 1, 1, #ps)
end
-- path mode: a value that is not a path (a literal, a constructed array...) travels as a BADP marker; going further
-- into it is jq's "near attempt to ..." error, ending with it the "with result" one (paths_of)
local BADP = { __name = "jq.badpath" }
local function badpath(p) return type(p) == "table" and getmetatable(p) == BADP end
local function pathapp(p, key)
  if not p then return nil end
  if badpath(p) then err("Invalid path expression near attempt to access element " .. trunc(key) .. " of " .. trunc(p.bad)) end
  local r = newarr(); for i = 1, #p do r[i] = p[i] end; r[#r + 1] = key; return r
end
local function pathiter(p, v)
  if badpath(p) then err("Invalid path expression near attempt to iterate through " .. trunc(v)) end
end

J.arith, J.array_slot, J.BADP, J.badpath, J.cmp, J.ctrunc = arith, array_slot, BADP, badpath, cmp, ctrunc
J.delpaths, J.equal, J.getpath, J.index, J.jv_set, J.msort = delpaths, equal, getpath, index, jv_set, msort
J.negate, J.pathapp, J.pathiter, J.set_check, J.setpath = negate, pathapp, pathiter, set_check, setpath
J.sort_values, J.split_str, J.strlen, J.tdesc, J.trunc = sort_values, split_str, strlen, tdesc, trunc
return J
