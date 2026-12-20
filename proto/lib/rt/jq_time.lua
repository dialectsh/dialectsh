-- SPDX-License-Identifier: MIT
-- rt/jq_time.lua: the jq date builtins (gmtime, mktime, strftime, strptime, todate, fromdate ...), for
-- lib/rt/jq_builtins.lua; the shared names go through J (rt/jq_value.lua). MIT
local J = R.need("jq_value")
local defv, err, floor, huge, kind, M, newarr, num = J.defv, J.err, J.floor, J.huge, J.kind, J.M, J.newarr, J.num
local unsupported = J.unsupported
-- dates (UTC)
local function days_from_civil(y, m, d)
  y = (m <= 2) and y - 1 or y
  local era = y // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end
-- broken-down time as jq's tm2jv: [year, month (0-11), day, hours, minutes, seconds (with the fraction), weekday,
-- day of the year]; t: seconds (C's time_t from a double truncates; the fraction is x - floor(x))
local function civil(t)
  local days, rem = t // 86400, t % 86400
  local z = days + 719468
  local era = z // 146097
  local doe = z - era * 146097
  local yoe = (doe - doe // 1460 + doe // 36524 - doe // 146096) // 365
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + yoe // 4 - yoe // 100)
  local mp = (5 * doy + 2) // 153
  local d = doy - (153 * mp + 2) // 5 + 1
  local m = mp < 10 and mp + 3 or mp - 9
  if m <= 2 then y = y + 1 end
  local yday = days - days_from_civil(y, 1, 1)
  return y, m, d, rem // 3600, rem % 3600 // 60, rem % 60, (days + 4) % 7, yday
end
local function brokendown(t, frac)
  local y, m, d, h, mi, sec, wd, yd = civil(t)
  return newarr({ y + 0.0, (m - 1) + 0.0, d + 0.0, h + 0.0, mi + 0.0, sec + frac, wd + 0.0, yd + 0.0 })
end
local function secs_of(x)
  if x ~= x or x == huge or x == -huge or math.abs(x) > 6.7e16 then
    err("error converting number of seconds since epoch to datetime")
  end
  local t = x >= 0 and floor(x) or -floor(-x)
  return math.tointeger(t), x - floor(x)
end
local function gmtime(x)
  local t, frac = secs_of(x)
  return brokendown(t, frac)
end
-- the TZ of jq's environment (false: unset, the system's zone) and the UTC offset there at t (core/tz.c)
local function tzof()
  local tz = M.environ().v["TZ"]
  if type(tz) ~= "string" then return false end
  return tz
end
local function localoff(t, tz)
  local z = vp.strftime("%z", t, tz)
  local sg, hh, mm = z:match("^([-+])(%d%d)(%d%d)$")
  if not sg then return 0 end
  local off = tonumber(hh) * 3600 + tonumber(mm) * 60
  return sg == "-" and -off or off
end
local function localtime(x)
  local t, frac = secs_of(x)
  return brokendown(t + localoff(t, tzof()), frac)
end
-- jv2tm: up to 8 numbers (missing ones 0), each truncated to an int; timegm normalises months and days
local function jv2tm(bt)
  local f = {}
  for i = 1, 8 do
    local x = bt[i]
    if x == nil then break end
    if kind(x) ~= "number" or num(x) ~= num(x) then return nil end
    local d = num(x)
    if i == 1 then d = d - 1900 end
    d = d < -2 ^ 31 and -2 ^ 31 or d > 2 ^ 31 - 1 and 2 ^ 31 - 1 or d
    f[i] = math.tointeger(d >= 0 and floor(d) or -floor(-d))
  end
  return f
end
local function timegm(f)
  local y, mo = (f[1] or 0) + 1900, f[2] or 0
  y = y + mo // 12; mo = mo % 12
  return days_from_civil(y, mo + 1, 1) * 86400 + ((f[3] or 0) - 1) * 86400 + (f[4] or 0) * 3600 + (f[5] or 0) * 60 + (f[6] or 0)
end
local function mktime(bt)
  if kind(bt) ~= "array" then err("mktime requires array inputs") end
  local f = jv2tm(bt)
  if not f then err("mktime requires parsed datetime inputs") end
  return timegm(f) + 0.0
end
defv("gmtime/0", function(v) if kind(v) ~= "number" then err("gmtime() requires numeric inputs") end return gmtime(num(v)) end)
defv("localtime/0", function(v) if kind(v) ~= "number" then err("localtime() requires numeric inputs") end return localtime(num(v)) end)
defv("mktime/0", mktime)
local function strftime_any(name, v, f, isloc)
  if kind(v) == "number" then v = isloc and localtime(num(v)) or gmtime(num(v))
  elseif kind(v) ~= "array" then err(name .. " requires parsed datetime inputs") end
  if kind(f) ~= "string" then err(name .. " requires a string format") end
  local tm = jv2tm(v)
  if not tm then err(name .. " requires parsed datetime inputs") end
  local t = timegm(tm)
  if isloc then
    -- mktime: the local wall time back to UTC (the offset at the guess, then at the result)
    local tz = tzof()
    local u = t - localoff(t, tz)
    u = t - localoff(u, tz)
    return vp.strftime(f, u, tz)
  end
  return vp.strftime(f, t, "GMT0")
end
defv("strftime/1", function(v, f) return strftime_any("strftime/1", v, f, false) end)
defv("strflocaltime/1", function(v, f) return strftime_any("strflocaltime/1", v, f, true) end)
local function todate(v) return strftime_any("strftime/1", v, "%Y-%m-%dT%H:%M:%SZ", false) end
defv("todate/0", todate)
defv("todateiso8601/0", todate)
-- strptime in the GNU C library's way (jq's reference is a glibc build): numbers may follow blanks, a blank in the
-- format matches any run of blanks, names match in full or abbreviated (case ignored); the weekday and the day of
-- the year are derived when a date was read, and a week number with a weekday gives the date (glibc's end of
-- __strptime_internal); trailing blanks come back as a 9th element
local DAYNAMES = { "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday" }
local MONNAMES = { "january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
  "november", "december" }
local STRP_ALIAS = { T = "%H:%M:%S", D = "%m/%d/%y", F = "%Y-%m-%d", R = "%H:%M", r = "%I:%M:%S %p",
  c = "%a %b %e %H:%M:%S %Y", x = "%m/%d/%y", X = "%H:%M:%S", h = "%b" }
local function isleap(y) return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0 end
-- glibc's __mon_yday, both rows in one. A day of the year past December (%j 366 in a common year) stays in December
-- (December 32), as glibc 2.41 gives; a glibc whose loop runs on into the leap row gives a month past 11 (a known
-- difference in t/jq/cases18.sh)
-- (one local, SP, for these helpers: this chunk is near Lua's limit of 200)
local SP = {}
do
local MON_YDAY = { 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334, 365,
  0, 31, 60, 91, 121, 152, 182, 213, 244, 274, 305, 335, 366 }
local function cdiv(a, b) local q = a // b; if a % b ~= 0 and (a < 0) ~= (b < 0) then q = q + 1 end return q end
local function cmod(a, b) return a - cdiv(a, b) * b end
-- glibc's day_of_the_week and day_of_the_year (C division: years before 1 differ from the proleptic calendar)
SP.MON_YDAY, SP.cmod = MON_YDAY, cmod
function SP.wday(tm)
  local cy = 1900 + tm.year - (tm.mon < 2 and 1 or 0)
  local q = cdiv(cy, 4)
  local w = -473 + 365 * (tm.year - 70) + q - cdiv(q, 25) + (cmod(q, 25) < 0 and 1 or 0) + cdiv(cdiv(q, 25), 4)
    + (MON_YDAY[tm.mon + 1] or 0) + tm.mday - 1
  tm.wday = (cmod(w, 7) + 7) % 7
end
function SP.mon_mday(tm, have)
  local base = isleap(1900 + tm.year) and 13 or 0
  local t = 0
  while t < 12 and MON_YDAY[base + t + 1] <= tm.yday do t = t + 1 end
  if not have.mon then tm.mon = t - 1 end
  -- (a day before the year: glibc reads before its table, taken as 0)
  if not have.mday then tm.mday = tm.yday - (MON_YDAY[base + t] or 0) + 1 end
end
end
local function strptime(v, f)
  if kind(v) ~= "string" or kind(f) ~= "string" then err("strptime/1 requires string inputs and arguments") end
  local tm = { year = 0, mon = 0, mday = 0, hour = 0, min = 0, sec = 0, wday = 8, yday = 367 }
  local have = {}
  local i, n = 1, #v
  local function blanks() while i <= n and v:sub(i, i):match("%s") do i = i + 1 end end
  -- (glibc's get_number: no sign)
  local function number(lo, hi, maxd)
    blanks()
    local digits = v:match("^%d+", i)
    if not digits then return nil end
    digits = digits:sub(1, maxd)
    local x = tonumber(digits)
    if x < lo or x > hi then return nil end
    i = i + #digits
    return x
  end
  local function name(list)
    local rest = v:sub(i):lower()
    for k, full in ipairs(list) do
      if rest:sub(1, #full) == full then i = i + #full; return k end
      if rest:sub(1, 3) == full:sub(1, 3) then i = i + 3; return k end
    end
    return nil
  end
  local is_pm, have_I, century, yy, want_xday, week_no
  local function run(fmt)
    local fi = 1
    while fi <= #fmt do
      local c = fmt:sub(fi, fi)
      if c:match("%s") then blanks(); fi = fi + 1
      elseif c ~= "%" then
        if v:sub(i, i) ~= c then return false end
        i = i + 1; fi = fi + 1
      else
        local d = fmt:sub(fi + 1, fi + 1)
        while d == "E" or d == "O" do fi = fi + 1; d = fmt:sub(fi + 1, fi + 1) end
        fi = fi + 2
        local x
        if STRP_ALIAS[d] then
          if not run(STRP_ALIAS[d]) then return false end
        elseif d == "%" then
          blanks()
          if v:sub(i, i) ~= "%" then return false end
          i = i + 1
        elseif d == "n" or d == "t" then blanks()
        elseif d == "Y" then x = number(0, 9999, 4); if not x then return false end tm.year = x - 1900; yy = nil; want_xday = true
        elseif d == "y" then x = number(0, 99, 2); if not x then return false end yy = x; want_xday = true
        elseif d == "C" then x = number(0, 99, 2); if not x then return false end century = x; want_xday = true
        elseif d == "m" then x = number(1, 12, 2); if not x then return false end tm.mon = x - 1; have.mon = true; want_xday = true
        elseif d == "d" or d == "e" then
          x = number(1, 31, 2); if not x then return false end tm.mday = x; have.mday = true; want_xday = true
        elseif d == "H" or d == "k" then x = number(0, 23, 2); if not x then return false end tm.hour = x; have_I = false
        elseif d == "I" or d == "l" then x = number(1, 12, 2); if not x then return false end tm.hour = x % 12; have_I = true
        elseif d == "M" then x = number(0, 59, 2); if not x then return false end tm.min = x
        elseif d == "S" then x = number(0, 61, 2); if not x then return false end tm.sec = x
        elseif d == "j" then x = number(1, 366, 3); if not x then return false end tm.yday = x - 1; have.yday = true
        elseif d == "u" then x = number(1, 7, 1); if not x then return false end tm.wday = x % 7; have.wday = true
        elseif d == "w" then x = number(0, 6, 1); if not x then return false end tm.wday = x; have.wday = true
        elseif d == "U" or d == "W" then
          x = number(0, 53, 2); if not x then return false end week_no = x; have.week = d
        elseif d == "V" or d == "g" then x = number(0, d == "V" and 53 or 99, 2); if not x then return false end
        elseif d == "G" then
          -- (glibc reads the digits and ignores them: the year of a week cannot give a date alone)
          local digits = v:match("^%d+", i)
          if not digits then return false end
          i = i + #digits
        elseif d == "a" or d == "A" then
          blanks(); x = name(DAYNAMES); if not x then return false end tm.wday = x - 1; have.wday = true
        elseif d == "b" or d == "B" then
          blanks(); x = name(MONNAMES); if not x then return false end tm.mon = x - 1; have.mon = true; want_xday = true
        elseif d == "p" then
          blanks()
          local ap = v:sub(i, i + 1):upper()
          if ap == "AM" then is_pm = false elseif ap == "PM" then is_pm = true else return false end
          i = i + 2
        elseif d == "s" then
          x = number(0, 2 ^ 53, 20); if not x then return false end
          local lt = localtime(x + 0.0)
          tm.year, tm.mon, tm.mday = num(lt[1]) - 1900, num(lt[2]), num(lt[3])
          tm.hour, tm.min, tm.sec, tm.wday, tm.yday = num(lt[4]), num(lt[5]), num(lt[6]), num(lt[7]), num(lt[8])
        elseif d == "z" then
          blanks()
          if v:sub(i, i) == "Z" then i = i + 1
          else
            -- (two or four digits, a colon after two; minutes up to 59)
            local zs = v:match("^[-+]%d%d:?%d%d", i) or v:match("^[-+]%d%d", i)
            if not zs then return false end
            if #zs > 3 and tonumber(zs:sub(-2)) >= 60 then return false end
            i = i + #zs
          end
        elseif d == "Z" then
          while i <= n and v:sub(i, i):match("[%a]") do i = i + 1 end
        else
          unsupported("strptime conversion %" .. d)
        end
      end
    end
    return true
  end
  if not run(f) or (i <= n and not v:sub(i, i):match("%s")) then
    err("date \"" .. v .. "\" does not match format \"" .. f .. "\"")
  end
  if have_I and is_pm then tm.hour = tm.hour + 12 end
  if yy then tm.year = yy >= 69 and yy or yy + 100 end
  if century then tm.year = yy and tm.year % 100 + (century - 19) * 100 or (century - 19) * 100 end
  if want_xday and not have.wday then
    if not (have.mon and have.mday) and have.yday then
      SP.mon_mday(tm, have); have.mon, have.mday = true, true
    end
    if tm.year >= -1900 then SP.wday(tm) end
  end
  if want_xday and not have.yday then
    tm.yday = SP.MON_YDAY[(isleap(1900 + tm.year) and 13 or 0) + tm.mon + 1] + tm.mday - 1
  end
  if have.week and have.wday then
    local wd, md, mo, off = tm.wday, tm.mday, tm.mon, have.week == "U" and 0 or 1
    tm.mday, tm.mon = 1, 0
    SP.wday(tm)
    if have.mday then tm.mday = md end
    if have.mon then tm.mon = mo end
    if not have.yday then tm.yday = SP.cmod(7 - (tm.wday - off), 7) + (week_no - 1) * 7 + SP.cmod(wd - off + 7, 7) end
    if not have.mday or not have.mon then SP.mon_mday(tm, have) end
    tm.wday = wd
  end
  local r = newarr({ tm.year + 1900.0, tm.mon + 0.0, tm.mday + 0.0, tm.hour + 0.0, tm.min + 0.0, tm.sec + 0.0,
    tm.wday + 0.0, tm.yday + 0.0 })
  if i <= n then r[#r + 1] = v:sub(i) end
  return r
end
defv("strptime/1", strptime)
local function fromdate(v) return mktime(strptime(v, "%Y-%m-%dT%H:%M:%SZ")) end
defv("fromdate/0", fromdate); defv("fromdateiso8601/0", fromdate)
return J
