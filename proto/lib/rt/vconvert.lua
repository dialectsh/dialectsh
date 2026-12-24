-- SPDX-License-Identifier: MIT
-- rt/vconvert.lua: nu conversions. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local N, throw, fail, list, rec, rset = H.N, H.throw, H.fail, H.list, H.rec, H.rset
local mtype, concat, def, noconv, badinput, isrec = H.mtype, H.concat, H.def, H.noconv, H.badinput, H.isrec
local isstream, islist, val, mapover, maprows = H.isstream, H.islist, H.val, H.mapover, H.maprows
local lower = R.need("vstrings").lower
local trim = R.need("trim").both

-- conversions -----------------------------------------------------------------------------------------------------------
-- Rust's str::parse::<f64>: an optional sign, then inf, infinity or nan in any case, or decimal digits with an optional
-- fraction and exponent; no spaces, underscores or hex
local function rustf64(s)
  local sg, body = s:match("^([+-]?)(.*)$")
  local l = body:lower()
  local v
  if l == "inf" or l == "infinity" then
    v = math.huge
  elseif l == "nan" then
    v = 0 / 0
  -- (%f[%D]: the digits before the point are taken whole, or a long line of them is cut into two at every place)
  elseif (body:match("^%d+%f[%D]%.?%d*$") or body:match("^%.%d+$") or body:match("^%d+%f[%D]%.?%d*[eE][+-]?%d+$") or body:match("^%.%d+[eE][+-]?%d+$")) then
    v = tonumber(body) + 0.0
  else
    return nil
  end
  return sg == "-" and -v or v
end
-- i64::from_str_radix: an optional sign and digits of the base; nil, "overflow" past i64; nil on another digit.
-- The value is summed negative, so i64's minimum fits
local function radixint(d, base)
  local sg, body = d:match("^([+-]?)(.*)$")
  if body == "" then
    return nil
  end
  local n, lim = 0, math.mininteger
  for i = 1, #body do
    local v = tonumber(body:sub(i, i), 36)
    if not v or v >= base then
      return nil
    end
    if n < (lim + v + base - 1) // base then
      return nil, "overflow"
    end
    n = n * base - v
  end
  if sg == "-" then
    return n
  end
  if n == lim then
    return nil, "overflow"
  end
  return -n
end
local PREHELP = {[2] = "digits following \"0b\" can only be 0 or 1", [8] = "octal digits following \"0o\" should be in 0-7", [16] = "hexadecimal digits following \"0x\" should be in 0-9, a-f, or A-F"}
local function toint(x)
  if mtype(x) == "integer" then
    return x
  end
  -- a float saturates as Rust's `as i64`: NaN is 0, out of range is the nearest bound
  if mtype(x) == "float" then
    if x ~= x then
      return 0
    elseif x >= 9.2233720368547758e18 then
      return math.maxinteger
    elseif x <= -9.2233720368547758e18 then
      return math.mininteger
    end
    return x >= 0 and math.floor(x) or -math.floor(-x)
  end
  if type(x) == "boolean" then
    return x and 1 or 0
  end
  if type(x) == "table" and (x.t == "dur" or x.t == "fs") then
    return x.n
  end
  if type(x) == "table" and x.t == "date" then
    return N.dateint(x)
  end
  if type(x) == "string" then
    -- nu: drop the locale's thousands separator, then a 0b/0x/0o prefix, an i64, or a float cut toward zero
    local raw = x:gsub(",", "")
    local s = trim(raw)
    local pre = s:sub(1, 2)
    local base = pre == "0b" and 2 or pre == "0x" and 16 or pre == "0o" and 8
    if base then
      local n = radixint(s:sub(3), base)
      if not n then
        noconv(x, "int", PREHELP[base])
      end
      return n
    end
    if s:match("^[+-]?%d+$") then
      local n = math.tointeger(tonumber(s))
      if n and tostring(n) == s:gsub("^%+", ""):gsub("^(-?)0+(%d)", "%1%2") then
        return n
      end
    end
    -- a float cut toward zero only without a comma ("1.," and "1,000.5" are no int to nu)
    local fl = not x:find(",", 1, true) and rustf64(raw)
    if fl then
      if fl ~= fl then
        return 0
      end
      if fl >= 9.2233720368547758e18 then
        return math.maxinteger
      elseif fl <= -9.2233720368547758e18 then
        return math.mininteger
      end
      return toint(fl)
    end
  end
  noconv(x, "int", type(x) == "string" and ("string \""..x:gsub(",", "").."\" does not represent a valid integer") or nil)
end
-- binary as nu reads it: at most 8 bytes, little endian unless --endian big, unsigned unless --signed
local function binint(s, endian, signed)
  if #s > 8 then
    fail("nu::shell::incorrect_value", "Incorrect value.", "binary input is too large to convert to int ("..#s.." bytes)")
  end
  if endian == "big" then
    s = s:reverse()
  end
  local n = 0
  for i = #s, 1, -1 do
    n = (n << 8) | s:byte(i)
  end
  if signed and #s > 0 and #s < 8 and s:byte(#s) >= 128 then
    n = n - (1 << (8 * #s))
  end
  if not signed and n < 0 then
    fail("nu::shell::incorrect_value", "Incorrect value.", "unsigned binary input is too large to convert to int")
  end
  return n
end
local function mapconvert(S, inp, convert)
  -- Defer a list in the block, but finish a list-valued cell inside its row.
  local defer = S.nuignore_errors and S.nuignore_errors ~= S.nupipe and islist(inp)
  if not defer and not isstream(inp) then
    return mapover(inp, convert)
  end
  return maprows(S, inp, convert)
end
def("into int", {ins="stream", flags={radix={short="r", val="any"}, endian={short="e", val="any"}, signed={short="s"}}, out="value"}, function(S, inp, a, f)
  if f.radix ~= nil and (mtype(f.radix) ~= "integer" or f.radix < 2 or f.radix > 36) then
    fail("nu::shell::type_mismatch", "Type mismatch.", "Radix must lie in the range [2, 36]")
  end
  local endian = f.endian
  if endian ~= nil and endian ~= "native" and endian ~= "little" and endian ~= "big" then
    fail("nu::shell::type_mismatch", "Type mismatch.", "Endian must be one of native, little, big")
  end
  return mapconvert(S, inp, function(x)
    if type(x) == "table" and x.t == "bin" then
      return binint(x.s, endian, f.signed)
    end
    -- nu: radix 10 and a 0x/0b/0o text read as without --radix; else i64::from_str_radix with its messages
    local s = type(x) == "string" and trim(x)
    if f.radix and f.radix ~= 10 and s and not s:find("^0[xbo]") then
      local n, why = radixint(s, f.radix)
      if not n then
        noconv(x, "int", why and "number too large to fit in target type" or s == "" and "cannot parse integer from empty string" or "invalid digit found in string")
      end
      return n
    end
    return toint(x)
  end)
end)
def("into float", {ins="stream", out="value"}, function(S, inp)
  return mapconvert(S, inp, function(x)
    if type(x) == "number" then
      return x + 0.0
    end
    if type(x) == "boolean" then
      return x and 1.0 or 0.0
    end
    if type(x) == "string" then
      local s = trim(x)
      if s:find(",", 1, true) and s:find(".", 1, true) then
        throw("Ambiguity in conversion", {{"help", "input contains both `,` and `.`"}})
      end
      local n = rustf64((s:gsub(",", ".")))
      if n then
        return n
      end
    end
    if N.isnull(x) then
      throw("Command does not support nothing input.")
    end
    noconv(x, "float", type(x) == "string" and "invalid float literal" or nil)
  end)
end)
def("into string", {ins="stream", flags={decimals={short="d", val="any"}}, out="value"}, function(S, inp, a, f)
  if N.isnull(inp) then
    throw("Command does not support nothing input.")
  end
  local d = f.decimals
  if d ~= nil and (mtype(d) ~= "integer" or d < 0) then
    fail("nu::shell::cant_convert", "Can't convert to non-negative integer.", "can't convert "..N.describe(d).." to non-negative integer")
  end
  if d and d > 65535 then
    fail("nu::shell::incorrect_value", "Incorrect value.", "Cannot accept more than 65535 decimal digits for the decimals argument")
  end
  if type(inp) == "table" and inp.t == "bytes" then
    if inp.chunks then
      return inp
    end
    if inp.exact then
      return N.bstr(inp.val, true)
    end
  end
  if type(inp) == "table" and inp.t == "range" then
    inp = N.stream(N.iter(inp))
  end
  return mapover(inp, function(x)
    if type(x) == "table" and (x.t == "rec" or x.t == "list" or x.t == "bin") then
      noconv(x, "string")
    end
    if d and type(x) == "number" then
      if mtype(x) == "integer" then
        return d == 0 and tostring(x) or tostring(x).."."..string.rep("0", d)
      end
      -- Lua accepts only two precision digits. Integral floats need no scaling or rounding.
      if d > 99 or x == math.floor(x) then
        return (vp.cfmt("%."..d.."f", x))
      end
      local r = x * 10.0 ^ d
      r = r < 0 and -math.floor(-r + 0.5) or math.floor(r + 0.5)
      return string.format("%."..d.."f", r / 10.0 ^ d)
    end
    if type(x) == "table" and x.t == "date" then
      return N.fmtdatewith(x, "%a %b %e %H:%M:%S %Y")
    end
    if mtype(x) == "float" then
      return N.fmtfloat_plain(x)
    end
    return N.to_str(x)
  end)
end)
-- into cell-path: an int, or a list of ints, strings and {value, optional} records
def("into cell-path", {ins="any", out="value"}, function(S, inp)
  local v = val(inp)
  if type(v) == "table" and v.t == "cpv" then
    return v
  end
  if mtype(v) == "integer" then
    return {t="cpv", path={{k=v}}}
  end
  if type(v) == "table" and (v.t == "range" or v.t == "stream") then
    v = N.collect(v)
  end
  if not islist(v) then
    badinput(v, "int, list")
  end
  local p = {}
  for i = 1, #v do
    local x, opt = v[i], false
    if isrec(x) then
      if x.v.insensitive == true then
        throw("unsupported: a case-insensitive cell path member")
      end
      opt = x.v.optional == true
      x = x.v.value
    end
    if type(x) ~= "string" and mtype(x) ~= "integer" then
      noconv(x, "int or string")
    end
    p[i] = {k=x, opt=opt or nil}
  end
  return {t="cpv", path=p}
end)
-- url parse: the WHATWG parts as nu shows them (the Rust url crate): special schemes lowercase the host, drop the
-- default port and have at least the path "/"; params are the query's pairs, decoded
local URLPORT = {http="80", https="443", ws="80", wss="443", ftp="21"}
-- RFC 3492 encoding for a lowercased domain label. Bound the scans by the DNS label size.
local function url_label(label)
  if not label:find("[\128-\255]") then
    return label
  end
  if (utf8.len(label) or 64) > 63 then
    throw("url parse: invalid domain label")
  end
  local chars, out = {}, {}
  for _, cp in utf8.codes(label) do
    chars[#chars + 1] = cp
    if cp < 128 then
      out[#out + 1] = string.char(cp)
    end
  end
  local basic = #out
  if basic > 0 then
    out[basic + 1] = "-"
  end
  local function digit(d)
    out[#out + 1] = string.char(d < 26 and 97 + d or 22 + d)
  end
  local n, delta, bias, done = 128, 0, 72, basic
  while done < #chars do
    local nextcp = math.huge
    for _, cp in ipairs(chars) do
      if cp >= n and cp < nextcp then
        nextcp = cp
      end
    end
    delta, n = delta + (nextcp - n) * (done + 1), nextcp
    for _, cp in ipairs(chars) do
      if cp < n then
        delta = delta + 1
      elseif cp == n then
        local q, k = delta, 36
        while true do
          local t = math.max(1, math.min(26, k - bias))
          if q < t then
            break
          end
          digit(t + (q - t) % (36 - t))
          q, k = (q - t) // (36 - t), k + 36
        end
        digit(q)
        local d = delta // (done == basic and 700 or 2)
        d, bias = d + d // (done + 1), 0
        while d > 455 do
          d, bias = d // 35, bias + 36
        end
        bias = bias + (36 * d) // (d + 38)
        delta, done = 0, done + 1
      end
    end
    delta, n = delta + 1, n + 1
  end
  if #out > 59 then
    throw("url parse: domain label too long")
  end
  return "xn--"..concat(out)
end
local function url_path(path)
  local parts = {}
  for part, pos in path:gmatch("/([^/]*)()") do
    local dots = part:gsub("%%2[eE]", ".")
    if dots == "." or dots == ".." then
      if dots == ".." and #parts > 0 then
        parts[#parts] = nil
      end
      if pos > #path then
        parts[#parts + 1] = ""
      end
    else
      parts[#parts + 1] = part
    end
  end
  return "/"..concat(parts, "/"):gsub('[%z\1-\32"<>\127-\255]', function(c)
    return string.format("%%%02X", c:byte())
  end)
end
local function urldec(s)
  local bytes = s:gsub("+", " "):gsub("%%(%x%x)", function(h)
    return string.char(tonumber(h, 16))
  end)
  return N.utf8lossy(bytes)
end
def("url parse", {ins="value", out="value"}, function(S, inp)
  return mapover(inp, function(x)
    local function bad()
      fail("nu::shell::unsupported_input", "Unsupported input", "Incomplete or incorrect URL. Expected a full URL, e.g., https://www.example.com")
    end
    if type(x) ~= "string" then
      bad()
    end
    local scheme, rest = x:match("^%s*(%a[%w+.-]*):(.-)%s*$")
    if not scheme then
      bad()
    end
    scheme = scheme:lower()
    local frag = rest:match("#(.*)$") or ""
    rest = rest:gsub("#.*$", "")
    local query = rest:match("%?(.*)$") or ""
    rest = rest:gsub("%?.*$", "")
    local user, pw, host, port, path = "", "", "", "", rest
    local special = URLPORT[scheme] or scheme == "file"
    local auth, p = rest:match("^//([^/]*)(.*)$")
    if not auth and special and scheme ~= "file" then
      auth, p = rest:match("^/*([^/]*)(.*)$")
    end
    if auth then
      path = p
      local ui, hp = auth:match("^(.*)@(.-)$")
      if ui then
        user, pw = ui:match("^([^:]*):?(.*)$")
      else
        hp = auth
      end
      host, port = hp:match("^(%b[]):?(%d*)$")
      if not host then
        host, port = hp:match("^([^:]*):?(%d*)$")
      end
      if not host or (host == "" and special and scheme ~= "file") then
        bad()
      end
      if special then
        host = lower(host):gsub("[^.]+", url_label)
      end
      if port == URLPORT[scheme] then
        port = ""
      end
    end
    if special and (path == "" or path:sub(1, 1) == "/") then
      path = url_path(path)
    else
      path = path:gsub(" ", "%%20")
    end
    local ps = list()
    for kv in query:gmatch("[^&]+") do
      local k, v = kv:match("^([^=]*)=?(.*)$")
      ps[#ps + 1] = N.recof{{"key", urldec(k)}, {"value", urldec(v)}}
    end
    return N.recof{{"scheme", scheme}, {"username", user}, {"password", pw}, {"host", host}, {"port", port}, {"path", path},
      {"query", query}, {"fragment", frag}, {"params", ps}}
  end)
end)
-- format number: Rust's Debug, Display, {:b} {:e} {:E} {:x} {:X} {:o} of the number (a float's bits for the radixes)
def("format number", {ins="value", flags={["no-prefix"]={short="n"}}, out="value"}, function(S, inp, a, f)
  return mapover(inp, function(x)
    if type(x) ~= "number" then
      badinput(x, "number")
    end
    local fl = mtype(x) == "float"
    local bits = fl and string.unpack("<i8", string.pack("<d", x)) or x
    local function e(E)
      if x == 0 then
        return (fl and 1 / x < 0 and "-" or "").."0"..E.."0"
      end
      local d, ex
      if fl then
        d, ex = N.digits(math.abs(x))
      else
        d = tostring(x):gsub("^-", "")
        ex = #d - 1
        d = d:gsub("0+$", "")
      end
      return (x < 0 and "-" or "")..d:sub(1, 1)..(#d > 1 and "."..d:sub(2) or "")..E..ex
    end
    local b = {}
    local u = bits
    repeat
      b[#b + 1] = tostring(u & 1)
      u = u >> 1
    until u == 0
    local p = f["no-prefix"] and {"", "", ""} or {"0b", "0x", "0o"}
    local dbg = N.to_str(x)
    if fl then
      local ax = math.abs(x)
      dbg = (ax ~= 0 and ax == ax and ax ~= math.huge and (ax < 1e-4 or ax >= 1e16)) and e("e") or N.fmtfloat(x)
    end
    return N.recof{{"debug", dbg}, {"display", fl and N.fmtfloat_plain(x) or tostring(x)}, {"binary", p[1]..string.reverse(table.concat(b))},
      {"lowerexp", e("e")}, {"upperexp", e("E")}, {"lowerhex", p[2]..string.format("%x", bits)},
      {"upperhex", p[2]..string.format("%X", bits)}, {"octal", p[3]..string.format("%o", bits)}}
  end)
end)
def("into bool", {ins="stream", out="value"}, function(S, inp)
  return mapconvert(S, inp, function(x)
    if type(x) == "boolean" then
      return x
    end
    if mtype(x) == "float" then
      return x ~= x or x > 0
    end
    if type(x) == "number" then
      return x ~= 0
    end
    if type(x) == "string" then
      local l = trim(x):lower()
      if l == "true" then
        return true
      elseif l == "false" then
        return false
      end
      local n = rustf64(l)
      if n then
        return n ~= 0
      end
      noconv(x, "boolean", 'the strings "true" and "false" can be converted into a bool')
    end
    badinput(x, "bool, int, float or string")
  end)
end)
-- a float as an int, toward zero and saturating (Rust's `as i64`)
local function trunc(x)
  if x ~= x then
    return 0
  elseif x >= 2^63 then
    return math.maxinteger
  elseif x <= -2^63 then
    return math.mininteger
  end
  return math.tointeger(x < 0 and math.ceil(x) or math.floor(x))
end
-- num (text) times an integer factor as an int toward zero, or nil past the i64 range
local function scaled(num, k)
  local n = num:match("^[+-]?%d+$") and math.tointeger(tonumber(num))
  if n then
    if n ~= 0 and (n == math.mininteger or math.abs(n) > math.maxinteger // k) then
      return nil
    end
    return n * k
  end
  local v = tonumber(num) * k
  if v ~= v or v >= 2^63 or v < -2^63 then
    return nil
  end
  return trunc(v)
end
local function durlarge()
  fail("nu::shell::error", "duration too large", "duration too large")
end
local MICRO = {["\194\181s"]="us", ["\206\188s"]="us"}
-- one duration term, 1.5sec or 1e3ms (no blank): nu's units are case-sensitive, µs and μs are us
-- (a number text is split at its digits and dots and each part matched alone: no backtracking, linear in its length)
local function durterm(term)
  local m, rest = term:match("^([+-]?[%d.]*)(.*)$")
  local ex, unit = rest:match("^([eE][+-]?%d+)(%a%S*)$")
  local num = ex and not m:find("%..*%.") and m .. ex or nil
  if not num then
    num, unit = term:match("^([+-]?[%d.]+)(%S+)$")
  end
  if not num or not tonumber(num) then
    return nil
  end
  local k = R.pure("units").UNITS[MICRO[unit] or unit]
  if not k then
    return nil
  end
  return scaled(num, k) or durlarge()
end
-- a duration text: a number alone (nanoseconds, float syntax, no blanks), or terms like 1sec separated by blanks, summed
local function durtext(x)
  local m, ex = x:match("^([+-]?[%d.]*)(.*)$")
  if m:find("%d") and not m:find("%..*%.") and (ex == "" or ex:find("^[eE][+-]?%d+$")) then
    local n = tonumber(x)
    if n then
      return N.dur(trunc(n + 0.0))
    end
  end
  local t = trim(x)
  if t == "" then
    return nil
  end
  local sum = 0
  for term in t:gmatch("%S+") do
    local d = durterm(term)
    if not d then
      return nil
    end
    if (d > 0 and sum > math.maxinteger - d) or (d < 0 and sum < math.mininteger - d) then
      fail("nu::shell::operator_overflow", "Operator overflow.", "operator overflow")
    end
    sum = sum + d
  end
  return N.dur(sum)
end
-- a duration as a record of its units (nu's `into record`): the nonzero ones, largest first, and the sign
local DURPARTS = {{"week", 604800000000000}, {"day", 86400000000000}, {"hour", 3600000000000}, {"minute", 60000000000},
  {"second", 1000000000}, {"millisecond", 1000000}, {"microsecond", 1000}, {"nanosecond", 1}}
local function durrecord(n)
  local r = rec()
  for _, p in ipairs(DURPARTS) do
    local q = n // p[2]
    if n < 0 and q * p[2] ~= n then
      q = q + 1
    end
    if q ~= 0 then
      rset(r, p[1], q < 0 and -q or q)
    end
    n = n - q * p[2]
  end
  if #r.k == 0 then
    rset(r, "second", 0)
  end
  return r
end
local DURKEYS = {}
for _, p in ipairs(DURPARTS) do
  DURKEYS[p[1]] = p[2]
end
-- a record of units (and a sign) as a duration
local function recdur(x)
  local sum, sign = 0, 1
  for _, k in ipairs(x.k) do
    local v = x.v[k]
    if k == "sign" then
      if v == "-" then
        sign = -1
      elseif v ~= "+" then
        fail("nu::shell::incorrect_value", "Incorrect value.", "sign must be '+' or '-'")
      end
    elseif not DURKEYS[k] then
      fail("nu::shell::unsupported_input", "Unsupported input", "unsupported field `"..k.."`")
    else
      if mtype(v) ~= "integer" then
        fail("nu::shell::only_supports_this_input_type", "Input type not supported.", "only int input data is supported")
      end
      if v < 0 then
        fail("nu::shell::incorrect_value", "Incorrect value.", "number should be positive")
      end
      local d = scaled(tostring(v), DURKEYS[k]) or durlarge()
      if sum > math.maxinteger - d then
        durlarge()
      end
      sum = sum + d
    end
  end
  return N.dur(sign * sum)
end
local function unitof(u)
  u = N.to_str(u)
  local k = R.pure("units").UNITS[MICRO[u] or u]
  if not k then
    fail("nu::shell::invalid_unit", "Invalid unit", "encountered here", "Supported units are: ns, us, µs, ms, sec, min, hr, day, wk")
  end
  return k
end
-- --unit scales a number (an int, a float, or the text of one); a text with its own unit keeps it
def("into duration", {ins="stream", flags={unit={short="u", val="any"}}, out="value"}, function(S, inp, a, f)
  local k = f.unit ~= nil and unitof(f.unit) or 1
  return mapover(inp, function(x)
    if mtype(x) == "integer" then
      return N.dur(scaled(tostring(x), k) or durlarge())
    end
    if mtype(x) == "float" then
      return N.dur(trunc(x * k))
    end
    if type(x) == "table" and x.t == "dur" then
      if f.unit ~= nil then
        fail("nu::shell::incompatible_parameters", "Incompatible parameters.", "--unit is not supported for a duration input")
      end
      return x
    end
    if isrec(x) then
      return recdur(x)
    end
    if type(x) == "string" then
      local t = trim(x)
      if f.unit ~= nil and t:match("^[+-]?[%d.]+$") and tonumber(t) then
        return N.dur(scaled(t, k) or durlarge())
      end
      local d = durtext(x)
      if d then
        return d
      end
      fail("nu::shell::invalid_unit", "Invalid unit", "encountered here", "Supported units are: ns, us, µs, ms, sec, min, hr, day, wk")
    end
    noconv(x, "duration")
  end)
end)
def("into filesize", {ins="stream", out="value"}, function(S, inp)
  return mapover(inp, function(x)
    if mtype(x) == "integer" then
      return N.fs(x)
    end
    if mtype(x) == "float" then
      return N.fs(trunc(x))
    end
    if type(x) == "table" and x.t == "fs" then
      return x
    end
    if type(x) == "string" then
      local n = x:match("^%s*([+-]?%d+)%s*$")
      n = n and math.tointeger(tonumber(n))
      if n then
        return N.fs(n)
      end
      local num, unit = x:match("^%s*([+-]?[%d.]+)%s*(%a+)%s*$")
      local k = num and tonumber(num) and R.pure("units").SIZES[unit:lower()]
      local b = k and scaled(num, math.tointeger(k))
      if b then
        return N.fs(b)
      end
    end
    noconv(x, "filesize")
  end)
end)
-- ints, filesizes and durations as 8 bytes little-endian, a bool as 0 or 1 in 8 bytes, a float as its IEEE bytes
def("into binary", {ins="stream", out="value"}, function(S, inp)
  return mapover(inp, function(x)
    if type(x) == "table" and x.t == "bin" then
      return x
    end
    if mtype(x) == "integer" then
      return N.bin(string.pack("<i8", x))
    end
    if mtype(x) == "float" then
      return N.bin(string.pack("<d", x))
    end
    if type(x) == "boolean" then
      return N.bin(string.pack("<i8", x and 1 or 0))
    end
    if type(x) == "table" and (x.t == "fs" or x.t == "dur") then
      local n = x.n
      if mtype(n) == "float" and n == n and n < 2^63 and n >= -2^63 then
        n = trunc(n)
      end
      if mtype(n) ~= "integer" then
        noconv(x, "binary")
      end
      return N.bin(string.pack("<i8", n))
    end
    if type(x) == "string" then
      return N.bin(x)
    end
    noconv(x, "binary")
  end)
end)

return {
  mapconvert = mapconvert, durrecord = durrecord
}
