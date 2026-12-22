-- SPDX-License-Identifier: MIT
-- RFC 3490 labels with the Unicode 3.2 normalization and bidi properties.
local puny = R.need("python/punycode")
local M = {}

local function ignored(cp)
  return cp == 0xad or cp == 0x34f or cp == 0x1806 or cp == 0xfeff
    or cp >= 0x180b and cp <= 0x180d or cp >= 0x200b and cp <= 0x200d
    or cp == 0x2060 or cp >= 0xfe00 and cp <= 0xfe0f
end

local function prohibited(cp, cat)
  if cp < 128 then return false end
  return cat == "Zs" or cat == "Cc" or cat == "Cs" or cat == "Co"
    or cp & 0xffff >= 0xfffe or cp >= 0xfdd0 and cp <= 0xfdef
    or cp >= 0xfff9 and cp <= 0xfffd or cp >= 0x2ff0 and cp <= 0x2ffb
    or cp == 0x340 or cp == 0x341 or cp == 0x6dd or cp == 0x70f or cp == 0x180e
    or cp >= 0x200e and cp <= 0x200f or cp >= 0x2028 and cp <= 0x202e
    or cp >= 0x2061 and cp <= 0x2063 or cp >= 0x206a and cp <= 0x206f
    or cp >= 0x1d173 and cp <= 0x1d17a or cp == 0xe0001 or cp >= 0xe0020 and cp <= 0xe007f
end

local function prepare(P,label,invalid)
  local old = R.need("python/ucd").database(true).property
  local normalize = R.need("python/mod/unicodedata").normalize
  local casefold = R.need("python/unicode").methods.casefold
  local mapped = {}
  for _,cp in utf8.codes(label,true) do
    if not ignored(cp) then mapped[#mapped+1] = casefold(utf8.char(cp)) end
  end
  label = normalize(table.concat(mapped),true,true,old)
  local rtl,first,last,left
  for i,cp in utf8.codes(label,true) do
    local prop = old(cp)
    if prohibited(cp,prop.category) then invalid("Invalid character " .. P.repr(utf8.char(cp)),1) end
    last = prop.bidirectional == "R" or prop.bidirectional == "AL"
    if i == 1 then first = last end
    rtl = rtl or last
    left = left or prop.bidirectional == "L"
  end
  if rtl and left then invalid("Violation of BIDI requirement 2",1) end
  if rtl and not (first and last) then invalid("Violation of BIDI requirement 3",1) end
  return label
end

local function ascii(P,label,invalid)
  if label:find("[\128-\255]") then
    label = prepare(P,label,invalid)
    if label:find("[\128-\255]") then
      if label:sub(1,4) == "xn--" then invalid("Label starts with ACE prefix") end
      if P.length(label) > 63 then invalid("label too long") end
      label = "xn--" .. puny.encode(label)
    end
  end
  if label == "" then invalid("label empty",1) end
  if #label > 63 then invalid("label too long") end
  return label
end

local function check(P,mode)
  if mode ~= "strict" then P.fail("UnicodeError","Unsupported error handling: " .. mode) end
end

function M.encode(P,text,mode)
  check(P,mode)
  local input = text:gsub("。","."):gsub("．","."):gsub("｡",".")
  local offset,labels = 0,{}
  for label in (input .. "."):gmatch("(.-)%.") do
    if label == "" and offset == P.length(input) then
      labels[#labels+1] = ""
      break
    end
    local n = P.length(label)
    labels[#labels+1] = ascii(P,label,function(why,length)
      P.fail("UnicodeEncodeError","idna",text,offset,offset+(length or n),why)
    end)
    offset = offset+n+1
  end
  return table.concat(labels,".")
end

function M.decode(P,raw,mode)
  check(P,mode)
  local pos = raw:find("[\128-\255]")
  if pos then P.fail("UnicodeDecodeError","idna",P.bytes(raw),pos-1,pos,"ordinal not in range(128)") end
  return (raw:gsub("()([^.]+)",function(start,label)
    if label:sub(1,4):lower() ~= "xn--" then return label end
    local function invalid(why,length)
      P.fail("UnicodeDecodeError","idna",P.bytes(raw),start-1,start-1+(length or #label),why)
    end
    if #label > 1024 then invalid("label way too long") end
    local decoded = puny.decode(label:sub(5),function(_,reason) invalid(reason) end)
    local roundtrip = ascii(P,decoded,invalid)
    if roundtrip:lower() ~= label:lower() then
      invalid("IDNA does not round-trip, '" .. P.repr(P.bytes(label)) .. "' != '" .. P.repr(P.bytes(roundtrip)) .. "'")
    end
    return decoded
  end))
end
return M
