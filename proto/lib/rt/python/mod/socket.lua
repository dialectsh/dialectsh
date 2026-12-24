-- SPDX-License-Identifier: MIT
-- Python imports socket for TCP, UDP and Unix sockets. socket-io installs buffered file methods.
-- Options set before descriptor creation apply at bind or connect. Waits yield to green threads and wake when the
-- descriptor is ready.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local AF_INET, SOCK_STREAM = 2, 1
local SOL_SOCKET, SO_REUSEADDR, SO_REUSEPORT = 1, 2, 15
local raiseConstructed = helpers.raiseConstructed
local M = {}
function M.init(P, G)
  G.gethostname = P.native(function(a,k)
    checkPositional(P, a, k, 0)
    local f = R.rawopen("/proc/sys/kernel/hostname")
    if not f then P.fail("OSError","cannot read hostname") end
    local name = f:read("l")
    f:close()
    return name or ""
  end)
  local H=R.need("python/stdlib")(P)
  local S=R.need("python/scheduler")(P)
  local check=R.need("python/oshost").new(P,G).check
  local N,nativeMethod=P.none,P.native_method
  G.AF_UNSPEC,G.AF_UNIX,G.AF_INET,G.AF_INET6=0,1,AF_INET,10
  G.SOCK_STREAM,G.SOCK_DGRAM,G.SOCK_NONBLOCK,G.SOCK_CLOEXEC=SOCK_STREAM,2,2048,524288
  G.IPPROTO_IP,G.IPPROTO_TCP,G.IPPROTO_IPV6,G.TCP_NODELAY=0,6,41,1
  G.SOL_SOCKET,G.SO_REUSEADDR,G.SO_TYPE,G.SO_ERROR=SOL_SOCKET,SO_REUSEADDR,3,4
  G.SO_BROADCAST,G.SO_SNDBUF,G.SO_RCVBUF,G.SO_KEEPALIVE,G.SO_REUSEPORT=6,7,8,9,SO_REUSEPORT
  G.IPV6_V6ONLY,G.SOMAXCONN=26,4096
  G.has_ipv6,G.SHUT_RD,G.SHUT_WR,G.SHUT_RDWR=true,0,1,2
  G.INADDR_ANY,G.INADDR_LOOPBACK=0,2130706433
  G.error,G.timeout=P.builtins.OSError,P.builtins.TimeoutError
  G.gaierror=P.class("gaierror",{G.error},{})
  G.herror=P.class("herror",{G.error},{})
  local families={[1]="unix",[2]="inet",[10]="inet6"}
  local options={
    [1]={[2]="reuseaddr",[3]="type",[4]="error",[6]="broadcast",[7]="sndbuf",[8]="rcvbuf",[9]="keepalive",[15]="reuseport"},
    [6]={[1]="nodelay"},[41]={[26]="v6only"},
  }
  local default=N
  local function seconds(v)
    if v==N then return N end
    if type(v)~="number" then
      P.fail("TypeError", "'"..P.type_name(v).."' object cannot be interpreted as an integer")
    end
    if v~=v then P.fail("ValueError","Invalid value NaN (not a number)") end
    if v<0 then P.fail("ValueError","Timeout value out of range") end
    return v+0.0
  end
  G.getdefaulttimeout=P.native(function() return default end)
  G.setdefaulttimeout=P.native(function(a)
    default=seconds(a[1])
    return N
  end)
  G.getaddrinfo=P.native(function(a)
    local host,port=a[1],a[2]
    if type(host)~="string" or not tonumber(port) then
      P.fail("TypeError",
        type(host)~="string" and "getaddrinfo() argument 1 must be string or None" or "Int or String expected")
    end
    return P.list({P.tuple({host:find(":") and 10 or 2,1,6,"",P.tuple({host,tonumber(port)})})})
  end)
  G.getfqdn=P.native(function(a)
    local name=a[1]
    if name==nil or name=="" or name=="0.0.0.0" or name=="::" then return H.call(G.gethostname) end
    return name
  end)
  G.inet_aton=P.native(function(a)
    local b={a[1]:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")}
    if #b~=4 then P.fail("OSError", "illegal IP address string passed to inet_aton") end
    for _,v in ipairs(b) do
      if tonumber(v)>255 then P.fail("OSError", "illegal IP address string passed to inet_aton") end
    end
    return P.bytes(string.char(table.unpack(b)))
  end)
  local function raiseSocketError(msg,num) check(nil,nil,nil,msg,num) end
  local function busy() raiseSocketError("Resource temporarily unavailable",11) end
  local function bad() raiseSocketError("Bad file descriptor",9) end
  -- wait(fd, w, timeout): true once fd is ready to read (w: to write); false when timeout (seconds; N: none) passes.
  -- The other green threads run meanwhile; an idle scheduler waits for fd in vp.waitset, so it wakes at once
  local function wait(fd,w,timeout)
    local fds={{fd=fd,r=not w,w=w}}
    return S.waitfds(fds,timeout)
  end
  P.sockwait=wait
  local function ready(x,w,deadline)
    local t=x.timeout
    if deadline and t~=0 and t~=N then
      t=deadline-vp.now()
      if t<=0 then P.fail("TimeoutError","timed out") end
    end
    if t==0 then
      if not wait(x.handle.fd,w,0) then busy() end
    elseif not wait(x.handle.fd,w,t) then
      P.fail("TimeoutError","timed out")
    end
  end
  local ns={}
  G.socket=H.class("socket",ns)
  G.SocketType=G.socket
  local function new(x,family,kind,fd)
    if not families[family] then raiseSocketError("Address family not supported by protocol",97) end
    if kind~=1 and kind~=2 then P.fail("NotImplementedError","only stream and datagram sockets") end
    x.timeout=default
    x.handle=R.need("python/disk").track(P)
    x.handle.fd=fd
    x.refs,x.opts=0,{}
    x.attrs.family,x.attrs.type,x.attrs.proto=family,kind,0
    if fd then
      P.sockfds=P.sockfds or {}
      P.sockfds[fd]=true
    end
  end
  ns.__init__=nativeMethod(function(a,k)
    local o=H.bind({table.unpack(a,2)},k,{"family","type","proto","fileno"})
    if o.fileno~=nil and o.fileno~=N then P.fail("NotImplementedError","socket from a descriptor") end
    local family,kind=H.optional(o.family,AF_INET),H.optional(o.type,1)
    if family==-1 then family=2 end
    if kind==-1 then kind=1 end
    if math.type(family)~="integer" or math.type(kind)~="integer" then
      P.fail("TypeError",
        "'"..P.type_name(math.type(family)~="integer" and family or kind).."' object cannot be interpreted as an integer")
    end
    new(a[1],family,kind & ~(G.SOCK_NONBLOCK|G.SOCK_CLOEXEC))
    if kind & G.SOCK_NONBLOCK~=0 then a[1].timeout=0.0 end
    return N
  end)
  local function own(x)
    local fd=x.handle.fd
    if fd then return fd end
    if x.closed then bad() end
    fd=check(nil,nil,vp.socket(families[x.attrs.family],x.attrs.type==G.SOCK_DGRAM))
    x.handle.fd=fd
    P.sockfds=P.sockfds or {}
    P.sockfds[fd]=true
    for _,o in ipairs(x.opts) do check(nil,nil,vp.sockopt(fd,o[1],o[2])) end
    return fd
  end
  local function open(x)
    local fd=x.handle.fd
    if not fd then bad() end
    return fd
  end
  local function inetaddr(x,addr,what)
    local family=x.attrs.family
    if family==1 then
      local p=addr
      if P.kind(p)=="bytes" then p=p.raw end
      if type(p)~="string" then P.fail("TypeError",what.."(): AF_UNIX address must be str or bytes") end
      return p
    end
    if P.kind(addr)~="tuple" then P.fail("TypeError",what.."(): AF_INET address must be tuple, not "..P.typeof(addr).name) end
    local host,port=P.get(addr,0),P.get(addr,1)
    if type(host)~="string" then P.fail("TypeError","str, bytes or bytearray expected, not "..P.typeof(host).name) end
    if math.type(port)~="integer" then P.fail("TypeError","'"..P.typeof(port).name.."' object cannot be interpreted as an integer") end
    if port<0 or port>65535 then P.fail("OverflowError",what.."(): port must be 0-65535.") end
    if host=="<broadcast>" then host="255.255.255.255" end
    return host,port
  end
  local function address(family,host,port,flow,scope)
    if family=="unix" then return host end
    if family=="inet6" then return P.tuple({host,port,flow or 0,scope or 0}) end
    return P.tuple({host,port})
  end
  ns.bind=nativeMethod(function(a)
    local x=a[1]
    local host,port=inetaddr(x,a[2],"bind")
    local fd=own(x)
    local done,msg,num,unresolved=vp.bind(fd,host,port)
    if unresolved then raiseConstructed(P,H,G.gaierror,-2,msg) end
    if not done then raiseSocketError(msg,num) end
    return N
  end)
  ns.listen=nativeMethod(function(a)
    local backlog=H.optional(a[2],128)
    if math.type(backlog)~="integer" then
      P.fail("TypeError", "'"..P.type_name(backlog).."' object cannot be interpreted as an integer")
    end
    check(nil,nil,vp.listen(own(a[1]),math.max(0,math.min(backlog,G.SOMAXCONN))))
    a[1].listening=true
    return N
  end)
  ns._accept=nativeMethod(function(a)
    local x=a[1]
    local fd=open(x)
    local deadline=S.deadline(x.timeout)
    while true do
      ready(x,false,deadline)
      local r={vp.accept(fd)}
      if r[1] then
        local y=P.instance(G.socket)
        new(y,x.attrs.family,1,r[1])
        y.connected=true
        if default==N and x.timeout~=N then y.timeout=N end
        return P.tuple({y,address(table.unpack(r,2))})
      end
      if r[3]~=11 then raiseSocketError(r[2],r[3]) end
    end
  end)
  ns.accept=nativeMethod(function(a) return H.method(a[1],"_accept") end)
  local function name(a,peer)
    local x=a[1]
    local fd=peer and open(x) or own(x)
    if x.paired then return "" end
    local family,host,port,flow,scope=vp.sockname(fd,peer)
    if not family then raiseSocketError(host,port) end
    return address(family,host,port,flow,scope)
  end
  ns.getsockname=nativeMethod(function(a) return name(a,false) end)
  ns.getpeername=nativeMethod(function(a) return name(a,true) end)
  local function option(level,opt)
    local o=options[level] and options[level][opt]
    if not o then raiseSocketError("Protocol not available",92) end
    return o
  end
  ns.setsockopt=nativeMethod(function(a)
    local x,o,v=a[1],option(a[2],a[3]),a[4]
    if type(v)=="boolean" then v=v and 1 or 0 end
    if math.type(v)~="integer" then P.fail("TypeError","a bytes-like object or an integer is required") end
    if x.handle.fd then check(nil,nil,vp.sockopt(x.handle.fd,o,v))
    elseif x.closed then bad()
    else x.opts[#x.opts+1]={o,v} end
    return N
  end)
  ns.getsockopt=nativeMethod(function(a)
    if a[4]~=nil then P.fail("NotImplementedError","getsockopt with a buffer length") end
    return check(nil,nil,vp.sockopt(own(a[1]),option(a[2],a[3])))
  end)
  ns.settimeout=nativeMethod(function(a)
    a[1].timeout=seconds(a[2])
    return N
  end)
  ns.gettimeout=nativeMethod(function(a) return a[1].timeout end)
  ns.setblocking=nativeMethod(function(a)
    a[1].timeout=P.truth(a[2]) and N or 0.0
    return N
  end)
  ns.getblocking=nativeMethod(function(a) return a[1].timeout~=0 end)
  ns.connect=nativeMethod(function(a)
    local x=a[1]
    local host,port=inetaddr(x,a[2],"connect")
    local stream=x.attrs.type~=G.SOCK_DGRAM
    if stream and (x.connected or x.listening) then raiseSocketError("Transport endpoint is already connected",106) end
    if x.closed then bad() end
    if x.attrs.family==1 or x.attrs.type==G.SOCK_DGRAM then
      local done,msg,num,unresolved=vp.connect(own(x),host,port)
      if unresolved then raiseConstructed(P,H,G.gaierror,-2,msg) end
      if not done then raiseSocketError(msg,num) end
      x.connected=true
      return N
    end
    local fd,msg,num,unresolved=vp.inet(host,tostring(port),false)
    if unresolved then raiseConstructed(P,H,G.gaierror,msg) end
    if not fd then raiseSocketError(msg,num) end
    for _,o in ipairs(x.opts) do vp.sockopt(fd,o[1],o[2]) end
    if x.handle.fd then
      vp.close(x.handle.fd)
      if P.sockfds then P.sockfds[x.handle.fd]=nil end
    end
    x.handle.fd,x.connected=fd,true
    P.sockfds=P.sockfds or {}
    P.sockfds[fd]=true
    return N
  end)
  -- The host exposes Unix stream sockets but no socketpair primitive.
  -- Rendezvous in a fresh private directory and unlink before returning.
  G.socketpair=P.native(function(a,k)
    local o=H.bind(a,k,{"family","type","proto"})
    local family=H.optional(o.family,G.AF_UNIX)
    if family==N then family=G.AF_UNIX end
    if P.index(family)~=G.AF_UNIX or P.index(H.optional(o.type,1))~=1 or P.index(H.optional(o.proto,0))~=0 then
      P.fail("NotImplementedError","socketpair supports Unix stream sockets")
    end
    local temp=P.import_module("tempfile",0)
    local os=P.import_module("os",0)
    local dir=H.method(temp,"mkdtemp")
    local path=dir.."/s"
    local listener,client,server
    local function connect()
      listener=check(nil,nil,vp.socket("unix",false))
      check(nil,nil,vp.bind(listener,path))
      check(nil,nil,vp.listen(listener,1))
      client=check(nil,nil,vp.socket("unix",false))
      check(nil,nil,vp.connect(client,path))
      server=check(nil,nil,vp.accept(listener))
    end
    local ok,err=pcall(connect)
    if listener then vp.close(listener) end
    pcall(H.method,os,"unlink",path)
    pcall(H.method,os,"rmdir",dir)
    if not ok then
      if client then vp.close(client) end
      error(err,0)
    end
    local function endpoint(fd)
      local x=P.instance(G.socket)
      new(x,G.AF_UNIX,1,fd)
      x.paired,x.connected=true,true
      return x
    end
    return P.tuple({endpoint(client),endpoint(server)})
  end)
  ns.fileno=nativeMethod(function(a) return a[1].handle.fd or -1 end)
  local function release(x)
    local h=x.handle
    local fd=h.fd
    if fd then
      vp.close(fd)
      h.fd=nil
      if P.sockfds then P.sockfds[fd]=nil end
    end
  end
  ns.close=nativeMethod(function(a)
    local x=a[1]
    x.closed=true
    if x.refs==0 then release(x) end
    return N
  end)
  ns.detach=nativeMethod(function(a)
    local x=a[1]
    local fd=x.handle.fd or -1
    x.handle.fd,x.closed=nil,true
    return fd
  end)
  ns.shutdown=nativeMethod(function(a)
    local how=({[0]="r",[1]="w",[2]="rw"})[a[2]]
    if not how then P.fail("ValueError", "[Errno 22] Invalid argument") end
    check(nil,nil,vp.shutdown(open(a[1]),how))
    return N
  end)
  ns.__enter__=nativeMethod(function(a) return a[1] end)
  ns.__exit__=nativeMethod(function(a) return H.method(a[1],"close") end)
  local function sendall(x,s)
    local fd=open(x)
    if x.timeout~=N then ready(x,true) end
    local done,msg,num=vp.write(fd,s)
    if not done then raiseSocketError(msg,num) end
  end
  ns.sendall=nativeMethod(function(a)
    sendall(a[1],P.buffer(a[2]))
    return N
  end)
  -- datagram(x, send): send() gives the bytes sent or nil when the socket has no room; waits as x's timeout says
  local function datagram(x,send)
    local deadline=S.deadline(x.timeout)
    while true do
      local n,msg,num,unresolved=send()
      if unresolved then raiseConstructed(P,H,G.gaierror,-2,msg) end
      if n then return n end
      if num~=11 then raiseSocketError(msg,num) end
      ready(x,true,deadline)
    end
  end
  ns.send=nativeMethod(function(a)
    local x,s=a[1],P.buffer(a[2])
    if x.attrs.type==G.SOCK_DGRAM then
      local fd=open(x)
      return datagram(x,function() return vp.send(fd,s) end)
    end
    sendall(x,s)
    return #s
  end)
  ns.sendto=nativeMethod(function(a)
    local x,s=a[1],P.buffer(a[2])
    local addr=a[4]
    if addr==nil then addr=a[3] end
    if addr==nil then P.fail("TypeError","sendto() takes 2 or 3 arguments (1 given)") end
    local host,port=inetaddr(x,addr,"sendto")
    local fd=own(x)
    return datagram(x,function() return vp.sendto(fd,s,host,port) end)
  end)
  -- receive(x, count, from): one datagram (or stream read) of at most count bytes, as vp.recv or vp.recvfrom
  -- gives it, after waiting as x's timeout says
  local function receive(x,count,from)
    local fd=open(x)
    if count<0 then P.fail("ValueError","negative buffersize in recv"..(from and "from" or "")) end
    local deadline=S.deadline(x.timeout)
    while true do
      ready(x,false,deadline)
      local r=table.pack((from and vp.recvfrom or vp.recv)(fd,count))
      if r[1] then return r end
      if r[3]~=11 then raiseSocketError(r[2],r[3]) end
    end
  end
  ns.recvfrom=nativeMethod(function(a)
    local x=a[1]
    local r=receive(x,P.index(a[2]),true)
    local addr=N
    if r.n>1 and not (r[2]=="unix" and r[3]=="") then addr=address(table.unpack(r,2,r.n)) end
    return P.tuple({P.bytes(r[1]),addr})
  end)
  local function recv(x,count)
    local fd=open(x)
    if count<0 then P.fail("ValueError","negative buffersize in recv") end
    if count==0 then return "" end
    ready(x,false)
    local s,msg,num=vp.read(fd,math.min(count,65536))
    if not s then raiseSocketError(msg,num) end
    return s
  end
  ns.recv=nativeMethod(function(a)
    local x=a[1]
    if x.attrs.type==G.SOCK_DGRAM then return P.bytes(receive(x,P.index(a[2]))[1]) end
    return P.bytes(recv(x,P.index(a[2])))
  end)
  ns.makefile=nativeMethod(function(a,k)
    local o=H.bind({table.unpack(a,2)},k,{"mode","buffering","encoding","errors","newline"})
    local mode=H.optional(o.mode,"r")
    if mode:find("[^rwb]") then P.fail("ValueError","invalid mode "..P.repr(mode).." (only r, w, b allowed)") end
    if not mode:find("b") then P.fail("NotImplementedError","text mode makefile") end
    local f=P.instance(G.SocketIO)
    f.sock,f.reading,f.buf=a[1],mode:find("r")~=nil,""
    f.attrs.mode=mode
    a[1].refs=a[1].refs+1
    return f
  end)
  R.need("python/mod/socket-io").install(P,G,H,recv,sendall,release)
  G.create_connection=P.native(function(a,k)
    local x=H.call(G.socket)
    local t=H.options(k).timeout
    if a[2]~=nil then t=a[2] end
    if t~=nil then H.method(x,"settimeout",t) end
    H.method(x,"connect",a[1])
    return x
  end)
  G.create_server=P.native(function(a,k)
    local o=H.bind({table.unpack(a,2)},k,{"family","backlog","reuse_port","dualstack_ipv6"})
    local family=H.optional(o.family,AF_INET)
    local x=H.call(G.socket,family,SOCK_STREAM)
    H.method(x,"setsockopt",SOL_SOCKET,SO_REUSEADDR,1)
    if P.truth(H.optional(o.reuse_port,false)) then H.method(x,"setsockopt",SOL_SOCKET,SO_REUSEPORT,1) end
    H.method(x,"bind",a[1])
    local backlog=H.optional(o.backlog,N)
    if backlog==N then H.method(x,"listen") else H.method(x,"listen",backlog) end
    return x
  end)
end
return M
