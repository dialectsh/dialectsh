-- SPDX-License-Identifier: MIT
-- Python imports io for file opening, in-memory streams and buffering.
local streams = R.need("python/streams")
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}

local function bindStreamArgs(P,args,kw,names)
  local _,bindArgs = R.need("python/nativeargs")(P)
  bindArgs(args,kw,names,0)
  return args
end

local function newline(P,value,default)
  if value == nil then return default end
  if value == P.none then return nil end
  if type(value) ~= "string" then P.fail("TypeError", "illegal newline type: "..P.type_name(value)) end
  if value ~= "" and value ~= "\n" and value ~= "\r" and value ~= "\r\n" then
    P.fail("ValueError", "illegal newline value: "..P.repr(value))
  end
  return value
end

function M.open(P,args,kw,create)
  streams.install(P)
  local fd=P.payload(args[1])
  if not create and math.type(fd)=="integer" and P.tempfds and P.tempfds[fd] then
    return P.call(P.attr(P.import_module("os",0),"fdopen"),args,kw)
  end
  local a = bindStreamArgs(P,args,kw,{"file","mode","buffering","encoding","errors","newline"})
  if a[1]==nil then P.missing_arguments({},{"file"},1) end
  local name,mode = P.payload(a[1]),P.payload(a[2])
  local filename
  if type(name)~="string" then
    local path,_,obj=R.need("python/oshost").new(P,{}).path(a[1])
    name,filename=path,obj
  end
  if mode == nil then mode = "r" end
  if type(name) ~= "string" or type(mode) ~= "string" then
    P.fail("TypeError",
      type(name) ~= "string" and "expected str, bytes or os.PathLike object, not "..P.type_name(a[1]) or P.must_be("open() argument 'mode'","str",mode))
  end
  if name:find("\0",1,true) then P.fail("ValueError","embedded null character") end
  if a[3] ~= nil then
    a[3] = P.index(a[3])
    if a[3] < -2147483648 or a[3] > 2147483647 then
      P.fail("OverflowError", "Python int too large to convert to C int")
    end
  end
  local flags,base = {}
  for c in mode:gmatch(".") do
    if flags[c] or not c:match("[rwaxbt+]") then P.fail("ValueError","invalid mode: "..P.repr(mode)) end
    if c:match("[rwax]") then
      if base then P.fail("ValueError","must have exactly one of create/read/write/append mode") end
      base = c
    end
    flags[c] = true
  end
  if flags.b and flags.t then P.fail("ValueError","can't have text and binary mode at once") end
  if not base then P.fail("ValueError","Must have exactly one of create/read/write/append mode and at most one plus") end
  local plus = flags["+"]
  local s = {name=name,filename=filename,mode=mode,binary=flags.b,readable=base=="r" or plus,writable=base~="r" or plus}
  for i=4,6 do
    if a[i] ~= nil and a[i] ~= P.none then
      if type(a[i]) ~= "string" then
        P.fail("TypeError",
          P.must_be("open() argument '"..({[4]="encoding",[5]="errors",[6]="newline"})[i].."'","str or None",a[i]))
      end
      if a[i]:find("%z") then P.fail("ValueError","embedded null character") end
    end
  end
  if flags.b then
    for i=4,6 do
      if a[i] ~= nil and a[i] ~= P.none then
        P.fail("ValueError",
          "binary mode doesn't take "..({[4]="an encoding",[5]="an errors",[6]="a newline"})[i].." argument")
      end
    end
    s.mode = base.."b"..(plus and "+" or "")
  else
    if a[3] == 0 then P.fail("ValueError", "can't have unbuffered text I/O") end
    if a[4] ~= nil and a[4] ~= P.none then
      if a[4]:lower() == "ascii" then
        s.encoding = "ascii"
      elseif R.need("python/codec_names")[a[4]:lower():gsub("[^a-z0-9.]+","_")] == "latin_1" then
        s.encoding = a[4]
        s.latin1 = true
      elseif not a[4]:lower():match("^utf[-_]?8$") then
        local io=P.import_module("io",0)
        local state={binary=true,name=name,filename=filename,readable=s.readable,writable=s.writable,mode=base.."b"..(plus and "+" or "")}
        local buffer=P.stream(state,P.Binary)
        local wrapper=P.call(P.attr(io,"TextIOWrapper"),{buffer,a[4],a[5] or P.none,a[6] or P.none},{})
        R.need("python/disk").attach(P,state,base,plus,create)
        wrapper.stream.fd=state.fd
        wrapper.attrs.name,wrapper.attrs.mode=filename or state.name,mode
        buffer.attrs.name=wrapper.attrs.name
        return wrapper
      end
    end
    s.errors = "strict"
    if a[5] ~= nil and a[5] ~= P.none then s.errors = a[5] end
    s.newline = newline(P,a[6])
  end
  R.need("python/disk").attach(P,s,base,plus,create)
  if filename then s.name=filename end
  if flags.b and a[3]==0 then return P.stream(s,P.FileIO) end
  return P.stream(s,flags.b and P.Binary or P.Text)
end

local function memory(P,binary,args,kw)
  local a = bindStreamArgs(P,args,kw,binary and {"initial_bytes"} or {"initial_value","newline"})
  local s = {binary=binary,readable=true,writable=true,memory=true}
  s.newline = newline(P,a[2],"\n")
  if not binary and a[1] ~= nil and a[1] ~= P.none and type(P.payload(a[1])) ~= "string" then
    P.fail("TypeError","initial_value must be str or None, not "..P.typeof(a[1]).name)
  end
  local pos,seen = 0,{}
  s.storage = P.bytearray("")
  function s.close() P.require_resizable(s.storage) end
  local function length(raw)
    if binary then return #raw end
    return utf8.len(raw,1,-1,true)
  end
  -- Writes one after the other are collected, so that each costs only its own length: with parts, the text is these
  -- strings, up to the character at partsEnd, then the old text (storage.raw) from its byte rest on. size: the
  -- characters of the whole text.
  local size,parts,partsEnd,rest = 0,nil,nil,nil
  local function text()
    if parts then
      s.storage.raw = table.concat(parts)..s.storage.raw:sub(rest)
      parts = nil
    end
    return s.storage.raw
  end
  -- the byte n characters after the one at byte from
  local function byte(n,from)
    local raw = s.storage.raw
    if binary then return math.min(from+n,#raw+1) end
    return n == 0 and from or utf8.offset(raw,n+1,from) or #raw+1
  end
  s.value = text
  function s.set(raw)
    parts,s.storage.raw,size = nil,raw,length(raw)
  end
  function s.seek(n,where)
    if where == "end" then n = size+n end
    if n < 0 then n = 0 end
    pos = n
    s.buf,s.at = "",1
    return pos
  end
  function s.pull()
    if pos >= size then return "" end
    local raw = text()
    if pos > 0 then raw = raw:sub(byte(pos,1)) end
    pos = size
    return raw
  end
  -- (known: the last buffer, a byte in it and the position there; reading only goes on from it)
  local known = {}
  function s.tell()
    if s.buf == "" then return pos end
    if known.buf ~= s.buf or known.stop ~= pos or known.at > s.at then
      known.buf,known.stop,known.at,known.pos = s.buf,pos,1,pos-length(s.buf)
    end
    known.pos = known.pos+(binary and s.at-known.at or utf8.len(s.buf,known.at,s.at-1,true))
    known.at = s.at
    return known.pos
  end
  function s.push(raw)
    P.require_resizable(s.storage)
    if raw == "" then return end
    if not binary and (not s.newline or s.newline == "") then
      local rest,count = raw:gsub("\r\n","")
      if count > 0 then seen["\r\n"] = true end
      for c in rest:gmatch("[\r\n]") do seen[c] = true end
      local lines = {}
      for _,nl in ipairs({"\r","\n","\r\n"}) do
        if seen[nl] then lines[#lines+1] = nl end
      end
      s.newlines = #lines > 1 and P.tuple(lines) or lines[1] or P.none
      if not s.newline then raw = raw:gsub("\r\n","\n"):gsub("\r","\n") end
    end
    pos = s.tell()
    local gap = math.max(0,pos-size)
    if gap > 67108864 then P.fail("MemoryError") end
    if not parts or partsEnd ~= pos then
      local old = text()
      rest = pos >= size and #old+1 or byte(pos,1)
      parts = {rest > #old and old or old:sub(1,rest-1),string.rep("\0",gap)}
    end
    local n = length(raw)
    parts[#parts+1] = raw
    rest,partsEnd = byte(n,rest),pos+n
    size = math.max(size,partsEnd)
    s.seek(partsEnd)
  end
  function s.truncate(n)
    P.require_resizable(s.storage)
    pos = s.tell()
    if n < size then
      s.storage.raw = text():sub(1,byte(n,1)-1)
      size = n
    end
    s.seek(pos)
    return n
  end
  local obj = P.stream(s,binary and P.BytesIO or P.StringIO)
  if not binary then s.newlines = P.none end
  if a[1] ~= nil and a[1] ~= P.none then
    P.call(P.attr(obj,"write"),{a[1]}, {})
    s.seek(0)
  end
  return obj
end

local function stringMethods(P)
  local ns,N = P.StringIO.namespace,P.none
  ns.__new__ = P.native(function(a)
    if P.kind(a[1]) ~= "class" or not P.issubclass(a[1],P.StringIO) then
      P.fail("TypeError", P.bad_allocation("_io.StringIO",a[1]))
    end
    return P.stream({uninitialized=true,memory=true},a[1])
  end)
  local function init(a,k)
    local obj = table.remove(a,1)
    if not P.isinstance(obj,P.StringIO) then
      P.fail("TypeError", P.wrong_receiver("__init__","_io.StringIO",obj))
    end
    local buf = memory(P,false,a,k)
    obj.stream = buf.stream
    obj.stream.obj = obj
    return N
  end
  ns.__init__ = P.native_method(init)
  ns.__getstate__ = P.native_method(function(a,k)
    if #a~=1 or #k~=0 or not P.isinstance(a[1],P.StringIO) then
      P.bad_method_call("__getstate__","_io.StringIO",a,k,1,1)
    end
    local obj=a[1]
    local text=P.call(P.attr(obj,"getvalue"),{},{})
    local attrs=obj.attributes
    if attrs then attrs=P.call(P.builtins.dict,{attrs},{}) end
    return P.tuple({text,obj.stream.newline or N,obj.stream.tell(),attrs or N})
  end)
  ns.__setstate__ = P.native_method(function(a,k)
    if #a ~= 2 or #k ~= 0 then P.bad_call(a, k, 2, 2) end
    local obj,state = a[1],a[2]
    if P.kind(state) ~= "tuple" or #state.data < 4 then
      P.fail("TypeError", "_io.StringIO.__setstate__ argument should be 4-tuple, got "..P.type_name(state))
    end
    local text,nl,pos,attrs = table.unpack(state.data)
    text = P.payload(text)
    if type(text) ~= "string" or (attrs ~= N and P.kind(P.payload(attrs)) ~= "dict") then
      P.fail("TypeError",
        type(text) ~= "string" and "first item of state must be a string, not "..P.type_name(text) or "fourth item of state should be a dict, got a "..P.type_name(attrs))
    end
    pos = P.index(pos)
    if pos < 0 then P.fail("ValueError", "position value cannot be negative") end
    init({obj,text,nl},{})
    obj.stream.set(text)
    obj.stream.seek(pos)
    if attrs ~= N then P.call(P.attr(P.attr(obj,"__dict__"),"update"),{attrs},{}) end
    return N
  end)
  ns.flush = P.native_method(function(a,k)
    if #a ~= 1 or #k ~= 0 or not P.isinstance(a[1],P.StringIO) then
      P.bad_method_call("flush","_io.StringIO",a,k,1,1)
    end
    return N
  end)
  for _,name in ipairs({"closed","line_buffering","newlines"}) do
    ns[name] = P.call(P.builtins.property,{P.native(function(a)
      local s = a[1].stream
      if s.uninitialized then P.fail("ValueError","I/O operation on uninitialized object") end
      if name == "closed" then return s.closed == true end
      if s.closed then P.fail("ValueError","I/O operation on closed file.") end
      if name == "newlines" then return s.newlines end
      return false
    end)},{})
  end
end

local function extras(P)
  local H = R.need("python/stdlib")(P)
  local N,nativeMethod = P.none,P.native_method
  local function state(obj)
    local s = obj.stream
    if s.closed then P.fail("ValueError","I/O operation on closed file.") end
    return s
  end
  for _,cls in ipairs({P.StringIO,P.BytesIO,P.Text,P.Binary}) do
    local ns = cls.namespace
    ns.readable = nativeMethod(function(a) return not not state(a[1]).readable end)
    ns.writable = nativeMethod(function(a) return not not state(a[1]).writable end)
    ns.seekable = nativeMethod(function(a) return state(a[1]).seek ~= nil end)
    ns.isatty = nativeMethod(function(a)
      state(a[1])
      return false
    end)
    if cls == P.BytesIO or cls == P.StringIO then
      ns.fileno = nativeMethod(function() raiseConstructed(P,H,P.UnsupportedOperation,"fileno") end)
    end
  end
  local ns = P.BytesIO.namespace
  local function bytesStream(a,k,max)
    if #k>0 or #a<1 or #a>max or not P.isinstance(a[1],P.BytesIO) then
      P.bad_method_call("read","_io.BytesIO",a,k,1,max)
    end
    local s=a[1].stream
    if s.closed then P.fail("ValueError","I/O operation on closed file.") end
    return s
  end
  ns.flush = nativeMethod(function(a,k)
    bytesStream(a,k,1)
    return N
  end)
  ns.readlines = nativeMethod(function(a,k)
    local s=bytesStream(a,k,2)
    local size=a[2]
    local limit=0
    if size~=nil and size~=N then
      local x=P.payload(size)
      if type(x)=="boolean" then x=P.integer(x) end
      if not P.ints.isint(x) then
        local cls=P.typeof(size)
        P.fail("TypeError","integer argument expected, got '"..(cls.native_name or cls.name).."'")
      end
      if type(x)=="table" then P.fail("OverflowError","Python int too large to convert to C ssize_t") end
      limit=x
    end
    local raw,pos=s.value(),s.tell()
    local lines,start={},pos
    while pos<#raw do
      local stop=raw:find("\n",pos+1,true) or #raw
      lines[#lines+1]=P.bytes(raw:sub(pos+1,stop))
      pos=stop
      if limit>0 and pos-start>=limit then break end
    end
    s.seek(pos)
    return P.list(lines)
  end)
  ns.getbuffer = nativeMethod(function(a)
    local s = state(a[1])
    s.seek(s.tell())
    s.value()
    return H.call(P.builtins.memoryview,s.storage)
  end)
  ns.read1 = nativeMethod(function(a) return H.method(a[1],"read",a[2] or -1) end)
  ns.readinto = nativeMethod(function(a)
    local target = P.payload(a[2])
    if P.kind(target) ~= "bytearray" and not P.is_memoryview(target) then
      P.fail("TypeError", "readinto() argument must be read-write bytes-like object, not "..P.type_name(target))
    end
    local raw = P.buffer(H.method(a[1],"read",H.call(P.builtins.len,target)))
    for i=1,#raw do P.set(target,i-1,raw:byte(i)) end
    return #raw
  end)
  ns.readinto1 = ns.readinto
  P.Binary.namespace.read1=ns.read1
  P.Binary.namespace.readinto=ns.readinto
  P.Binary.namespace.readinto1=ns.readinto1
  P.Text.constructor = P.native(function(a,k)
    bindStreamArgs(P,a,k,{"buffer","encoding","errors","newline","line_buffering","write_through"})
    local buffer,encoding,errors = a[1],a[2],a[3]
    if not encoding or encoding == N then encoding = "UTF-8" end
    if not errors or errors == N then errors = "strict" end
    if type(encoding) ~= "string" then
      P.fail("TypeError", P.must_be("TextIOWrapper() argument 'encoding'","str or None",encoding))
    end
    local codecs=P.import_module("codecs",0)
    local decoder=H.call(H.method(codecs,"getincrementaldecoder",encoding),errors)
    local encoder=H.call(H.method(codecs,"getincrementalencoder",encoding),errors)
    if type(buffer) ~= "table" or not buffer.stream or not buffer.stream.binary then
      P.fail("AttributeError", "'"..P.type_name(buffer).."' object has no attribute 'readable'")
    end
    local base = state(buffer)
    local s = {readable=base.readable,writable=base.writable,errors=errors,newline=newline(P,a[4])}
    s.decoded=true
    s.whole=base.queue~=nil or base.whole
    s.fd=base.fd
    function s.pull()
      while true do
        local chunk=H.method(buffer,"read",8192)
        local eof=not P.truth(chunk)
        local text=H.method(decoder,"decode",chunk,eof)
        if eof or text~="" then return text end
      end
    end
    function s.encode(text) return P.buffer(H.method(encoder,"encode",text)) end
    function s.buffer_position() return H.method(buffer,"tell") end
    function s.push(raw)
      H.method(buffer,"write",P.bytes(raw))
      s.buf,s.at = "",1
    end
    function s.tell()
      local pos=H.method(buffer,"tell")
      local pending=P.get(H.method(decoder,"getstate"),0)
      local unread=s.buf:sub(s.at)
      local n=#P.codec.encode(unread,encoding,errors)-#P.codec.encode("",encoding,errors)
      return pos-#P.buffer(pending)-n
    end
    function s.seek(pos,where)
      s.buf,s.at = "",1
      local offset=H.method(buffer,"seek",pos,where=="end" and 2 or 0)
      if offset==0 then
        H.method(decoder,"reset")
        H.method(encoder,"reset")
      else
        local flag=P.get(H.method(decoder,"getstate"),1)
        H.method(decoder,"setstate",P.tuple({P.bytes(""),flag==2 and 0 or flag}))
        H.method(encoder,"setstate",0)
      end
      return offset
    end
    function s.truncate(n) return H.method(buffer,"truncate",n) end
    function s.close() H.method(buffer,"close") end
    local obj = P.stream(s,P.Text)
    obj.attrs.buffer,obj.attrs.encoding = buffer,encoding
    obj.attrs.line_buffering,obj.attrs.write_through = a[5] or false,a[6] or false
    obj.attrs.newlines = N
    return obj
  end)
  P.Text.namespace.__init__=nativeMethod(function(a,k)
    local self=table.remove(a,1)
    local obj=P.call(P.Text.constructor,a,k)
    self.stream=obj.stream
    self.stream.obj=self
    for key,v in pairs(obj.attrs) do self.attrs[key]=v end
    return N
  end)
  P.Text.namespace.detach = nativeMethod(function(a)
    local s = state(a[1])
    if not a[1].attrs.buffer then raiseConstructed(P,H,P.UnsupportedOperation,"detach") end
    s.closed = true
    return a[1].attrs.buffer
  end)
end

function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  streams.install(P)
  extras(P)
  G.DEFAULT_BUFFER_SIZE=8192
  R.need("python/buffered_io")(P,G,H)
  G.SEEK_SET,G.SEEK_CUR,G.SEEK_END = 0,1,2
  G.open,G.TextIOWrapper = P.builtins.open,P.Text
  G.FileIO=P.FileIO
  G.FileIO.constructor=P.native(function(a,k)
    bindStreamArgs(P,a,k,{"name","mode","closefd","opener"})
    local mode=a[2] or "r"
    if type(mode)~="string" then P.fail("TypeError", P.must_be("FileIO() argument 'mode'","str",mode)) end
    if a[3]~=nil and not P.truth(a[3]) then
      P.fail("ValueError", "Cannot use closefd=False with file name")
    end
    if a[4]~=nil and a[4]~=P.none then P.fail("NotImplementedError", "opener is not supported") end
    if not mode:find("b") then mode=mode.."b" end
    local obj=M.open(P,{a[1],mode,0},{})
    obj.cls=G.FileIO
    return obj
  end)
  G.StringIO,G.BytesIO = P.StringIO,P.BytesIO
  G.IOBase,G.TextIOBase=P.IOBase,P.TextIOBase
  G.RawIOBase,G.BufferedIOBase=P.RawIOBase,P.BufferedIOBase
  P.IOBase.namespace.close=P.native_method(function(a)
    a[1].io_closed=true
    return P.none
  end)
  P.IOBase.namespace.closed=P.call(P.builtins.property,{P.native(function(a)
    local obj=a[1]
    return obj.io_closed or obj.stream and obj.stream.closed or false
  end)},{})
  G.BufferedWriter=P.BufferedWriter
  G.BufferedWriter.constructor=P.native(function(a,k)
    bindStreamArgs(P,a,k,{"raw","buffer_size"})
    local raw=a[1]
    if type(raw)~="table" or not raw.stream or not raw.stream.binary then
      P.fail("AttributeError", "'"..P.type_name(raw).."' object has no attribute 'writable'")
    end
    if a[2]~=nil and P.integer(a[2])<=0 then P.fail("ValueError", "buffer size must be strictly positive") end
    if not raw.stream.writable then raiseConstructed(P, H, P.UnsupportedOperation) end
    local s={binary=true,writable=true,whole=raw.stream.queue~=nil or raw.stream.whole}
    function s.push(bytes) H.method(raw,"write",P.bytes(bytes)) end
    function s.tell() return H.method(raw,"tell") end
    function s.truncate(n) return H.method(raw,"truncate",n) end
    function s.close() H.method(raw,"close") end
    local obj=P.stream(s,G.BufferedWriter)
    obj.attrs.raw=raw
    return obj
  end)
  G.UnsupportedOperation = P.UnsupportedOperation
  stringMethods(P)
  P.StringIO.constructor = P.native(function(a,kw) return memory(P,false,a,kw) end)
  P.BytesIO.constructor = P.native(function(a,kw) return memory(P,true,a,kw) end)
  P.BytesIO.namespace.__init__=P.native_method(function(a,k)
    local obj=table.remove(a,1)
    local buf=memory(P,true,a,k)
    obj.stream=buf.stream
    obj.stream.obj=obj
    obj.attrs.closed=false
    return P.none
  end)
  P.BytesIO.namespace.__exit__=P.native_method(function(a)
    return P.call(P.attr(a[1],"close"),{},{})
  end)
end

return M
