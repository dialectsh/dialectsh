-- SPDX-License-Identifier: MIT
-- Python imports http.cookies for HTTP cookie parsing and serialization.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local defineDictClass = R.need("python/mod/native-helpers").defineDictClass
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local N,nativeMethod=P.none,P.native_method
  local labels={path="Path",domain="Domain",secure="Secure",httponly="HttpOnly",expires="expires",comment="Comment",
    ["max-age"]="Max-Age",samesite="SameSite",version="Version"}
  local keys={"comment","domain","expires","httponly","max-age","path","samesite","secure","version"}
  local ms,ns={__module__="http.cookies"},{__module__="http.cookies"}
  for _,fields in ipairs({ms,ns}) do
    fields.__dict__=H.call(P.builtins.property,P.native(function(a) return P.attribute_dict(a[1]) end))
  end
  G.Morsel=defineDictClass(P,"Morsel",{P.builtins.dict},ms)
  G.SimpleCookie=defineDictClass(P,"SimpleCookie",{P.builtins.dict},ns)
  G.CookieError=P.class("CookieError",{P.builtins.Exception},{})
  local scan=R.need("python/cookie_scan")
  local flags={secure=true,httponly=true}
  local function invalid(key) raiseConstructed(P,H,G.CookieError,"Invalid key "..P.repr(key)) end
  local bind=R.need("python/testargs")(P)
  ms.__getstate__=nativeMethod(function(a,k)
    local self=bind(a,k,"self",1).self
    local state=P.dict()
    for _,key in ipairs({"key","value","coded_value"}) do P.set(state,key,H.get(self,key)) end
    return state
  end)
  ms.__setstate__=nativeMethod(function(a,k)
    local o=bind(a,k,"self state",2)
    if not P.isinstance(o.self,G.Morsel) then
      P.fail("TypeError", P.wrong_receiver("__setstate__","Morsel",o.self))
    end
    local key,value,code=P.get(o.state,"key"),P.get(o.state,"value"),P.get(o.state,"coded_value")
    local t=o.self.attrs
    t.key,t.value,t.coded_value=key,value,code
    return N
  end)
  ms.__init__=nativeMethod(function(a)
    a[1].attrs.key,a[1].attrs.value,a[1].attrs.coded_value=N,N,N
    for _,key in ipairs(keys) do P.set(a[1].storage,key,"") end
    return N
  end)
  -- (one of them would end the header line and start another)
  local function refuse_controls(...)
    for _,v in ipairs({...}) do
      if P.show(v):find("[%z\1-\31\127]") then
        raiseConstructed(P,H,G.CookieError,"Control characters are not allowed in cookies "..P.repr(v))
      end
    end
  end
  ms.__setitem__=nativeMethod(function(a)
    local key=a[2]:lower()
    if not labels[key] then invalid(key) end
    refuse_controls(a[3])
    P.set(a[1].storage,key,a[3])
    return N
  end)
  ms.set=nativeMethod(function(a)
    if not a[2]:find("^[%w!#$%%&'*+%-.^_`|~:]+$") or labels[a[2]:lower()] then invalid(a[2]) end
    refuse_controls(a[3],a[4])
    local t=a[1].attrs
    t.key,t.value,t.coded_value=a[2],a[3],a[4]
    return N
  end)
  ms.OutputString=nativeMethod(function(a)
    local x=a[1]
    local out={x.attrs.key.."="..x.attrs.coded_value}
    for _,key in ipairs(keys) do
      local v=P.get(x,key)
      if key=="secure" or key=="httponly" then
        if P.truth(v) then out[#out+1]=labels[key] end
      elseif v~="" then out[#out+1]=labels[key].."="..P.show(v) end
    end
    return table.concat(out,"; ")
  end)
  ms.output=nativeMethod(function(a,k) return (a[3] or H.options(k).header or "Set-Cookie:").." "..H.method(a[1],"OutputString") end)
  ms.__str__=ms.output
  local function put(x,key,value,encoded)
    local item=P.lookup(x.storage,key) or H.call(G.Morsel)
    local code=P.show(value)
    code=encoded or scan.quote(code)
    H.method(item,"set",key,value,code)
    P.set(x.storage,key,item)
    return item
  end
  ns.__setitem__=nativeMethod(function(a)
    if P.isinstance(a[3],G.Morsel) then P.set(a[1].storage,a[2],a[3])
    else put(a[1],a[2],a[3]) end
    return N
  end)
  ns.load=nativeMethod(function(a)
    local x,s=a[1],a[2]
    if type(s)~="string" then
      for key in P.iter(s) do put(x,key,P.get(s,key)) end
      return N
    end
    local last
    for _,item in ipairs(scan.scan(s,labels,flags)) do
      if item.attribute then H.method(last,"__setitem__",item.key,item.value==nil and N or item.value)
      else last=put(x,item.key,scan.unquote(item.value),item.value) end
    end
    return N
  end)
  ns.__init__=nativeMethod(function(a)
    if a[2]~=nil then H.method(a[1],"load",a[2]) end
    return N
  end)
  ns.output=nativeMethod(function(a,k)
    local o,out=H.options(k),{}
    local names=H.array(a[1])
    table.sort(names)
    for _,name in ipairs(names) do out[#out+1]=H.method(P.get(a[1],name),"output",N,a[3] or o.header or "Set-Cookie:") end
    return table.concat(out,a[4] or o.sep or "\r\n")
  end)
  ns.__str__=ns.output
end
return M
