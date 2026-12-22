-- SPDX-License-Identifier: MIT
-- Numeric and range properties shared by unicodedata and text codecs.
local M = {}
local databases = {}
local compatibility = {}

function M.database(legacy)
  local key = legacy and "legacy" or "extra"
  if databases[key] then return databases[key] end
  local data = R.need("python/ucd_" .. key)
  local ranges, numbers = {}, {}
  for entry in data.ranges:gmatch("%S+") do
    local start,width,mirror,cat,bidi,ccc = entry:match("^(%x+):(%a+):(%d):?(%a*):?(%a*):?(%d*)$")
    ranges[#ranges+1] = {
      start=tonumber(start,16), east_asian_width=width, mirrored=tonumber(mirror),
      category=cat, bidirectional=bidi, combining=tonumber(ccc),
    }
  end
  for cp,a,b,c in data.numbers:gmatch("(%x+):(%d*):(%d*):(%S*)") do
    numbers[tonumber(cp,16)] = {decimal=tonumber(a), digit=tonumber(b), numeric=tonumber(c)}
  end
  if data.compatibility then
    for cp,mapping in data.compatibility:gmatch("(%x+):(%S+)") do
      local pair = {text=mapping:gsub(",", " ")}
      for hex in mapping:gmatch(",(%x+)") do pair[#pair+1] = tonumber(hex,16) end
      compatibility[tonumber(cp,16)] = pair
    end
  end
  local function property(cp)
    local lo,hi = 1,#ranges
    while lo < hi do
      local mid = (lo+hi+1)//2
      if ranges[mid].start <= cp then lo = mid else hi = mid-1 end
    end
    return ranges[lo]
  end
  local db = {property=property, numbers=numbers, compatibility=compatibility}
  databases[key] = db
  return db
end

local aliases, private
local function load_aliases()
  aliases, private = {}, {}
  for cp,targets,name in R.need("python/ucd_aliases").aliases:gmatch("(%x+):([%x,]+):(%S+)") do
    local parts = {}
    for hex in targets:gmatch("%x+") do parts[#parts+1] = utf8.char(tonumber(hex,16)) end
    name = name:gsub("_"," ")
    aliases[name] = table.concat(parts)
    private[tonumber(cp,16)] = name
  end
end

function M.private_name(cp)
  if not private then load_aliases() end
  return private[cp]
end

local resolver
function M.lookup(name, legacy, single)
  if not aliases then load_aliases() end
  local alias = aliases[name:upper()]
  if alias then
    if legacy or single and utf8.len(alias) ~= 1 then return nil end
    return alias
  end
  if not resolver then resolver = R.need("../python/unicode_escape")(R.need("../python/unicode_names")) end
  local cp = resolver.lookup(name)
  if cp then return utf8.char(cp) end
  local digits = name:match("^TANGUT IDEOGRAPH%-(%x%x%x%x%x)$")
  if digits then
    cp = tonumber(digits,16)
    if cp >= 0x17000 and cp <= 0x187f7 or cp >= 0x18d00 and cp <= 0x18d08 then return utf8.char(cp) end
  end
end
return M
