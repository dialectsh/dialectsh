-- SPDX-License-Identifier: MIT
-- Python imports urllib.parse for URL components, quoting and query encoding.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local function quote(s,safe,plus)
    if type(s) ~= "string" or type(safe) ~= "string" then P.fail("TypeError") end
    return (s:gsub("[^a-zA-Z0-9._~-]",function(c)
      if plus and c == " " then return "+" end
      if c:byte() < 128 and safe:find(c,1,true) then return c end
      return string.format("%%%02X",c:byte())
    end))
  end
  G.quote_from_bytes = P.native(function(a,k)
    local safe = a[2] or H.options(k).safe or "/"
    if P.kind(safe) == "bytes" then safe = safe.raw end
    return quote(P.buffer(a[1]),safe)
  end)
  local N=P.none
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
        if o.encoding~=nil and o.encoding~=N or o.errors~=nil and o.errors~=N then P.fail("TypeError") end
        s=P.buffer(s)
      end
      return quote(s,safe,plus)
    end)
  end
  R.need("python/url_parts")(P,G,H)
  R.need("python/url_legacy")(P,G,H)
  G.urlencode = P.native(function(a,k)
    local o=H.bind(a,k,{"query","doseq","safe","encoding","errors","quote_via"})
    if o.query==nil then P.fail("TypeError") end
    local safe=H.optional(o.safe,"")
    local doseq=P.truth(H.optional(o.doseq,false))
    local via=H.optional(o.quote_via,G.quote_plus)
    local function encode(x)
      if P.kind(P.payload(x))=="bytes" then return H.call(via,P.payload(x),safe) end
      return H.call(via,P.show(x),safe,H.optional(o.encoding,N),H.optional(o.errors,N))
    end
    local result = {}
    local pairs = o.query
    if H.get(pairs,"items") ~= P.none then pairs = H.method(pairs,"items") end
    for pair in P.iter(pairs) do
      local key,value = encode(P.get(pair,0)).."=",P.get(pair,1)
      local scalar=type(P.payload(value))=="string" or P.kind(P.payload(value))=="bytes"
      if doseq and not scalar and H.get(value,"__len__") ~= P.none then
        for item in P.iter(value) do result[#result+1] = key..encode(item) end
      else
        result[#result+1] = key..encode(value)
      end
    end
    return table.concat(result,"&")
  end)
end
return M
