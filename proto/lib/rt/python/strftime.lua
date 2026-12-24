-- SPDX-License-Identifier: MIT
-- rt/python/strftime.lua: strftime for Python's time and datetime, as glibc's prints it in the C locale (the only
-- language Python's locale module has here): the flags - _ 0 ^ #, a width, E and O, and an unknown directive as it is
-- written. expand(format, v): v has year, month, day, hour, min, sec, wday (0 = Sunday), yday (from 1), epoch() and,
-- when known, zone and offset; `own` holds the texts of datetime's directives (%f, %z, %:z and %Z without a flag).
local M = {}
local leap = R.need("python/gregorian").leap
local DAYS = {[0] = "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"}
local MONTHS = {
  "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November",
  "December"
}
-- numbers: the digits, the padding, the value
local NUMBERS = {
  C = {1, "0", function(v) return v.year // 100 end},
  d = {2, "0", function(v) return v.day end},
  e = {2, " ", function(v) return v.day end},
  H = {2, "0", function(v) return v.hour end},
  I = {2, "0", function(v) return (v.hour + 11) % 12 + 1 end},
  j = {3, "0", function(v) return v.yday end},
  k = {2, " ", function(v) return v.hour end},
  l = {2, " ", function(v) return (v.hour + 11) % 12 + 1 end},
  m = {2, "0", function(v) return v.month end},
  M = {2, "0", function(v) return v.min end},
  s = {1, " ", function(v) return v.epoch() end},
  S = {2, "0", function(v) return v.sec end},
  u = {1, "0", function(v) return (v.wday + 6) % 7 + 1 end},
  U = {2, "0", function(v) return (v.yday + 6 - v.wday) // 7 end},
  w = {1, "0", function(v) return v.wday end},
  W = {2, "0", function(v) return (v.yday + 6 - (v.wday + 6) % 7) // 7 end},
  y = {2, "0", function(v) return v.year % 100 end},
  Y = {1, "0", function(v) return v.year end}
}
local TEXTS = {
  a = function(v) return DAYS[v.wday]:sub(1, 3) end,
  A = function(v) return DAYS[v.wday] end,
  b = function(v) return MONTHS[v.month]:sub(1, 3) end,
  B = function(v) return MONTHS[v.month] end,
  n = function() return "\n" end,
  p = function(v) return v.hour < 12 and "AM" or "PM" end,
  P = function(v) return v.hour < 12 and "am" or "pm" end,
  t = function() return "\t" end,
  Z = function(v) return v.zone or "" end,
  ["%"] = function() return "%" end
}
TEXTS.h = TEXTS.b
local COMPOSITES = {
  c = "%a %b %e %H:%M:%S %Y", D = "%m/%d/%y", F = "%Y-%m-%d", r = "%I:%M:%S %p", R = "%H:%M", T = "%H:%M:%S",
  x = "%m/%d/%y", X = "%H:%M:%S"
}
-- the directives glibc takes a modifier with
local MODIFIED = {E = "[%%cCnpPrRsTtuxXyYzZ]", O = "[%%bBCdegGhHIjklmMnpPrRsSTtuUVwWyzZ]"}

-- the ISO 8601 year and week
local function isoweek(v)
  local monday = (v.wday + 6) % 7
  local week = (v.yday - monday + 9) // 7
  if week < 1 then
    return v.year - 1, (v.yday + (leap(v.year - 1) and 366 or 365) - monday + 9) // 7
  end
  if week == 53 and v.yday - monday + 3 > (leap(v.year) and 366 or 365) then return v.year + 1, 1 end
  return v.year, week
end
NUMBERS.G = {1, "0", function(v) return (isoweek(v)) end}
NUMBERS.g = {2, "0", function(v) return isoweek(v) % 100 end}
NUMBERS.V = {2, "0", function(v) return select(2, isoweek(v)) end}

local function pad(text, width, with)
  return with:rep(width - #text) .. text
end

local function number(n, digits, fill, flag, width)
  if flag == "-" then digits, fill = 0, " "
  elseif flag == "_" then fill = " "
  elseif flag == "0" then fill = "0" end
  local sign = n < 0 and "-" or ""
  local text = ("%d"):format(math.abs(n))
  digits = math.max(digits, width) - #sign
  if fill == "0" then return sign .. pad(text, digits, fill) end
  return pad(sign .. text, digits + #sign, fill)
end

local function text(s, case, flag, width)
  if case == "^" then s = s:upper() end
  return pad(s, width, flag == "0" and "0" or " ")
end

local expand
local function directive(v, whole, flags, width, modifier, c)
  -- of - _ 0 the last one counts
  local flag = flags:match("([-_0])[#^]*$")
  local up, swap = flags:find("^", 1, true), flags:find("#", 1, true)
  if modifier ~= "" and not c:match(MODIFIED[modifier]) then
    return text(whole, up and "^", flag, width)
  end
  local num = NUMBERS[c]
  if num then return number(num[3](v), num[1], num[2], flag, width) end
  if c == "z" then
    if not v.offset then return "" end
    local minutes = math.abs(v.offset) // 60
    local sign = pad(v.offset < 0 and "-" or "+", width, flag == "0" and "0" or " ")
    return sign .. number(minutes // 60 * 100 + minutes % 60, 4, "0", flag, width)
  end
  if COMPOSITES[c] then
    local s = expand(COMPOSITES[c], v)
    return text(s, up and "^", flag, c == "c" and 0 or width)
  end
  if not TEXTS[c] then return text(whole, up and "^", flag, width) end
  local s = TEXTS[c](v)
  if c == "Z" then return flag == "-" and s or text(s, nil, flag, width) end
  if c == "p" and swap then return text(s:lower(), nil, flag, width) end
  return text(s, (up or swap) and c ~= "P" and "^", flag, width)
end

function expand(format, v, own)
  -- CPython gives a result that outgrows its buffer up as an empty string; so no width makes a huge one
  local limit = 1024
  while limit < 256 * #format do limit = limit * 2 end
  local size, out, at = 0, {}, 1
  local function add(s)
    size = size + #s
    out[#out + 1] = s
  end
  while size < limit do
    local start = format:find("%", at, true)
    add(format:sub(at, (start or 0) - 1))
    if not start then return table.concat(out) end
    local mine = own and (format:match("^:z", start + 1) or format:match("^[fzZ]", start + 1))
    if mine then
      add(own[mine]())
      at = start + 1 + #mine
    else
      -- a directive ends before a character that is not ASCII, as at the end of the format
      local flags, width, modifier, c, stop = format:match("^([-_0^#]*)(%d*)([EO]?)([\1-\127]?)()", start + 1)
      width = tonumber(width) or 0
      if width >= limit then return "" end
      if c == "" then c = " " end
      add(directive(v, format:sub(start, stop - 1), flags, width, modifier, c))
      at = stop
    end
  end
  return ""
end
M.expand = expand
return M
