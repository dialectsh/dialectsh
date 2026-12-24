-- SPDX-License-Identifier: MIT
-- Provide clock and timestamp operations for datetime.
return function(P, G, T)
  local D = T.D
  local H, N, dt = T.H, P.none, T.dt
  local system = P.import_name("time", nil, 0)
  local function localtime(s) return H.method(system, "localtime", s) end
  local function localstamp(x, s)
    local offset_before = localtime(s - D.SECONDS_PER_DAY).off
    local offset_after = localtime(s + D.SECONDS_PER_DAY).off
    if offset_before == offset_after then return s - offset_before end
    local early, late = s - math.max(offset_before, offset_after), s - math.min(offset_before, offset_after)
    local early_valid = early + localtime(early).off == s
    local late_valid = late + localtime(late).off == s
    if early_valid ~= late_valid then return early_valid and early or late end
    -- With two valid candidates fold zero picks the earlier one.
    -- In a gap neither is valid and the choice reverses.
    return early_valid == (x.fold == 0) and early or late
  end
  local function stamp(x)
    local s = (x.ord - D.UNIX_EPOCH_ORDINAL) * D.SECONDS_PER_DAY + x.us // D.US_PER_SECOND
    local off = T.off(x)
    if not off then return localstamp(x, s), x.microsecond end
    local u = x.microsecond - off
    return s + u // D.US_PER_SECOND, u % D.US_PER_SECOND
  end
  local function convert(s, u, z, utc)
    if z ~= nil then T.checkzone(z) end
    if z and z ~= N then
      -- UTC conversion excludes the first second of year 10000.
      if s < -62135596800 or s >= 253402300800 then
        local y = D.parts(D.UNIX_EPOCH_ORDINAL + s // D.SECONDS_PER_DAY)
        P.fail("ValueError", "year "..y.." is out of range")
      end
      local ordinal = D.UNIX_EPOCH_ORDINAL + s // D.SECONDS_PER_DAY
      local micros = s % D.SECONDS_PER_DAY * D.US_PER_SECOND + u
      return H.method(z, "fromutc", T.split(G.datetime, ordinal, micros, z))
    end
    local fold = 0
    if not utc then
      local off = localtime(s).off
      local change = localtime(s - D.SECONDS_PER_DAY).off - off
      if change > 0 and localtime(s - change).off == off + change then fold = 1 end
      s = s + off
    end
    local ordinal = D.UNIX_EPOCH_ORDINAL + s // D.SECONDS_PER_DAY
    local micros = s % D.SECONDS_PER_DAY * D.US_PER_SECOND + u
    return T.split(G.datetime, ordinal, micros, N, fold)
  end
  local function from(t, z, utc)
    local s = H.timestamp(t)
    -- Near the ends of datetime's range, and beyond, the C library's year decides; one it cannot tell is an OSError.
    if s < -62135596800 + D.SECONDS_PER_DAY or s >= 253402300800 - D.SECONDS_PER_DAY then
      local year = H.method(system, (utc or z and z ~= N) and "gmtime" or "localtime", s).storage.data[1]
      if year < 1 or year > 9999 then P.fail("ValueError", "year "..year.." is out of range") end
    end
    local u = T.round((t - s) * D.US_PER_SECOND)
    return convert(s + u // D.US_PER_SECOND, u % D.US_PER_SECOND, z, utc)
  end
  local function now(z, utc)
    local s, _, u = vp.wall()
    return convert(s, u, z, utc)
  end
  dt.now = T.func("tz", now)
  dt.today = T.func("", now)
  local function deprecated(name, alternative)
    local message = "datetime.datetime."..name.."() is deprecated and scheduled for removal in a future version. "..
      "Use timezone-aware objects to represent datetimes in UTC: datetime.datetime."..alternative.."."
    H.method(P.import_module("warnings", 0), "warn", message, P.builtins.DeprecationWarning)
  end
  dt.utcnow = T.func("", function()
    deprecated("utcnow", "now(datetime.UTC)")
    return now(nil, true)
  end)
  dt.fromtimestamp = T.func("timestamp tz", from)
  dt.utcfromtimestamp = T.func("timestamp", function(t)
    if t == nil then P.fail("TypeError", "utcfromtimestamp() takes exactly one argument (0 given)") end
    deprecated("utcfromtimestamp", "fromtimestamp(timestamp, datetime.UTC)")
    return from(t, nil, true)
  end)
  T.date.today = T.func("", function() return H.method(now(), "date") end)
  T.date.fromtimestamp = T.func("timestamp", function(t) return H.method(from(t), "date") end)
  dt.timestamp = T.method("self", function(x)
    local s, u = stamp(x)
    return (s * D.US_PER_SECOND + u)/D.US_PER_SECOND
  end)
  dt.astimezone = T.method("self tz", function(x, z)
    if z and z ~= N and z == x.tzinfo then return x end
    local s, u = stamp(x)
    if not z or z == N then
      local d = localtime(s)
      z = T.fixed(T.delta(0, d.off * D.US_PER_SECOND), d.zone)
    end
    return convert(s, u, z)
  end)
  local function tuple(x, utc)
    local dst = utc and 0 or -1
    if utc then
      x = T.split(G.datetime, x.ord, x.us-(T.off(x) or 0))
    elseif x.us then
      local v = H.method(x, "dst")
      if v ~= N then dst = T.total(v) == 0 and 0 or 1 end
    end
    local yday = x.ord - D.ordinal(x.year, 1, 1) + 1
    local t = {x.year, x.month, x.day, x.hour or 0, x.minute or 0, x.second or 0, (x.ord-1) % 7, yday, dst}
    return H.method(system, "struct_time", P.tuple(t))
  end
  T.date.timetuple = T.method("self", tuple)
  dt.utctimetuple = T.method("self", function(x) return tuple(x, true) end)
end
