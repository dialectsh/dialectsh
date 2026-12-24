-- SPDX-License-Identifier: MIT
-- Python imports http.cookiejar for cookie storage and request policy.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local N,nativeMethod=P.none,P.native_method
  local cookie,jar,policy,moz={},{},{},{}
  G.Cookie=H.class("Cookie",cookie)
  G.CookiePolicy=H.class("CookiePolicy",{})
  G.DefaultCookiePolicy=P.class("DefaultCookiePolicy",{G.CookiePolicy},policy)
  G.CookieJar=H.class("CookieJar",jar)
  G.FileCookieJar=P.class("FileCookieJar",{G.CookieJar},{})
  G.MozillaCookieJar=P.class("MozillaCookieJar",{G.FileCookieJar},moz)
  G.LoadError=P.class("LoadError",{P.builtins.OSError},{})
  local fields={"version","name","value","port","port_specified","domain","domain_specified","domain_initial_dot",
    "path","path_specified","secure","expires","discard","comment","comment_url","rest","rfc2109"}
  cookie.__init__=nativeMethod(function(a,k)
    local o,t=H.options(k),a[1].attrs
    for i,name in ipairs(fields) do t[name]=H.optional(a[i+1],o[name]) end
    t.domain=t.domain:lower()
    t._rest,t.rest=t.rest,nil
    t.rfc2109=t.rfc2109 or false
    return N
  end)
  cookie.__setattr__=nativeMethod(function(a)
    a[1].attrs[a[2]]=a[3]
    return N
  end)
  cookie.__copy__=nativeMethod(function(a)
    local obj=P.instance(G.Cookie)
    for key,v in pairs(a[1].attrs) do obj.attrs[key]=v end
    return obj
  end)
  cookie.is_expired=nativeMethod(function(a)
    local e=a[1].attrs.expires
    return e~=N and e<=(a[2] or vp.wall())
  end)
  cookie.has_nonstandard_attr=nativeMethod(function(a) return P.lookup(a[1].attrs._rest,a[2])~=nil end)
  cookie.get_nonstandard_attr=nativeMethod(function(a) return H.method(a[1].attrs._rest,"get",a[2],H.optional(a[3],N)) end)
  cookie.set_nonstandard_attr=nativeMethod(function(a)
    P.set(a[1].attrs._rest,a[2],a[3])
    return N
  end)
  local function url(req)
    return H.method(P.import_module("urllib.parse",0),"urlsplit",H.method(req,"get_full_url"))
  end
  local function hostname(u)
    local host=P.attr(u,"hostname")
    if not host:find("%.") and not host:find(":") then host=host..".local" end
    return host
  end
  local function domain_ok(domain,host)
    local d=domain:gsub("^%.","")
    return host==d or d:find("%.")~=nil and host:sub(-#d-1)=="."..d
  end
  policy.__init__=nativeMethod(function(a,k)
    local o=H.options(k)
    a[1].blocked=a[2] or o.blocked_domains or N
    a[1].allowed=a[3] or o.allowed_domains or N
    return N
  end)
  policy.domain_return_ok=nativeMethod(function(a)
    local x,d=a[1],a[2]
    if x.blocked~=N then
      for v in P.iter(x.blocked) do
        if v==d then return false end
      end
    end
    if x.allowed~=N then
      local found=false
      for v in P.iter(x.allowed) do
        if v==d then found=true end
      end
      if not found then return false end
    end
    return d=="" or domain_ok(d,hostname(url(a[3])))
  end)
  policy.path_return_ok=nativeMethod(function(a)
    local path=P.attr(url(a[3]),"path")
    if path=="" then path="/" end
    local p=a[2]
    return path==p or path:sub(1,#p)==p and (p:sub(-1)=="/" or path:sub(#p+1,#p+1)=="/")
  end)
  policy.set_ok=nativeMethod(function(a) return H.method(a[1],"domain_return_ok",a[2].attrs.domain,a[3]) end)
  policy.return_ok=nativeMethod(function(a)
    local c,req=a[2].attrs,a[3]
    if P.truth(c.secure) and P.attr(url(req),"scheme")~="https" then return false end
    return not H.method(a[2],"is_expired") and H.method(a[1],"domain_return_ok",c.domain,req)
      and H.method(a[1],"path_return_ok",c.path,req)
  end)
  jar.__init__=nativeMethod(function(a,k)
    local p=a[2] or H.options(k).policy or N
    a[1].cookies={}
    a[1].attrs._policy=p==N and H.call(G.DefaultCookiePolicy) or p
    return N
  end)
  jar.set_policy=nativeMethod(function(a)
    a[1].attrs._policy=a[2]
    return N
  end)
  jar.__len__=nativeMethod(function(a) return #a[1].cookies end)
  jar.__iter__=nativeMethod(function(a) return H.call(P.builtins.iter,P.list({table.unpack(a[1].cookies)})) end)
  jar.set_cookie=nativeMethod(function(a)
    local list,c=a[1].cookies,a[2].attrs
    for i,item in ipairs(list) do
      local v=item.attrs
      if v.domain==c.domain and v.path==c.path and v.name==c.name then
        list[i]=a[2]
        return N
      end
    end
    list[#list+1]=a[2]
    return N
  end)
  jar.set_cookie_if_ok=nativeMethod(function(a)
    if P.truth(H.method(a[1].attrs._policy,"set_ok",a[2],a[3])) then H.method(a[1],"set_cookie",a[2]) end
    return N
  end)
  local function remove(x,test)
    for i=#x.cookies,1,-1 do
      if test(x.cookies[i]) then table.remove(x.cookies,i) end
    end
    return N
  end
  jar.clear=nativeMethod(function(a,k)
    local o=H.options(k)
    local d,p,n=a[2] or o.domain or N,a[3] or o.path or N,a[4] or o.name or N
    if n~=N and p==N or p~=N and d==N then
      P.fail("ValueError",
        n~=N and "domain and path must be given to remove a cookie by name" or "domain must be given to remove cookies by path")
    end
    return remove(a[1],function(x)
      local v=x.attrs
      return (d==N or d==v.domain) and (p==N or p==v.path) and (n==N or n==v.name)
    end)
  end)
  jar.clear_expired_cookies=nativeMethod(function(a) return remove(a[1],function(c) return H.method(c,"is_expired") end) end)
  jar.clear_session_cookies=nativeMethod(function(a) return remove(a[1],function(c) return P.truth(c.attrs.discard) end) end)
  jar.add_cookie_header=nativeMethod(function(a)
    local x,req,out=a[1],a[2],{}
    if P.truth(H.method(req,"has_header","Cookie")) then return N end
    for _,item in ipairs(x.cookies) do
      if P.truth(H.method(x.attrs._policy,"return_ok",item,req)) then
        local c=item.attrs
        local i=#out+1
        while i>1 and #out[i-1].path<#c.path do i=i-1 end
        table.insert(out,i,c)
      end
    end
    for i,c in ipairs(out) do out[i]=c.name.."="..c.value end
    if #out>0 then H.method(req,"add_unredirected_header","Cookie",table.concat(out,"; ")) end
    return N
  end)
  local function make(name,value,d,p,secure,expiry,rest,specified)
    return H.call(G.Cookie,0,name,value,N,false,d,d:sub(1,1)==".",d:sub(1,1)==".",p,specified,secure,expiry,expiry==N,N,N,rest)
  end
  jar.extract_cookies=nativeMethod(function(a)
    local x,req=a[1],a[3]
    local lines=H.method(H.method(a[2],"info"),"get_all","Set-Cookie",P.list({}))
    for line in P.iter(lines) do
      local u=url(req)
      local name,value=line:match("^%s*([^=;%s]+)=([^;]*)")
      if name then
        local opts={}
        for part in line:gmatch(";%s*([^;]+)") do
          local key,v=part:match("^([^= ]+)%s*=?%s*(.*)")
          if key then opts[key:lower()]=v end
        end
        local d=hostname(u)
        if opts.domain then d="."..opts.domain:lower():gsub("^%.","") end
        local path=opts.path or P.attr(u,"path"):match("^(.+)/") or "/"
        local expiry=N
        if tonumber(opts["max-age"]) then expiry=vp.wall()+tonumber(opts["max-age"])
        elseif opts.expires then
          local utils=P.import_module("email.utils",0)
          local ok,dt=pcall(H.method,utils,"parsedate_to_datetime",opts.expires)
          if ok then expiry=math.floor(H.method(dt,"timestamp")) end
        end
        local rest=P.dict()
        if opts.httponly then P.set(rest,"HttpOnly",N) end
        local item=make(name,value,d,path,opts.secure~=nil,expiry,rest,opts.path~=nil)
        H.method(x,"set_cookie_if_ok",item,req)
      end
    end
    return H.method(x,"clear_expired_cookies")
  end)
  moz.__init__=nativeMethod(function(a,k)
    local o=H.options(k)
    a[1].attrs.filename=a[2] or o.filename or N
    return H.method(G.CookieJar,"__init__",a[1],a[4] or o.policy)
  end)
  for _,mode in ipairs({"save","load"}) do
    local bindExtension=R.need("python/extargs")(P)
    moz[mode]=bindExtension("self filename ignore_discard ignore_expires",1,function(x,filename,ignore_discard,ignore_expires)
      local file=H.optional(filename,N)
      if file==N then file=x.attrs.filename end
      if file==N then
        P.fail("ValueError", "a filename was not supplied (nor was the CookieJar instance initialised with one)")
      end
      local discard=P.truth(ignore_discard or false)
      local expired=P.truth(ignore_expires or false)
      local function keep(c)
        return (discard or not P.truth(c.attrs.discard)) and (expired or not H.method(c,"is_expired"))
      end
      if mode=="save" then
        local out={"# Netscape HTTP Cookie File\n"}
        for _,item in ipairs(x.cookies) do
          if keep(item) then
            local c=item.attrs
            local domain=H.method(item,"has_nonstandard_attr","HTTPOnly") and "#HttpOnly_"..c.domain or c.domain
            local row={domain,c.domain:sub(1,1)=="." and "TRUE" or "FALSE",c.path,P.truth(c.secure) and "TRUE" or "FALSE",
              c.expires==N and "" or tostring(c.expires),c.name,c.value}
            for _,v in ipairs(row) do
              if v:find("[\t\r\n]") then
                P.fail("ValueError", "a cookie must not contain a tab or a line break")
              end
            end
            out[#out+1]=table.concat(row,"\t").."\n"
          end
        end
        local os=R.need("python/oshost").new(P,{})
        local path=os.path(file)
        local entry <close> = os.check(file,nil,require("dfs").hold(path,true))
        local denied=R.fileask(R.cur,{kind="open",path=path,real=entry:info(),mode=">"})
        if denied then os.check(file,nil,nil,denied,13) end
        local handle <close> = R.need("python/disk").track(P)
        handle.fd=os.check(file,nil,entry:open("wct",384))
        os.check(file,nil,vp.write(handle.fd,table.concat(out)))
      else
        local f=H.call(P.builtins.open,file)
        local data=H.method(f,"read")
        H.method(f,"close")
        if not data:match("^# Netscape HTTP Cookie File") then raiseConstructed(P,H,G.LoadError,file) end
        for line in data:gmatch("[^\r\n]+") do
          local rest=P.dict()
          if line:match("^#HttpOnly_") then
            line=line:sub(11)
            P.set(rest,"HTTPOnly","")
          end
          if not line:match("^#") then
            local d,flag,p,s,e,n,v=line:match("^([^\t]*)\t(%u+)\t([^\t]*)\t(%u+)\t(%d*)\t([^\t]*)\t(.*)$")
            if not d or (d:sub(1,1)==".")~=(flag=="TRUE") then raiseConstructed(P,H,G.LoadError,file) end
            local item=make(n,v,d,p,s=="TRUE",tonumber(e) or N,rest,false)
            if keep(item) then H.method(x,"set_cookie",item) end
          end
        end
      end
      return N
    end,true)
  end
end
return M
