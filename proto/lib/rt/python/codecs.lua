-- SPDX-License-Identifier: MIT
local cjk=R.need("python/cjk_names")
-- Text may contain lone surrogates internally. Binary data stays opaque until
-- an explicit decode. Error offsets count bytes on input, code points on output.
local M = {}

local aliases=R.need("python/codec_names")
local pages=R.need("python/codepages")
local signature="\239\187\191"

local function escape(cp)
  local fmt = cp < 256 and "\\x%02x" or (cp < 65536 and "\\u%04x" or "\\U%08x")
  return string.format(fmt, cp)
end

-- Return the number of bytes accepted before an error. For a truncated or
-- malformed sequence, replace only its valid prefix and reconsider the next
-- byte, including when a second byte would imply a noncanonical encoding.
local function unit(raw, pos, pass)
  local first = raw:byte(pos)
  if first < 0x80 then return 1 end
  if first < 0xc2 or first > 0xf4 then return 1, "invalid start byte" end
  local width = first < 0xe0 and 2 or (first < 0xf0 and 3 or 4)
  for offset = 1, width - 1 do
    local next_byte = raw:byte(pos + offset)
    if not next_byte then return offset, "unexpected end of data" end
    if next_byte < 0x80 or next_byte > 0xbf or (offset == 1 and
        ((first == 0xe0 and next_byte < 0xa0) or (first == 0xed and next_byte >= 0xa0
          and not (pass and raw:sub(pos + 2, pos + 2):match("[\128-\191]")))
        or (first == 0xf0 and next_byte < 0x90) or (first == 0xf4 and next_byte >= 0x90))) then
      return offset, "invalid continuation byte"
    end
  end
  return width
end

M.unit = unit

function M.new(P)
  local fail = P.fail
  local function wide(s,name,errors,encode)
    local size=name:find("16") and 2 or name:find("32") and 4
    local fmt=(name:find("be") and ">" or "<").."I"..size
    local bom=name:match("%d$")~=nil
    local parts={}
    local function put(n) parts[#parts+1]=string.pack(fmt,n) end
    if encode then
      if bom then put(0xfeff) end
      for _,n in utf8.codes(s,true) do
        if n>=0xd800 and n<=0xdfff and errors~="surrogatepass" then
          if errors=="replace" then put(63)
          elseif errors~="ignore" then P.fail("UnicodeEncodeError",name,s,0,1,"surrogates not allowed") end
        elseif size==2 and n>=65536 then
          put(0xd800+((n-65536)>>10))
          put(0xdc00+(n&1023))
        else put(n) end
      end
      return table.concat(parts)
    end
    local i=1
    if bom and #s>=size then
      if s:sub(1,size)==string.pack(">I"..size,0xfeff) then fmt=">I"..size end
      if string.unpack(fmt,s)==0xfeff then i=size+1 end
    end
    local label=bom and name..(fmt:sub(1,1)==">" and "-be" or "-le") or name
    while i<=#s do
      local start,n=i
      if i+size-1<=#s then n,i=string.unpack(fmt,s,i) else i=#s+1 end
      if size==2 and n and n>=0xd800 and n<0xdc00 and i<#s then
        local low=string.unpack(fmt,s,i)
        if low>=0xdc00 and low<0xe000 then n,i=65536+(n-0xd800)*1024+low-0xdc00,i+2 end
      end
      if not n or n>0x10ffff or n>=0xd800 and n<0xe000 and errors~="surrogatepass" then
        local reason="truncated data"
        if n and size==4 then
          reason=n>0x10ffff and "code point not in range(0x110000)" or "code point in surrogate code point range(0xd800, 0xe000)"
        elseif n and n>=0xdc00 then reason="illegal encoding"
        elseif n and i>=#s then
          reason="unexpected end of data"
          i=#s+1
        elseif n then reason="illegal UTF-16 surrogate" end
        if errors=="replace" then n=0xfffd
        elseif errors=="backslashreplace" then
          for j=start,i-1 do parts[#parts+1]=escape(s:byte(j)) end
          n=nil
        elseif errors=="ignore" then n=nil
        else P.fail("UnicodeDecodeError",label,P.bytes(s),start-1,i-1,reason) end
      end
      if n then parts[#parts+1]=utf8.char(n) end
    end
    return table.concat(parts)
  end

  local function name(value, default, method, argument)
    if value == nil then return default end
    local obj = value
    value = P.payload(value)
    if type(value) ~= "string" then
      if not method then fail("TypeError", P.must_be("argument", "str", obj)) end
      local actual = obj == P.none and "None" or P.typeof(obj).name
      fail("TypeError", method .. "() argument '" .. argument .. "' must be str, not " .. actual)
    end
    if value:find("\0", 1, true) then fail("ValueError", "embedded null character") end
    return value
  end
  local function controls(method, encoding, errors)
    encoding = name(encoding, "utf-8", method, "encoding")
    return encoding, name(errors, "strict", method, "errors")
  end
  local function options(encoding, errors, empty)
    encoding = name(encoding, "utf-8")
    errors = name(errors, "strict")
    local normalized = encoding:lower():gsub("[^a-z0-9.]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    local codec = aliases[normalized]
    if codec and not cjk[codec] then codec=codec:gsub("_","-") end
    if not codec and P.custom_codec then codec=P.custom_codec(normalized) end
    if not codec and not empty then fail("LookupError", "unknown encoding: " .. encoding) end
    return codec, errors
  end
  local function invalid(errors, class, ...)
    if errors == "strict" or errors == "surrogatepass" or errors == "surrogateescape" then
      fail(class, ...)
    end
    if errors == "xmlcharrefreplace" or errors == "namereplace" then
      fail("TypeError", "don't know how to handle UnicodeDecodeError in error callback")
    end
    fail("LookupError", "unknown error handler name '" .. errors .. "'")
  end

  local name_by_cp, name_data
  local function unicode_name(cp)
    if not name_data then name_data = R.need("../python/unicode_names") end
    if cp >= 0xAC00 and cp <= 0xD7A3 then
      local s = cp - 0xAC00
      local l = s // 588 + 1
      local v = (s % 588) // 28 + 1
      local t = s % 28 + 1
      return "HANGUL SYLLABLE " .. name_data.lead[l] .. name_data.vowel[v] .. name_data.tail[t]
    end
    for prefix, ranges in pairs(name_data.hex) do
      for i = 1, #ranges, 2 do
        if cp >= ranges[i] and cp <= ranges[i + 1] then
          return string.format("%s-%04X", prefix, cp)
        end
      end
    end
    if not name_by_cp then
      name_by_cp = {}
      local previous, code = "", 0
      for entry in name_data.encoded:gmatch("[^|\n]+") do
        if entry:sub(1, 1) == "@" then
          code = tonumber(entry:sub(2), 16)
        else
          local count, suffix = entry:match("^(%d+):(.*)$")
          if count then entry = previous:sub(1, tonumber(count)) .. suffix end
          name_by_cp[code] = name_by_cp[code] or entry
          previous, code = entry, code + 1
        end
      end
    end
    return name_by_cp[cp]
  end

  local provider
  local function acquire(decoding)
    if provider then return provider end
    local ok,mod = pcall(P.import_module,"unicodedata",0)
    local found,token = false,nil
    if ok then found,token = pcall(P.attr,mod,"_ucnhash_CAPI") end
    if not found or not token or token ~= P.unicode_provider then
      if decoding then fail("UnicodeError","\\N escapes not supported (can't load unicodedata module)") end
      if not ok then fail("ImportError",'PyCapsule_Import could not import module "unicodedata"') end
      if not found then error(token,0) end
      fail("AttributeError",'PyCapsule_Import "unicodedata._ucnhash_CAPI" is not valid')
    end
    provider = R.need("python/ucd")
    return provider
  end
  local function replacement(cp)
    local db = acquire(false)
    local name
    if cp >= 0xf0000 and cp < 0x100000 then name = db.private_name(cp)
    elseif cp >= 0x20 and (cp < 0x7f or cp >= 0xa0) then name = unicode_name(cp) end
    return name and ("\\N{" .. name .. "}") or escape(cp)
  end

  function P.codec_message(exc)
    local codec, obj, first, last, reason = table.unpack(exc.args.data)
    if type(codec) ~= "string" or type(reason) ~= "string" or math.type(first) ~= "integer"
      or math.type(last) ~= "integer" or first < 0 or first >= last then return nil end
    local decode = exc.cls == P.builtins.UnicodeDecodeError
    local detail
    if first + 1 ~= last then
      detail = (decode and "bytes" or "characters") .. " in position " .. first .. "-" .. (last - 1)
    elseif decode and P.kind(obj) == "bytes" and last <= #obj.raw then
      detail = string.format("byte 0x%02x in position %d", obj.raw:byte(last), first)
    elseif not decode and type(obj) == "string" and last <= P.length(obj) then
      local pos = utf8.offset(obj, last)
      detail = "character '" .. escape(utf8.codepoint(obj, pos, pos, true)) .. "' in position " .. first
    else
      return nil
    end
    return "'" .. codec .. "' codec can't " .. (decode and "decode " or "encode ") .. detail .. ": " .. reason
  end

  local escapes = {a="\a",b="\b",t="\t",n="\n",v="\v",f="\f",r="\r",
    ["\\"]="\\",["'"]="'",['"']='"',["\n"]=""}
  local function unescape(raw,mode)
    local out,i = {},1
    while i <= #raw do
      local c = raw:sub(i,i)
      local start = i
      i = i+1
      local value = utf8.char(c:byte())
      if c == "\\" then
        local key = raw:sub(i,i)
        i = i+1
        local width = ({x=2,u=4,U=8})[key]
        if width then
          local hex = raw:sub(i,i+width-1):match("^%x*")
          i = i+#hex
          local code = tonumber(hex,16)
          if #hex == width and code <= 0x10ffff then value = utf8.char(code)
          elseif mode == "ignore" then value = ""
          elseif mode == "replace" then value = utf8.char(0xfffd)
          else invalid(mode,"UnicodeDecodeError","unicodeescape",P.bytes(raw),start-1,i-1,"invalid escape") end
        elseif key == "N" then
          local db = acquire(true)
          local reason = "malformed \\N character escape"
          value = nil
          if raw:sub(i,i) == "{" then
            local finish = raw:find("}",i+1,true)
            if not finish then i = #raw+1
            elseif finish == i+1 then i = finish
            else
              value = db.lookup(raw:sub(i+1,finish-1),false,true)
              reason = "unknown Unicode character name"
              i = finish+1
            end
          end
          if not value then
            if mode == "ignore" then value = ""
            elseif mode == "replace" then value = utf8.char(0xfffd)
            else invalid(mode,"UnicodeDecodeError","unicodeescape",P.bytes(raw),start-1,i-1,reason) end
          end
        elseif key:match("[0-7]") then
          local octal = raw:sub(i-1,i+1):match("^[0-7]+")
          value = utf8.char(tonumber(octal,8))
          i = i+#octal-1
        elseif key == "" then
          invalid(mode,"UnicodeDecodeError","unicodeescape",P.bytes(raw),start-1,start,"trailing backslash")
        else value = escapes[key] or "\\"..utf8.char(key:byte()) end
      end
      out[#out+1] = value
    end
    return table.concat(out)
  end

  local function decode(raw, encoding, errors)
    local codec, mode = options(encoding, errors, #raw == 0)
    if type(codec)=="table" then return P.get(P.call(codec.decode,{P.bytes(raw),mode},{}),0) end
    if codec=="utf-7" then return (R.need("python/utf7").decode(P,raw,mode,true)) end
    if cjk[codec] then return (R.need("python/cjk").decode(P,codec,raw,mode,true)) end
    if codec=="utf-8-sig" then
      raw=raw:gsub("^"..signature,"")
      codec="utf-8"
    end
    if codec and codec:match("^utf%-%d%d") then return wide(raw,codec,mode,false) end
    local page=pages[codec]
    if codec == "idna" then return R.need("python/idna").decode(P,raw,mode) end
    if codec == "punycode" then return R.need("python/punycode").decode(raw,fail) end
    if codec == "unicode-escape" then return unescape(raw,mode) end
    if codec == "utf-8" and utf8.len(raw) then return raw end
    if not raw:find("[\128-\255]") then return raw end
    if codec == "latin-1" then
      return (raw:gsub("[\128-\255]", function(byte) return utf8.char(byte:byte()) end))
    end
    local out, pos = {}, 1
    while pos <= #raw do
      local size, reason = 1, nil
      local mapped=page and page.decode[raw:byte(pos)]
      if page and raw:byte(pos)>127 then
        if not mapped then reason="character maps to <undefined>" end
      elseif codec == "utf-8" then
        size, reason = unit(raw, pos, mode == "surrogatepass")
      elseif raw:byte(pos) > 127 then
        reason = "ordinal not in range(128)"
      end
      if not reason then
        out[#out + 1] = mapped or raw:sub(pos, pos + size - 1)
      elseif mode == "replace" then
        out[#out + 1] = "\u{fffd}"
      elseif mode == "backslashreplace" or mode == "surrogateescape" then
        for i = pos, pos + size - 1 do
          local b = raw:byte(i)
          out[#out + 1] = mode == "surrogateescape" and utf8.char(0xdc00 + b) or escape(b)
        end
      elseif mode ~= "ignore" then
        invalid(mode, "UnicodeDecodeError", page and "charmap" or codec, P.bytes(raw), pos - 1, pos - 1 + size, reason)
      end
      pos = pos + size
    end
    return table.concat(out)
  end

  local function encode(text, encoding, errors)
    local codec, mode = options(encoding, errors)
    if type(codec)=="table" then return P.buffer(P.get(P.call(codec.encode,{text,mode},{}),0)) end
    if codec=="utf-7" then return R.need("python/utf7").encode(text) end
    if cjk[codec] then return (R.need("python/cjk").encode(P,codec,text,mode,true)) end
    if codec=="utf-8-sig" then return signature..encode(text,"utf-8",mode) end
    if codec:match("^utf%-%d%d") then return wide(text,codec,mode,true) end
    local page=pages[codec]
    if codec == "idna" then return R.need("python/idna").encode(P,text,mode) end
    if codec == "punycode" then return R.need("python/punycode").encode(text) end
    if codec == "unicode-escape" then
      local out = {}
      local special = {[9]="\\t",[10]="\\n",[13]="\\r",[92]="\\\\"}
      for _,cp in utf8.codes(text,true) do
        out[#out+1] = special[cp] or (cp >= 32 and cp < 127 and string.char(cp) or escape(cp))
      end
      return table.concat(out)
    end
    local utf = codec == "utf-8"
    if utf and (mode == "surrogatepass" or not text:find("\237[\160-\191]")) then return text end
    local limit = (page or codec == "ascii") and 128 or 256
    local function valid(cp)
      if utf then return cp < 0xd800 or cp > 0xdfff end
      return cp < limit or page and page.encode[cp]
    end
    local out, index = {}, 0
    for pos, cp in utf8.codes(text, true) do
      if valid(cp) then
        out[#out + 1] = utf and utf8.char(cp) or page and page.encode[cp] or string.char(cp)
      elseif mode == "surrogateescape" and cp >= 0xdc80 and cp <= 0xdcff then
        out[#out + 1] = string.char(cp - 0xdc00)
      elseif mode == "replace" then
        out[#out + 1] = "?"
      elseif mode == "backslashreplace" then
        out[#out + 1] = escape(cp)
      elseif mode == "xmlcharrefreplace" then
        out[#out + 1] = "&#" .. cp .. ";"
      elseif mode == "namereplace" then
        out[#out + 1] = replacement(cp)
      elseif mode ~= "ignore" then
        local last = index
        for _, other in utf8.codes(text:sub(pos), true) do
          if valid(other) then break end
          last = last + 1
        end
        local reason = utf and "surrogates not allowed" or "ordinal not in range(" .. limit .. ")"
        invalid(mode, "UnicodeEncodeError", page and "charmap" or codec, text, index, last, page and "character maps to <undefined>" or reason)
      end
      index = index + 1
    end
    return table.concat(out)
  end
  return {acquire=acquire, replacement=replacement,
    encode=encode, decode=decode, controls=controls, invalid=invalid, escape=escape, unicode_name=unicode_name, options=options}
end

return M
