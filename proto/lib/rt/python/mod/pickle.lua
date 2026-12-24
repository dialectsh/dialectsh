-- SPDX-License-Identifier: MIT
-- Python imports pickle for pickle streams and object serialization.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local raiseConstructed = helpers.raiseConstructed
local M = {}
local function integer_field(P,H,key)
  local function get(a) return a[1][key] or 0 end
  local function set(a)
    local n=P.index(a[2])
    if n < -2147483648 or n > 2147483647 then
      H.method(P.import_module("warnings",0),"warn","Truncation of value to int",P.builtins.RuntimeWarning)
      n=(n+2147483648)%4294967296-2147483648
    end
    a[1][key]=n
    return P.none
  end
  local function remove() P.fail("TypeError","can't delete numeric/char attribute") end
  return H.call(P.builtins.property,P.native(get),P.native(set),P.native(remove))
end

function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  G.DEFAULT_PROTOCOL,G.HIGHEST_PROTOCOL = 4,5
  G.bytes_types=P.tuple({B.bytes,B.bytearray})
  for code,name in pairs(R.need("python/pickle_codes")) do G[name]=P.bytes(code) end
  G.PickleError = P.class("PickleError",{B.Exception},{__module__="pickle"})
  for _,name in ipairs({"PicklingError","UnpicklingError"}) do
    G[name] = P.class(name,{G.PickleError},{__module__="pickle"})
  end
  local ns = {__module__="pickle"}
  G.PickleBuffer = P.class("PickleBuffer",{},ns)
  P.pickle_buffer = G.PickleBuffer
  G.PickleBuffer.constructor = P.native(function(a,k)
    checkPositional(P, a, k, 1)
    local obj=P.instance(G.PickleBuffer)
    obj.view=H.call(B.memoryview,a[1])
    return obj
  end)
  ns.raw=P.native_method(function(a,k)
    checkPositional(P, a, k, 1)
    local view=a[1].view
    if not P.truth(P.attr(view,"contiguous")) then P.fail("BufferError","non-contiguous buffer") end
    return H.method(view,"cast","B")
  end)
  ns.release=P.native_method(function(a,k)
    checkPositional(P, a, k, 1)
    return H.method(a[1].view,"release")
  end)
  local function callback(p,fn)
    if fn~=nil and fn~=N then
      if p<5 then P.fail("ValueError","buffer_callback needs protocol >= 5") end
      return fn
    end
  end
  local function buffers(source)
    if source~=nil and source~=N then return P.iter(source) end
  end
  local reg = P.import_module("copyreg",0)
  local encode = R.need("python/pickle_write")(P,H,reg,function(msg)
    raiseConstructed(P,H,G.PicklingError,msg)
  end)
  local decode,find = R.need("python/pickle_read")(P,H,reg,function(msg)
    raiseConstructed(P,H,G.UnpicklingError,msg)
  end)
  for _,stream in ipairs({true,false}) do
    G[stream and "dump" or "dumps"] = P.native(function(a,k)
      local names=stream and {"obj","file","protocol"} or {"obj","protocol"}
      local opts=H.bind(a,k,names,{fix_imports=true,buffer_callback=true})
      local obj,file,proto=opts.obj,opts.file,H.optional(opts.protocol,N)
      if obj==nil or (stream and file==nil) then P.missing_arguments(opts,names,stream and 2 or 1) end
      if stream and H.get(file,"write")==N then P.fail("TypeError","file must have a write attribute") end
      if proto == N then proto = G.DEFAULT_PROTOCOL end
      proto = P.index(proto)
      if P.ints.negative(proto) then proto = G.HIGHEST_PROTOCOL end
      if P.ints.cmp(proto,5) > 0 then P.fail("ValueError","pickle protocol must be <= 5") end
      local session={callback=callback(proto,opts.buffer_callback),fix_imports=opts.fix_imports}
      if stream then return encode(obj,proto,session,nil,file) end
      return P.bytes(encode(obj,proto,session))
    end)
    G[stream and "load" or "loads"] = P.native(function(a,k)
      local key=stream and "file" or "data"
      local opts=H.bind(a,k,{key},{fix_imports=true,encoding=true,errors=true,buffers=true})
      local file=opts[key]
      if file == nil or #a > 1 then
        if #a > 1 then P.bad_call(a,nil,1,1) end
        P.missing_arguments(opts,{key},1)
      end
      opts.next_buffer=buffers(opts.buffers)
      if not stream then file = H.call(P.attr(P.import_module("io",0),"BytesIO"),file) end
      return decode(file,opts)
    end)
  end
  G._loads,G._load,G._dumps,G._dump = G.loads,G.load,G.dumps,G.dump
  G.dispatch_table=P.attr(reg,"dispatch_table")
  for _,writing in ipairs({true,false}) do
    local name=writing and "Pickler" or "Unpickler"
    local ns={__module__="pickle"}
    local cls=H.class(name,ns)
    G[name],G["_"..name]=cls,cls
    if not writing then
      G._Unpickler=P.class("_Unpickler",{cls},{__module__="pickle"})
      G._Unpickler.has_dict=true
    end
    local function enter(x)
      if not P.isinstance(x,cls) then P.fail("TypeError", P.must_be("argument","a "..name,x)) end
      if x.busy then P.fail("RuntimeError",name.." is already in use") end
      x.busy=true
      return setmetatable({}, {__close=function() x.busy=nil end})
    end
    ns.memo=R.need("python/pickle_memo")(P,H,writing)
    ns.__init__=P.native_method(function(a,k)
      local opts=H.bind(a,k,writing and {"self","file","protocol"} or {"self","file"},
        writing and {fix_imports=true,buffer_callback=true} or {fix_imports=true,encoding=true,errors=true,buffers=true})
      local x,file=a[1],opts.file
      local guard <close> = enter(x)
      if file==nil then P.fail("TypeError","invalid pickle stream") end
      if writing then
        if H.get(file,"write")==N then P.fail("TypeError","file must have a write attribute") end
      else
        local read,line=H.get(file,"read"),H.get(file,"readline")
        if read==N or line==N then P.fail("TypeError","file must have 'read' and 'readline' attributes") end
      end
      if writing then
        local p=H.optional(opts.protocol,N)
        if p==N then p=G.DEFAULT_PROTOCOL end
        p=P.index(p)
        if p<0 then p=G.HIGHEST_PROTOCOL end
        if p>5 then P.fail("ValueError","pickle protocol must be <= 5") end
        x.callback=callback(p,opts.buffer_callback)
        x.protocol=p
        x.bin,x.fast=p>0 and 1 or 0,0
      end
      x.stream,x.memo=file,{callback=x.callback,fix_imports=opts.fix_imports,next_buffer=buffers(opts.buffers)}
      x.memo.encoding,x.memo.errors=opts.encoding,opts.errors
      if not writing then x.memo.pure=P.isinstance(x,G._Unpickler) end
      return N
    end)
    if writing then
      ns.bin=integer_field(P,H,"bin")
      ns.fast=integer_field(P,H,"fast")
      ns.persistent_id=P.native_method(function(a,k)
        checkPositional(P, a, k, 2)
        return N
      end)
      ns.clear_memo=P.native_method(function(a,k)
        checkPositional(P, a, k, 1)
        local old=a[1].memo or {}
        a[1].memo={callback=a[1].callback,fix_imports=old.fix_imports}
        return N
      end)
      ns.dump=P.native_method(function(a,k)
        checkPositional(P, a, k, 2)
        local x=a[1]
        local guard <close> = enter(x)
        if not x.stream then raiseConstructed(P,H,G.PicklingError,"Pickler.__init__() was not called") end
        return encode(a[2],x.protocol,x.memo,x,x.stream)
      end)
    else
      ns.persistent_load=P.native_method(function(a,k)
        checkPositional(P, a, k, 2)
        raiseConstructed(P,H,G.UnpicklingError,"unsupported persistent id encountered")
      end)
      ns.find_class=P.native_method(function(a,k)
        if #a~=3 or #k>0 or type(a[2])~="string" or type(a[3])~="string" then
          if #a~=3 or #k>0 then P.bad_call(a,k,3,3) end
          P.fail("TypeError","module and name must be strings")
        end
        local state=a[1].memo or {}
        local protocol=state.protocol or 0
        return find(a[2],a[3],protocol<3 and H.enabled(state.fix_imports),protocol)
      end)
      ns.load=P.native_method(function(a,k)
        checkPositional(P, a, k, 1)
        local guard <close> = enter(a[1])
        if not a[1].stream then raiseConstructed(P,H,G.UnpicklingError,"Unpickler.__init__() was not called") end
        return decode(a[1].stream,a[1].memo,a[1])
      end)
    end
  end
end
return M
