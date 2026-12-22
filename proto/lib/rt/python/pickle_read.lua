-- SPDX-License-Identifier: MIT
-- Decode pickle streams for the pickle module.
local op = R.need("python/pickle_opcodes")
local tuple_arity = {[op.TUPLE1]=1, [op.TUPLE2]=2, [op.TUPLE3]=3}
local extension_width = {[op.EXT1]=1, [op.EXT2]=2, [op.EXT4]=4}

local function reader(P,H,reg,fail)
  local N,B = P.none,P.builtins
  local function find(module,name,compat,protocol)
    if type(module)~="string" or type(name)~="string" then fail("STACK_GLOBAL requires str") end
    if compat then
      module,name=R.need("python/mod/_compat_pickle").translate(P,module,name,false)
      if module == "exceptions" then module="builtins" end
    end
    if module == "_codecs" and name == "encode" then
      return P.native(function(a) return H.method(a[1],"encode",a[2]) end)
    end
    local x = P.import_module(module,0)
    if protocol<4 then return P.attr(x,name) end
    for part in (name.."."):gmatch("([^.]*)%.") do x=P.attr(x,part) end
    return x
  end
  local function build(x,state)
    local absent={}
    local setter = H.call(B.getattr,x,"__setstate__",absent)
    if setter ~= absent then return H.call(setter,state) end
    local slots
    if P.kind(state) == "tuple" and state.n == 2 then state,slots = table.unpack(state.data) end
    if state~=N and P.kind(P.payload(state))~="dict" then fail("invalid instance state") end
    if slots~=nil and slots~=N and P.kind(P.payload(slots))~="dict" then fail("invalid slot state") end
    if state ~= N then
      local attrs=P.payload(P.attr(x,"__dict__"))
      local data=P.payload(state)
      for key in P.iter(data) do P.set(attrs,key,P.stored(data,key)) end
    end
    if slots and slots ~= N then
      for key in P.iter(slots) do P.setattr(x,key,P.get(slots,key)) end
    end
  end
  local function unicode(s)
    local raw = s:gsub("[\128-\255]",function(c) return utf8.char(c:byte()) end)
    raw = raw:gsub("\\U(%x%x%x%x%x%x%x%x)",function(h) return utf8.char(tonumber(h,16)) end)
    return (raw:gsub("\\u(%x%x%x%x)",function(h) return utf8.char(tonumber(h,16)) end))
  end
  local function quoted(s, legacy)
    local quote=s:sub(1,1)
    if #s<2 or quote~="'" and quote~='"' or s:sub(-1)~=quote then fail("unquoted STRING") end
    local escapes={n="\n",r="\r",t="\t",a="\a",b="\b",f="\f",v="\v",["\\"]="\\",["'"]="'",['"']='"'}
    local out,i={},2
    while i<#s do
      local c=s:sub(i,i)
      if c=="\\" then
        i=i+1
        if i==#s then P.fail("ValueError","Trailing \\ in string") end
        c=s:sub(i,i)
        if c=="x" then
          local digits=s:match("^x(%x%x)",i)
          if not digits then P.fail("ValueError","invalid hex escape") end
          c=string.char(tonumber(digits,16))
          i=i+2
        elseif c:match("[0-7]") then
          local digits=s:match("^[0-7][0-7]?[0-7]?",i)
          c=string.char(tonumber(digits,8)%256)
          i=i+#digits-1
        else c=escapes[c] or "\\"..c end
      end
      out[#out+1]=c
      i=i+1
    end
    return legacy(table.concat(out))
  end

  local function input(file)
    local frame,pos="",1
    local function read(n,opcode)
      if n < 0 then fail("negative size") end
      if pos<=#frame then
        if n>#frame-pos+1 then fail("pickle data was truncated") end
        pos=pos+n
        return frame:sub(pos-n,pos-1)
      end
      local s = P.buffer(H.method(file,"read",n))
      if #s ~= n then
        if opcode then P.fail("EOFError","Ran out of input") end
        fail("pickle data was truncated")
      end
      return s
    end
    local function line()
      if pos<=#frame then
        local stop=frame:find("\n",pos,true)
        if not stop then fail("pickle data was truncated") end
        return read(stop-pos+1):sub(1,-2)
      end
      local s = P.buffer(H.method(file,"readline"))
      if s:sub(-1) ~= "\n" then fail("pickle data was truncated") end
      return s:sub(1,-2)
    end
    local function uint(n,name)
      local value=string.unpack("<I"..n,read(n))
      if value<0 then
        local prefix=name=="FRAME" and "FRAME length exceeds system's maximum" or name.." exceeds system's maximum size"
        P.fail("OverflowError",prefix.." of "..math.maxinteger.." bytes")
      end
      return value
    end
    local function install_frame()
      local size=uint(8,"FRAME")
      if pos<=#frame then fail("unexpected FRAME") end
      frame,pos=read(size),1
    end
    return read, line, uint, install_frame
  end

  local function decode(file,state,owner)
    state=state or {}
    state.protocol=0
    local function resolve(module,name)
      if type(module)~="string" or type(name)~="string" then fail("STACK_GLOBAL requires str") end
      if owner then return H.method(owner,"find_class",module,name) end
      return find(module,name,state.protocol<3 and H.enabled(state.fix_imports),state.protocol)
    end
    local function legacy(raw)
      local bytes=P.bytes(raw)
      if state.encoding=="bytes" then return bytes end
      return H.method(bytes,"decode",state.encoding or "ascii",state.errors or "strict")
    end
    local stack,marks,memo,count={},{},state.memo or {},state.count or 0
    local read, line, uint, install_frame = input(file)
    local function push(x) stack[#stack+1] = x end
    local function underflow(message)
      if state.pure then P.fail("IndexError","list index out of range") end
      fail(message)
    end
    local function top()
      if #stack <= (marks[#marks] or 0) then underflow("unpickling stack underflow") end
      return stack[#stack]
    end
    local function pop()
      top()
      return table.remove(stack)
    end
    local function take(n)
      local base = n and #stack-n or table.remove(marks)
      if not base or base < (marks[#marks] or 0) then underflow("could not find MARK") end
      local items = {}
      for i = base+1,#stack do
        items[#items+1] = stack[i]
        stack[i] = nil
      end
      return items
    end
    local function update(x,items)
      if #items%2 ~= 0 then underflow("odd number of items") end
      for i = 1,#items,2 do P.set(x,items[i],items[i+1]) end
    end
    local function load_extension(code)
      if code==0 or code>2147483647 then fail("invalid extension code") end
      local cache=P.attr(reg,"_extension_cache")
      local obj=P.lookup(cache,code)
      if obj==nil then
        local key=P.lookup(P.attr(reg,"_inverted_registry"),code)
        if not key then P.fail("ValueError","unregistered extension code "..code) end
        obj=resolve(table.unpack(key.data))
        P.set(cache,code,obj)
      end
      push(obj)
    end

    local function reconstruct(c)
      local kw = c == op.NEWOBJ_EX and pop()
      local args,f = pop(),pop()
      if P.kind(args) ~= "tuple" then P.fail("TypeError","expected tuple") end
      if c~=op.REDUCE and P.kind(f)~="class" then fail("expected a class") end
      if c==op.NEWOBJ_EX and P.kind(kw)~="dict" then fail("expected keyword dictionary") end
      if c == op.REDUCE then push(P.call(f,args.data,{}))
      elseif kw then push(H.method(reg,"__newobj_ex__",f,args,kw))
      else push(H.method(reg,"__newobj__",f,table.unpack(args.data))) end
    end

    while true do
      local c = read(1,true)
      if c == op.STOP then
        local result=pop()
        state.memo,state.count=memo,count
        return result
      elseif c == op.PROTO then
        local p = uint(1)
        state.protocol=p
        if p > 5 then P.fail("ValueError","unsupported pickle protocol: "..p) end
      elseif c == op.FRAME then
        install_frame()
      elseif c == op.MARK then marks[#marks+1] = #stack
      elseif c == op.POP then
        if marks[#marks] == #stack then table.remove(marks) else pop() end
      elseif c == op.POP_MARK then take()
      elseif c == op.DUP then push(top())
      elseif c == op.PERSID or c == op.BINPERSID then
        local id
        if c == op.PERSID then
          id=line()
          if id:find("[^%z\1-\127]") then fail("persistent IDs in protocol 0 must be ASCII strings") end
        else id=pop() end
        local hook=owner and H.get(owner,"persistent_load") or N
        if hook==N then fail("unsupported persistent id encountered") end
        push(H.call(hook,id))
      elseif c == op.NONE then push(N)
      elseif c == op.NEWTRUE then push(true)
      elseif c == op.NEWFALSE then push(false)
      elseif c == op.INT or c == op.LONG then
        local s = line()
        if s == "01" or s == "00" then push(s == "01")
        else push(H.call(B.int,(s:gsub("L$","")))) end
      elseif c == op.BININT1 then push(uint(1))
      elseif c == op.BININT2 then push(uint(2))
      elseif c == op.BININT then push(string.unpack("<i4",read(4)))
      elseif c == op.LONG1 or c == op.LONG4 then
        local raw = read(uint(c == op.LONG1 and 1 or 4))
        push(P.call(P.attr(B.int,"from_bytes"),{P.bytes(raw),"little"},{{"signed",true}}))
      elseif c == op.FLOAT then push(H.call(B.float,line()))
      elseif c == op.BINFLOAT then push(P.read_float(string.unpack(">d",read(8))))
      elseif c == op.STRING then push(quoted(line(), legacy))
      elseif c == op.BINSTRING or c == op.SHORT_BINSTRING then
        local count=c==op.BINSTRING and string.unpack("<i4",read(4)) or uint(1)
        if count<0 then fail("BINSTRING pickle has negative byte count") end
        push(legacy(read(count)))
      elseif c == op.UNICODE then push(unicode(line()))
      elseif c == op.BINUNICODE or c == op.SHORT_BINUNICODE or c == op.BINUNICODE8 then
        local text=read(uint(c == op.BINUNICODE and 4 or c == op.SHORT_BINUNICODE and 1 or 8,"BINUNICODE"))
        push(P.codec.decode(text,"utf-8","surrogatepass"))
      elseif c == op.BINBYTES or c == op.SHORT_BINBYTES or c == op.BINBYTES8 then
        push(P.bytes(read(uint(c == op.BINBYTES and 4 or c == op.SHORT_BINBYTES and 1 or 8,"BINBYTES"))))
      elseif c == op.BYTEARRAY8 then push(P.bytearray(read(uint(8,"BYTEARRAY8"))))
      elseif c == op.NEXT_BUFFER then
        if not state.next_buffer then fail("pickle stream refers to out-of-band data but no buffers argument was given") end
        local item=state.next_buffer()
        if item==nil then fail("not enough out-of-band buffers") end
        push(item)
      elseif c == op.READONLY_BUFFER then
        local view=H.call(B.memoryview,top())
        if not P.attr(view,"readonly") then stack[#stack]=H.method(view,"toreadonly") end
        H.method(view,"release")
      elseif c == op.EMPTY_LIST then push(P.list({}))
      elseif c == op.LIST then push(P.list(take()))
      elseif c == op.APPEND then
        local v = pop()
        H.method(top(),"append",v)
      elseif c == op.APPENDS then
        local items = take()
        local target=top()
        local extend=H.get(target,"extend")
        if extend~=N then H.call(extend,P.list(items))
        else
          for _,v in ipairs(items) do H.method(target,"append",v) end
        end
      elseif c == op.EMPTY_DICT then push(P.dict())
      elseif c == op.DICT then
        local x = P.dict()
        update(x,take())
        push(x)
      elseif c == op.SETITEM then
        local v,k = pop(),pop()
        P.set(top(),k,v)
      elseif c == op.SETITEMS then
        local items = take()
        update(top(),items)
      elseif c == op.EMPTY_SET then push(P.setof({}))
      elseif c == op.ADDITEMS then
        local items = take()
        local target=top()
        for _,v in ipairs(items) do H.method(target,"add",v) end
      elseif c == op.FROZENSET then push(H.call(B.frozenset,P.list(take())))
      elseif c == op.EMPTY_TUPLE then push(P.tuple({}))
      elseif c == op.TUPLE then push(P.tuple(take()))
      elseif tuple_arity[c] then push(P.tuple(take(tuple_arity[c])))
      elseif c == op.PUT or c == op.BINPUT or c == op.LONG_BINPUT or c == op.MEMOIZE then
        local i = c == op.MEMOIZE and count or c == op.PUT and tonumber(line()) or uint(c == op.BINPUT and 1 or 4)
        if i<0 then P.fail("ValueError","negative PUT argument") end
        if memo[i] == nil then count = count+1 end
        memo[i] = top()
      elseif c == op.GET or c == op.BINGET or c == op.LONG_BINGET then
        local i = c == op.GET and tonumber(line()) or uint(c == op.BINGET and 1 or 4)
        if memo[i] == nil then fail("Memo value not found at index "..i) end
        push(memo[i])
      elseif extension_width[c] then load_extension(uint(extension_width[c]))
      elseif c==op.INST or c==op.OBJ then
        local cls
        if c==op.INST then cls=resolve(line(),line()) end
        local args=take()
        if c==op.OBJ then
          if #args==0 then underflow("unpickling stack underflow") end
          cls=table.remove(args,1)
        end
        if #args==0 and P.kind(cls)=="class" and H.get(cls,"__getinitargs__")==N then
          push(H.method(reg,"__newobj__",cls))
        else push(P.call(cls,args,{})) end
      elseif c == op.GLOBAL then
        local module,name=line(),line()
        if module=="" or name=="" then fail("pickle data was truncated") end
        push(resolve(P.codec.decode(module,"utf-8","strict"),P.codec.decode(name,"utf-8","strict")))
      elseif c == op.STACK_GLOBAL then
        local name = pop()
        push(resolve(pop(),name))
      elseif c == op.REDUCE or c == op.NEWOBJ or c == op.NEWOBJ_EX then
        reconstruct(c)
      elseif c == op.BUILD then
        local state = pop()
        build(top(),state)
      else fail("invalid load key, "..P.repr(P.bytes(c)):sub(2)..".") end
    end
  end
  return decode,find
end
return reader
