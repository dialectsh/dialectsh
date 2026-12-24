-- SPDX-License-Identifier: MIT
-- Python imports urllib.parse for URL components, quoting and query encoding.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N=P.builtins,P.none
  local escapes={}
  local function escaped(n)
    if n<0 then return "%-"..string.format("%X",-n) end
    if n>255 then return string.format("%%%X",n) end
    if not escapes[n] then escapes[n]=string.format("%%%02X",n) end
    return escapes[n]
  end
  G.clear_cache=P.native(function(a,k)
    if #a+#k~=0 then P.bad_call(a,k,0,0) end
    escapes={}
    return N
  end)
  local always="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-~"
  G._ALWAYS_SAFE=H.call(B.frozenset,P.bytes(always))
  local methods={__module__="urllib.parse"}
  G._Quoter=P.class("_Quoter",{B.dict},methods)
  methods.__init__=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","safe"})
    local safe=H.call(B.set,G._ALWAYS_SAFE)
    if o.safe~=nil then H.method(safe,"update",o.safe) end
    P.write_attribute(o.self,"safe",H.call(B.frozenset,safe))
    return N
  end)
  methods.__missing__=P.native_method(function(a)
    local n=P.index(a[2])
    local value=P.contains(P.attr(a[1],"safe"),n) and H.call(B.chr,n) or escaped(n)
    P.set(a[1].storage,n,value)
    return value
  end)
  methods.__repr__=P.native_method(function(a) return "<Quoter "..P.repr(a[1].storage)..">" end)
  G.__getattr__=P.native(function(a)
    if a[1]~="Quoter" then P.fail("AttributeError","module 'urllib.parse' has no attribute "..P.repr(a[1])) end
    H.method(P.import_module("warnings",0),"warn","Quoter will be removed from urllib.parse in Python 3.14",B.DeprecationWarning)
    return G._Quoter
  end)
  local function quote(s,safe,plus)
    if type(s) ~= "string" or type(safe) ~= "string" then
      P.fail("TypeError", type(s)~="string" and "quote_from_bytes() expected bytes" or P.must_be("safe","str",safe))
    end
    return (s:gsub("[^a-zA-Z0-9._~-]",function(c)
      if plus and c == " " then return "+" end
      if c:byte() < 128 and safe:find(c,1,true) then return c end
      return escaped(c:byte())
    end))
  end
  G.quote_from_bytes = P.native(function(a,k)
    local safe = a[2] or H.options(k).safe or "/"
    if P.kind(safe) == "bytes" then safe = safe.raw end
    return quote(P.buffer(a[1]),safe)
  end)
  for _,plus in ipairs({true,false}) do
    G[plus and "quote_plus" or "quote"]=P.native(function(a,k)
      local o=H.bind(a,k,{"string","safe","encoding","errors"})
      local s=P.payload(o.string)
      local safe=H.optional(o.safe,plus and "" or "/")
      if P.kind(safe)=="bytes" then safe=safe.raw end
      if type(s)=="string" then
        local encoding=o.encoding
        local errors=o.errors
        if encoding==nil or encoding==N then encoding="utf-8" end
        if errors==nil or errors==N then errors="strict" end
        s=H.method(s,"encode",encoding,errors).raw
      else
        if o.encoding~=nil and o.encoding~=N or o.errors~=nil and o.errors~=N then
          P.fail("TypeError",
            o.encoding~=nil and o.encoding~=N and "quote() doesn't support 'encoding' for bytes" or "quote() doesn't support 'errors' for bytes")
        end
        if not P.byte_kind(P.kind(s)) then P.fail("TypeError","quote_from_bytes() expected bytes") end
        s=P.buffer(s)
      end
      return quote(s,safe,plus)
    end)
  end
  R.need("python/url_parts")(P,G,H)
  R.need("python/url_legacy")(P,G,H)
  G.urlencode = P.native(function(a,k)
    local o=H.bind(a,k,{"query","doseq","safe","encoding","errors","quote_via"})
    if o.query==nil then P.missing_arguments(o, {"query"}, 1) end
    local safe=H.optional(o.safe,"")
    local doseq=P.truth(H.optional(o.doseq,false))
    local via=H.optional(o.quote_via,G.quote_plus)
    local function encode(x)
      if P.kind(P.payload(x))=="bytes" then return H.call(via,P.payload(x),safe) end
      return H.call(via,P.show(x),safe,H.optional(o.encoding,N),H.optional(o.errors,N))
    end
    local result = {}
    local pairs = o.query
    if H.get(pairs,"items")~=N then pairs=H.method(pairs,"items")
    elseif P.length(pairs)>0 and P.kind(P.payload(P.get(pairs,0)))~="tuple" then
      P.fail("TypeError","not a valid non-string sequence or mapping object")
    end
    for pair in P.iter(pairs) do
      local fields=P.unpack(pair,2,-1)
      local key,value=encode(fields[1]).."=",fields[2]
      local scalar=type(P.payload(value))=="string" or P.kind(P.payload(value))=="bytes"
      if doseq and not scalar and H.get(value,"__len__") ~= P.none then
        for item in P.iter(value) do result[#result+1] = key..encode(item) end
      else
        result[#result+1] = key..encode(value)
      end
    end
    return table.concat(result,"&")
  end)
  local public=[[urlparse urlunparse urljoin urldefrag urlsplit urlunsplit urlencode parse_qs parse_qsl
    quote quote_plus quote_from_bytes unquote unquote_plus unquote_to_bytes
    DefragResult ParseResult SplitResult DefragResultBytes ParseResultBytes SplitResultBytes]]
  G.__all__=P.list({})
  for name in public:gmatch("%S+") do
    P.push(G.__all__,name)
    local obj=G[name]
    if P.kind(obj)=="native" then obj.function_module,obj.function_name="urllib.parse",name
    else obj.namespace.__module__="urllib.parse" end
  end
end
return M
