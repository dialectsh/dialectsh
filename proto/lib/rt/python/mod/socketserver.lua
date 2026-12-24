-- SPDX-License-Identifier: MIT
-- Python imports socketserver for TCP, UDP and Unix servers and request handlers.
local helpers = R.need("python/mod/native-helpers")
-- Socket waits yield to provisional green threads.
local defineDictClass = helpers.defineDictClass
local raiseConstructed = helpers.raiseConstructed
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local S=R.need("python/scheduler")(P)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local socket=P.import_module("socket",0)
  local function try(f,...)
    local ok,err=P.pcall(f,...)
    if ok or P.is_exception(err) then return ok,err end
    error(err,0)
  end
  local base={timeout=N}
  G.BaseServer=H.class("BaseServer",base)
  base.__init__=nativeMethod(function(a,k)
    local o=H.bind({table.unpack(a,2)},k,{"server_address","RequestHandlerClass"})
    if o.server_address==nil or o.RequestHandlerClass==nil then P.missing_arguments(o, {"server_address", "RequestHandlerClass"}, 2) end
    local t=a[1].attrs
    t.server_address,t.RequestHandlerClass=o.server_address,o.RequestHandlerClass
    a[1].shut,a[1].stopping=true,false
    return N
  end)
  base.server_activate=nativeMethod(function() return N end)
  base.server_close=nativeMethod(function() return N end)
  base.service_actions=nativeMethod(function() return N end)
  base.handle_timeout=nativeMethod(function() return N end)
  base.verify_request=nativeMethod(function() return true end)
  base.__enter__=nativeMethod(function(a) return a[1] end)
  base.__exit__=nativeMethod(function(a)
    H.method(a[1],"server_close")
    return N
  end)
  -- ready(x, seconds): the server's descriptor has a connection waiting within that time (N: no limit)
  local function ready(x,seconds)
    return P.sockwait(P.index(H.method(x,"fileno")),false,seconds)
  end
  -- catch(body, cls, handler): body(); an exception of class cls (B.Exception, B.OSError) goes to handler, which
  -- sees it as the one being handled (sys.exc_info, traceback.print_exc), as in an except clause
  local function catch(body,cls,handler)
    return P.protect(body,{{function() return cls end,handler}})
  end
  local function noblock(x)
    local got=catch(function() return H.method(x,"get_request") end,B.OSError,function() return false end)
    if not got then return N end
    local request,addr=P.get(got,0),P.get(got,1)
    if P.truth(H.method(x,"verify_request",request,addr)) then
      P.protect(function()
        catch(function() H.method(x,"process_request",request,addr) end,B.Exception,function()
          H.method(x,"handle_error",request,addr)
          H.method(x,"shutdown_request",request)
        end)
      end,{{nil,function()
        H.method(x,"shutdown_request",request)
        P.reraise()
      end}})
    else
      H.method(x,"shutdown_request",request)
    end
    return N
  end
  base._handle_request_noblock=nativeMethod(function(a) return noblock(a[1]) end)
  base.handle_request=nativeMethod(function(a)
    local x=a[1]
    local t=P.attr(x,"timeout")
    local own=H.method(P.attr(x,"socket"),"gettimeout")
    if t==N then t=own elseif own~=N then t=math.min(t,own) end
    if t~=N and not ready(x,t) then return H.method(x,"handle_timeout") end
    return H.method(x,"_handle_request_noblock")
  end)
  base.serve_forever=nativeMethod(function(a,k)
    local x=a[1]
    local interval=H.optional(H.bind({table.unpack(a,2)},k,{"poll_interval"}).poll_interval,0.5)
    x.shut,x.stopping=false,false
    local ok,err=try(function()
      while not x.stopping do
        local got=ready(x,interval)
        if x.stopping then break end
        if got then H.method(x,"_handle_request_noblock") end
        H.method(x,"service_actions")
      end
    end)
    x.stopping,x.shut=false,true
    if not ok then error(err,0) end
    return N
  end)
  base.shutdown=nativeMethod(function(a)
    local x=a[1]
    x.stopping=true
    S.wait(function() return x.shut end)
    return N
  end)
  base.process_request=nativeMethod(function(a)
    H.method(a[1],"finish_request",a[2],a[3])
    H.method(a[1],"shutdown_request",a[2])
    return N
  end)
  base.finish_request=nativeMethod(function(a)
    H.call(P.attr(a[1],"RequestHandlerClass"),a[2],a[3],a[1])
    return N
  end)
  base.shutdown_request=nativeMethod(function(a) return H.method(a[1],"close_request",a[2]) end)
  base.close_request=nativeMethod(function() return N end)
  base.handle_error=nativeMethod(function(a)
    local e=P.active()
    local line=string.rep("-",40)
    local text=line.."\nException occurred during processing of request from "..P.show(a[3]).."\n"
    if e then text=text..P.diagnostic(e).."\n" end
    vp.write(2,text..line.."\n")
    return N
  end)

  local tcp={address_family=2,socket_type=1,request_queue_size=5,allow_reuse_address=false,allow_reuse_port=false}
  G.TCPServer=defineDictClass(P, "TCPServer",{G.BaseServer},tcp)
  tcp.__init__=nativeMethod(function(a,k)
    local o=H.bind({table.unpack(a,2)},k,{"server_address","RequestHandlerClass","bind_and_activate"})
    local x=a[1]
    H.call(base.__init__,x,o.server_address,o.RequestHandlerClass)
    x.attrs.socket=H.call(P.attr(socket,"socket"),P.attr(x,"address_family"),P.attr(x,"socket_type"))
    if H.enabled(o.bind_and_activate) then
      local ok,err=try(function()
        H.method(x,"server_bind")
        H.method(x,"server_activate")
      end)
      if not ok then
        H.method(x,"server_close")
        error(err,0)
      end
    end
    return N
  end)
  tcp.server_bind=nativeMethod(function(a)
    local x=a[1]
    local s=P.attr(x,"socket")
    if P.truth(P.attr(x,"allow_reuse_address")) then H.method(s,"setsockopt",1,2,1) end
    if P.truth(P.attr(x,"allow_reuse_port")) then H.method(s,"setsockopt",1,15,1) end
    H.method(s,"bind",P.attr(x,"server_address"))
    x.attrs.server_address=H.method(s,"getsockname")
    return N
  end)
  tcp.server_activate=nativeMethod(function(a)
    H.method(P.attr(a[1],"socket"),"listen",P.attr(a[1],"request_queue_size"))
    return N
  end)
  tcp.server_close=nativeMethod(function(a) return H.method(P.attr(a[1],"socket"),"close") end)
  tcp.fileno=nativeMethod(function(a) return H.method(P.attr(a[1],"socket"),"fileno") end)
  tcp.get_request=nativeMethod(function(a) return H.method(P.attr(a[1],"socket"),"accept") end)
  tcp.shutdown_request=nativeMethod(function(a)
    local ok,err=try(H.method,a[2],"shutdown",1)
    if not ok and not P.matches(err,B.OSError) then error(err,0) end
    return H.method(a[1],"close_request",a[2])
  end)
  tcp.close_request=nativeMethod(function(a) return H.method(a[2],"close") end)
  G.UnixStreamServer=defineDictClass(P, "UnixStreamServer",{G.TCPServer},{address_family=1})

  local mix={daemon_threads=false,block_on_close=true}
  G.ThreadingMixIn=H.class("ThreadingMixIn",mix)
  mix.process_request_thread=nativeMethod(function(a)
    local x,request,addr=a[1],a[2],a[3]
    P.protect(function()
      catch(function() H.method(x,"finish_request",request,addr) end,B.Exception,function()
        H.method(x,"handle_error",request,addr)
      end)
    end,nil,nil,function() H.method(x,"shutdown_request",request) end)
    return N
  end)
  mix.process_request=nativeMethod(function(a)
    local x=a[1]
    local threading=P.import_module("threading",0)
    local target=P.attr(x,"process_request_thread")
    local t=P.call(P.attr(threading,"Thread"),{},{{"target",target},{"args",P.tuple({a[2],a[3]})}})
    P.setattr(t,"daemon",P.truth(P.attr(x,"daemon_threads")))
    if P.truth(P.attr(x,"block_on_close")) then
      x.threads=x.threads or {}
      local live={}
      for _,old in ipairs(x.threads) do
        if P.truth(H.method(old,"is_alive")) then live[#live+1]=old end
      end
      live[#live+1]=t
      x.threads=live
    end
    H.method(t,"start")
    return N
  end)
  mix.server_close=nativeMethod(function(a)
    local x=a[1]
    local after=P.call(P.attr(P.call(B.super,{G.ThreadingMixIn,x},{}),"server_close"),{},{})
    local threads=x.threads or {}
    x.threads={}
    for _,t in ipairs(threads) do H.method(t,"join") end
    return after
  end)
  G.ThreadingTCPServer=defineDictClass(P, "ThreadingTCPServer",{G.ThreadingMixIn,G.TCPServer},{})
  G.ThreadingUnixStreamServer=defineDictClass(P, "ThreadingUnixStreamServer",{G.ThreadingMixIn,G.UnixStreamServer},{})

  local udp={socket_type=2,max_packet_size=8192}
  G.UDPServer=defineDictClass(P, "UDPServer",{G.TCPServer},udp)
  G.ThreadingUDPServer=defineDictClass(P, "ThreadingUDPServer",{G.ThreadingMixIn,G.UDPServer},{})
  G.UnixDatagramServer=defineDictClass(P, "UnixDatagramServer",{G.UDPServer},{address_family=1})
  G.ThreadingUnixDatagramServer=defineDictClass(P, "ThreadingUnixDatagramServer",
    {G.ThreadingMixIn,G.UnixDatagramServer},{})
  udp.server_activate=nativeMethod(function() return N end)
  -- a request is (packet, socket); the reply goes back with sendto
  udp.get_request=nativeMethod(function(a)
    local s=P.attr(a[1],"socket")
    local got=H.method(s,"recvfrom",P.attr(a[1],"max_packet_size"))
    return P.tuple({P.tuple({P.get(got,0),s}),P.get(got,1)})
  end)
  udp.shutdown_request=nativeMethod(function(a) return H.method(a[1],"close_request",a[2]) end)
  udp.close_request=nativeMethod(function() return N end)

  local handler={}
  G.BaseRequestHandler=H.class("BaseRequestHandler",handler)
  handler.__init__=nativeMethod(function(a)
    local x=a[1]
    x.attrs.request,x.attrs.client_address,x.attrs.server=a[2],a[3],a[4]
    H.method(x,"setup")
    local ok,err=try(H.method,x,"handle")
    H.method(x,"finish")
    if not ok then error(err,0) end
    return N
  end)
  handler.setup=nativeMethod(function() return N end)
  handler.handle=nativeMethod(function() return N end)
  handler.finish=nativeMethod(function() return N end)

  local dgram={}
  G.DatagramRequestHandler=defineDictClass(P, "DatagramRequestHandler",{G.BaseRequestHandler},dgram)
  dgram.setup=nativeMethod(function(a)
    local x=a[1]
    local request=P.attr(x,"request")
    local BytesIO=P.attr(P.import_module("io",0),"BytesIO")
    x.attrs.packet,x.attrs.socket=P.get(request,0),P.get(request,1)
    x.attrs.rfile=H.call(BytesIO,x.attrs.packet)
    x.attrs.wfile=H.call(BytesIO)
    return N
  end)
  dgram.finish=nativeMethod(function(a)
    local x=a[1]
    local reply=H.method(P.attr(x,"wfile"),"getvalue")
    H.method(P.attr(x,"socket"),"sendto",reply,P.attr(x,"client_address"))
    return N
  end)

  local writer={}
  G._SocketWriter=H.class("_SocketWriter",writer)
  writer.__init__=nativeMethod(function(a)
    a[1].sock=a[2]
    return N
  end)
  writer.write=nativeMethod(function(a)
    local x=a[1]
    if x.done then P.fail("ValueError","I/O operation on closed file.") end
    H.method(x.sock,"sendall",a[2])
    return #P.buffer(a[2])
  end)
  writer.writable=nativeMethod(function() return true end)
  writer.flush=nativeMethod(function() return N end)
  writer.fileno=nativeMethod(function(a) return H.method(a[1].sock,"fileno") end)
  writer.close=nativeMethod(function(a)
    a[1].done=true
    return N
  end)
  writer.closed=H.call(B.property,P.native(function(a) return a[1].done==true end))

  local stream={rbufsize=-1,wbufsize=0,timeout=N,disable_nagle_algorithm=false}
  G.StreamRequestHandler=defineDictClass(P, "StreamRequestHandler",{G.BaseRequestHandler},stream)
  stream.setup=nativeMethod(function(a)
    local x=a[1]
    local c=P.attr(x,"request")
    x.attrs.connection=c
    local t=P.attr(x,"timeout")
    if t~=N then H.method(c,"settimeout",t) end
    if P.truth(P.attr(x,"disable_nagle_algorithm")) then H.method(c,"setsockopt",6,1,true) end
    x.attrs.rfile=H.method(c,"makefile","rb",P.attr(x,"rbufsize"))
    if P.attr(x,"wbufsize")==0 then
      x.attrs.wfile=H.call(G._SocketWriter,c)
    else
      x.attrs.wfile=H.method(c,"makefile","wb",P.attr(x,"wbufsize"))
    end
    return N
  end)
  stream.finish=nativeMethod(function(a)
    local x=a[1]
    local w=P.attr(x,"wfile")
    if not P.truth(P.attr(w,"closed")) then
      local ok,err=try(H.method,w,"flush")
      if not ok and not P.matches(err,B.OSError) then error(err,0) end
    end
    H.method(w,"close")
    H.method(P.attr(x,"rfile"),"close")
    return N
  end)
end
return M
