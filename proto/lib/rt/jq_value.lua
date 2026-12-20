-- SPDX-License-Identifier: MIT
-- rt/jq_value.lua: the jq engine's values (null, arrays, objects, numbers that keep their literal) and number
-- formatting, for lib/rt/jq.lua. Its table J also carries the internals that jq.lua shares with its other parts
-- (jq_json, jq_ops, jq_parse, jq_builtins): jq.lua and each part put there what the next ones use. MIT
local J = { MAX_DEPTH = 10000 }
local NULL = setmetatable({}, { __name = "jq.null", __tostring = function() return "null" end })

local ARR = { __name = "jq.array" }
local OBJ = { __name = "jq.object" }
local LNUM = { __name = "jq.lnum" }

local floor, huge, fmt, concat, unpack = math.floor, math.huge, string.format, table.concat, table.unpack

local function newarr(t) return setmetatable(t or {}, ARR) end
local function newobj() return setmetatable({ k = {}, v = {} }, OBJ) end
local function oset(o, key, val)
  if o.v[key] == nil then o.k[#o.k + 1] = key end
  o.v[key] = val
end
local function odel(o, key)
  if o.v[key] == nil then return end
  o.v[key] = nil
  for i, k in ipairs(o.k) do if k == key then table.remove(o.k, i) break end end
end
local function ocopy(o)
  local n = newobj()
  for i, k in ipairs(o.k) do n.k[i] = k; n.v[k] = o.v[k] end
  return n
end
local function acopy(a) local n = newarr(); for i = 1, #a do n[i] = a[i] end; return n end

local function err(v) error({ jqerr = v }, 0) end
local function unsupported(msg) error({ unsupported = msg }, 0) end

local function kind(v)
  if v == NULL then return "null" end
  local t = type(v)
  if t == "boolean" or t == "string" or t == "number" then return t end
  local mt = getmetatable(v)
  if mt == ARR then return "array" elseif mt == OBJ then return "object" elseif mt == LNUM then return "number" end
  error("jq internal: bad value " .. tostring(v))
end
-- v must be a number kind
local function num(v) if type(v) == "number" then return v end return v.v end
local function truthy(v) return not (v == NULL or v == false) end

---------------------------------------------------------------------------------------------------------------
-- number formatting: jq 1.7 jvp_dtoa_fmt (shortest round-trip digits) and decNumber literal canonicalisation
---------------------------------------------------------------------------------------------------------------
-- shortest digit string that reads back as x (jq 1.7.1 jvp_dtoa mode 0): x > 0 finite -> digits, decpt
-- (value = 0.DIGITS * 10^decpt). The correctly rounded p-digit string is the nearest one; when it misses, its
-- neighbour on the other side of x can still read back (x a power of two: the gap below is half the gap above).
local function digits_at(x, p)
  local s = fmt("%." .. (p - 1) .. "e", x)
  local m, e = s:match("^(%d[%.%d]*)e([-+]%d+)$")
  local d, ex = m:gsub("%.", ""), tonumber(e)
  if tonumber(s) == x then return d, ex end
  local c = tonumber(s)
  -- neighbour: one unit in the last digit towards x
  local n = tonumber(d)
  n = (c < x) and n + 1 or n - 1
  if n <= 0 then return nil end
  local nd = tostring(math.tointeger(n) or n)
  local nex = ex
  if #nd > p then nd = nd:sub(1, p); nex = ex + 1 elseif #nd < p then nd = nd .. "0"; nex = ex - 1 end
  local alt = nd:sub(1, 1) .. "." .. nd:sub(2) .. "e" .. nex
  if tonumber(alt) == x then return nd, nex end
  return nil
end
local function shortest_digits(x)
  local lo, hi = 1, 17
  local best_d, best_e = digits_at(x, 17)
  while lo < hi do
    local mid = (lo + hi) // 2
    local d, e = digits_at(x, mid)
    if d then hi = mid; best_d, best_e = d, e else lo = mid + 1 end
  end
  if lo ~= hi or not best_d then best_d, best_e = digits_at(x, lo) end
  local d = best_d:gsub("0+$", "")
  if d == "" then d = "0" end
  return d, best_e + 1
end
local function fmt_double(x)
  if x ~= x then return "null" end
  if x == huge then return "1.7976931348623157e+308" end
  if x == -huge then return "-1.7976931348623157e+308" end
  if math.type(x) == "integer" then
    if x > -2^53 and x < 2^53 then return tostring(x) end
    x = x + 0.0
  end
  if x == 0 then return (1 / x < 0) and "-0" or "0" end
  if x < 1e15 and x > -1e15 and x == floor(x) then return fmt("%d", x) end
  local sign = ""
  if x < 0 then sign = "-"; x = -x end
  local d, decpt = shortest_digits(x)
  local nd = #d
  if decpt <= -4 or decpt > nd + 15 then
    local r = d:sub(1, 1)
    if nd > 1 then r = r .. "." .. d:sub(2) end
    local e = decpt - 1
    return sign .. r .. "e" .. (e < 0 and "-" or "+") .. fmt("%02d", math.abs(e))
  elseif decpt <= 0 then
    return sign .. "0." .. string.rep("0", -decpt) .. d
  else
    if nd <= decpt then return sign .. d .. string.rep("0", decpt - nd) end
    return sign .. d:sub(1, decpt) .. "." .. d:sub(decpt + 1)
  end
end

-- Number literals (JSON input, program text, --argjson, fromjson, tonumber) keep their decimal like jq 1.7.1's
-- decNumber literals: an LNUM box {v = double, lit = decNumberToString form (false: infinite or NaN)}. Plain Lua
-- numbers are computed values (jq's native doubles). Only two literals compare by their decimals (jvp_number_cmp).
-- decNumber DEC_INIT_BASE: larger adjusted exponents overflow to Infinity
local DEC_EMAX = 999999999
-- decimal parts of a decNumber string: sign ("" or "-"), coefficient digits (no leading zeros), exponent; nil when
-- decNumberFromString would report a syntax error; "inf"/"nan" for the special values
local function dec_parse(lit)
  local sign, body = lit:match("^([-+]?)(.*)$")
  sign = sign == "-" and "-" or ""
  local m, exp = body:match("^([%d.]+)[eE]([-+]?%d+)$")
  if not m then m = body:match("^[%d.]+$"); exp = "0" end
  if m then
    local int, frac = m:match("^(%d*)%.(%d*)$")
    if not int then
      if not m:match("^%d+$") then return nil end
      int, frac = m, ""
    end
    if int == "" and frac == "" then return nil end
    local coef = (int .. frac):gsub("^0+", "")
    local e = math.tointeger(tonumber(exp))
    if not e then e = exp:sub(1, 1) == "-" and -(1 << 62) or (1 << 62) end
    return sign, coef, e - #frac
  end
  local w = body:lower()
  if w == "inf" or w == "infinity" then return sign, "inf" end
  if w == "nan" or w == "snan" then return sign, "nan" end
  return nil
end
-- decNumberToString (to-scientific-string)
local function dec_tostring(sign, coef, e)
  if coef == "" then coef = "0" end
  local adj = e + #coef - 1
  if e <= 0 and adj >= -6 then
    if e == 0 then return sign .. coef end
    local nfrac = -e
    if #coef > nfrac then return sign .. coef:sub(1, #coef - nfrac) .. "." .. coef:sub(#coef - nfrac + 1) end
    return sign .. "0." .. string.rep("0", nfrac - #coef) .. coef
  end
  local r = coef:sub(1, 1)
  if #coef > 1 then r = r .. "." .. coef:sub(2) end
  return sign .. r .. "E" .. (adj >= 0 and "+" or "-") .. math.abs(adj)
end
-- jvp_literal_number_to_double: the decimal rounded (half even) to 17 digits, then strtod
local function dec_todouble(sign, coef, e)
  if coef == "" then return tonumber(sign .. "0e0") end
  if #coef > 17 then
    local keep, rest = coef:sub(1, 17), coef:sub(18)
    local up = false
    local r1 = rest:byte(1) - 48
    if r1 > 5 then up = true
    elseif r1 == 5 then
      if rest:find("[1-9]", 2) then up = true else up = (keep:byte(17) - 48) % 2 == 1 end
    end
    e = e + #rest
    if up then
      local digits = { keep:byte(1, -1) }
      local i = #digits
      while i >= 1 do
        if digits[i] == 57 then digits[i] = 48; i = i - 1 else digits[i] = digits[i] + 1; break end
      end
      keep = string.char(table.unpack(digits))
      if i == 0 then keep = "1" .. keep:sub(1, 16); e = e + 1 end
    end
    coef = keep
  end
  -- decimal64 context overflow
  if e + #coef - 1 > 384 then return sign == "-" and -huge or huge end
  return tonumber(sign .. coef .. "e" .. e)
end
-- from a JSON or program literal; nil if decNumber rejects it
local function make_number(lit)
  local sign, coef, e = dec_parse(lit)
  if not sign then return nil end
  if coef == "inf" then return setmetatable({ v = sign == "-" and -huge or huge, lit = false }, LNUM) end
  if coef == "nan" then return setmetatable({ v = 0 / 0, lit = false }, LNUM) end
  if coef ~= "" and e + #coef - 1 > DEC_EMAX then
    return setmetatable({ v = sign == "-" and -huge or huge, lit = false }, LNUM)
  end
  if coef == "" and (e > DEC_EMAX or e < -DEC_EMAX) then e = e > 0 and DEC_EMAX or -DEC_EMAX end
  return setmetatable({ v = dec_todouble(sign, coef, e), lit = dec_tostring(sign, coef, e) }, LNUM)
end
local function numstr(v)
  if type(v) == "number" then return fmt_double(v) end
  return v.lit or fmt_double(v.v)
end
J.acopy, J.ARR, J.concat, J.err, J.floor, J.fmt, J.fmt_double = acopy, ARR, concat, err, floor, fmt, fmt_double
J.huge, J.kind, J.LNUM, J.make_number, J.newarr, J.newobj = huge, kind, LNUM, make_number, newarr, newobj
J.NULL, J.num, J.numstr, J.OBJ, J.ocopy, J.odel, J.oset = NULL, num, numstr, OBJ, ocopy, odel, oset
J.truthy, J.unpack, J.unsupported = truthy, unpack, unsupported
return J
