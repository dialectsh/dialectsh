-- SPDX-License-Identifier: MIT
-- The network handlers of logging.handlers: DatagramHandler (pickled records over UDP or a Unix datagram socket)
-- and SysLogHandler (RFC 3164 lines over UDP, TCP or a Unix socket such as /dev/log), installed by
-- logging/handlers.lua. Sockets are the socket module's, so they are refused untrusted and under a policy.
local defineDictClass = R.need("python/mod/native-helpers").defineDictClass
local M = {}
function M.install(P, G, H)
  local N,B,nativeMethod = P.none,P.builtins,P.native_method
  local bind=R.need("python/testargs")(P)
  local logging=P.import_module("logging",0)
  local handler=P.attr(logging,"Handler")
  local socket=P.import_module("socket",0)
  local SOCK_STREAM,SOCK_DGRAM,AF_UNIX=1,2,1
  G.DEFAULT_TCP_LOGGING_PORT,G.DEFAULT_UDP_LOGGING_PORT=9020,9021
  G.DEFAULT_HTTP_LOGGING_PORT,G.DEFAULT_SOAP_LOGGING_PORT=9022,9023
  G.SYSLOG_UDP_PORT,G.SYSLOG_TCP_PORT=514,514
  local function closeSocket(h)
    local s=h.attrs.sock
    if s~=nil and s~=N then H.method(s,"close") end
    h.attrs.sock=N
  end

  local dgram={closeOnError=false}
  G.DatagramHandler=defineDictClass(P, "DatagramHandler",{handler},dgram)
  dgram.__init__=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","host","port"})
    if o.host==nil or o.port==nil then P.missing_arguments(o, {"host", "port"}, 2) end
    local h=a[1]
    H.call(P.attr(handler,"__init__"),h)
    h.attrs.host,h.attrs.port,h.attrs.sock=o.host,o.port,N
    h.attrs.address=o.port==N and o.host or P.tuple({o.host,o.port})
    return N
  end)
  dgram.makeSocket=nativeMethod(function(a,k)
    bind(a,k,"self timeout",1)
    local family=a[1].attrs.port==N and AF_UNIX or 2
    if family==2 and type(a[1].attrs.host)=="string" and a[1].attrs.host:find(":") then family=10 end
    return H.call(P.attr(socket,"socket"),family,SOCK_DGRAM)
  end)
  dgram.createSocket=nativeMethod(function(a,k)
    bind(a,k,"self",1)
    a[1].attrs.sock=H.method(a[1],"makeSocket")
    return N
  end)
  -- makePickle(record): the record's dictionary pickled (protocol 1), with msg merged and args and exc_info
  -- dropped, after a 4-byte big-endian length
  dgram.makePickle=nativeMethod(function(a,k)
    local h,r=a[1],bind(a,k,"self record",2).record
    if P.truth(P.attr(r,"exc_info")) then H.method(h,"format",r) end
    local d=H.call(B.dict,P.attr(r,"__dict__"))
    H.method(d,"__setitem__","msg",H.method(r,"getMessage"))
    H.method(d,"__setitem__","args",N)
    H.method(d,"__setitem__","exc_info",N)
    H.method(d,"pop","message",N)
    local s=P.buffer(H.method(P.import_module("pickle",0),"dumps",d,1))
    return P.bytes(string.pack(">I4",#s)..s)
  end)
  dgram.send=nativeMethod(function(a,k)
    local h,data=a[1],bind(a,k,"self s",2).s
    if h.attrs.sock==N then H.method(h,"createSocket") end
    if h.attrs.sock~=N then H.method(h.attrs.sock,"sendto",data,h.attrs.address) end
    return N
  end)
  dgram.emit=P.logging_emit(function(h,r)
    H.method(h,"send",H.method(h,"makePickle",r))
  end)
  dgram.handleError=nativeMethod(function(a)
    if P.truth(P.attr(a[1],"closeOnError")) then closeSocket(a[1]) end
    return H.call(P.attr(handler,"handleError"),a[1],a[2])
  end)
  dgram.close=nativeMethod(function(a,k)
    bind(a,k,"self",1)
    closeSocket(a[1])
    return H.call(P.attr(handler,"close"),a[1])
  end)

  local facilities={kern=0,user=1,mail=2,daemon=3,auth=4,syslog=5,lpr=6,news=7,uucp=8,cron=9,authpriv=10,
    ftp=11,ntp=12,security=13,console=14,["solaris-cron"]=15}
  for i=0,7 do facilities["local"..i]=16+i end
  local priorities={emerg=0,panic=0,alert=1,crit=2,critical=2,err=3,error=3,warn=4,warning=4,notice=5,info=6,debug=7}
  local sys={append_nul=true,ident=""}
  for name,v in pairs({EMERG=0,ALERT=1,CRIT=2,ERR=3,WARNING=4,NOTICE=5,INFO=6,DEBUG=7}) do sys["LOG_"..name]=v end
  for name,v in pairs(facilities) do
    if name~="solaris-cron" then sys["LOG_"..name:upper()]=v end
  end
  local function dict(t)
    local d=P.dict()
    for key,v in pairs(t) do P.set(d,key,v) end
    return d
  end
  sys.facility_names,sys.priority_names=dict(facilities),dict(priorities)
  sys.priority_map=dict({DEBUG="debug",INFO="info",WARNING="warning",ERROR="error",CRITICAL="critical"})
  G.SysLogHandler=defineDictClass(P, "SysLogHandler",{handler},sys)
  sys.__init__=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","address","facility","socktype"})
    local h=a[1]
    H.call(P.attr(handler,"__init__"),h)
    h.attrs.address=H.optional(o.address,P.tuple({"localhost",G.SYSLOG_UDP_PORT}))
    h.attrs.facility=H.optional(o.facility,1)
    h.attrs.socktype=H.optional(o.socktype,N)
    h.attrs.socket=N
    local ok,err=pcall(H.method,h,"createSocket")
    if not ok and not (P.is_exception(err) and P.matches(err,P.attr(socket,"gaierror"))) then error(err,0) end
    return N
  end)
  -- connectUnix(h): a Unix socket connected to h.address, a datagram one unless socktype says otherwise; with no
  -- socktype a stream one when no datagram socket listens there
  local function connectUnix(h)
    local d=h.attrs
    local kinds=d.socktype==N and {SOCK_DGRAM,SOCK_STREAM} or {d.socktype}
    for i,kind in ipairs(kinds) do
      d.socket=H.call(P.attr(socket,"socket"),AF_UNIX,kind)
      local ok,err=pcall(H.method,d.socket,"connect",d.address)
      if ok then
        d.socktype=kind
        return
      end
      H.method(d.socket,"close")
      if i==#kinds or not (P.is_exception(err) and P.matches(err,B.OSError)) then error(err,0) end
    end
  end
  sys._connect_unixsocket=nativeMethod(function(a)
    connectUnix(a[1])
    return N
  end)
  sys.createSocket=nativeMethod(function(a,k)
    bind(a,k,"self",1)
    local h,d=a[1],a[1].attrs
    if type(d.address)=="string" then
      d.unixsocket=true
      local ok,err=pcall(connectUnix,h)
      if not ok and not (P.is_exception(err) and P.matches(err,B.OSError)) then error(err,0) end
      return N
    end
    d.unixsocket=false
    local kind=d.socktype==N and SOCK_DGRAM or d.socktype
    local host=P.get(d.address,0)
    local addresses=H.method(socket,"getaddrinfo",host,P.get(d.address,1),0,kind)
    local last
    for info in P.iter(addresses) do
      local function open()
        local s=H.call(P.attr(socket,"socket"),P.get(info,0),kind)
        if kind==SOCK_STREAM then
          local ok,err=pcall(H.method,s,"connect",P.get(info,4))
          if not ok then
            H.method(s,"close")
            error(err,0)
          end
        end
        return s
      end
      local ok,result=pcall(open)
      if ok then
        d.socket,d.socktype=result,kind
        return N
      end
      if not (P.is_exception(result) and P.matches(result,B.OSError)) then error(result,0) end
      last=result
    end
    if last then error(last,0) end
    P.fail("OSError","getaddrinfo returns an empty list")
  end)
  sys.encodePriority=nativeMethod(function(a)
    local f,p=a[2],a[3]
    if type(f)=="string" then f=P.get(P.attr(a[1],"facility_names"),f) end
    if type(p)=="string" then p=P.get(P.attr(a[1],"priority_names"),p) end
    return (P.index(f)<<3)|P.index(p)
  end)
  sys.mapPriority=nativeMethod(function(a)
    return H.method(P.attr(a[1],"priority_map"),"get",a[2],"warning")
  end)
  sys.emit=P.logging_emit(function(h,r)
    local d=h.attrs
    local msg=H.method(h,"format",r)
    local ident=P.attr(h,"ident")
    if P.truth(ident) then msg=ident..msg end
    if P.truth(P.attr(h,"append_nul")) then msg=msg.."\0" end
    local prio=H.method(h,"encodePriority",d.facility,H.method(h,"mapPriority",P.attr(r,"levelname")))
    local data=P.bytes("<"..prio..">"..msg)
    if d.socket==N then H.method(h,"createSocket") end
    if d.unixsocket then
      local ok,err=pcall(H.method,d.socket,"send",data)
      if not ok then
        if not (P.is_exception(err) and P.matches(err,B.OSError)) then error(err,0) end
        H.method(d.socket,"close")
        connectUnix(h)
        H.method(d.socket,"send",data)
      end
    elseif d.socktype==SOCK_DGRAM then
      H.method(d.socket,"sendto",data,d.address)
    else
      H.method(d.socket,"sendall",data)
    end
  end)
  sys.close=nativeMethod(function(a,k)
    bind(a,k,"self",1)
    local s=a[1].attrs.socket
    if s~=nil and s~=N then H.method(s,"close") end
    a[1].attrs.socket=N
    return H.call(P.attr(handler,"close"),a[1])
  end)
end
return M
