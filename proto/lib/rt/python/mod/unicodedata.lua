-- SPDX-License-Identifier: MIT
-- Python imports unicodedata for Unicode character properties, names and normalization.
local data = R.need("python/normalization")
local ranges, decomp, compose = {}, {}, {}
for start,cat,bidi,ccc in data.properties:gmatch("(%x+):(%a+):(%a*):(%d+)") do
  ranges[#ranges+1] = {start=tonumber(start,16),category=cat,bidirectional=bidi,combining=tonumber(ccc)}
end
for code,op,left,right in data.pairs:gmatch("(%x+)([=>])(%x+),?(%x*)") do
  local cp,a,b = tonumber(code,16),tonumber(left,16),tonumber(right,16)
  decomp[cp] = {a,b}
  if op == "=" then compose[a*0x110000+b] = cp end
end

local function property(cp)
  local lo,hi = 1,#ranges
  while lo < hi do
    local mid = (lo+hi+1)//2
    if ranges[mid].start <= cp then lo = mid else hi = mid-1 end
  end
  return ranges[lo]
end

local function combine(a,b)
  if a >= 0x1100 and a < 0x1113 and b >= 0x1161 and b < 0x1176 then
    return 0xac00 + ((a-0x1100)*21 + b-0x1161)*28
  end
  if a >= 0xac00 and a <= 0xd7a3 and (a-0xac00)%28 == 0 and b > 0x11a7 and b < 0x11c3 then
    return a + b-0x11a7
  end
  return compose[a*0x110000+b]
end

local function normalize(text,nfc)
  if not text:find("[\128-\255]") then return text end
  local points,classes = {},{}
  local function emit(cp)
    local pair = decomp[cp]
    if pair then
      emit(pair[1])
      if pair[2] then emit(pair[2]) end
    elseif cp >= 0xac00 and cp <= 0xd7a3 then
      local s = cp-0xac00
      emit(0x1100+s//588)
      emit(0x1161+s//28%21)
      if s%28 ~= 0 then emit(0x11a7+s%28) end
    else
      local cls = property(cp).combining
      local i = #points+1
      while cls ~= 0 and i > 1 and classes[i-1] > cls do i = i-1 end
      table.insert(points,i,cp)
      table.insert(classes,i,cls)
    end
  end
  for _,cp in utf8.codes(text,true) do emit(cp) end
  local out,starter,index,last = {},nil,nil,0
  for i,cp in ipairs(points) do
    local cls = classes[i]
    local merged = nfc and starter and (last == 0 or last < cls) and combine(starter,cp)
    if merged then
      starter,out[index] = merged,utf8.char(merged)
    else
      out[#out+1] = utf8.char(cp)
      if cls == 0 then starter,index = cp,#out end
      last = cls
    end
  end
  return table.concat(out)
end

local M = {}
function M.init(P, G)
  G.unidata_version = "15.1.0"
  local function point(c)
    c = P.payload(c)
    if type(c) ~= "string" or utf8.len(c,1,-1,true) ~= 1 then P.fail("TypeError") end
    return utf8.codepoint(c,1,1,true)
  end
  for _,key in ipairs({"category","bidirectional","combining"}) do
    G[key] = P.native(function(a) return property(point(a[1]))[key] end)
  end
  local names
  G.decomposition = P.native(function(a)
    local pair = decomp[point(a[1])]
    if not pair then return "" end
    return string.format(pair[2] and "%04X %04X" or "%04X",table.unpack(pair))
  end)
  G.lookup = P.native(function(a,k)
    if #a ~= 1 or #k > 0 or type(a[1]) ~= "string" then P.fail("TypeError") end
    if not names then names = R.need("../python/unicode_escape")(R.need("../python/unicode_names")) end
    local cp = names.lookup(a[1])
    if not cp then P.fail("KeyError","undefined character name "..P.repr(a[1])) end
    return utf8.char(cp)
  end)
  G.name = P.native(function(a)
    local cp = point(a[1])
    local name = property(cp).category ~= "Cc" and P.codec.unicode_name(cp)
    if name then return name end
    if a[2] ~= nil then return a[2] end
    P.fail("ValueError","no such name")
  end)
  G.normalize = P.native(function(a)
    local compat = a[1] == "NFKC" or a[1] == "NFKD"
    if a[1] ~= "NFC" and a[1] ~= "NFD" and not compat then P.fail("ValueError","invalid normalization form") end
    local text = P.payload(a[2])
    if type(text) ~= "string" then P.fail("TypeError") end
    if compat then
      if text:find("[\128-\255]") then P.fail("NotImplementedError","non-ASCII compatibility normalization") end
      return text
    end
    return normalize(text,a[1] == "NFC")
  end)
end
return M
