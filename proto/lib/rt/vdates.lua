-- SPDX-License-Identifier: MIT
-- rt/vdates.lua: nu dates and record conversion. Loaded by rt/vcmds.lua.
local H = R.need("vcommon")
local trim = R.need("trim").both
local N, NULL, throw, fail, rec, rset = H.N, H.NULL, H.throw, H.fail, H.rec, H.rset
local mtype, C, def, needclosure, needstr, isrec = H.mtype, H.C, H.def, H.needclosure, H.needstr, H.isrec
local islist, val, mapover = H.islist, H.val, H.mapover
local convert = R.need("vconvert")
local mapconvert, durrecord = convert.mapconvert, convert.durrecord

-- the offset of a zone at a time (datetimes)
local zoneoff
function N.zoneoff(S, t, zone)
  return zoneoff(S, t, zone)
end
-- misc ------------------------------------------------------------------------------------------------------------------------
-- datetimes ------------------------------------------------------------------------------------------------------------------
-- offset (seconds east) of a zone at time t: the script's TZ for "local", else a zone name or a fixed "+hh:mm"
function zoneoff(S, t, zone)
  local fixed = zone and zone:match("^[+-]%d%d:?%d%d$")
  if fixed then
    local sg, h, m = zone:match("^([+-])(%d%d):?(%d%d)$")
    return (sg == "-" and -1 or 1) * (tonumber(h) * 3600 + tonumber(m) * 60)
  end
  if zone == "UTC" or zone == "utc" or zone == "Z" then
    return 0
  end
  if zone == nil or zone == "local" then
    zone = S.vars.TZ and S.vars.TZ.x and S.vars.TZ.v or nil
  end
  local z = vp.strftime("%z", math.floor(t), zone)
  local sg, h, m = (z or ""):match("^([+-])(%d%d)(%d%d)$")
  if not sg then
    return 0
  end
  return (sg == "-" and -1 or 1) * (tonumber(h) * 3600 + tonumber(m) * 60)
end
-- days since the epoch of a civil date (proleptic Gregorian)
local function days(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468
end
-- wall-clock fields in a zone (nil: local) -> date
local function mkdate(S, y, mo, d, h, mi, sec, zone, ns)
  local wall = days(y, mo, d) * 86400 + h * 3600 + mi * 60 + sec
  if zone then
    local off = zoneoff(S, wall, zone)
    return N.mkdate(wall - off, ns, off)
  end
  -- Try the previous offset first. This selects the earlier instant in a fold.
  -- In a gap neither offset fits, so advance by the size of the gap.
  local before = zoneoff(S, wall - 86400)
  local t = wall - before
  local off = zoneoff(S, t)
  if off ~= before and zoneoff(S, wall - off) == off then
    t = wall - off
  end
  return N.mkdate(t, ns, off)
end
-- a fraction of a second ("123" of ".123") as nanoseconds; digits past the ninth are dropped
local function fracns(f)
  f = f:gsub("^%.", "")
  if f == "" then
    return 0
  end
  return math.tointeger(tonumber((f.."00000000"):sub(1, 9)))
end
local MON = {jan=1, feb=2, mar=3, apr=4, may=5, jun=6, jul=7, aug=8, sep=9, oct=10, nov=11, dec=12}
-- a real calendar date and wall time (nu refuses 2023-02-29, month 13, hour 25: no normalising); maxsec 60 lets a
-- leap second through (a format's %S), 59 does not (ISO and RFC 2822 texts)
local function realdate(y, mo, d, h, mi, sec, maxsec)
  if not (mo and mo >= 1 and mo <= 12 and d and d >= 1) then
    return false
  end
  local dim = ({31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31})[mo]
  if mo == 2 and y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0) then
    dim = 29
  end
  return d <= dim and (h or 0) >= 0 and (h or 0) <= 23 and (mi or 0) >= 0 and (mi or 0) <= 59 and (sec or 0) >= 0 and (sec or 0) <= (maxsec or 60)
end
-- a fixed offset +hh:mm or +hhmm with hours below 24 and minutes below 60
local function fixedoff(z)
  local h, m = z:match("^[+-](%d%d):?(%d%d)$")
  return h ~= nil and tonumber(h) < 24 and tonumber(m) < 60
end
-- a zone nu knows: an offset, UTC, local, or a tzdata name (not Z, not tzdata's posix/ and right/ copies)
local function knownzone(z)
  if z:match("^[+-]%d%d:?%d%d$") then
    return fixedoff(z)
  end
  local lz = z:lower()
  if lz == "utc" or lz == "local" then
    return true
  end
  local h = z:match("^[%w_+%-][%w_+%-/]*$") and not z:find("..", 1, true) and not z:match("^posix/") and not z:match("^right/")
    and io.open("/usr/share/zoneinfo/"..z)
  if h then
    h:close()
    return true
  end
  return false
end
-- deflt: the zone of a date without an offset (nil: the local zone; a literal in nu source is UTC)
local function parsedate(S, str, deflt)
  local s = trim(str)
  local y, mo, d, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
  if y then
    y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
    local h0, mi0, s0 = rest:match("^[Tt ](%d%d):(%d%d):?(%d*)")
    if not realdate(y, mo, d, tonumber(h0), tonumber(mi0), tonumber(s0), 59) then
      y = nil
    end
  end
  if y then
    if rest == "" then
      return mkdate(S, y, mo, d, 0, 0, 0, deflt)
    end
    local h, mi, sec, frac, zone = rest:match("^[Tt ](%d%d):(%d%d):?(%d*)(%.?%d*)%s*(.-)$")
    if h then
      sec = math.tointeger(tonumber(sec ~= "" and sec or "0"))
      local ns = fracns(frac)
      if zone == "" then
        return mkdate(S, y, mo, d, tonumber(h), tonumber(mi), sec, deflt, ns)
      end
      if zone == "Z" or zone == "z" or zone == "UTC" or fixedoff(zone) then
        return mkdate(S, y, mo, d, tonumber(h), tonumber(mi), sec, zone, ns)
      end
    end
  end
  -- RFC 2822: Tue, 2 Jan 2024 00:00:00 +0100
  local dd, mon, yy, h, mi, sec, zone = s:match("^%a+, (%d%d?) (%a%a%a) (%d%d%d%d) (%d%d):(%d%d):(%d%d) ([+-]%d%d%d%d)$")
  if dd and MON[mon:lower()] and fixedoff(zone) then
    local v = {tonumber(yy), MON[mon:lower()], tonumber(dd), tonumber(h), tonumber(mi), tonumber(sec)}
    if realdate(v[1], v[2], v[3], v[4], v[5], v[6], 59) then
      return mkdate(S, v[1], v[2], v[3], v[4], v[5], v[6], zone)
    end
  end
  fail("nu::shell::datetime_parse_error", "Unable to parse datetime: ["..str.."].", "datetime parsing failed")
end
N.parsedate = function(str, S)
  return parsedate(S, str, "UTC")
end
-- the last second chrono holds (the end of year 262142)
local MAXSECS = days(262142, 12, 31) * 86400 + 86399
local function fmterr(fmt, why)
  fail("nu::shell::cant_convert", "Can't convert to could not parse as datetime using format '"..fmt.."'.", "can't convert "..why.." to could not parse as datetime using format '"..fmt.."'")
end
-- a string read with a strftime-style format (the common conversions). As chrono: a full date (a year, a month, a day)
-- with an hour and minute, or the date alone (at midnight, an hour without minutes dropped), or the time alone (today)
local function strpdate(S, str, ofmt, zone0)
  local fmt = ofmt
  local function badfmt(why)
    fmterr(ofmt, why)
  end
  if fmt == "%s" then
    local n = str:match("^%s*(%d+)$")
    n = n and math.tointeger(tonumber(n))
    if not n or n > MAXSECS then
      badfmt("input is out of range")
    end
    return N.mkdate(n, 0, 0)
  end
  -- %+: RFC 3339 with chrono's leniency (a blank for the T, an optional fraction)
  local rfc = fmt == "%+"
  if rfc then
    fmt = "%Y-%m-%dT%H:%M:%S%.f%:z"
  end
  fmt = fmt:gsub("%%r", "%%I:%%M:%%S %%p")
  local F = {Y="(%d%d%d%d)", m="(%d%d?)", d="(%d%d?)", e="%s*(%d%d?)", H="(%d%d?)", I="(%d%d?)", M="(%d%d)", S="(%d%d)", y="(%d%d)",
    b="(%a%a%a)", B="(%a+)", p="(%a%a)", z="([+-]%d%d:?%d%d)", T="(%d%d):(%d%d):(%d%d)", F="(%d%d%d%d)%-(%d%d)%-(%d%d)"}
  local keys, pat = {}, {"^"}
  local i = 1
  while i <= #fmt do
    local c = fmt:sub(i, i)
    if fmt:sub(i, i + 2) == "%.f" then
      pat[#pat + 1] = "(%.?%d*)"
      keys[#keys + 1] = "f"
      i = i + 3
    elseif fmt:sub(i, i + 2) == "%:z" then
      pat[#pat + 1] = "([Zz]?[+-]?%d?%d?:?%d?%d?)"
      keys[#keys + 1] = "Z"
      i = i + 3
    elseif c == "%" then
      local k = fmt:sub(i + 1, i + 1)
      if k == "%" then
        pat[#pat + 1] = "%%"
      elseif k == "T" then
        pat[#pat + 1] = F.T
        keys[#keys + 1] = "H"
        keys[#keys + 1] = "M"
        keys[#keys + 1] = "S"
      elseif k == "F" then
        pat[#pat + 1] = F.F
        keys[#keys + 1] = "Y"
        keys[#keys + 1] = "m"
        keys[#keys + 1] = "d"
      elseif F[k] then
        pat[#pat + 1] = F[k]
        keys[#keys + 1] = k
      else
        throw("unsupported: into datetime format %"..k)
      end
      i = i + 2
    elseif rfc and c == "T" then
      pat[#pat + 1] = "[Tt ]"
      i = i + 1
    else
      pat[#pat + 1] = c:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
      i = i + 1
    end
  end
  local caps = {str:match(table.concat(pat).."$")}
  if #caps == 0 then
    badfmt("input contains invalid characters")
  end
  local v, has = {Y=1970, m=1, d=1, H=0, M=0, S=0}, {}
  local zone, ns, pm
  for j, k in ipairs(keys) do
    local x = caps[j]
    has[k] = true
    if k == "y" then
      local n = tonumber(x)
      v.Y = n < 70 and 2000 + n or 1900 + n
    elseif k == "b" or k == "B" then
      v.m = MON[x:sub(1, 3):lower()] or badfmt("input contains invalid characters")
    elseif k == "e" then
      v.d = tonumber(x)
    elseif k == "z" then
      zone = x
      if not fixedoff(x) then
        badfmt("input is out of range")
      end
    elseif k == "Z" then
      if x == "Z" or x == "z" then
        zone = "UTC"
      elseif x:match("^[+-]%d%d:%d%d$") and fixedoff(x) then
        zone = x
      else
        badfmt("input contains invalid characters")
      end
    elseif k == "f" then
      if x ~= "" and not x:match("^%.%d+$") then
        badfmt("input contains invalid characters")
      end
      ns = fracns(x)
    elseif k == "p" then
      local l = x:lower()
      if l ~= "am" and l ~= "pm" then
        badfmt("input contains invalid characters")
      end
      pm = l == "pm"
    elseif k == "I" then
      v.I = tonumber(x)
    else
      v[k] = tonumber(x)
    end
  end
  if has.I then
    if not has.p or v.I < 1 or v.I > 12 then
      badfmt("input is out of range")
    end
    v.H = v.I % 12 + (pm and 12 or 0)
    has.H = true
  end
  local hasdate = (has.Y or has.y) and (has.m or has.b or has.B) and (has.d or has.e)
  local hastime = has.H and has.M
  if not hasdate and not hastime then
    badfmt("input is not enough")
  end
  local z = zone or zone0 or "local"
  if not hastime then
    v.H, v.M, v.S = 0, 0, 0
  elseif not hasdate then
    local now = vp.wall()
    now = math.tointeger(now) or math.floor(now)
    local t = os.date("!*t", now + zoneoff(S, now, z ~= "local" and z or nil))
    v.Y, v.m, v.d = t.year, t.month, t.day
  end
  if not realdate(v.Y, v.m, v.d, v.H, v.M, v.S) then
    badfmt("input is out of range")
  end
  if z == "local" then
    return mkdate(S, v.Y, v.m, v.d, v.H, v.M, v.S, nil, ns)
  end
  return mkdate(S, v.Y, v.m, v.d, v.H, v.M, v.S, z, ns)
end
local function needdate(x, who)
  if type(x) ~= "table" or x.t ~= "date" then
    throw(who..": expected a datetime, got "..N.typeof(x))
  end
  return x
end
-- chrono-style format: the offset, epoch and fraction conversions here, the rest through strftime on the wall clock
-- the locale formats behind %x, %X, %r and %c: nu reads LC_ALL, LC_TIME, then LANG and defaults to en_US
local LOCFMT = {
  en_US={x="%m/%d/%Y", X="%I:%M:%S %p", r="%I:%M:%S %p", c="%a %d %b %Y %I:%M:%S %p %Z"},
  POSIX={x="%m/%d/%y", X="%H:%M:%S", r="%I:%M:%S %p", c="%a %b %e %H:%M:%S %Y"},
}
-- "C" is no locale to nu, so it falls back to en_US; other locales have their own names and formats
LOCFMT.C = LOCFMT.en_US
local function timelocale(S)
  local name
  if S then
    for _, v in ipairs{"LC_ALL", "LC_TIME", "LANG"} do
      local x = S.vars[v]
      if x and x.v ~= "" then
        name = x.v
        break
      end
    end
  end
  name = (name or "en_US"):match("^[^.@]*")
  return LOCFMT[name] or name
end
-- chrono's conversions (the rest are an error in nu), and those that take a padding flag
local CHRONO, CHRONOPAD = {}, {}
for c in ("YCymbBhdeaAwuUWGgVjDFHkIlPpMSRTZzstnq"):gmatch(".") do
  CHRONO[c] = true
end
for c in ("YCymdeGgVjHkIlMSUWwu"):gmatch(".") do
  CHRONOPAD[c] = true
end
local function fmtdate(d, fmt, S)
  local secs, frac = d.s, d.ns or 0
  local loc
  fmt = fmt:gsub("%%([%%+vxXrcEO])", function(k)
    if k == "%" then
      return "%%"
    elseif k == "+" then
      return "%Y-%m-%dT%H:%M:%S%.f%:z"
    elseif k == "v" then
      return "%e-%b-%Y"
    elseif k == "E" or k == "O" then
      return "%"
    end
    loc = loc or timelocale(S)
    if type(loc) == "string" then
      throw("unsupported: format date %"..k.." in the locale "..loc)
    end
    return loc[k]
  end)
  if fmt:find("%%[%-_0]?[aAbBhpP]") then
    loc = loc or timelocale(S)
    if type(loc) == "string" then
      throw("unsupported: format date with names in the locale "..loc)
    end
  end
  local o, i = {}, 1
  while i <= #fmt do
    local c = fmt:sub(i, i)
    if c ~= "%" then
      o[#o + 1] = c
      i = i + 1
    else
      local spec = fmt:match("^%%[%-_0]?%a", i) or fmt:match("^%%%.?[369]?f", i) or fmt:match("^%%[369]f", i)
        or fmt:match("^%%:+z", i) or fmt:match("^%%%%", i)
      local k = spec and spec:sub(-1)
      if not spec or (k ~= "f" and k ~= "z" and ((#spec == 3 and not CHRONOPAD[k]) or (#spec == 2 and not CHRONO[k]))) or #spec > 5 then
        throw("Type mismatch.", {{"help", "invalid format: "..(spec or fmt:sub(i, i + 1))}})
      end
      if spec == "%%" then
        o[#o + 1] = "%%"
      elseif spec == "%z" then
        o[#o + 1] = N.fmtoff(d.off)
      elseif spec == "%:z" or spec == "%Z" then
        o[#o + 1] = N.fmtoff(d.off, true)
      elseif spec == "%::z" then
        o[#o + 1] = N.fmtoff(d.off, true)..":"..string.format("%02d", math.abs(d.off or 0) % 60)
      elseif spec == "%:::z" then
        o[#o + 1] = N.fmtoff(d.off):sub(1, 3)
      elseif spec == "%q" then
        o[#o + 1] = tostring((tonumber(os.date("!%m", secs + (d.off or 0))) - 1) // 3 + 1)
      elseif spec == "%s" then
        o[#o + 1] = tostring(secs)
      elseif spec == "%.f" then
        o[#o + 1] = N.fracstr(frac)
      elseif k == "f" then
        local n = tonumber(spec:match("(%d)f$") or "9")
        local digits = string.format("%09d", frac):sub(1, n)
        if spec:find(".", 1, true) then
          o[#o + 1] = "."..digits
        else
          o[#o + 1] = digits
        end
      else
        o[#o + 1] = spec
      end
      i = i + #spec
    end
  end
  local r = vp.strftime(table.concat(o), secs + (d.off or 0), "")
  return r
end
N.fmtdatewith = fmtdate
def("date now", {ins="none", out="value"}, function(S)
  local sec, _, us = vp.wall()
  return N.mkdate(math.tointeger(sec) or math.floor(sec), us * 1000, zoneoff(S, sec))
end)
def("format date", {ins="value", pos={"any"}, out="value"}, function(S, inp, a)
  local fmt = a[1] ~= nil and N.to_str(a[1]) or "%a, %-d %b %Y %H:%M:%S %z"
  return mapover(inp, function(x)
    if type(x) == "string" then
      x = x:find("^%d%d:%d%d:%d%d%.?%d*$") and strpdate(S, x, "%T%.f") or parsedate(S, x)
    end
    return fmtdate(needdate(x, "format date"), fmt, S)
  end)
end)
def("date to-timezone", {ins="value", pos={"any"}, out="value"}, function(S, inp, a)
  local zone = N.to_str(a[1])
  if not knownzone(zone) then
    fail("nu::shell::type_mismatch", "Type mismatch.", "Invalid timezone or offset")
  end
  return mapover(inp, function(x)
    if type(x) == "string" then
      x = parsedate(S, x)
    end
    needdate(x, "date to-timezone")
    return N.mkdate(x.s, x.ns, zoneoff(S, x.s, zone))
  end)
end)
def("into datetime", {ins="stream", flags={format={short="f", val="any"}, timezone={short="z", val="any"}}, out="value"}, function(S, inp, a, f)
  -- --timezone: u/utc, l/local or a zone name (tzdata); it places an epoch int in that zone and reads a --format text there
  local zone = f.timezone
  if zone ~= nil then
    local z = needstr(zone)
    local lz = z:lower()
    if lz == "u" or lz == "utc" then
      zone = "UTC"
    elseif lz == "l" or lz == "local" then
      zone = "local"
    else
      local h = z:match("^[%w_+%-][%w_+%-/]*$") and not z:find("..", 1, true) and io.open("/usr/share/zoneinfo/"..z)
      if not h then
        fail("nu::shell::type_mismatch", "Type mismatch.", "Invalid timezone or offset")
      end
      h:close()
    end
  end
  local function epoch(s, ns)
    return N.mkdate(s, ns, zone and zoneoff(S, s, zone) or 0)
  end
  return mapconvert(S, inp, function(x)
    if type(x) == "table" and x.t == "date" then
      return x
    end
    if mtype(x) == "integer" then
      return epoch(x // 1000000000, x % 1000000000)
    end
    if type(x) == "string" and not f.format and x:find("^%d%d:%d%d:%d%d%.?%d*$") then
      return strpdate(S, x, "%T%.f", zone)
    end
    if type(x) ~= "string" then
      throw("Can't convert "..N.typeof(x).." to datetime.")
    end
    if f.format then
      return strpdate(S, x, N.to_str(f.format), zone)
    end
    -- the text of an int is nanoseconds since the epoch, @N is seconds (in UTC, whatever the zone)
    local n = x:match("^[+-]?%d+$") and math.tointeger(tonumber(x))
    if n then
      return epoch(n // 1000000000, n % 1000000000)
    end
    n = x:match("^@%-?%d+$") and math.tointeger(tonumber(x:sub(2)))
    if n and math.abs(n) <= 9223372036 then
      return N.mkdate(n, 0, 0)
    end
    return parsedate(S, x)
  end)
end)
N.dateint = N.datens
def("into record", {ins="value", out="value"}, function(S, inp)
  local x = val(inp)
  if isrec(x) then
    return x
  end
  if type(x) == "table" and x.t == "date" then
    local t = os.date("!*t", x.s + (x.off or 0))
    local ns = x.ns or 0
    local r = rec()
    for _, p in ipairs{{"year", t.year}, {"month", t.month}, {"day", t.day}, {"hour", t.hour}, {"minute", t.min}, {"second", t.sec},
      {"millisecond", ns // 1000000}, {"microsecond", ns // 1000 % 1000}, {"nanosecond", ns % 1000}, {"timezone", N.fmtoff(x.off, true)}} do
      rset(r, p[1], p[2])
    end
    return r
  end
  if type(x) == "table" and x.t == "dur" then
    local r = durrecord(x.n)
    rset(r, "sign", x.n < 0 and "-" or "+")
    return r
  end
  if islist(x) then
    local r, mode = rec(), nil
    for i = 1, #x do
      local row = x[i]
      if row ~= NULL then
        local kind = isrec(row) and "record" or islist(row) and "pair" or nil
        if not kind or mode and mode ~= kind then
          fail("nu::shell::type_mismatch", "Type mismatch.", "expected "..(mode == "record" and "record" or mode == "pair" and "list with two elements" or "record or list with two elements")..", found "..N.describe(row).." (while building record from list)")
        end
        mode = kind
        if kind == "record" then
          for _, k in ipairs(row.k) do
            rset(r, k, row.v[k])
          end
        else
          if #row ~= 2 then
            fail("nu::shell::incorrect_value", "Incorrect value.", "expected inner list with two elements, but found "..#row.." element(s)")
          end
          rset(r, N.coerce_string(row[1]), row[2])
        end
      end
    end
    return r
  end
  throw("unsupported: into record of "..N.typeof(x))
end)
def("par-each", {ins="list", pos={"closure"}, flags={threads={short="t", val="any"}, ["keep-order"]={short="k"}}, out="list"}, function(S, inp, a, f)
  local cl = needclosure(a[1], "par-each")
  return N.par_each(S, N.collect(val(inp)), cl, f)
end)

return C
