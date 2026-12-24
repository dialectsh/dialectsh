-- SPDX-License-Identifier: MIT
-- Python imports email._encoded_words for encoding and decoding MIME header words.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local function q(data)
    return (data:gsub("_"," "):gsub("=(%x%x)",function(h) return string.char(tonumber(h,16)) end))
  end
  local function b(data,defects)
    local function defect(name)
      P.push(defects,H.method(P.import_module("email.errors",0),"InvalidBase64"..name.."Defect"))
    end
    local clean=data:gsub("[^%w+/=]","")
    if clean~=data then defect("Characters") end
    local body=clean:match("^(.*[^=])") or ""
    if #body%4==1 then
      defect("Length")
      return data
    end
    local padding=(-#body)%4
    if #clean-#body<padding then defect("Padding") end
    return H.method(P.import_module("base64",0),"b64decode",body..("="):rep(padding)).raw
  end
  for key,fn in pairs({q=q,b=b}) do
    G["decode_"..key]=P.native(function(a)
      local defects=P.list({})
      return P.tuple({P.bytes(fn(P.buffer(a[1]),defects)),defects})
    end)
  end
  local fn=R.need("python/nativeargs")(P)
  local function encode_q(data)
    return (P.buffer(data):gsub("[^%w!*+/-]",function(c)
      if c==" " then return "_" end
      return string.format("=%02X",c:byte())
    end))
  end
  local function encode_b(data)
    return H.method(P.import_module("base64",0),"b64encode",data).raw
  end
  G.encode_q=fn({"bstring"},1,encode_q)
  G.encode_b=fn({"bstring"},1,encode_b)
  G.encode=fn({"string","charset","encoding","lang"},1,function(text,charset,enc,lang)
    charset=H.optional(charset,"utf-8")
    lang=H.optional(lang,"")
    if type(text)~="string" or type(charset)~="string" or type(lang)~="string" then
      P.fail("TypeError", "the text, the character set and the language must be strings")
    end
    local bytes
    if charset=="unknown-8bit" then bytes=H.method(text,"encode","ascii","surrogateescape")
    else bytes=H.method(text,"encode",charset) end
    if enc==nil or enc==P.none then
      local size=4*((#bytes.raw+2)//3)
      enc=#encode_q(bytes)<size+5 and "q" or "b"
    end
    local f=({q=encode_q,b=encode_b})[enc]
    if not f then P.fail("KeyError",enc) end
    if lang~="" then charset=charset.."*"..lang end
    return "=?"..charset.."?"..enc.."?"..f(bytes).."?="
  end)
  G.decode=P.native(function(a)
    local cs,enc,data=a[1]:match("^=%?([^?]+)%?([^?]+)%?(.-)%?=$")
    if not cs then P.fail("ValueError", "not enough values to unpack (expected 5, got 1)") end
    local charset,lang=cs:match("^([^*]+)%*?(.*)$")
    local fn=G["decode_"..enc:lower()]
    if not fn then P.fail("KeyError",enc:lower()) end
    local result=H.call(fn,H.method(data,"encode","ascii","surrogateescape"))
    local bytes,defects=table.unpack(result.data)
    local function convert()
      H.method(charset,"encode","ascii")
      return H.method(bytes,"decode",charset)
    end
    local ok,text=pcall(convert)
    if not ok then
      local defect
      if not P.is_exception(text) then error(text,0) end
      if P.matches(text,P.builtins.UnicodeDecodeError) then defect="UndecodableBytesDefect"
      elseif P.matches(text,P.builtins.LookupError) or P.matches(text,P.builtins.UnicodeEncodeError) then
        if charset:lower()~="unknown-8bit" then defect="CharsetError" end
        charset="ascii"
      else error(text,0) end
      if defect then P.push(defects,H.method(P.import_module("email.errors",0),defect)) end
      text=H.method(bytes,"decode",charset,"surrogateescape")
    end
    return P.tuple({text,cs:match("^[^*]+"),lang,defects})
  end)
end
return M
