-- SPDX-License-Identifier: MIT
-- Python imports urllib.request for URL requests, openers and response handling.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local raiseConstructed = helpers.raiseConstructed
local defineDictClass = helpers.defineDictClass
local trim = R.need("trim")
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local nativeMethod,N=P.native_method,P.none
  local errors=P.import_module("urllib.error",0)
  local parse=P.import_module("urllib.parse",0)
  local client=P.import_module("http.client",0)
  local function raiseUrlError(reason) raiseConstructed(P, H, P.attr(errors,"URLError"), reason) end
  G.pathname2url=P.native(function(a,k)
    checkPositional(P, a, k, 1)
    return H.method(parse,"quote",a[1])
  end)
  G.getproxies=P.native(function()
    local env=P.attr(P.import_module("os",0),"environ")
    local out=P.dict()
    for key in P.iter(env) do
      local proto=key:lower():match("^([%w]+)_proxy$")
      if proto and key~="HTTP_PROXY" then
        local v=P.get(env,key)
        if v~="" then P.set(out,proto,v) end
      end
    end
    return out
  end)
  G.getproxies_environment=G.getproxies
  G.proxy_bypass=P.native(function(a)
    local proxy=a[2] or H.call(G.getproxies)
    local host=a[1]:lower():gsub(":%d+$","")
    for item in H.method(proxy,"get","no",""):lower():gmatch("[^,%s]+") do
      local d=item:gsub("^%.","")
      if d=="*" or host==d or a[1]==d or host:sub(-#d-1)=="."..d then return true end
    end
    return false
  end)
  G.proxy_bypass_environment=G.proxy_bypass
  G.parse_http_list=P.native(function(a)
    local out,part,quoted,escape={},{},false,false
    for ch in a[1]:gmatch(".") do
      if ch=="," and not quoted then
        out[#out+1]=trim.both(table.concat(part))
        part={}
      else
        if escape then escape=false
        elseif ch=='"' then quoted=not quoted
        elseif quoted and ch=="\\" then escape=true end
        if not escape then part[#part+1]=ch end
      end
    end
    if #part>0 then out[#out+1]=trim.both(table.concat(part)) end
    return P.list(out)
  end)
  local ns={}
  G.Request=H.class("Request",ns)
  ns.__init__=nativeMethod(function(a,k)
    local x,o=a[1],H.options(k)
    local url=a[2] or o.url
    if type(url)~="string" then
      P.fail("TypeError",
        url==nil and "Request.__init__() missing 1 required positional argument: 'url'" or "expected string or bytes-like object, got '"..P.type_name(url).."'")
    end
    local u=H.method(parse,"urlsplit",url)
    if P.attr(u,"scheme")=="" then P.fail("ValueError","unknown url type: "..P.repr(url)) end
    local t=x.attrs
    t.full_url,t.type,t.host=url,P.attr(u,"scheme"),P.attr(u,"netloc")
    t.origin_req_host=a[5] or o.origin_req_host or P.attr(u,"hostname")
    t.unverifiable=H.optional(a[6],o.unverifiable or false)
    local q=P.attr(u,"query")
    t.selector=P.attr(u,"path")..(q=="" and "" or "?"..q)
    t.headers,t.unredirected_hdrs=P.dict(),P.dict()
    P.setattr(x,"data",H.optional(a[3],H.optional(o.data,N)))
    local method=H.optional(a[7],o.method)
    if method~=nil and method~=N then P.setattr(x,"method",method) end
    local headers=a[4] or o.headers or P.dict()
    for key in P.iter(headers) do H.method(x,"add_header",key,P.get(headers,key)) end
    return N
  end)
  ns.get_method=nativeMethod(function(a)
    local method=H.get(a[1],"method")
    if method~=N then return method end
    return P.attr(a[1],"data")==N and "GET" or "POST"
  end)
  ns.get_full_url=nativeMethod(function(a) return a[1].attrs.full_url end)
  for key,field in pairs({add_header="headers",add_unredirected_header="unredirected_hdrs"}) do
    ns[key]=nativeMethod(function(a)
      if type(a[2])~="string" then
        P.fail("TypeError", "'"..P.type_name(a[2]).."' object has no attribute 'capitalize'")
      end
      P.set(a[1].attrs[field],a[2]:lower():gsub("^%l",string.upper),a[3])
      return N
    end)
  end
  ns.has_header=nativeMethod(function(a)
    local t=a[1].attrs
    return P.has(t.headers,a[2]) or P.has(t.unredirected_hdrs,a[2])
  end)
  ns.get_header=nativeMethod(function(a)
    local t=a[1].attrs
    return H.method(t.headers,"get",a[2],H.method(t.unredirected_hdrs,"get",a[2],H.optional(a[3],N)))
  end)
  ns.remove_header=nativeMethod(function(a)
    for _,field in ipairs({"headers","unredirected_hdrs"}) do H.method(a[1].attrs[field],"pop",a[2],N) end
    return N
  end)
  ns.header_items=nativeMethod(function(a)
    local d=P.dict_copy(a[1].attrs.unredirected_hdrs)
    P.update(d,a[1].attrs.headers)
    return H.call(P.builtins.list,H.method(d,"items"))
  end)
  local opener,redirect={},{}
  G.OpenerDirector=H.class("OpenerDirector",opener)
  G.BaseHandler=H.class("BaseHandler",{})
  for _,name in ipairs({"HTTPHandler","HTTPSHandler","ProxyHandler","HTTPRedirectHandler","HTTPCookieProcessor","HTTPErrorProcessor"}) do
    local methods=name=="HTTPRedirectHandler" and redirect or {}
    G[name]=defineDictClass(P, name,{G.BaseHandler},methods)
    methods.__init__=nativeMethod(function(a,k)
      if name=="HTTPCookieProcessor" then
        a[1].attrs.cookiejar=a[2] or H.options(k).cookiejar or H.method(P.import_module("http.cookiejar",0),"CookieJar")
      elseif name=="ProxyHandler" then a[1].attrs.proxies=a[2] or H.options(k).proxies or H.call(G.getproxies) end
      return N
    end)
  end
  redirect.redirect_request=nativeMethod(function(a)
    local old,code,url=a[2],a[4],a[7]
    local method=H.method(old,"get_method")
    if method~="GET" and method~="HEAD" and (method~="POST" or code>303) then return N end
    local req=H.call(G.Request,url)
    local t=old.attrs
    for key in P.iter(t.headers) do
      if key~="Content-type" and key~="Content-length" and key~="Host" and
          (t.host==req.attrs.host and t.type==req.attrs.type or key~="Authorization" and key~="Cookie") then
        H.method(req,"add_header",key,P.get(t.headers,key))
      end
    end
    return req
  end)
  opener.__init__=nativeMethod(function(a)
    a[1].attrs.handlers=P.list({})
    a[1].redirect=H.call(G.HTTPRedirectHandler)
    return N
  end)
  opener.add_handler=nativeMethod(function(a)
    local x,h=a[1],a[2]
    H.method(x.attrs.handlers,"append",h)
    P.setattr(h,"parent",x)
    if P.isinstance(h,G.HTTPCookieProcessor) then x.jar=P.attr(h,"cookiejar") end
    if P.isinstance(h,G.HTTPRedirectHandler) then x.redirect=h end
    return N
  end)
  G.build_opener=P.native(function(a)
    local x=H.call(G.OpenerDirector)
    for _,handler in ipairs(a) do
      H.method(x,"add_handler",P.kind(handler)=="class" and H.call(handler) or handler)
    end
    return x
  end)
  local function exchange(req,timeout)
    local t=req.attrs
    if t.type~="http" and t.type~="https" then raiseUrlError("unknown url type: "..t.type) end
    if t.host=="" then raiseUrlError("no host given") end
    local cls=t.type=="https" and "HTTPSConnection" or "HTTPConnection"
    local conn=H.method(client,cls,t.host,N,timeout)
    local headers=P.dict()
    for pair in P.iter(H.method(req,"header_items")) do P.set(headers,P.get(pair,0),P.get(pair,1)) end
    P.set(headers,"Connection","close")
    if not P.has(headers,"User-agent") then P.set(headers,"User-agent","Python-urllib/3.13") end
    local data=P.attr(req,"data")
    if data~=N and not P.has(headers,"Content-type") then P.set(headers,"Content-type","application/x-www-form-urlencoded") end
    local ok,result=pcall(function()
      H.method(conn,"request",H.method(req,"get_method"),t.selector,data,headers)
      return H.method(conn,"getresponse")
    end)
    if not ok then
      H.method(conn,"close")
      if P.is_exception(result) and P.matches(result,P.builtins.OSError) then raiseUrlError(result) end
      error(result,0)
    end
    if P.attr(conn,"sock")~=N then result.owned=P.attr(conn,"sock") end
    result.attrs.url=t.full_url
    return result
  end
  opener.open=nativeMethod(function(a,k)
    local x,o=a[1],H.options(k)
    local req=a[2] or o.fullurl
    local data=H.optional(a[3],H.optional(o.data,N))
    local timeout=H.optional(a[4],H.optional(o.timeout,N))
    if timeout~=N then
      if type(timeout)~="number" then
        P.fail("TypeError", "'"..P.type_name(timeout).."' object cannot be interpreted as an integer")
      end
      if timeout<0 or timeout~=timeout then
        P.fail("ValueError", timeout<0 and "Timeout value out of range" or "Invalid value NaN (not a number)")
      end
    end
    if type(req)=="string" then req=H.call(G.Request,req) end
    if data==N then data=P.attr(req,"data") end
    if data~=N then
      P.buffer(data)
      P.setattr(req,"data",data)
    end
    for i=1,11 do
      if x.jar then H.method(x.jar,"add_cookie_header",req) end
      local r
      for handler in P.iter(x.attrs.handlers) do
        local open=H.get(handler,req.attrs.type.."_open")
        if open~=N then
          r=H.call(open,req)
          if r~=N then break end
        end
      end
      if not r or r==N then r=exchange(req,timeout) end
      if x.jar then H.method(x.jar,"extract_cookies",r,req) end
      local status=P.attr(r,"status")
      if status>=200 and status<300 then return r end
      local target=H.method(r,"getheader","Location")
      local nextreq=N
      if target~=N and i<11 and (status==301 or status==302 or status==303 or status==307 or status==308) then
        local url=H.method(parse,"urljoin",req.attrs.full_url,target)
        nextreq=H.method(x.redirect,"redirect_request",req,r,status,r.attrs.reason,r.attrs.headers,url)
      end
      if nextreq==N then
        raiseConstructed(P, H, P.attr(errors,"HTTPError"), req.attrs.full_url,status,r.attrs.reason,r.attrs.headers,r)
      end
      H.method(r,"close")
      req=nextreq
    end
  end)
  local default
  G.install_opener=P.native(function(a)
    default=a[1]
    return N
  end)
  local bindExtension=R.need("python/extargs")(P)
  G.urlopen=bindExtension("url data timeout context",1,function(url,data,timeout,context)
    if context and context~=N then P.fail("NotImplementedError","custom TLS settings") end
    default=default or H.call(G.build_opener)
    return H.method(default,"open",url,H.optional(data,N),H.optional(timeout,N))
  end)
end
return M
