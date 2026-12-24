-- SPDX-License-Identifier: MIT
-- Python imports logging.handlers for file rotation, queues and (logging-net.lua) the network handlers.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local defineDictClass = helpers.defineDictClass
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,B,nativeMethod = P.none,P.builtins,P.native_method
  local logging=P.import_module("logging",0)
  R.need("python/logging_buffer")(P,G,H,logging)
  local base=P.attr(logging,"FileHandler")
  local listener={_sentinel=N}
  G.QueueListener=H.class("QueueListener",listener)
  listener.__init__=nativeMethod(function(a,k)
    local opts=H.bind({a[2]},k,{"queue"},{respect_handler_level=true})
    if opts.queue==nil then P.missing_arguments(opts, {"queue"}, 1) end
    local d=a[1].attrs
    d.queue=opts.queue
    d.handlers=P.tuple({table.unpack(a,3)})
    d.respect_handler_level=H.optional(opts.respect_handler_level,false)
    d._thread=N
    return N
  end)
  listener.prepare=nativeMethod(function(a) return a[2] end)
  listener.handle=nativeMethod(function(a)
    local d=a[1].attrs
    local record=H.method(a[1],"prepare",a[2])
    for h in P.iter(d.handlers) do
      if not P.truth(d.respect_handler_level) or P.attr(record,"levelno")>=P.attr(h,"level") then
        H.method(h,"handle",record)
      end
    end
    return N
  end)
  listener.dequeue=nativeMethod(function(a) return H.method(a[1].attrs.queue,"get",a[2]) end)
  listener.enqueue_sentinel=nativeMethod(function(a)
    return H.method(a[1].attrs.queue,"put_nowait",P.attr(a[1],"_sentinel"))
  end)
  listener._monitor=nativeMethod(function(a)
    local x=a[1]
    local done=H.get(x.attrs.queue,"task_done")
    while true do
      local item=H.method(x,"dequeue",true)
      local stop=item==P.attr(x,"_sentinel")
      if not stop then H.method(x,"handle",item) end
      if done~=N then H.call(done) end
      if stop then return N end
    end
  end)
  listener.start=nativeMethod(function(a,k)
    H.bind(a,k,{"self"})
    local thread=P.attr(P.import_module("threading",0),"Thread")
    local t=P.call(thread,{},{{"target",P.attr(a[1],"_monitor")},{"daemon",true}})
    a[1].attrs._thread=t
    return H.method(t,"start")
  end)
  listener.stop=nativeMethod(function(a,k)
    H.bind(a,k,{"self"})
    H.method(a[1],"enqueue_sentinel")
    H.method(a[1].attrs._thread,"join")
    a[1].attrs._thread=N
    return N
  end)
  local queue={listener=N}
  local handler=P.attr(logging,"Handler")
  G.QueueHandler=defineDictClass(P, "QueueHandler",{handler},queue)
  queue.__init__=nativeMethod(function(a,k)
    local opts=H.bind(a,k,{"self","queue"})
    if opts.queue==nil then P.missing_arguments(opts, {"queue"}, 1) end
    H.call(P.attr(handler,"__init__"),a[1])
    a[1].attrs.queue=opts.queue
    return N
  end)
  queue.enqueue=nativeMethod(function(a) return H.method(a[1].attrs.queue,"put_nowait",a[2]) end)
  queue.prepare=nativeMethod(function(a)
    local msg=H.method(a[1],"format",a[2])
    local r=P.instance(P.typeof(a[2]))
    for key,v in pairs(a[2].attrs) do r.attrs[key]=v end
    r.attrs.msg,r.attrs.message=msg,msg
    r.attrs.args,r.attrs.exc_info,r.attrs.exc_text,r.attrs.stack_info=N,N,N,N
    return r
  end)
  queue.emit=P.logging_emit(function(h,r)
    return H.method(h,"enqueue",H.method(h,"prepare",r))
  end)
  local time,path,os=P.import_module("time",0),P.import_module("posixpath",0),P.import_module("os",0)
  local function now() return math.floor(H.method(time,"time")) end
  local units={S=1,M=60,H=3600,D=86400,MIDNIGHT=86400}
  local function rotate(h)
    local d=h.attrs
    local name=d.baseFilename
    local dest
    if h.timed then
      local t=H.method(time,d.utc and "gmtime" or "localtime",d.rolloverAt-d.interval)
      local suffix=H.method(time,"strftime",d.suffix,t)
      dest=name.."."..suffix
      if H.method(path,"exists",dest) then return N end
    end
    H.method(h,"close")
    h.closed=false
    if dest then
      if H.method(path,"exists",name) then H.method(os,"replace",name,dest) end
      h.files[#h.files+1]=dest
      if d.backupCount>0 and #h.files>d.backupCount then
        local old=table.remove(h.files,1)
        if old~=dest and H.method(path,"exists",old) then H.method(os,"unlink",old) end
      end
      d.rolloverAt=now()+d.interval
    elseif d.backupCount>0 then
      for i=d.backupCount,1,-1 do
        local src=i==1 and name or name.."."..(i-1)
        if H.method(path,"exists",src) then H.method(os,"replace",src,name.."."..i) end
      end
    end
    if not d.delay then d.stream=H.call(B.open,name,d.mode,-1,d.encoding,d.errors) end
    return N
  end
  local function needs(h,r)
    local d=h.attrs
    if h.timed then return now()>=d.rolloverAt end
    if d.maxBytes<=0 or not H.method(path,"exists",d.baseFilename) then return false end
    local size=H.method(path,"getsize",d.baseFilename)
    return size>0 and size+P.length(H.method(h,"format",r))+1>=d.maxBytes
  end
  for _,timed in ipairs({true,false}) do
    local name=timed and "TimedRotatingFileHandler" or "RotatingFileHandler"
    local ns={}
    G[name]=defineDictClass(P, name,{base},ns)
    ns.__init__=nativeMethod(function(a,k)
      local keys=timed and {"filename","when","interval","backupCount","encoding","delay","utc","atTime","errors"}
        or {"filename","mode","maxBytes","backupCount","encoding","delay","errors"}
      if #a>#keys+1 then P.bad_call(a,nil,2,#keys+1) end
      local o=H.bind({table.unpack(a,2)},k,keys)
      local h,d=a[1],a[1].attrs
      h.timed,h.files=timed,{}
      d.backupCount=P.index(H.optional(o.backupCount,0))
      local mode=H.optional(o.mode,"a")
      if timed then
        d.when=H.method(H.optional(o.when,"h"),"upper")
        local unit=units[d.when] or P.fail("ValueError","Invalid rollover interval specified: "..d.when)
        d.interval=unit*P.index(H.optional(o.interval,1))
        if d.interval<=0 then P.fail("ValueError", "the interval must be positive") end
        d.utc=P.truth(H.optional(o.utc,false))
        d.suffix=("%Y-%m-%d_%H-%M-%S"):sub(1,unit==1 and 17 or unit==60 and 14 or unit==3600 and 11 or 8)
        d.rolloverAt=now()+d.interval
      else
        d.maxBytes=P.index(H.optional(o.maxBytes,0))
        if d.maxBytes>0 then mode="a" end
      end
      return H.call(P.attr(base,"__init__"),h,o.filename,mode,H.optional(o.encoding,N),H.optional(o.delay,false),H.optional(o.errors,N))
    end)
    ns.doRollover=nativeMethod(function(a,k)
      checkPositional(P, a, k, 1)
      return rotate(a[1])
    end)
    ns.shouldRollover=nativeMethod(function(a) return needs(a[1],a[2]) end)
    ns.emit=P.logging_emit(function(h,r)
      if needs(h,r) then rotate(h) end
      return H.call(P.attr(base,"emit"),h,r)
    end)
  end
  R.need("python/mod/logging-net").install(P,G,H)
end
return M
