-- SPDX-License-Identifier: MIT
-- Python imports http.client for HTTP connections and request framing with http_response.
local helpers = R.need("python/mod/native-helpers")
local defineDictClass = helpers.defineDictClass
local raiseConstructed = helpers.raiseConstructed
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local N,nativeMethod=P.none,P.native_method
  local function exception(name,base)
    G[name]=P.class(name,{base or G.HTTPException},{__module__="http.client"})
  end
  exception("HTTPException",P.builtins.Exception)
  local exceptions=[[NotConnected InvalidURL UnknownProtocol UnknownTransferEncoding
    UnimplementedFileMode IncompleteRead ConnectionStateError BadStatusLine LineTooLong]]
  for name in exceptions:gmatch("%S+") do
    exception(name)
  end
  for _,name in ipairs({"CannotSendRequest","CannotSendHeader","ResponseNotReady"}) do exception(name,G.ConnectionStateError) end
  G.RemoteDisconnected=P.class("RemoteDisconnected",{P.builtins.ConnectionResetError,G.BadStatusLine},{})
  G.HTTPMessage=P.class("HTTPMessage",{P.attr(P.import_module("email.message",0),"Message")},{__module__="http.client"},{})
  local ns,res={default_port=80,debuglevel=0},{}
  G.HTTPConnection=H.class("HTTPConnection",ns)
  G.HTTPSConnection=defineDictClass(P, "HTTPSConnection",{G.HTTPConnection},{default_port=443})
  G.HTTPResponse=H.class("HTTPResponse",res)
  G.HTTP_PORT,G.HTTPS_PORT=80,443
  G.responses=P.dict()
  local phrases=[[
100 Continue
101 Switching Protocols
102 Processing
103 Early Hints
200 OK
201 Created
202 Accepted
203 Non-Authoritative Information
204 No Content
205 Reset Content
206 Partial Content
207 Multi-Status
208 Already Reported
226 IM Used
300 Multiple Choices
301 Moved Permanently
302 Found
303 See Other
304 Not Modified
305 Use Proxy
307 Temporary Redirect
308 Permanent Redirect
400 Bad Request
401 Unauthorized
402 Payment Required
403 Forbidden
404 Not Found
405 Method Not Allowed
406 Not Acceptable
407 Proxy Authentication Required
408 Request Timeout
409 Conflict
410 Gone
411 Length Required
412 Precondition Failed
413 Request Entity Too Large
414 Request-URI Too Long
415 Unsupported Media Type
416 Requested Range Not Satisfiable
417 Expectation Failed
418 I'm a Teapot
421 Misdirected Request
422 Unprocessable Entity
423 Locked
424 Failed Dependency
425 Too Early
426 Upgrade Required
428 Precondition Required
429 Too Many Requests
431 Request Header Fields Too Large
451 Unavailable For Legal Reasons
500 Internal Server Error
501 Not Implemented
502 Bad Gateway
503 Service Unavailable
504 Gateway Timeout
505 HTTP Version Not Supported
506 Variant Also Negotiates
507 Insufficient Storage
508 Loop Detected
510 Not Extended
511 Network Authentication Required
]]
  for n,s in phrases:gmatch("(%d+) ([^\n]+)") do P.set(G.responses,tonumber(n),s) end
  local function raiseHttpError(cls,...)
    raiseConstructed(P,H,cls,...)
  end
  -- the state of a connection, by CPython's names
  local function state(x) return x.pending and "Request-sent" or x.lines and "Request-started" or "Idle" end
  local function header(s)
    if type(s)=="number" then s=tostring(s) end
    if P.kind(s)=="bytes" then s=s.raw end
    if type(s)~="string" then
      P.fail("TypeError", "expected string or bytes-like object, got '"..P.type_name(s).."'")
    end
    if s:find("[\r\n%z]") then P.fail("ValueError","Invalid header") end
    return s
  end
  local function request_target(method,path)
    if type(method)~="string" or type(path)~="string" then
      P.fail("TypeError",
        "expected string or bytes-like object, got '"..P.type_name(type(method)~="string" and method or path).."'")
    end
    if method=="" or (method..path):find("[%z\1-\32\127]") then raiseHttpError(G.InvalidURL,"Invalid request") end
  end
  ns._http_vsn_str="HTTP/1.1"
  ns.__init__=nativeMethod(function(a,k)
    local x,o=a[1],H.options(k)
    local host,port=a[2] or o.host,a[3] or o.port or N
    if type(host)~="string" then P.fail("TypeError", P.must_be("host","str",host)) end
    if host:find("[%s%z\r\n/?#@]") then raiseHttpError(G.InvalidURL,"Invalid host") end
    if port==N then
      local name,p=host:match("^(.*):([^:]*)$")
      if name and name:find(":") and name:sub(-1)~="]" then name=nil end
      if name and not p:find("]") then
        host,port=name,tonumber(p) or N
        if p~="" and port==N then raiseHttpError(G.InvalidURL,"Invalid port") end
      end
    end
    host=host:gsub("^%[(.*)%]$","%1")
    if port~=N and math.type(port)~="integer" then
      P.fail("TypeError", "'"..P.type_name(port).."' object cannot be interpreted as an integer")
    end
    if port~=N and (port<0 or port>65535) then P.fail("OverflowError", "port must be 0-65535.") end
    P.setattr(x,"host",host)
    P.setattr(x,"port",port==N and P.attr(x,"default_port") or port)
    P.setattr(x,"timeout",a[4] or o.timeout or N)
    P.setattr(x,"source_address",a[5] or o.source_address or N)
    P.setattr(x,"blocksize",a[6] or o.blocksize or 8192)
    P.setattr(x,"sock",N)
    x.tls=P.isinstance(x,G.HTTPSConnection)
    return N
  end)
  ns.connect=nativeMethod(function(a)
    local x=a[1]
    if x.tls then P.fail("NotImplementedError","TLS requires request()") end
    local address=P.tuple({P.attr(x,"host"),P.attr(x,"port")})
    P.setattr(x,"sock",H.method(P.import_module("socket",0),"create_connection",address,P.attr(x,"timeout")))
    return N
  end)
  ns.close=nativeMethod(function(a)
    local x=a[1]
    if P.attr(x,"sock")~=N then H.method(P.attr(x,"sock"),"close") end
    P.setattr(x,"sock",N)
    x.pending,x.lines,x.response=nil,nil,nil
    return N
  end)
  ns.putrequest=nativeMethod(function(a,k)
    local x,method,path,o=a[1],a[2],a[3],H.options(k)
    request_target(method,path)
    if x.pending or x.lines then raiseHttpError(G.CannotSendRequest,state(x)) end
    if path=="" then path="/" end
    local host=P.attr(x,"host")
    if host:find(":") then host="["..host.."]" end
    if P.attr(x,"port")~=P.attr(x,"default_port") then host=host..":"..P.attr(x,"port") end
    x.attrs._method=method
    x.lines={method.." "..path.." HTTP/1.1"}
    if not P.truth(H.optional(a[4],o.skip_host or false)) then table.insert(x.lines,"Host: "..host) end
    if not P.truth(H.optional(a[5],o.skip_accept_encoding or false)) then table.insert(x.lines,"Accept-Encoding: identity") end
    return N
  end)
  ns.putheader=nativeMethod(function(a)
    local x,key=a[1],header(a[2])
    if not x.lines then raiseHttpError(G.CannotSendHeader,state(x)) end
    if key=="" or key:find("[:%s]") then P.fail("ValueError","Invalid header name") end
    local values={}
    for i=3,#a do values[#values+1]=header(a[i]) end
    table.insert(x.lines,key..": "..table.concat(values,"\r\n\t"))
    return N
  end)
  ns.send=nativeMethod(function(a)
    local x=a[1]
    local body=P.buffer(a[2])
    if P.attr(x,"sock")==N then H.method(x,"connect") end
    return H.method(P.attr(x,"sock"),"sendall",P.bytes(body))
  end)
  local function frame(parts)
    local out={}
    for _,part in ipairs(parts) do
      if #part>0 then out[#out+1]=("%X\r\n%s\r\n"):format(#part,part) end
    end
    out[#out+1]="0\r\n\r\n"
    return table.concat(out)
  end
  ns.endheaders=nativeMethod(function(a,k)
    local v=H.bind(a,k,{"self","message_body"},{encode_chunked=true})
    local x=a[1]
    if not x.lines then raiseHttpError(G.CannotSendHeader,state(x)) end
    local s=table.concat(x.lines,"\r\n").."\r\n\r\n"
    local body=v.message_body
    if body~=nil and body~=N then
      local parts={}
      if P.byte_kind(P.kind(P.payload(body))) or P.is_memoryview(body) then
        parts[1]=P.buffer(body)
      else
        for part in P.iter(body) do parts[#parts+1]=P.buffer(part) end
      end
      s=s..(P.truth(v.encode_chunked or false) and frame(parts) or table.concat(parts))
    end
    x.lines,x.pending=nil,true
    return H.method(x,"send",P.bytes(s))
  end)
  ns.request=nativeMethod(function(a,k)
    local x,o=a[1],H.options(k)
    local method,path=a[2] or o.method,a[3] or o.url
    request_target(method,path)
    local body=H.optional(a[4],H.optional(o.body,N))
    local headers=H.optional(a[5],H.optional(o.headers,P.dict()))
    local chunked=P.truth(o.encode_chunked or false)
    local lines,seen={},{}
    for key in P.iter(headers) do
      local name,value=header(key),header(P.get(headers,key))
      if name=="" or name:find("[:%s]") then P.fail("ValueError","Invalid header name") end
      seen[name:lower()]=true
      lines[#lines+1]={name,value}
    end
    local data,parts
    if type(body)=="string" then data=P.codec.encode(body,"latin-1")
    elseif body~=N then
      if P.byte_kind(P.kind(P.payload(body))) or P.is_memoryview(body) then data=P.buffer(body)
      else
        parts={}
        for part in P.iter(body) do parts[#parts+1]=P.buffer(part) end
        data=table.concat(parts)
      end
    end
    if not seen["content-length"] and not seen["transfer-encoding"] then
      if parts then
        seen["transfer-encoding"],chunked=true,true
        lines[#lines+1]={"Transfer-Encoding","chunked"}
      elseif data or method=="POST" or method=="PUT" or method=="PATCH" then
        lines[#lines+1]={"Content-Length",tostring(#(data or ""))}
      end
    end
    if x.tls then
      if x.pending then raiseHttpError(G.CannotSendRequest,state(x)) end
      x.pending={method=method,path=path,lines=lines,data=data}
      return N
    end
    H.method(x,"putrequest",method,path,seen.host or false,seen["accept-encoding"] or false)
    for _,pair in ipairs(lines) do H.method(x,"putheader",pair[1],pair[2]) end
    if seen["transfer-encoding"] and chunked then data=frame(parts or {data}) end
    return H.method(x,"endheaders",data and P.bytes(data) or N)
  end)
  R.need("python/http_response")(P,G,H,res,raiseHttpError)
  ns.response_class=G.HTTPResponse
  ns.getresponse=nativeMethod(function(a)
    local x=a[1]
    if not x.pending or x.response and not H.method(x.response,"isclosed") then raiseHttpError(G.ResponseNotReady,state(x)) end
    local pending=x.pending
    x.pending=nil
    if x.tls then return R.need("python/http_tls")(P,G,H,x,pending) end
    local r=P.call(P.attr(x,"response_class"),{P.attr(x,"sock")},{{"method",x.attrs._method}})
    local ok,err=pcall(H.method,r,"begin")
    if not ok then
      H.method(x,"close")
      error(err,0)
    end
    if r.attrs.will_close then
      r.owned=P.attr(x,"sock")
      P.setattr(x,"sock",N)
    else x.response=r end
    return r
  end)
end
return M
