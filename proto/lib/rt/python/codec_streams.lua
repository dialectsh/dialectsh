-- SPDX-License-Identifier: MIT
return function(P,G)
  local H=R.need("python/stdlib")(P)
  local N,method=P.none,P.native_method
  local function abstract() P.fail("NotImplementedError") end
  G.Codec=H.class("Codec",{encode=method(abstract),decode=method(abstract)})
  local function common()
    return {
      __enter__=method(function(a) return a[1] end),
      __exit__=method(function(a) return H.method(a[1].attrs.stream,"close") end),
      __getattr__=method(function(a) return P.attr(a[1].attrs.stream,a[2]) end),
    }
  end
  local function readable(ns)
    ns.__iter__=method(function(a) return a[1] end)
    ns.__next__=method(function(a)
      local line=H.method(a[1],"readline")
      if not P.truth(line) then P.fail("StopIteration") end
      return line
    end)
    ns.readlines=method(function(a,k)
      local keep=H.optional(a[3],H.optional(H.options(k).keepends,true))
      return H.method(H.method(a[1],"read"),"splitlines",keep)
    end)
  end
  local function writable(ns)
    ns.writelines=method(function(a)
      for line in P.iter(a[2]) do H.method(a[1],"write",line) end
      return N
    end)
  end
  local reader,writer=common(),common()
  readable(reader)
  writable(writer)
  local function initialize(a,k)
    local self=a[1]
    local o=H.options(k)
    self.attrs.stream=a[2] or o.stream
    self.attrs.errors=a[3] or o.errors or "strict"
    return H.method(self,"reset")
  end
  reader.__init__,writer.__init__=method(initialize),method(initialize)
  reader.reset=method(function(a)
    local self=a[1]
    self.attrs.bytebuffer=P.bytes("")
    self.attrs.charbuffer=""
    if self.converter then H.method(self.converter,"reset") end
    return N
  end)
  writer.reset=method(function(a)
    if a[1].converter then H.method(a[1].converter,"reset") end
    return N
  end)
  writer.write=method(function(a)
    local t=a[1].attrs
    local pair=H.method(a[1],"encode",a[2],t.errors)
    H.method(t.stream,"write",P.get(pair,0))
    return N
  end)
  local function take(t,n)
    local pos=n<0 and #t.charbuffer+1 or utf8.offset(t.charbuffer,n+1) or #t.charbuffer+1
    local text=t.charbuffer:sub(1,pos-1)
    t.charbuffer=t.charbuffer:sub(pos)
    return text
  end
  local function fill(self,size)
    local t=self.attrs
    local chunk=H.method(t.stream,"read",size)
    local data=P.buffer(t.bytebuffer)..P.buffer(chunk)
    if #data==0 then return false end
    local pair
    if not P.truth(chunk) and self.converter and R.need("python/cjk_names")[self.converter.codec] then
      pair=H.method(self.converter,"_buffer_decode",P.bytes(data),t.errors,true)
    else
      pair=H.method(self,"decode",P.bytes(data),t.errors)
    end
    t.bytebuffer=P.bytes(data:sub(P.get(pair,1)+1))
    t.charbuffer=t.charbuffer..P.get(pair,0)
    return P.truth(chunk)
  end
  reader.read=method(function(a,k)
    local o=H.options(k)
    local size=a[2] or o.size or -1
    local n=a[3] or o.chars or -1
    if n<0 then n=size end
    local t=a[1].attrs
    while n<0 or utf8.len(t.charbuffer,1,-1,true)<n do
      if not fill(a[1],size) then break end
    end
    return take(t,n)
  end)
  reader.readline=method(function(a,k)
    local t,o=a[1].attrs,H.options(k)
    local size=a[2] or o.size or N
    local keep=H.optional(a[3],H.optional(o.keepends,true))
    while true do
      local at=t.charbuffer:find("[\r\n]")
      if at then
        if at==#t.charbuffer and t.charbuffer:sub(at)=="\r" then fill(a[1],1) end
        local last=at+(t.charbuffer:sub(at,at+1)=="\r\n" and 1 or 0)
        local text=t.charbuffer:sub(1,P.truth(keep) and last or at-1)
        t.charbuffer=t.charbuffer:sub(last+1)
        return text
      end
      if not fill(a[1],size==N and 72 or size) then return take(t,-1) end
      if size~=N and not t.charbuffer:find("[\r\n]") then return take(t,-1) end
    end
  end)
  for _,ns in ipairs({reader,writer}) do
    ns.seek=method(function(a)
      H.method(a[1].attrs.stream,"seek",a[2],a[3] or 0)
      if ns==reader or a[2]==0 and (a[3] or 0)==0 then H.method(a[1],"reset") end
      return N
    end)
  end
  reader.charbuffertype=P.builtins.str
  G.StreamReader=P.class("StreamReader",{G.Codec},reader)
  G.StreamWriter=P.class("StreamWriter",{G.Codec},writer)
  for _,recoder in ipairs({false,true}) do
    local ns=common()
    readable(ns)
    writable(ns)
    ns.__init__=method(function(a,k)
      local t=a[1].attrs
      local o=H.options(k)
      local i=recoder and 5 or 3
      t.stream=a[2] or o.stream
      t.errors=a[i+2] or o.errors or "strict"
      t.reader=H.call(a[i] or o.Reader,t.stream,t.errors)
      t.writer=H.call(a[i+1] or o.Writer,t.stream,t.errors)
      if recoder then t.encode,t.decode=a[3] or o.encode,a[4] or o.decode end
      return N
    end)
    for _,key in ipairs({"read","readline"}) do
      ns[key]=method(function(a,k)
        local t=table.remove(a,1).attrs
        local text=P.call(P.attr(t.reader,key),a,k)
        if recoder then return P.get(H.call(t.encode,text,t.errors),0) end
        return text
      end)
    end
    ns.write=method(function(a)
      local t=a[1].attrs
      local text=recoder and P.get(H.call(t.decode,a[2],t.errors),0) or a[2]
      return H.method(t.writer,"write",text)
    end)
    ns.reset=method(function(a)
      H.method(a[1].attrs.reader,"reset")
      return H.method(a[1].attrs.writer,"reset")
    end)
    ns.seek=method(function(a)
      local t=a[1].attrs
      H.method(t.stream,"seek",a[2],a[3] or 0)
      H.method(t.reader,"reset")
      if a[2]==0 and (a[3] or 0)==0 then H.method(t.writer,"reset") end
      return N
    end)
    local name=recoder and "StreamRecoder" or "StreamReaderWriter"
    G[name]=H.class(name,ns)
  end
  G.open=P.native(function(a,k)
    local o=H.bind(a,k,{"filename","mode","encoding","errors","buffering"})
    local mode,enc=o.mode or "r",o.encoding
    if type(mode)~="string" then P.fail("TypeError", P.must_be("open() argument 'mode'","str",mode)) end
    if not enc or enc==N then return H.call(P.builtins.open,o.filename,mode,o.buffering or -1) end
    local info=H.call(G.lookup,enc)
    if not mode:find("b") then mode=mode.."b" end
    local stream=H.call(P.builtins.open,o.filename,mode,o.buffering or -1)
    local ok,obj=pcall(H.call,G.StreamReaderWriter,stream,P.get(info,2),P.get(info,3),o.errors or "strict")
    if not ok then
      H.method(stream,"close")
      error(obj,0)
    end
    obj.attrs.encoding=enc
    return obj
  end)
  G.EncodedFile=P.native(function(a,k)
    local o=H.bind(a,k,{"file","data_encoding","file_encoding","errors"})
    local data=o.data_encoding
    local file=o.file_encoding and o.file_encoding~=N and o.file_encoding or data
    local front,back=H.call(G.lookup,data),H.call(G.lookup,file)
    local obj=H.call(G.StreamRecoder,o.file,P.get(front,0),P.get(front,1),P.get(back,2),P.get(back,3),o.errors or "strict")
    obj.attrs.data_encoding,obj.attrs.file_encoding=data,file
    return obj
  end)
  return function(encoder,decoder,module)
    local function init(cls)
      return method(function(a,k)
        initialize(a,k)
        a[1].converter=H.call(cls,a[1].attrs.errors)
        return N
      end)
    end
    local r=P.class("StreamReader",{G.StreamReader},{
      __module__=module,
      __init__=init(decoder),
      decode=method(function(a)
        return H.method(a[1].converter,"_buffer_decode",a[2],a[3] or "strict",false)
      end)
    })
    local w=P.class("StreamWriter",{G.StreamWriter},{
      __module__=module,
      __init__=init(encoder),
      encode=method(function(a)
        a[1].converter.attrs.errors=a[3] or "strict"
        return P.tuple({H.method(a[1].converter,"encode",a[2]),P.length(a[2])})
      end)
    })
    return r,w
  end
end
