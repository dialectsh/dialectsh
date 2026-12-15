-- SPDX-License-Identifier: MIT
-- t/table/nuon.lua: test helper. A reader of the nu literals the store test set uses, giving canonical cells
-- (tableops.lua's model: records {t = "rec", k, v}, lists {t = "list", n, ...}, null nil, filesize {t = "fs", n},
-- duration {t = "dur", n} in ns, datetime {t = "date", s, ns, off}, binary {t = "bin", s}). Not a full nu parser:
-- literals, ranges a..b, and the pipeline split. MIT
local N = {}
local find, sub, byte = string.find, string.sub, string.byte

local FS = {b = 1, kb = 1000, mb = 10 ^ 6, gb = 10 ^ 9, tb = 10 ^ 12, kib = 1024, mib = 1024 ^ 2, gib = 1024 ^ 3}
local DUR = {ns = 1, us = 1000, ["µs"] = 1000, ms = 10 ^ 6, sec = 10 ^ 9, min = 60 * 10 ^ 9, hr = 3600 * 10 ^ 9, day = 86400 * 10 ^ 9, wk = 604800 * 10 ^ 9}
local function days(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = (y >= 0 and y or y - 399) // 400
  local yoe = y - era * 400
  local doy = (153 * (m + (m > 2 and -3 or 9)) + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end
N.days = days
local function bare(t)
  if t == "null" then return nil end
  if t == "true" then return true elseif t == "false" then return false end
  if t == "NaN" then return 0.0 / 0.0 elseif t == "inf" then return math.huge elseif t == "-inf" then return -math.huge end
  if find(t, "^-?%d+$") then return math.tointeger(tonumber(t)) end
  if find(t, "^-?%d*%.?%d+[eE]?[-+]?%d*$") and tonumber(t) then local x = tonumber(t) if math.type(x) == "integer" then x = x + 0.0 end return x end
  local num, unit = t:match("^(-?[%d%.]+)(%a+)$")
  if num and FS[unit:lower()] then return {t = "fs", n = math.tointeger(math.floor(tonumber(num) * FS[unit:lower()] + 0.5))} end
  num, unit = t:match("^(-?[%d%.]+)([%aµ]+)$")
  if num and DUR[unit] then return {t = "dur", n = math.tointeger(math.floor(tonumber(num) * DUR[unit] + 0.5))} end
  local y, mo, d, rest = t:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
  if y then
    local h, mi, s, frac, off = 0, 0, 0, "", 0
    if rest ~= "" then
      local hh, mm, ss, f, z = rest:match("^T(%d%d):(%d%d):(%d%d)(%.?%d*)(.*)$")
      h, mi, s, frac = tonumber(hh), tonumber(mm), tonumber(ss), f
      if z ~= "" and z ~= "Z" then local sg, oh, om = z:match("^([-+])(%d%d):(%d%d)$") off = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sg == "-" and -1 or 1) end
    end
    local ns = frac ~= "" and math.tointeger(tonumber((frac:sub(2) .. "000000000"):sub(1, 9))) or 0
    return {t = "date", s = days(tonumber(y), tonumber(mo), tonumber(d)) * 86400 + h * 3600 + mi * 60 + s - off, ns = ns, off = off}
  end
  return t
end
N.bare = bare
local ESC = {n = "\n", t = "\t", r = "\r", ['"'] = '"', ["\\"] = "\\", ["/"] = "/"}

-- parse(s, p) -> value, next position
local parse
local function ws(s, p) return (s:match("^[%s,]*()", p)) end
local function str(s, p)
  local o, q = {}, p + 1
  while true do
    local c = sub(s, q, q)
    if c == "" then error("unterminated string") end
    if c == '"' then return table.concat(o), q + 1 end
    if c == "\\" then o[#o + 1] = ESC[sub(s, q + 1, q + 1)] or sub(s, q + 1, q + 1) q = q + 2 else o[#o + 1] = c q = q + 1 end
  end
end
local function word(s, p) local e = s:match("^[^%s,%]}|;]+()", p) return sub(s, p, e - 1), e end
function parse(s, p)
  p = ws(s, p)
  local c = sub(s, p, p)
  if c == '"' or c == "'" then
    if c == "'" then local e = find(s, "'", p + 1, true) return sub(s, p + 1, e - 1), e + 1 end
    return str(s, p)
  end
  if c == "[" then
    local items, n, q = {}, 0, p + 1
    local head
    while true do
      q = ws(s, q)
      local d = sub(s, q, q)
      if d == "]" then q = q + 1 break end
      if d == ";" then head = items[1] items, n = {}, 0 q = q + 1
      else local v v, q = parse(s, q) n = n + 1 items[n] = v end
    end
    if head then
      local o = {t = "list", n = n}
      for i = 1, n do local r = {t = "rec", k = {}, v = {}} for j = 1, head.n do r.k[j] = head[j] r.v[head[j]] = items[i][j] end o[i] = r end
      return o, q
    end
    items.t = "list" items.n = n
    return items, q
  end
  if c == "{" then
    local r, q = {t = "rec", k = {}, v = {}}, p + 1
    while true do
      q = ws(s, q)
      if sub(s, q, q) == "}" then return r, q + 1 end
      local k
      if sub(s, q, q) == '"' then k, q = str(s, q) else local e = s:match("^[^:%s]+()", q) k = sub(s, q, e - 1) q = e end
      q = s:match("^%s*:()", q) or error("expected : at " .. q)
      local v v, q = parse(s, q)
      r.k[#r.k + 1] = k r.v[k] = v
    end
  end
  if sub(s, p, p + 2) == "0x[" then
    local e = find(s, "]", p, true)
    local hex = sub(s, p + 3, e - 1):gsub("%s", "")
    return {t = "bin", s = (hex:gsub("%x%x", function(h) return string.char(tonumber(h, 16)) end))}, e + 1
  end
  local w, e = word(s, p)
  local a, b = w:match("^(-?%d+)%.%.(-?%d+)$")
  if a then local o = {t = "list", n = 0} for i = tonumber(a), tonumber(b) do o.n = o.n + 1 o[o.n] = math.tointeger(i) end return o, e end
  return bare(w), e
end
function N.parse(s) local v, p = parse(s, 1) return v, p end
N.parseat = parse

-- split at top-level separators (sep a byte: "|" or " "), outside quotes, brackets and braces
function N.split(s, sep)
  local o, d, q, st = {}, 0, nil, 1
  local i = 1
  while i <= #s do
    local c = sub(s, i, i)
    if q then if c == "\\" then i = i + 1 elseif c == q then q = nil end
    elseif c == '"' or c == "'" then q = c
    elseif c == "[" or c == "{" or c == "(" then d = d + 1
    elseif c == "]" or c == "}" or c == ")" then d = d - 1
    elseif d == 0 and (c == sep or (sep == " " and c:match("%s"))) then
      local part = sub(s, st, i - 1):match("^%s*(.-)%s*$")
      if part ~= "" then o[#o + 1] = part end
      st = i + 1
    end
    i = i + 1
  end
  local part = sub(s, st):match("^%s*(.-)%s*$")
  if part ~= "" then o[#o + 1] = part end
  return o
end
return N
