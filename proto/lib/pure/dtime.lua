-- SPDX-License-Identifier: MIT
-- pure/dtime.lua: dates and times of dialectsh script (spec/10): toEpoch, toEpochLocal, utcText, localText, offsetText. MIT
-- Pure: lib/rt/dshcore.lua loads it on first use (M.ext("dtime")), at both levels; the host gives M.hostwall and M.hostlocaloff.
-- Moved from dshcore.lua as it was.
local type, tonumber, tostring, ipairs, mtype = type, tonumber, tostring, ipairs, math.type
return function(M)
local fail, numstr, isexact, floorof, str = M.fail, M.numstr, M.isexact, M.floorof, M.str
local D = M.D
local SM, NUMM = {}, {}
-- dates and times: a time is a number of seconds since 1970 UTC, exact;
-- its text is ISO 8601. The calendar is computed here (proleptic Gregorian, years 1 to 9999), the same at both levels;
-- the host gives only now() (M.hostwall) and the local offset at a time (M.hostlocaloff: the zone's rule for that date)
local function daysof(y, m, d)                   -- days from 1970-01-01 (H. Hinnant's days_from_civil)
  y = m <= 2 and y - 1 or y
  local era = y // 400 local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  return era * 146097 + yoe * 365 + yoe // 4 - yoe // 100 + doy - 719468 end
local function civil(z)                           -- the inverse: year, month, day
  z = z + 719468 local era = z // 146097 local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100) local mp = (5 * doy + 2) // 153
  local d, m = doy - (153 * mp + 2) // 5 + 1, mp < 10 and mp + 3 or mp - 9
  return yoe + era * 400 + (m <= 2 and 1 or 0), m, d end
local function leap(y) return y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0) end
local MDAYS = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
local TMIN, TMAX = daysof(1, 1, 1) * 86400, daysof(10000, 1, 1) * 86400 - 1
local offsetof
do
local ISOWAY = "write ISO 8601: 2026-11-29T10:15:00Z, or with its offset: 2026-11-29T10:15:00+01:00"
-- a zone of text: Z, ±hh:mm, ±hh:mm:ss (an old local mean time); colon = false for strftime's %z (±hhmm) -> seconds | nil, why
function offsetof(zone, colon)
  if zone == "Z" then return 0 end
  local sg, oh, om, os_
  if colon == false then sg, oh, om = zone:match("^([+-])(%d%d)(%d%d)$") else
    sg, oh, om = zone:match("^([+-])(%d%d):(%d%d)$") if not sg then sg, oh, om, os_ = zone:match("^([+-])(%d%d):(%d%d):(%d%d)$") end end
  if not sg then return nil, "has the zone '" .. zone .. "'; a zone is " .. (colon == false and "Z or ±hhmm here (%z; %:z reads ±hh:mm)"
    or "Z or ±hh:mm (±hh:mm:ss for an old local mean time)") end
  oh, om, os_ = math.tointeger(tonumber(oh)), math.tointeger(tonumber(om)), math.tointeger(tonumber(os_ or "0"))
  if om > 59 or os_ > 59 then return nil, "has the offset " .. zone .. ": minutes and seconds go to 59" end
  local off = oh * 3600 + om * 60 + os_ if off > 18 * 3600 then return nil, "has the offset " .. zone .. ", past ±18:00" end
  return sg == "-" and -off or off end
-- the wall-clock seconds of a date and a time (no zone), checked; frac: the digits after the point, or ""
local function wallof(Y, Mo, Dd, h, mi, sec, frac, bad)
  if frac == "." or #frac > 10 then bad("has a fraction of a second of " .. (#frac - 1) .. " digits (1 to 9)") end
  if Y < 1 or Mo < 1 or Mo > 12 or Dd < 1 or Dd > (Mo == 2 and leap(Y) and 29 or MDAYS[Mo]) then bad("is not a date of the calendar") end
  if h > 23 or mi > 59 or sec > 59 then bad("is not a time of day (00:00:00 to 23:59:59; POSIX time has no leap second)") end
  local f = 0 if frac ~= "" then f = D.div(math.tointeger(tonumber(frac:sub(2))), math.tointeger(tonumber("1" .. ("0"):rep(#frac - 1)))) end
  return daysof(Y, Mo, Dd) * 86400 + h * 3600 + mi * 60 + sec, f end
local function finish(t, f, bad, how)
  if t < TMIN or t > TMAX then bad("is outside the years 1 to 9999" .. how) end
  if f ~= 0 then t = D.add(t, f) end return t end
local function num(x) return math.tointeger(tonumber(x)) end
-- strftime's fields read back (s.toEpoch(pattern), s.toEpochLocal(pattern)): every field must match, nothing is guessed
local MONTHNO = {} local DAYNO = {}
local MNAMES = {"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"}
local DNAMES = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"}
for i, n in ipairs(MNAMES) do MONTHNO[n:lower()] = i MONTHNO[n:sub(1, 3):lower()] = i end
for i, n in ipairs(DNAMES) do DAYNO[n:lower()] = i DAYNO[n:sub(1, 3):lower()] = i end
local PFIELDS = "%Y %m %d %e %H %M %S %N %F %T %b %B %a %A %z %:z %%"
-- a pattern is checked on its own first (so a refusal does not depend on the text), then matched
local KEYOF = {Y = "Y", m = "m", b = "m", B = "m", d = "d", e = "d", H = "H", M = "M", S = "S", N = "N", a = "w", A = "w", z = "off", [":z"] = "off"}
local PARTNAME = {Y = "year", m = "month", d = "day", H = "hour", M = "minute", S = "second", N = "fraction", w = "weekday", off = "zone"}
local function patof(pat, what)
  if type(pat) ~= "string" then fail(what .. " takes a pattern string, like \"%d/%b/%Y:%H:%M:%S %z\"") end
  if not pat:find("%", 1, true) then fail(what .. ": the pattern \"" .. pat .. "\" has no % field; the fields are strftime's: " .. PFIELDS
    .. " (\"%Y-%m-%d\", not \"yyyy-MM-dd\")") end
  local toks, from, i = {}, {}, 1
  local function field(f, src) local k = KEYOF[f]
    if from[k] then fail(what .. ": the pattern \"" .. pat .. "\" gives the " .. PARTNAME[k] .. " twice: %" .. from[k] .. " and %" .. src) end
    from[k] = src toks[#toks + 1] = {f = f} end
  while i <= #pat do
    local c = pat:sub(i, i)
    if c ~= "%" then toks[#toks + 1] = {lit = c} i = i + 1
    else
      local f = pat:sub(i + 1, i + 1) if f == ":" then f = pat:sub(i + 1, i + 2) end i = i + 1 + #f
      if f == "F" then field("Y", "F (%Y)") toks[#toks + 1] = {lit = "-"} field("m", "F (%m)") toks[#toks + 1] = {lit = "-"} field("d", "F (%d)")
      elseif f == "T" then field("H", "T (%H)") toks[#toks + 1] = {lit = ":"} field("M", "T (%M)") toks[#toks + 1] = {lit = ":"} field("S", "T (%S)")
      elseif KEYOF[f] then field(f, f)
      elseif f == "%" then toks[#toks + 1] = {lit = "%"}
      elseif f == "y" then fail(what .. ": '%y' would guess the century; the text needs a four-digit year (%Y)")
      elseif f == "Z" then fail(what .. ": '%Z' (a zone's abbreviation) is not read: abbreviations are ambiguous (CST); the text needs an offset (%z, %:z)")
      elseif f == "I" or f == "p" then fail(what .. ": '%" .. f .. "' (12-hour clock) is not read; for 01:30 PM take the hour with a regex and add 12")
      else fail(what .. ": '%" .. f .. "' is not a field to read; the fields are " .. PFIELDS) end end end
  if not (from.Y and from.m and from.d) then fail(what .. ": the pattern \"" .. pat .. "\" lacks the " .. (not from.Y and "year (%Y)" or not from.m
    and "month (%m, %b)" or "day (%d, %e)") .. "; dialectsh does not guess it") end
  if not (from.H and from.M) then fail(what .. ": the pattern \"" .. pat .. "\" lacks the " .. (not from.H and "hour (%H)" or "minute (%M)")
    .. "; for a date alone add the time: (s + \" 00:00\")." .. what .. "(\"" .. pat .. " %H:%M\")") end
  if from.N and not from.S then fail(what .. ": '%N' (the fraction) goes after the seconds (%S.%N)") end
  return toks, from.off ~= nil end
local function strp(s, pat, toks, bad)
  local v, p = {}, 1
  local function at() return utf8.len(s:sub(1, p - 1)) or p - 1 end
  local TWO = {d = "; %d reads two digits, %e one or two", m = "; %m reads two digits", H = "; %H reads two digits"}
  local function take(re, f) local x = s:match("^" .. re, p) if not x then bad("does not match the pattern \"" .. pat .. "\" at '%" .. f
    .. "' (character " .. at() + 1 .. ")" .. (TWO[f] or "")) end p = p + #x return x end
  for _, t in ipairs(toks) do local f = t.f
    if t.lit then if s:sub(p, p) ~= t.lit then bad("does not match the pattern \"" .. pat .. "\" at character " .. at() + 1 .. " (the pattern has '"
      .. t.lit .. "')") end p = p + 1
    elseif f == "Y" then v.Y = num(take("%d%d%d%d", f))
    elseif f == "m" or f == "d" or f == "H" or f == "M" or f == "S" then v[f] = num(take("%d%d", f))
    elseif f == "e" then v.d = num((take(" ?%d%d?", f):gsub(" ", "")))
    elseif f == "N" then v.N = "." .. take("%d+", f)
    elseif f == "b" or f == "B" then local x = take("%a+", f) local m = MONTHNO[x:lower()]
      if not m or (f == "b" and #x ~= 3) or (f == "B" and x:lower() ~= MNAMES[m]:lower()) then bad("has the month '" .. x .. "'; %" .. f .. " reads "
        .. (f == "b" and "Jan to Dec (%B the full name)" or "January to December (%b the three letters)")) end v.m = m
    elseif f == "a" or f == "A" then local x = take("%a+", f) local w = DAYNO[x:lower()]
      if not w or (f == "a" and #x ~= 3) or (f == "A" and x:lower() ~= DNAMES[w]:lower()) then bad("has the weekday '" .. x .. "'; %" .. f
        .. " reads " .. (f == "a" and "Mon to Sun (%A the full name)" or "Monday to Sunday (%a the three letters)")) end v.w = w
    elseif f == "z" or f == ":z" then local x = take("[Z+-][%d:]*", f) local o, why = offsetof(x, f == ":z") if not o then bad(why) end v.off = o end end
  if p <= #s then bad("has more after the pattern \"" .. pat .. "\": '" .. s:sub(p) .. "'") end
  local t, f = wallof(v.Y, v.m, v.d, v.H, v.M, v.S or 0, v.N or "", bad)
  if v.w and v.w ~= (t // 86400 + 4) % 7 + 1 then bad("says " .. DNAMES[v.w] .. ", but that date is a " .. DNAMES[(t // 86400 + 4) % 7 + 1]) end
  return t, f, v.off end
-- the local wall time -> seconds: the offsets the zone had around it, each candidate checked (a DST gap has none, a
-- repeated hour two: then pick names one)
local function fromlocal(w, s, what, pick, pat)
  local seen, cands = {}, {}
  local function off(x) return M.hostlocaloff(math.max(TMIN, math.min(TMAX, x))) end   -- the probes stay in the years 1 to 9999
  for _, d in ipairs({-86400, 0, 86400}) do local o = off(w + d)
    if not seen[o] then seen[o] = true local c = w - o if c >= TMIN and c <= TMAX and off(c) == o then cands[#cands + 1] = {c, o} end end end
  table.sort(cands, function(a, b) return a[1] < b[1] end)
  local function ot(o) local a = math.abs(o) return string.format("%s%02d:%02d", o < 0 and "-" or "+", a // 3600, a // 60 % 60) end
  if #cands == 0 then local a, b = off(w - 86400), off(w + 86400)
    if a == b then fail(what .. ": \"" .. s .. "\" is outside the years 1 to 9999 in UTC") end
    fail(what .. ": \"" .. s .. "\" does not exist in the local zone: the clocks went from " .. ot(a) .. " to " .. ot(b)
      .. " that day, skipping it; if the text has an offset, read it with toEpoch (" .. ot(a) .. " or " .. ot(b) .. ")") end
  if #cands > 1 then
    if pick == "earlier" then return cands[1][1] elseif pick == "later" then return cands[#cands][1] end
    fail(what .. ": \"" .. s .. "\" happened twice in the local zone (at " .. ot(cands[1][2]) .. ", then at " .. ot(cands[#cands][2])
      .. "); say which: " .. (pat and "toEpochLocal(\"" .. pat .. "\", \"earlier\") or (\"" .. pat .. "\", \"later\")"
      or "toEpochLocal(\"earlier\") or toEpochLocal(\"later\")")) end
  return cands[1][1] end
local function pickof(x, what) if x ~= nil and x ~= "earlier" and x ~= "later" then fail(what
  .. ": the choice for a repeated hour is \"earlier\" or \"later\", not " .. (type(x) == "string" and "\"" .. x .. "\"" or str(x))) end return x end
function SM.toEpoch(s, pattern)
  local function bad(why) fail("toEpoch: \"" .. s .. "\" " .. why) end
  if pattern ~= nil then local toks, zoned = patof(pattern, "toEpoch")
    if not zoned and pattern:find("Z", 1, true) then fail("toEpoch: the pattern \"" .. pattern
      .. "\" has Z as text, which reads no zone; %z reads Z (and ±hhmm), %:z Z and ±hh:mm") end
    if not zoned then fail("toEpoch: the pattern \"" .. pattern .. "\" has no zone (%z, %:z); for local time write s.toEpochLocal(\"" .. pattern .. "\")") end
    local t, f, off = strp(s, pattern, toks, bad)
    return finish(t - off, f, bad, " in UTC") end
  if s:match("^%d%d%d%d%-%d%d%-%d%d$") then bad("is a date alone: for its start in UTC write s + \"T00:00:00Z\"") end
  -- (a zone is at most 6 bytes, +01:00: the tail alone is looked at, as the digit runs in one pattern over the whole
  -- text took quadratic time)
  if s:match("^%d%d%d%d%-%d%d%-%d%d %d") then bad("has a space for T: write s.replace(\" \", \"T\")" .. (s:sub(-7):match("[Z+-]%d*:?%d*$") and ""
    or ", and its zone; or for local time s.toEpochLocal()")) end
  local Y, Mo, Dd, h, mi, sec, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)(.*)$")
  local frac, zone = (rest or ""):match("^(%.%d+)(.*)$") if not frac then frac, zone = "", rest end
  if not Y or zone:match("^[%d.]") then bad("is not ISO 8601 with a time and a zone; " .. ISOWAY) end
  if zone == "" then bad("has no zone, and dialectsh does not guess one: write s + \"Z\" if it is UTC, its offset (+01:00), or s.toEpochLocal() for the local zone") end
  local off, why = offsetof(zone) if not off then bad(why) end
  local t, f = wallof(num(Y), num(Mo), num(Dd), num(h), num(mi), num(sec), frac, bad)
  return finish(t - off, f, bad, " in UTC") end
-- local text without a zone: ISO (a space for T allowed: the common log form), or a pattern; pick for a repeated hour
function SM.toEpochLocal(s, pattern, pick)
  local function bad(why) fail("toEpochLocal: \"" .. s .. "\" " .. why) end
  if pattern == "earlier" or pattern == "later" then
    if pick ~= nil then fail("toEpochLocal: \"" .. pattern
      .. "\" is the choice for a repeated hour, so it comes after the pattern: toEpochLocal(pattern, \"" .. pattern .. "\")") end
    pattern, pick = nil, pattern
  elseif type(pattern) == "string" and pattern:match("^%a+$") then pickof(pattern, "toEpochLocal") end
  pick = pickof(pick, "toEpochLocal")
  local t, f
  if pattern ~= nil then local toks, zoned = patof(pattern, "toEpochLocal")
    if zoned then fail("toEpochLocal: the pattern \"" .. pattern .. "\" reads a zone; for text with its zone write s.toEpoch(\"" .. pattern .. "\")") end
    t, f = strp(s, pattern, toks, bad)
  else
    local Y, Mo, Dd, h, mi, sec, rest = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):(%d%d)(.*)$")
    local frac, zone = (rest or ""):match("^(%.%d+)(.*)$") if not frac then frac, zone = "", rest end
    if s:match("^%d%d%d%d%-%d%d%-%d%d$") then bad("is a date alone: for its start write s + \" 00:00:00\"") end
    if not Y or zone:match("^[%d.]") then
      bad("is not ISO 8601 with a time: 2026-01-15T10:15:00 or 2026-01-15 10:15:00; other layouts take a pattern: toEpochLocal(\"%d/%m/%Y %H:%M\")") end
    if zone ~= "" then bad("has a zone (" .. zone .. "); read it with s.toEpoch()") end
    t, f = wallof(num(Y), num(Mo), num(Dd), num(h), num(mi), num(sec), frac, bad) end
  return finish(fromlocal(t, s, "toEpochLocal", pick, pattern), f, bad, " in UTC") end
end
local function secsof(t, what)                    -- whole seconds and the exact fraction of a time
  if mtype(t) == "float" then
    if t ~= t then fail(what .. ": NaN is not a time") end
    if not (t >= TMIN and t <= TMAX + 1) then fail(what .. ": " .. numstr(t) .. " is outside the years 1 to 9999") end
    if t ~= math.floor(t) then fail(what .. " takes exact seconds, not the Double " .. numstr(t) .. "; write t.decimal(3)." .. what
      .. "()") end t = math.tointeger(t) end
  if not isexact(t) then fail(what .. " needs a number of seconds") end
  local s = floorof(t)
  if not s or s < TMIN or s > TMAX then
    local ms = s and s // 1000 >= TMIN and s // 1000 <= TMAX and math.abs(s) > 250000000000   -- Java's currentTimeMillis, a JSON "ts"
    fail(what .. ": " .. numstr(t) .. " is outside the years 1 to 9999" .. (ms and "; for milliseconds write (t / 1000)." .. what:match("%a+") .. "()"
      or "")) end
  return s, s == t and 0 or D.sub(t, s) end
local WDAY = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"}
local MONTH = {"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"}
local FIELDS = "%Y %m %d %e %H %M %S %F %T %j %a %A %b %B %z %:z %Z %s %%"
-- local_: true for the local zone, or a fixed offset in seconds (offsetText)
local function timetext(t, what, fmt, local_)
  local s, frac = secsof(t, what)
  local off, zname = 0, "UTC" if local_ == true then off, zname = M.hostlocaloff(s) if zname == "" then zname = nil end elseif local_ then off = local_ end
  local u = s + off local days = u // 86400 local r = u - days * 86400
  if u < TMIN or u > TMAX then fail(what .. ": " .. numstr(t) .. " is outside the years 1 to 9999 " .. (local_ == true and "in local time"
    or "at that offset")) end
  local y, m, d = civil(days) local H, Mi, S = r // 3600, r // 60 % 60, r % 60
  local ao = math.abs(off)                        -- an offset with seconds (local mean time before 1972) keeps them: the text reads back
  local zone = off == 0 and not local_ and "Z" or string.format("%s%02d:%02d", off < 0 and "-" or "+", ao // 3600, ao // 60 % 60) .. (ao % 60 ~= 0
    and string.format(":%02d", ao % 60) or "")
  if fmt == nil then
    local ft = "" if frac ~= 0 then ft = numstr(frac) if ft:find("/") then fail(what .. ": " .. numstr(t)
      .. " has no decimal fraction of a second; round it: t.decimal(3)") end ft = ft:sub(2) end
    return string.format("%04d-%02d-%02dT%02d:%02d:%02d%s%s", y, m, d, H, Mi, S, ft, zone) end
  if type(fmt) ~= "string" then fail(what .. " takes a pattern string, like \"%Y-%m-%d\"") end
  if not fmt:find("%", 1, true) then fail(what .. ": the pattern \"" .. fmt .. "\" has no % field; dialectsh script's fields are strftime's: "
    .. FIELDS .. " (\"%Y-%m-%d\", not \"yyyy-MM-dd\")") end
  local v = {Y = string.format("%04d", y), m = string.format("%02d", m), d = string.format("%02d", d), H = string.format("%02d", H),
    M = string.format("%02d", Mi),
    S = string.format("%02d", S), j = string.format("%03d", days - daysof(y, 1, 1) + 1), a = WDAY[(days + 4) % 7 + 1]:sub(1, 3), A = WDAY[(days + 4) % 7 + 1],
    b = MONTH[m]:sub(1, 3), B = MONTH[m], z = zone == "Z" and "+0000" or (zone:gsub(":", "")), s = tostring(s), ["%"] = "%",
    e = string.format("%2d", d), [":z"] = zone == "Z" and "+00:00" or zone, Z = local_ == true and (zname or zone) or local_ and zone or "UTC"}
  v.F = v.Y .. "-" .. v.m .. "-" .. v.d v.T = v.H .. ":" .. v.M .. ":" .. v.S
  return (fmt:gsub("%%(:?.?)", function(c) local x = v[c] if not x then fail(what .. ": '%" .. c .. "' is not a field; the fields are " .. FIELDS) end
    return x end)) end
function NUMM.utcText(t, fmt) return timetext(t, "utcText", fmt, false) end
function NUMM.localText(t, fmt) return timetext(t, "localText", fmt, true) end
-- a time at a fixed offset ("+01:00", "Z": toEpoch's grammar): the text of a log's own zone, with no tz database
function NUMM.offsetText(t, off, fmt)
  if type(off) ~= "string" then fail("offsetText takes the offset as text, like \"+01:00\" or \"Z\"") end
  local o, why = offsetof(off) if not o or #off > 6 then fail("offsetText: \"" .. off .. "\" " .. (why or "has seconds; an offset here is Z or ±hh:mm")) end
  return timetext(t, "offsetText", fmt, off ~= "Z" and o) end
return {SM = SM, NUMM = NUMM}
end
