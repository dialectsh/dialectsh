-- SPDX-License-Identifier: MIT
-- The public stream remains stable while its backing file changes.
return function(P,G,H,io,define,file)
  local N,m=P.none,P.native_method
  local ns={__module__="tempfile"}
  local cls=P.class("SpooledTemporaryFile",{P.IOBase},ns)
  cls.generic=true
  local function stream(obj) return obj.attrs._file end
  local guard={__gc=function(obj)
    local current=stream(obj)
    if current and not current.stream.closed then
      P.queue_gc_warning("ResourceWarning","Unclosed file <tempfile.SpooledTemporaryFile>")
    end
  end}
  local function roll(obj)
    local current=stream(obj)
    if P.truth(P.attr(current,"closed")) then P.fail("ValueError","I/O operation on closed file") end
    if obj.attrs._rolled then return N end
    local pos=H.method(current,"tell")
    local data=obj.buffer.stream.value()
    local replacement=file(obj.options,false)
    local function transfer()
      local target=replacement.stream
      if replacement.attrs.buffer then target=replacement.attrs.buffer.stream end
      target.push(data)
      H.method(replacement,"seek",pos)
    end
    local ok,err=pcall(transfer)
    if not ok then
      H.method(replacement,"close")
      error(err,0)
    end
    obj.attrs._file,obj.attrs._rolled=replacement,true
    obj.buffer,obj.options=nil,nil
    return N
  end
  define("SpooledTemporaryFile",0,9,function(a)
    local limit=P.index(H.optional(a[1],0))
    local mode=H.optional(a[2],"w+b")
    if type(mode)~="string" then
      P.fail("TypeError", "argument of type '"..P.type_name(mode).."' is not iterable")
    end
    local binary=mode:find("b")
    local buffer=H.method(io,"BytesIO")
    local content=buffer
    if not binary then
      content=H.method(io,"TextIOWrapper",buffer,H.optional(a[4],N),H.optional(a[9],N),H.optional(a[5],N))
    end
    local obj=P.instance(cls)
    obj.buffer,obj.limit,obj.mode=buffer,limit,mode
    obj.options={mode,a[3],a[4],a[5],a[6],a[7],a[8],[9]=a[9]}
    obj.attrs._file,obj.attrs._rolled=content,false
    return setmetatable(obj,guard)
  end,{max_size=1,mode=2,buffering=3,encoding=4,newline=5,suffix=6,prefix=7,dir=8,errors=9})
  cls.constructor=G.SpooledTemporaryFile
  G.SpooledTemporaryFile=cls
  for _,key in ipairs({"closed","name","mode","newlines","encoding","errors"}) do
    ns[key]=H.call(P.builtins.property,P.native(function(a)
      if not a[1].attrs._rolled then
        if key=="mode" then return a[1].mode end
        if key=="name" then return N end
      end
      return P.attr(stream(a[1]),key)
    end))
  end
  local function unary(fn)
    return m(function(a,k)
      if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
      return fn(a[1])
    end)
  end
  ns.rollover=unary(roll)
  ns.fileno=unary(function(obj)
    roll(obj)
    return H.method(stream(obj),"fileno")
  end)
  ns.__enter__=unary(function(obj)
    H.method(stream(obj),"__enter__")
    return obj
  end)
  ns.__iter__=unary(function(obj) return obj end)
  ns.__del__=unary(function(obj)
    if not P.truth(P.attr(stream(obj),"closed")) then
      H.method(P.import_module("warnings",0),"warn","Unclosed file "..P.repr(obj),P.builtins.ResourceWarning)
      H.method(stream(obj),"close")
    end
    return N
  end)
  ns.truncate=m(function(a,k)
    local o=H.bind(a,k,{"self","size"})
    if o.size~=nil and o.size~=N then
      local size=P.index(o.size)
      if size>o.self.limit then roll(o.self) end
      return H.method(stream(o.self),"truncate",size)
    end
    return H.method(stream(o.self),"truncate")
  end)
  ns.write=m(function(a,k)
    local obj=a[1]
    local n=P.call(P.attr(stream(obj),"write"),{table.unpack(a,2)},k)
    if not obj.attrs._rolled and obj.limit~=0 and H.method(stream(obj),"tell")>obj.limit then roll(obj) end
    return n
  end)
  ns.writelines=m(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    for line in P.iter(a[2]) do H.method(a[1],"write",line) end
    return N
  end)
  for key in ("close __exit__ __next__ flush read read1 readinto readinto1 readline readlines readable writable seekable seek tell isatty detach"):gmatch("%S+") do
    ns[key]=m(function(a,k)
      return P.call(P.attr(stream(a[1]),key),{table.unpack(a,2)},k)
    end)
  end
end
