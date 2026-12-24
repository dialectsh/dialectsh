-- SPDX-License-Identifier: MIT
-- Serialize object graphs for the pickle module.
local op = R.need("python/pickle_opcodes")
local tuple_opcode = {op.TUPLE1, op.TUPLE2, op.TUPLE3}
local MIN_FRAME_BYTES, TARGET_FRAME_BYTES = 4, 65536
local BATCH_SIZE = 1000

local function writer(P,H,reg,fail)
  local B,N,kind = P.builtins,P.none,P.kind
  local pack,char = string.pack,string.char
  local function integer(x,p)
    if p == 0 and math.type(x) == "integer" and x >= -2147483648 and x <= 2147483647 then
      return op.INT..x.."\n"
    end
    if p > 0 and math.type(x) == "integer" then
      if x >= 0 and x < 256 then return op.BININT1..char(x) end
      if x >= 0 and x < 65536 then return op.BININT2..pack("<I2",x) end
      if x >= -2147483648 and x <= 2147483647 then return op.BININT..pack("<i4",x) end
    end
    if p < 2 then return op.LONG..P.repr(x).."L\n" end
    local magnitude = P.ints.negative(x) and P.ints.add(x,1) or x
    local n = P.ints.bit_length(magnitude)//8+1
    local raw = P.call(P.attr(x,"to_bytes"),{n,"little"},{{"signed",true}}).raw
    if n < 256 then return op.LONG1..char(n)..raw end
    return op.LONG4..pack("<I4",n)..raw
  end
  local function unicode(s,p)
    if p == 0 then
      local out = {}
      for _,c in utf8.codes(s,true) do
        if c < 256 and c ~= 92 and c ~= 10 and c ~= 13 and c ~= 0 and c ~= 26 then
          out[#out+1] = char(c)
        else out[#out+1] = string.format(c > 65535 and "\\U%08x" or "\\u%04x",c) end
      end
      return op.UNICODE..table.concat(out).."\n"
    end
    if p >= 4 and #s < 256 then return op.SHORT_BINUNICODE..char(#s)..s end
    return op.BINUNICODE..pack("<I4",#s)..s
  end
  return function(obj,p,session,owner,stream)
    local persistent,override,dispatch = N,nil,P.attr(reg,"dispatch_table")
    if owner then
      persistent,override = H.get(owner,"persistent_id"),P.optional_attr(owner,"reducer_override")
      dispatch = H.call(B.getattr,owner,"dispatch_table",dispatch)
    end
    local binary=p>0
    if owner then binary=owner.bin~=0 end
    local format=binary and math.max(1,p) or 0
    local active=owner and owner.fast~=0 and {} or nil
    session=session or {}
    local compat=p<3 and H.enabled(session.fix_imports)
    local chunks,memo,count={},session.memo or {},session.count or 0
    local frames,size={},0
    local function flush()
      if size==0 then return end
      if p>=4 and size>=MIN_FRAME_BYTES then frames[#frames+1]=op.FRAME..pack("<I8",size) end
      frames[#frames+1]=table.concat(chunks)
      chunks,size={},0
    end
    local function emit(s)
      if p>=4 and size+#s>TARGET_FRAME_BYTES then flush() end
      if p>=4 and #s>=TARGET_FRAME_BYTES then
        frames[#frames+1]=s
      else
        chunks[#chunks+1]=s
        size=size+#s
      end
    end
    local function reference(i,get)
      if not binary then return (get and op.GET or op.PUT)..i.."\n" end
      if i < 256 then return (get and op.BINGET or op.BINPUT)..char(i) end
      return (get and op.LONG_BINGET or op.LONG_BINPUT)..pack("<I4",i)
    end
    local function remember(x)
      if active then return end
      memo[x] = count
      emit(p >= 4 and op.MEMOIZE or reference(count,false))
      count = count+1
    end
    local function reuse(x)
      if memo[x]==nil then return false end
      emit(op.POP..reference(memo[x],true))
      return true
    end
    local save
    local function global(module,name)
      if not name or name:find("<") then fail("cannot pickle local object") end
      if p >= 4 then
        save(module)
        save(name)
        emit(op.STACK_GLOBAL)
      else
        if compat then module,name=R.need("python/mod/_compat_pickle").translate(P,module,name,true) end
        if p<3 and (module..name):find("[\128-\255]") then fail("non-ASCII global name") end
        if p==3 then
          P.codec.encode(module,"utf-8","strict")
          P.codec.encode(name,"utf-8","strict")
        end
        emit(op.GLOBAL..module.."\n"..name.."\n")
      end
    end
    local function tuple(items,x)
      local small = p >= 2 and #items <= 3
      if not small then emit(op.MARK) end
      for _,v in ipairs(items) do save(v) end
      if x and memo[x] then
        emit(small and string.rep(op.POP,#items) or op.POP_MARK)
        emit(reference(memo[x],true))
        return
      end
      emit(small and tuple_opcode[#items] or op.TUPLE)
      if x then remember(x) end
    end
    local function save_global(x,explicit,source)
      local module,name = H.get(x,"__module__"),H.get(x,"__qualname__")
      if explicit then name = explicit end
      if source then module = source end
      if module == N then module = x.module or "builtins" end
      if name == N then name = x.name end
      if module == "builtins" and (not name or B[name] ~= x) then
        for key,value in pairs(B) do
          if value == x then
            name = key
            break
          end
        end
      end
      if type(name) ~= "string" or type(module) ~= "string" or name:find("<") then
        fail("cannot pickle local object")
      end
      local ok,owner = pcall(P.import_module,module,0)
      if not ok then fail("cannot import "..module) end
      local parent,shortest
      for part,stop in name:gmatch("([^.]+)()") do
        parent,owner = owner,H.get(owner,part)
        if owner==x and not shortest then shortest=stop-1 end
      end
      if owner ~= x then fail("cannot resolve "..module.."."..name) end
      if p >= 2 then
        local code=P.lookup(P.attr(reg,"_extension_registry"),P.tuple({module,name}))
        if code then
          if code<256 then emit(op.EXT1..char(code))
          elseif code<65536 then emit(op.EXT2..pack("<I2",code))
          else emit(op.EXT4..pack("<I4",code)) end
          return
        end
      end
      if p<4 and shortest<#name then
        global(module,name:sub(1,shortest))
        return
      end
      if p < 4 and name:find(".",1,true) then
        global("builtins","getattr")
        tuple({parent,name:match("[^.]+$")})
        emit(op.REDUCE)
      else global(module,name) end
    end
    local function collection(x,dict,existing)
      if not existing then
        emit(not binary and (dict and op.MARK .. op.DICT or op.MARK .. op.LIST) or (dict and op.EMPTY_DICT or op.EMPTY_LIST))
        remember(x)
      end
      local remaining=H.call(B.len,x)
      local pending,single=0,false
      for v in P.iter(x) do
        if pending==0 then
          pending=p==0 and 1 or math.min(BATCH_SIZE,remaining)
          single=pending==1
          if not single then emit(op.MARK) end
        end
        local item
        if dict then item = P.stored(x,v) end
        save(v)
        if dict then save(item) end
        if pending==1 then
          if single then
            emit(dict and op.SETITEM or op.APPEND)
          else emit(dict and op.SETITEMS or op.APPENDS) end
        end
        remaining,pending=remaining-1,pending-1
      end
    end
    local function batch(source,dict)
      local next_item=P.iter(source)
      while true do
        local items={}
        for i=1,p==0 and 1 or BATCH_SIZE do
          local v=next_item()
          if v==nil then break end
          items[i]=v
        end
        if #items==0 then return end
        if #items>1 then emit(op.MARK) end
        for _,v in ipairs(items) do
          if dict then
            if kind(v)~="tuple" or v.n~=2 then P.fail("TypeError","expected a key-value pair") end
            save(v.data[1])
            save(v.data[2])
          else save(v) end
        end
        if dict then emit(#items>1 and op.SETITEMS or op.SETITEM)
        else emit(#items>1 and op.APPENDS or op.APPEND) end
        if #items<BATCH_SIZE and p>0 then return end
      end
    end
    local function write_default_instance(x)
      local value = P.weak_proxy_target and P.weak_proxy_target(x) or x
      if p < 2 and P.truth(H.get(value,"__slots__")) and P.special_raw(x,"__getstate__") == B.object.namespace.__getstate__ then
        P.fail("TypeError","a class that defines __slots__ without defining __getstate__ cannot be pickled")
      end
      local base,payload = value.cls.layout,value.storage
      local mutable = base == B.list or base == B.dict
      if base == B.complex then payload = H.call(B.complex,value.real,value.imag) end
      if base == B.set or base == B.frozenset or base == B.bytearray then
        if base ~= B.bytearray then payload = H.call(B.list,payload) end
        save(value.cls)
        tuple({payload})
        emit(op.REDUCE)
      elseif p < 2 then
        save(P.attr(reg,"_reconstructor"))
        save(P.tuple({value.cls,base or B.object,mutable and N or payload or N}))
        emit(op.REDUCE)
      else
        local args,kwargs = P.tuple({})
        local hook = P.special(x,"__getnewargs_ex__")
        if hook ~= nil then
          local pair = H.call(hook)
          if kind(pair) ~= "tuple" or pair.n ~= 2 then
            P.fail("TypeError",
              "__getnewargs_ex__ should return a tuple" .. (kind(pair) ~= "tuple" and ", not " .. P.type_name(pair)
                or " of length 2, not " .. pair.n))
          end
          args,kwargs = table.unpack(pair.data)
          if kind(kwargs) ~= "dict" then
            P.fail("TypeError",
              "second item of the tuple returned by __getnewargs_ex__ must be a dict, not " .. P.type_name(kwargs))
          end
        else
          hook = P.special(x,"__getnewargs__")
          if hook ~= nil then args = H.call(hook)
          elseif payload ~= nil and not mutable then args = P.tuple({payload}) end
        end
        if kind(args) ~= "tuple" then
          P.fail("TypeError", "__getnewargs__ should return a tuple, not " .. P.type_name(args))
        end
        if kwargs and P.truth(kwargs) and p < 4 then
          save(P.attr(reg,"__newobj_ex__"))
          tuple({value.cls,args,kwargs})
          emit(op.REDUCE)
        else
          save(value.cls)
          save(args)
          if kwargs and P.truth(kwargs) then
            save(kwargs)
            emit(op.NEWOBJ_EX)
          else emit(op.NEWOBJ) end
        end
      end
      if reuse(x) then return end
      remember(x)
      if mutable then collection(payload,base == B.dict,true) end
      local data = H.instance_state(value)
      if data ~= N then
        save(data)
        emit(op.BUILD)
      end
    end

    local function validate_reduction(result)
      if kind(result) ~= "tuple" or result.n < 2 or result.n > 6 then fail("invalid reduce result") end
      local parts = result.data
      if not H.call(B.callable,parts[1]) or kind(parts[2]) ~= "tuple" then fail("invalid reduce arguments") end
      for i=4,5 do
        if parts[i]~=nil and parts[i]~=N and not H.call(B.hasattr,parts[i],"__next__") then
          fail("expected an iterator in reduction")
        end
      end
      if parts[6]~=nil and parts[6]~=N and not H.call(B.callable,parts[6]) then fail("invalid state setter") end
      return parts
    end

    local function write_reduction_constructor(x, parts)
      local ctor,args=parts[1],parts[2]
      if p>=2 and (ctor==P.attr(reg,"__newobj__") or ctor==P.attr(reg,"__newobj_ex__")) then
        local cls=args.data[1]
        if cls~=P.attr(x,"__class__") then fail("invalid class in reduction") end
        if ctor==P.attr(reg,"__newobj__") then
          save(cls)
          save(P.tuple({table.unpack(args.data,2)}))
          emit(op.NEWOBJ)
        else
          if args.n~=3 or kind(args.data[2])~="tuple" or kind(args.data[3])~="dict" then fail("invalid newobj arguments") end
          if p>=4 then
            for _,item in ipairs(args.data) do save(item) end
            emit(op.NEWOBJ_EX)
          else
            save(ctor)
            save(args)
            emit(op.REDUCE)
          end
        end
      else
        save(ctor)
        save(args)
        emit(op.REDUCE)
      end
    end

    local function instance(x,result)
      if result == nil then
        local ex,plain = H.get(x,"__reduce_ex__"),H.get(x,"__reduce__")
        if P.special_raw(x,"__reduce_ex__")==N or P.special_raw(x,"__reduce_ex__")==B.object.namespace.__reduce_ex__ and plain==N then
          P.fail("TypeError","reduction method is not callable")
        end
        local default = B.object.namespace
        if P.special_raw(x,"__reduce__") == default.__reduce__ then
          plain = N
          if P.special_raw(x,"__reduce_ex__") == default.__reduce_ex__ then ex = N end
        end
        if ex ~= N then result = H.call(ex,p)
        elseif plain ~= N then result = H.call(plain)
        else return write_default_instance(x) end
      end
      if type(result) == "string" then
        save_global(x,result)
        remember(x)
        return
      end
      local parts = validate_reduction(result)
      write_reduction_constructor(x, parts)
      -- Saving constructor arguments recursively may already have memoised x.
      if reuse(x) then return end
      remember(x)
      if parts[4] and parts[4] ~= N then batch(parts[4],false) end
      if parts[5] and parts[5] ~= N then batch(parts[5],true) end
      if parts[3] ~= nil and parts[3] ~= N then
        if parts[6] and parts[6] ~= N then
          save(parts[6])
          tuple({x,parts[3]})
          emit(op.REDUCE .. op.POP)
        else
          save(parts[3])
          emit(op.BUILD)
        end
      end
    end
    local function write_pickle_buffer(x)
      if p<5 then fail("PickleBuffer can only be pickled with protocol >= 5") end
      local view=x.view
      if not P.truth(P.attr(view,"contiguous")) then fail("PickleBuffer can not be pickled when pointing to a non-contiguous buffer") end
      local held=H.call(B.memoryview,view)
      local guard <close> = setmetatable({}, {__close=function() H.method(held,"release") end})
      local readonly=P.attr(held,"readonly")
      if session.callback~=nil and not P.truth(H.call(session.callback,x)) then
        emit(readonly and op.NEXT_BUFFER .. op.READONLY_BUFFER or op.NEXT_BUFFER)
        return
      end
      local s=P.buffer(held)
      if readonly then emit((#s<256 and op.SHORT_BINBYTES..char(#s) or op.BINBYTES..pack("<I4",#s))..s)
      else emit(op.BYTEARRAY8..pack("<I8",#s)..s) end
      return remember(x)
    end

    local function write_set(x, t)
      if t == "set" then
        emit(op.EMPTY_SET)
        remember(x)
        if not P.truth(x) then return end
      end
      local batch_count=0
      for v in P.iter(x) do
        if batch_count==0 then emit(op.MARK) end
        save(v)
        batch_count=batch_count+1
        if t=="set" and batch_count==BATCH_SIZE then
          emit(op.ADDITEMS)
          batch_count=0
        end
      end
      if t=="set" then
        if batch_count>0 then emit(op.ADDITEMS) end
        return
      end
      if batch_count==0 then emit(op.MARK) end
      if memo[x] then return emit(op.POP_MARK..reference(memo[x],true)) end
      emit(op.FROZENSET)
      if not reuse(x) then remember(x) end
    end

    local function write_unnamed_native(x)
      for key,value in pairs(B) do
        if value==x then
          save_global(x,key,"builtins")
          return remember(x)
        end
      end
      for _,cls in pairs(B) do
        if kind(cls) == "class" then
          for key,member in pairs(cls.namespace) do
            if kind(member) == "instance" and member.cls == B.staticmethod then member = member.callable end
            if member == x or key == x.slot_name and P.named_descriptor(member, key) == x then
              global("builtins","getattr")
              tuple({cls,key})
              emit(op.REDUCE)
              return remember(x)
            end
          end
        end
      end
      for key in P.iter(P.modules) do
        local mod=P.lookup(P.modules,key)
        if type(mod)=="table" and mod.module_name and mod.attributes then
          for name in P.iter(mod.attributes) do
            if P.lookup(mod.attributes,name)==x and type(name)=="string" then
              save_global(x,name,mod.module_name)
              return remember(x)
            end
          end
        end
      end
      save_global(x)
      if not reuse(x) then remember(x) end
    end

    local function write(x,skip_id)
      if persistent ~= N and not skip_id then
        local id = H.call(persistent,x)
        if id ~= N then
          if p == 0 then
            local text = H.call(B.str,id)
            if text:find("[^%z\1-\127]") then fail("persistent IDs in protocol 0 must be ASCII strings") end
            emit(op.PERSID..text.."\n")
          else
            save(id,true)
            emit(op.BINPERSID)
          end
          return
        end
      end
      local t = kind(x)
      if x == N then return emit(op.NONE) end
      if t == "boolean" then
        if p < 2 then return emit(x and op.INT .. "01\n" or op.INT .. "00\n") end
        return emit(x and op.NEWTRUE or op.NEWFALSE)
      end
      if P.ints.isint(x) then return emit(integer(x,format)) end
      if t == "number" then return emit(not binary and op.FLOAT..P.repr(x).."\n" or op.BINFLOAT..pack(">d",P.write_float(x))) end
      if memo[x] then return emit(reference(memo[x],true)) end
      if t == "iterator" and x.reduce then return instance(x,x.reduce()) end
      if t == "instance" and x.cls == P.pickle_buffer then
        return write_pickle_buffer(x)
      end
      if t == "instance" or t == "class" or t == "function" or t == "native" or t == "bound" then
        if override ~= nil then
          local result = H.call(override,x)
          if result ~= P.notimpl then return instance(x,result) end
        end
        local reducer
        if kind(dispatch) == "dict" then reducer = P.lookup(dispatch,P.typeof(x))
        else reducer = H.method(dispatch,"get",P.typeof(x)) end
        if reducer ~= nil and (reducer ~= N or kind(dispatch) == "dict") then
          return instance(x,H.call(reducer,x))
        end
      end
      if t == "string" then emit(unicode(x,format))
      elseif t == "bytes" and p >= 3 then
        local s = x.raw
        emit((#s < 256 and op.SHORT_BINBYTES..char(#s) or op.BINBYTES..pack("<I4",#s))..s)
      elseif t == "bytearray" and p >= 5 then emit(op.BYTEARRAY8..pack("<I8",#x.raw)..x.raw)
      elseif t == "list" or t == "dict" then return collection(x,t == "dict")
      elseif t == "tuple" then
        if x.n == 0 then return emit(not binary and op.MARK .. op.TUPLE or op.EMPTY_TUPLE) end
        return tuple(x.data,x)
      elseif (t == "set" or t == "frozenset") and p >= 4 then
        return write_set(x, t)
      elseif t == "bytes" then
        global("_codecs","encode")
        tuple({(x.raw:gsub(".",function(c) return utf8.char(c:byte()) end)),"latin1"})
        emit(op.REDUCE)
      elseif t == "set" or t == "frozenset" or t == "bytearray" then
        save(B[t])
        save(P.tuple({t == "bytearray" and P.bytes(x.raw) or H.call(B.list,x)}))
        emit(op.REDUCE)
      elseif P.is_complex(x) and x.cls == B.complex then
        global("builtins","complex")
        tuple({x.real,x.imag})
        emit(op.REDUCE)
      elseif t=="union" and x.typing then
        global("operator","getitem")
        tuple({P.attr(P.import_module("typing",0),"Union"),x.args})
        emit(op.REDUCE)
      elseif t == "alias" and not x.unpacked then
        global("operator","getitem")
        tuple({x.origin,x.args})
        emit(op.REDUCE)
      elseif t == "range" or t == "slice" then
        save(B[t])
        save(P.tuple({P.attr(x,"start"),P.attr(x,"stop"),P.attr(x,"step")}))
        emit(op.REDUCE)
      elseif x == B.Ellipsis or x == B.NotImplemented then
        global("builtins",x == B.Ellipsis and "Ellipsis" or "NotImplemented")
      elseif x == P.typeof(N) or x == P.typeof(B.Ellipsis) or x == P.typeof(B.NotImplemented) then
        global("builtins","type")
        tuple({x == P.typeof(N) and N or x == P.typeof(B.Ellipsis) and B.Ellipsis or B.NotImplemented})
        emit(op.REDUCE)
      elseif t == "native" and x.receiver ~= nil and x.method then
        global("builtins","getattr")
        tuple({x.receiver,x.method})
        emit(op.REDUCE)
      elseif t == "native" and not x.name then
        return write_unnamed_native(x)
      elseif t == "bound" then
        local name=H.get(x.fn,"__name__")
        if name == N and kind(x.fn) == "native" then
          local receiver = x.receiver
          local owner = kind(receiver) == "class" and receiver or P.typeof(receiver)
          for _,cls in ipairs(owner.mro or {}) do
            for key,member in pairs(cls.namespace) do
              if kind(member) == "instance" and member.cls == B.classmethod then member = member.callable end
              if member == x.fn then
                name=key
                break
              end
            end
            if name ~= N then break end
          end
        end
        if type(name)~="string" then fail("cannot pickle unnamed method") end
        global("builtins","getattr")
        tuple({x.receiver,name})
        emit(op.REDUCE)
      elseif t == "instance" then
        if x.cls==B.staticmethod or x.cls==B.classmethod then P.fail("TypeError","cannot pickle descriptor") end
        return instance(x)
      elseif P.is_type(x) or t == "function" or t == "native" then
        save_global(x)
      else fail("cannot pickle "..t) end
      if not reuse(x) then remember(x) end
    end
    local depth=0
    function save(x,skip_id)
      if depth>=P.recursion_limit then P.fail("RecursionError","maximum recursion depth exceeded while pickling") end
      if active and type(x)=="table" and not skip_id then
        if active[x] then P.fail("ValueError","fast mode: can't pickle cyclic objects") end
        active[x]=true
      end
      depth=depth+1
      write(x,skip_id)
      if active and type(x)=="table" and not skip_id then active[x]=nil end
      depth=depth-1
    end
    save(obj)
    emit(op.STOP)
    session.memo,session.count=memo,count
    flush()
    local prefix=p>=2 and op.PROTO..char(p) or ""
    if not stream then return prefix..table.concat(frames) end
    local output=P.attr(stream,"write")
    for _,chunk in ipairs(frames) do
      H.call(output,P.bytes(prefix..chunk))
      prefix=""
    end
    return N
  end
end
return writer
