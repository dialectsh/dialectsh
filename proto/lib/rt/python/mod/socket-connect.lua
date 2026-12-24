-- SPDX-License-Identifier: MIT
-- socket installs connect, connect_ex and create_connection during import. The descriptor does not block while the
-- connection is made, so the other green threads run, a signal's handler runs, and settimeout holds.
local dfs = require("dfs")
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local EAGAIN, EINPROGRESS = 11, 115
local M = {}

-- tools: own(x) the socket's descriptor, made now if there is none; address(x, addr, what) host and port of an address;
-- wait(fd, w, timeout); fail(msg, errno) raises OSError
function M.install(P,G,H,ns,tools)
  local N,nativeMethod=P.none,P.native_method
  local S=R.need("python/scheduler")(P)
  local fail=tools.fail
  local function unknown(msg)
    local num=msg:find("Address family",1,true) and -9 or msg:find("Temporary",1,true) and -3 or -2
    raiseConstructed(P,H,G.gaierror,num,msg)
  end
  local function start(fd,host,port)
    local ok,why,errno=vp.nonblock(fd)
    if not ok then fail(why,errno) end
    local done,msg,num,unresolved=vp.connect(fd,host,port)
    dfs.blocking(fd)
    if unresolved then unknown(msg) end
    return done,msg,num
  end
  -- attempt(x, addr, what): connected -> 0; else errno, message, and whether the socket's timeout passed
  local function attempt(x,addr,what)
    local host,port=tools.address(x,addr,what)
    if host=="" then host=x.attrs.family==G.AF_INET6 and "::" or "0.0.0.0" end
    local stream=x.attrs.type~=G.SOCK_DGRAM
    if x.closed then fail("Bad file descriptor",9) end
    if stream and (x.connected or x.listening) then return 106,"Transport endpoint is already connected" end
    local fd=tools.own(x)
    local timeout,pause=x.timeout,0.001
    local done,msg,num=start(fd,host,port)
    -- a Unix socket whose queue is full says so at once, and no descriptor tells when there is room
    while not done and num==EAGAIN and x.attrs.family==G.AF_UNIX and timeout==N do
      S.wait(function() return false end,pause)
      pause=math.min(pause*2,0.05)
      if x.handle.fd~=fd then fail("Bad file descriptor",9) end
      done,msg,num=start(fd,host,port)
    end
    if not done and num==EINPROGRESS and timeout~=0 then
      if not tools.wait(fd,true,timeout) then return EAGAIN,"timed out",true end
      done,msg,num=vp.sockopt(fd,"error")
      if done and done~=0 then
        msg,num=vp.strerror(done),done
        -- the kernel tells the next connect once more that this one failed; that is now, so the program can try again
        done=start(fd,host,port)
      end
    end
    if not done then return num,msg end
    x.connected=true
    return 0
  end
  local function connect(x,addr)
    local num,msg,late=attempt(x,addr,"connect")
    if late then P.fail("TimeoutError",msg) end
    if num~=0 then fail(msg,num) end
    return N
  end
  ns.connect=nativeMethod(function(a) return connect(a[1],a[2]) end)
  ns.connect_ex=nativeMethod(function(a) return (attempt(a[1],a[2],"connect_ex")) end)

  -- Every address of the name is tried in turn, each with the whole timeout
  G.create_connection=P.native(function(a,k)
    if #a>3 then P.too_many(#a,1,3) end
    local o=H.bind(a,k,{"address","timeout","source_address","all_errors"})
    local host,port=tools.address({attrs={family=G.AF_INET}},o.address,"connect")
    local list,msg,num,unresolved=vp.resolve(host,port)
    if unresolved then unknown(msg) end
    if not list then fail(msg,num) end
    local errors={}
    for _,found in ipairs(list) do
      local x=H.call(G.socket,found[1]=="inet6" and G.AF_INET6 or G.AF_INET)
      local ok,err=P.pcall(function()
        if o.timeout~=nil then H.method(x,"settimeout",o.timeout) end
        if o.source_address~=nil and o.source_address~=N then H.method(x,"bind",o.source_address) end
        H.method(x,"connect",P.tuple({found[2],port}))
      end)
      if ok then return x end
      H.method(x,"close")
      if not P.is_exception(err) or not P.matches(err,G.error) then error(err,0) end
      errors[#errors+1]=err
    end
    if o.all_errors==nil or not P.truth(o.all_errors) then P.raise(errors[#errors]) end
    P.raise(H.call(P.builtins.ExceptionGroup,"create_connection failed",P.list(errors)))
  end)
end
return M
