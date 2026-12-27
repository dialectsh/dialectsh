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

local ucd = R.need("python/ucd")
local compatibility = ucd.database(false).compatibility
-- Pre-Unicode 4 normalization mappings from NormalizationCorrections.
local original = {
  [0x2f868]=0x2136a,[0x2f874]=0x5f33,[0x2f91f]=0x43ab,[0x2f95f]=0x7aae,[0x2f9bf]=0x4d57,
}

-- Canonical order: each run of combining characters sorted by class, those of the same class in the order they came.
local function reorder(points,classes)
  local first,sorted = 1,true
  local function finish(last)
    if not sorted then
      local at = {}
      for i=first,last do at[i-first+1] = i end
      table.sort(at,function(a,b) return classes[a] < classes[b] or classes[a] == classes[b] and a < b end)
      local cps,cls = {},{}
      for i,from in ipairs(at) do cps[i],cls[i] = points[from],classes[from] end
      table.move(cps,1,#cps,first,points)
      table.move(cls,1,#cls,first,classes)
    end
  end
  for i,cls in ipairs(classes) do
    if cls == 0 then
      finish(i-1)
      first,sorted = i+1,true
    elseif i > first and classes[i-1] > cls then sorted = false end
  end
  finish(#classes)
end

local function normalize(text,nfc,compat,old)
  if not text:find("[\128-\255]") then return text end
  local points,classes = {},{}
  local function emit(cp)
    if old and original[cp] then cp = original[cp] end
    local pair = decomp[cp] or compat and compatibility[cp]
    if old and old(cp).category == "Cn" then pair = nil end
    if pair then
      for _,part in ipairs(pair) do emit(part) end
    elseif cp >= 0xac00 and cp <= 0xd7a3 then
      local s = cp-0xac00
      emit(0x1100+s//588)
      emit(0x1161+s//28%21)
      if s%28 ~= 0 then emit(0x11a7+s%28) end
    else
      points[#points+1] = cp
      classes[#classes+1] = (old or property)(cp).combining
    end
  end
  for _,cp in utf8.codes(text,true) do emit(cp) end
  reorder(points,classes)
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
  local function point(c)
    c = P.payload(c)
    if type(c) ~= "string" or utf8.len(c,1,-1,true) ~= 1 then
      P.fail("TypeError",
        type(c) ~= "string" and P.must_be("argument","a unicode character",c) or "need a single Unicode character as parameter")
    end
    return utf8.codepoint(c,1,1,true)
  end
  local function install(target,legacy)
    local db = ucd.database(legacy)
    local old = legacy and db.property
    local basic = old or property
    target.unidata_version = legacy and "3.2.0" or "15.1.0"
    local function method(name,count,fn,optional)
      target[name] = P.native(function(a,k)
        if #k > 0 or #a < count or #a > count + (optional and 1 or 0) then
          P.bad_call(a,k,count,count + (optional and 1 or 0))
        end
        return fn(a)
      end)
      target[name].name = name
    end
    for _,key in ipairs({"category","bidirectional","combining"}) do
      method(key,1,function(a) return basic(point(a[1]))[key] end)
    end
    for _,key in ipairs({"east_asian_width","mirrored"}) do
      method(key,1,function(a) return db.property(point(a[1]))[key] end)
    end
    for _,key in ipairs({"decimal","digit","numeric"}) do
      method(key,1,function(a)
        local record = db.numbers[point(a[1])]
        if record and record[key] then return record[key] end
        if a[2] ~= nil then return a[2] end
        P.fail("ValueError","not a " .. key .. (key == "numeric" and " character" or ""))
      end,true)
    end
    method("decomposition",1,function(a)
      local cp = point(a[1])
      if old and old(cp).category == "Cn" then return "" end
      if compatibility[cp] then return compatibility[cp].text end
      local pair = decomp[cp]
      -- a Hangul syllable has no row: it is made of a consonant, a vowel and perhaps another consonant
      local index = cp - 0xAC00
      if index >= 0 and index < 11172 then
        local tail = index % 28
        local text = string.format("%04X %04X", 0x1100 + index // 588, 0x1161 + index % 588 // 28)
        return tail > 0 and string.format("%s %04X", text, 0x11A7 + tail) or text
      end
      if not pair then return "" end
      return string.format(pair[2] and "%04X %04X" or "%04X",table.unpack(pair))
    end)
    method("lookup",1,function(a)
      local name = P.payload(a[1])
      if type(name) ~= "string" then P.fail("TypeError", P.must_be("lookup() argument","str",a[1])) end
      local result = ucd.lookup(name,legacy)
      if not result then P.fail("KeyError","undefined character name "..P.repr(name)) end
      return result
    end)
    method("name",1,function(a)
      local cp = point(a[1])
      local cat = basic(cp).category
      local name = cat ~= "Cc" and cat ~= "Cn" and P.codec.unicode_name(cp)
      if name then return name end
      if a[2] ~= nil then return a[2] end
      P.fail("ValueError","no such name")
    end,true)
    local function normalized(a)
      local form,text = P.payload(a[1]),P.payload(a[2])
      if type(text) ~= "string" or type(form) ~= "string" then
        P.fail("TypeError",
          P.must_be("normalize() argument "..(type(form) ~= "string" and 1 or 2),"str",type(form) ~= "string" and form or text))
      end
      if text == "" then return "" end
      local compat = form == "NFKC" or form == "NFKD"
      if form ~= "NFC" and form ~= "NFD" and not compat then P.fail("ValueError","invalid normalization form") end
      return normalize(text,form == "NFC" or form == "NFKC",compat,old)
    end
    method("normalize",2,normalized)
    method("is_normalized",2,function(a) return normalized(a) == P.payload(a[2]) end)
  end
  -- Native codecs check the provider token once in each interpreter.
  P.unicode_provider = P.unicode_provider or P.instance(P.builtins.object)
  G._ucnhash_CAPI = P.unicode_provider
  install(G,false)
  G.UCD = P.class("UCD",{},{__module__="unicodedata"})
  G.ucd_3_2_0 = P.instance(G.UCD)
  install(G.ucd_3_2_0.attrs,true)
end
M.normalize = normalize
return M
