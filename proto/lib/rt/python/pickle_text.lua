-- SPDX-License-Identifier: MIT
-- Text operands of protocol 0 pickles: numbers, memo keys and strings. The bytes come from outside, so every form
-- is checked here and refused with a Python exception. The C and the pure Python reader of CPython differ in what
-- they accept and in their messages; pure selects the second.
local function reader(P,H,fail)
  local B = P.builtins
  local function undecodable(raw,first,last,reason)
    P.fail("UnicodeDecodeError","rawunicodeescape",P.bytes(raw),first-1,last,reason)
  end
  -- int() of the line's bytes, as pickle.py does; or of its text, which has to be ASCII, as _pickle.c does
  local function parse(s,base,pure)
    if pure then return H.call(B.int,P.bytes(s),base) end
    local text = P.codec.decode(s,"utf-8","strict")
    if text:find("[\128-\255]") then
      P.fail("ValueError","invalid literal for int() with base "..base..": "..P.repr(text))
    end
    return H.call(B.int,text,base)
  end
  local function present(s,pure)
    if s == "" and not pure then fail("pickle data was truncated") end
  end

  local T = {}
  function T.int(s,pure)
    present(s,pure)
    if s == "01" or s == "00" then return s == "01" end
    if pure then return parse(s,0,true) end
    -- strtol reads a leading zero as octal; 21 octal digits always fit
    local sign,octal = s:match("^%s*([+-]?)0+([0-7]+)$")
    if octal and #octal <= 21 then return tonumber(octal,8) * (sign == "-" and -1 or 1) end
    if s:find("[\128-\255]") then P.fail("ValueError","could not convert string to int") end
    local ok,value = pcall(parse,s,0)
    if ok then return value end
    if P.is_exception(value) and P.matches(value,B.ValueError) then
      P.fail("ValueError","could not convert string to int")
    end
    error(value,0)
  end
  function T.long(s,pure)
    present(s,pure)
    return parse((s:gsub("L$","")),0,pure)
  end
  function T.float(s,pure)
    present(s,pure)
    if pure then return H.call(B.float,P.bytes(s)) end
    if s:find("[_%s\128-\255]") then P.fail("ValueError","could not convert string to float") end
    local value = H.call(B.float,s)
    if (value == math.huge or value == -math.huge) and s:find("%d") then
      P.fail("OverflowError","value too large to convert to float: "..P.repr(s))
    end
    return value
  end
  -- the memo key of PUT and GET
  function T.key(s,pure)
    present(s,pure)
    local value = parse(pure and s or s.."\n",10,pure)
    if type(value) ~= "table" then return value end
    if pure then
      if P.ints.negative(value) then return -1 end
      return P.show(value)
    end
    P.fail("OverflowError","Python int too large to convert to C ssize_t")
  end

  -- raw-unicode-escape: Latin-1 with \uXXXX and \UXXXXXXXX; a backslash pair stands for itself
  function T.unicode(s)
    local out,i = {},1
    while true do
      local at = s:find("\\",i,true)
      local plain = s:sub(i,(at or #s+1)-1)
      out[#out+1] = plain:gsub("[\128-\255]",function(c) return utf8.char(c:byte()) end)
      if not at then break end
      local c = s:sub(at+1,at+1)
      local width = c == "u" and 4 or c == "U" and 8
      if width then
        local digits = s:match("^%x*",at+2):sub(1,width)
        if #digits < width then
          undecodable(s,at,at+1+#digits,width == 4 and "truncated \\uXXXX escape" or "truncated \\UXXXXXXXX escape")
        end
        local code = tonumber(digits,16)
        if code > 0x10ffff then undecodable(s,at,at+9,"\\Uxxxxxxxx out of range") end
        out[#out+1] = utf8.char(code)
        i = at+2+width
      elseif c == "\\" then
        out[#out+1] = "\\\\"
        i = at+2
      else
        out[#out+1] = "\\"
        i = at+1
      end
    end
    return table.concat(out)
  end

  -- a quoted str or bytes of Python 2; legacy decodes the bytes
  function T.quoted(s,legacy)
    local quote=s:sub(1,1)
    if #s<2 or quote~="'" and quote~='"' or s:sub(-1)~=quote then fail("unquoted STRING") end
    local escapes={n="\n",r="\r",t="\t",a="\a",b="\b",f="\f",v="\v",["\\"]="\\",["'"]="'",['"']='"'}
    local out,i={},2
    while i<#s do
      local c=s:sub(i,i)
      if c=="\\" then
        i=i+1
        if i==#s then P.fail("ValueError","Trailing \\ in string") end
        c=s:sub(i,i)
        if c=="x" then
          local digits=s:match("^x(%x%x)",i)
          if not digits then P.fail("ValueError","invalid hex escape") end
          c=string.char(tonumber(digits,16))
          i=i+2
        elseif c:match("[0-7]") then
          local digits=s:match("^[0-7][0-7]?[0-7]?",i)
          c=string.char(tonumber(digits,8)%256)
          i=i+#digits-1
        else c=escapes[c] or "\\"..c end
      end
      out[#out+1]=c
      i=i+1
    end
    return legacy(table.concat(out))
  end
  return T
end
return reader
