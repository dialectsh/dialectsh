-- SPDX-License-Identifier: MIT
-- Install the builtin namespace and output boundary for each Python script.
local numeric_ascii = R.need("python/unicode").numeric_ascii
local M = {}

function M.install(P)
  local kind, integer, fail = P.kind, P.integer, P.fail
  local N, B = P.none, P.builtins
  local I = P.ints

  -- At stdout, surrogateescape maps U+DC80 through U+DCFF back to bytes 0x80 through 0xFF.
  local sink = P.sink
  local function escape(s)
    if s:find("\237[\160-\191]") then
      s=s:gsub("\237([\160-\191])([\128-\191])",function(a,b)
        local high=a:byte()
        -- Only middle bytes 0xB2 and 0xB3 encode that range.
        if high ~= 0xB2 and high ~= 0xB3 then
          local at = P.length(s:sub(1, s:find("\237" .. a .. b, 1, true) - 1))
          fail("UnicodeEncodeError", "utf-8", s, at, at + 1, "surrogates not allowed")
        end
        return string.char((high-176)*64+b:byte()-128)
      end)
    end
    return s
  end
  function P.write(s) sink(escape(s)) end
  -- (print uses it as it is when the program has not loaded sys)
  P.stdout_stream = {fd=1,name="<stdout>",writable=true,queue=P.stdout_queue,escape=escape,push=sink}

  local fill_keywords = P.fill_keywords
  local function builtin(name,low,high,body,slots)
    B[name]=P.native(function(args,kw)
      if #kw>0 then
        if not slots then fail("TypeError",name.."() takes no keyword arguments") end
        local bound=table.move(args,1,#args,1,{})
        fill_keywords(bound, kw, function(name) return slots[name] end)
        args=bound
      end
      for i=1,slots and low or 0 do
        if args[i]==nil then
          local names={}
          for key,at in pairs(slots) do names[at]=key end
          P.missing_arguments(args,names,low)
        end
      end
      if #args<low or #args>high then P.bad_call(args,nil,low,high) end
      return body(table.unpack(args))
    end)
    if low <= 1 and high >= 1 then B[name].unary = body end
  end
  builtin("len",1,1,P.length)
  local function quit(code)
    P.raise(P.call(B.SystemExit,{code},{}))
  end
  builtin("quit",0,1,quit,{code=1})
  builtin("exit",0,1,quit,{code=1})
  builtin("input",0,1,function(prompt)
    R.need("python/streams").install(P)
    local out = P.sys and P.lookup(P.sys,"stdout") or P.stdout
    local input = P.sys and P.lookup(P.sys,"stdin") or P.stdin
    if prompt ~= nil then P.call(P.attr(out,"write"),{P.show(prompt)},{}) end
    P.call(P.attr(out,"flush"),{},{})
    local line = P.call(P.attr(input,"readline"),{},{})
    if line == "" then fail("EOFError","EOF when reading a line") end
    return (line:gsub("\n$",""))
  end)
  builtin("locals",0,0,P.locals)
  builtin("globals",0,0,function() return P.current_context().globals end)
  builtin("repr",1,1,P.repr_object)
  builtin("slice",1,3,function(start,stop,step)
    if stop==nil then return P.slice(N,start,N) end
    if step==nil then step=N end
    return P.slice(start,stop,step)
  end)
  builtin("ord",1,1,function(s)
    s=P.payload(s)
    if P.byte_kind(kind(s)) and #s.raw==1 then return s.raw:byte() end
    if type(s)~="string" or P.length(s)~=1 then
      fail("TypeError",
        type(s) == "string" and "ord() expected a character, but string of length " .. P.length(s) .. " found" or P.byte_kind(kind(s)) and "ord() expected a character, but string of length " .. #s.raw .. " found"
        or "ord() expected string of length 1, but " .. P.type_name(s) .. " found")
    end
    return utf8.codepoint(s,1,1,true)
  end)
  builtin("chr",1,1,function(x)
    local code=P.clip_index(P.wide_index(x))
    if code<0 or code>0x10ffff then fail("ValueError","chr() arg not in range(0x110000)") end
    return utf8.char(code)
  end)
  for name,spec in pairs({bin="#b",oct="#o",hex="#x"}) do
    builtin(name,1,1,function(x) return P.format(P.wide_index(x),-1,spec) end)
  end
  builtin("divmod",2,2,P.divmod)
  builtin("pow",2,3,function(base,exp,mod)
    if mod~=nil and mod~=N then
      local method=P.special(base,"__pow__")
      if method then
        local result=P.call(method,{exp,mod},{})
        if result~=P.notimpl then return result end
      end
      if P.is_complex(exp) or P.is_complex(mod) then fail("ValueError","complex modulo") end
      return I.powmod(integer(base),integer(exp),integer(mod))
    end
    return P.bin("Pow",base,exp)
  end,{base=1,exp=2,mod=3})
  builtin("bool",0,1,function(x) return x~=nil and P.truth(x) end)
  local prefixes={b=2,o=8,x=16}
  local function parse_integer(text,base,ascii_only)
    local original,requested=text,base
    local function invalid()
      local literal=P.repr(ascii_only and P.bytes(original) or original)
      local stop=utf8.offset(literal,201)
      if stop then literal=literal:sub(1,stop-1) end
      fail("ValueError","invalid literal for int() with base "..requested..": "..literal)
    end
    if ascii_only then
      if text:find("[\128-\255]") then invalid() end
    else
      text=numeric_ascii(text)
    end
    if not text then invalid() end
    local sign,digits=text:match("^%s*([+-]?)([%w_]+)%s*$")
    if not digits then invalid() end
    digits=digits:lower()
    local prefix=prefixes[digits:match("^0([box])")]
    if prefix and (base==0 or base==prefix) then
      base=prefix
      digits=digits:gsub("^0[box]_?","")
    elseif base==0 then
      if digits:match("^0") and digits:find("[^0_]") then invalid() end
      base=10
    end
    if digits=="" or digits:match("^_") or digits:match("_$") or digits:find("__") then invalid() end
    return I.parse(digits:gsub("_",""),base,sign=="-",invalid)
  end
  builtin("int",0,2,function(x,base)
    if x==nil then return 0 end
    local ascii_only=false
    if base~=nil then
      base=P.clip_index(P.wide_index(base))
      if base~=0 and (base<2 or base>36) then
        fail("ValueError","int() base must be >= 2 and <= 36, or 0")
      end
      x=P.payload(x)
      if P.byte_kind(kind(x)) then x,ascii_only=x.raw,true end
      if type(x)~="string" then fail("TypeError", "int() can't convert non-string with explicit base") end
    end
    if type(x)=="string" then return parse_integer(x,base or 10,ascii_only) end
    if type(x)=="boolean" or I.isint(x) then return integer(x) end
    if type(x)~="number" then
      local f=P.special(x,"__int__")
      if f then
        local result=P.call(f,{},{})
        if not I.isint(P.payload(result)) and type(result)~="boolean" then
          fail("TypeError","__int__ returned non-int (type "..P.type_name(result)..")")
        end
        return integer(result)
      end
      if P.is_memoryview(x) then return parse_integer(P.buffer(x,"TypeError"),10,true) end
      if P.byte_kind(kind(P.payload(x))) and not P.special_raw(x,"__index__") then
        return parse_integer(P.buffer(x),10,true)
      end
      if type(P.payload(x))=="string" and not P.special_raw(x,"__index__") then
        return parse_integer(P.payload(x),10,false)
      end
      if P.special_raw(x,"__index__") then return P.wide_index(x) end
      local trunc=P.special(x,"__trunc__")
      if trunc then return P.wide_index(P.call(trunc,{},{})) end
      fail("TypeError", "int() argument must be a string, a bytes-like object or a real number, not '" .. P.type_name(x) .. "'")
    end
    return I.trunc(x)
  end,{base=2})
  builtin("float",0,1,function(x)
    local given=x
    if x==nil then return 0.0 end
    if type(x)=="boolean" then x=integer(x) end
    if kind(x)=="instance" then
      local f=P.special(x,"__float__")
      if f then
        local result=P.payload(P.call(f,{},{}))
        if math.type(result)~="float" then fail("TypeError",P.type_name(x)..".__float__ returned non-float (type "..P.type_name(result)..")") end
        return result
      end
      if P.special_raw(x,"__index__") then x=P.wide_index(x) else x=P.payload(x) end
    end
    if kind(x)=="number" then return I.float(x) end
    local ascii_only=false
    if P.is_memoryview(x) then x,ascii_only=P.buffer(x,"TypeError"),true end
    if P.byte_kind(kind(x)) then x,ascii_only=x.raw,true end
    if type(x)~="string" then
      fail("TypeError", "float() argument must be a string or a real number, not '" .. P.type_name(given) .. "'")
    end
    if ascii_only then
      if x:find("[\128-\255]") then
        fail("ValueError", "could not convert string to float: " .. P.repr(given))
      end
    else
      x=numeric_ascii(x)
    end
    if not x or x:find("^_") or x:find("_$") or x:find("%D_") or x:find("_%D") then
      fail("ValueError", "could not convert string to float: " .. P.repr(given))
    end
    x=x:gsub("_","")
    local sign,word=x:lower():match("^%s*([+-]?)(%a+)%s*$")
    if word=="inf" or word=="infinity" then return sign=="-" and -math.huge or math.huge end
    if word=="nan" then return P.new_nan(sign=="-") end
    if x:find("[xX]") then fail("ValueError", "could not convert string to float: " .. P.repr(given)) end
    local value=tonumber(x)
    if not value then fail("ValueError", "could not convert string to float: " .. P.repr(given)) end
    if value==0 and x:match("^%s*%-") then return -0.0 end
    return value*1.0
  end)
  builtin("abs",1,1,function(v)
    local f=P.special(v,"__abs__")
    if f then return P.call(f,{},{}) end
    if math.type(v)=="float" then return math.abs(v) end
    if type(v)~="boolean" and not I.isint(v) then
      fail("TypeError","bad operand type for abs(): "..P.repr(P.typeof(v).name))
    end
    return I.abs(integer(v))
  end)
  builtin("format",1,2,function(x,s) return P.format(x,-1,s or "",true) end)
  for name,ctor in pairs({list=P.list,tuple=P.tuple}) do
    builtin(name,0,1,function(v)
      if name=="tuple" and kind(v)=="tuple" then return v end
      local data={}
      if v~=nil then P.extend(data,v) end
      return ctor(data)
    end)
  end
  B.dict=P.native(function(args,kw)
    if #args>1 then fail("TypeError","dict expected at most 1 argument, got "..#args) end
    local d=P.dict()
    P.call(P.method(d,"update"),args,kw)
    return d
  end)
  local function extreme(op, name)
    return P.native(function(args,kw)
      if #args<1 then fail("TypeError", name .. " expected at least 1 argument, got 0") end
      local key,default=N,nil
      for _,pair in ipairs(kw) do
        if pair[1]=="key" then key=pair[2]
        elseif pair[1]=="default" then default=pair[2]
        else fail("TypeError", name .. "() got an unexpected keyword argument '" .. pair[1] .. "'") end
      end
      if #args > 1 and default ~= nil then
        fail("TypeError", "Cannot specify a default for " .. name .. "() with multiple positional arguments")
      end
      local best,score
      local source=P.list(args)
      if #args==1 then source=args[1] end
      for item in P.iter(source) do
        local value=item
        if key~=N then value=P.call(key,{item},{}) end
        if best==nil or P.truth(P.compare(op,value,score)) then best,score=item,value end
      end
      if best~=nil then return best end
      if default~=nil then return default end
      fail("ValueError", name .. "() iterable argument is empty")
    end)
  end
  B.min,B.max=extreme("Lt", "min"),extreme("Gt", "max")
  B.min.function_name, B.max.function_name = "min", "max"
  B.sorted=P.native(function(args,kw)
    if #args~=1 then P.bad_call(args, nil, 1, 1) end
    local values={}
    P.extend(values,args[1])
    local key,reverse=N,false
    for _,pair in ipairs(kw) do
      if pair[1]=="key" then key=pair[2]
      elseif pair[1]=="reverse" then reverse=P.truth(pair[2])
      else fail("TypeError", "sort() got an unexpected keyword argument " .. P.repr(pair[1])) end
    end
    local rows={}
    for i,x in ipairs(values) do
      local score=x
      if key~=N then score=P.call(key,{x},{}) end
      rows[i]={index=i,score=score,item=x}
    end
    local function reverse_rows(items)
      for i=1,#items//2 do
        local j=#items-i+1
        items[i],items[j]=items[j],items[i]
      end
    end
    local function merge_sort(items)
      local n=#items
      if n<=1 then return end
      local aux={}
      local function sort(lo,hi)
        if hi-lo<=1 then return end
        local mid=(lo+hi)//2
        sort(lo,mid)
        sort(mid,hi)
        local i,j,k=lo,mid,lo
        while i<mid and j<hi do
          if P.truth(P.compare("Lt",items[j].score,items[i].score)) then
            aux[k]=items[j]
            j=j+1
          else
            aux[k]=items[i]
            i=i+1
          end
          k=k+1
        end
        while i<mid do
          aux[k]=items[i]
          i=i+1
          k=k+1
        end
        while j<hi do
          aux[k]=items[j]
          j=j+1
          k=k+1
        end
        for p=lo,hi-1 do items[p]=aux[p] end
      end
      sort(1,n+1)
    end
    if reverse then reverse_rows(rows) end
    merge_sort(rows)
    if reverse then reverse_rows(rows) end
    for i,r in ipairs(rows) do values[i]=r.item end
    return P.list(values)
  end)

  R.need("python/reductions")(P)
  P.install_layouts()
  builtin("round",1,2,P.round_number,{number=1,ndigits=2})
  local types={native="builtin_function_or_method",boolean="bool",string="str",none="NoneType",dict="dict",list="list",
        bytes="bytes",bytearray="bytearray",
        tuple="tuple",set="set",frozenset="frozenset",range="range",generator="generator",["function"]="function",
        bound="method",notimpl="NotImplementedType",slice="slice",zip="zip",map="map",filter="filter",enumerate="enumerate"}
  local tags={}
  for tag,name in pairs(types) do
    tags[tag]=B[name] or {tag="type",name=name}
    tags[tag].name=name
  end
  B.int.name,B.float.name="int","float"
  local function wrapper(v)
    local name=v.slot_name
    return name and name:match("^__.*__$") and name~="__reduce__" and name~="__reduce_ex__"
  end
  local function typeof(v)
    local tag=kind(v)
    if tag=="instance" or (tag=="iterator" and v.cls) then return v.cls end
    if tag=="number" then return I.isint(v) and B.int or B.float end
    if tag=="function" then return P.function_type end
    if tag=="union" or tag=="alias" then return P.typeexpr_type(v) end
    if tag=="class" then return v.meta or B.type end
    if tag=="type" then return B.type end
    if tag=="native" and v.name then return B.type end
    if tag=="native" and v.descriptor and v.slot_name then
      tag=wrapper(v) and "wrapper_descriptor" or "method_descriptor"
    elseif tag=="bound" and kind(v.fn)=="native" and v.fn.descriptor then
      tag=wrapper(v.fn) and "method-wrapper" or "native"
    end
    if not tags[tag] then tags[tag]={tag="type",name=tag} end
    return tags[tag]
  end
  P.typeof=typeof
  builtin("type",1,1,typeof)
  B.type.name="type"
  local function subclass(a,b,instance)
    if b==B.type and kind(instance)=="class" and instance.special_form then return false end
    if kind(b)=="union" then b=b.args end
    local raw_b=P.payload(b)
    if kind(raw_b)=="tuple" then
      for _,v in ipairs(raw_b.data) do
        if subclass(a,v,instance) then return true end
      end
      return false
    end
    if kind(b)=="alias" then
      if kind(b.origin)=="class" and (b.origin.typing_form or b.origin.parameters) then
        fail("TypeError","Subscripted generics cannot be used with class and instance checks")
      end
      fail("TypeError","argument 2 cannot be a parameterized generic")
    end
    if a==b and instance~=nil then return true end
    local hook=P.special(b,instance~=nil and "__instancecheck__" or "__subclasscheck__")
    if hook then
      local test=a
      if instance~=nil then test=instance end
      return P.truth(P.call(hook,{test},{}))
    end
    if not P.is_type(a) or kind(a)=="class" and a.special_form then
      fail("TypeError","issubclass() arg 1 must be a class")
    end
    local function matches_type(cls)
      if cls==b or b==B.object or (cls==B.bool and b==B.int) then return true end
      if kind(b)=="class" then return kind(cls)=="class" and P.issubclass(cls,b) end
      if kind(b)=="type" or (kind(b)=="native" and b.name) then return false end
      fail("TypeError", instance ~= nil and "isinstance() arg 2 must be a type, a tuple of types, or a union"
        or "issubclass() arg 2 must be a class, a tuple of classes, or a union")
    end
    if matches_type(a) then return true end
    if instance~=nil and kind(instance)=="instance" then
      local dyn=P.optional_attr(instance,"__class__")
      if dyn~=nil and dyn~=a and P.is_type(dyn) then return matches_type(dyn) end
    end
    return false
  end
  builtin("issubclass",2,2,subclass)
  builtin("isinstance",2,2,function(x,cls) return subclass(typeof(x),cls,x) end)
  builtin("callable",1,1,function(x)
    local k=kind(x)
    return k=="function" or k=="native" or k=="class" or k=="type" or k=="bound" or k=="alias"
      or P.special_raw(x,"__call__")~=nil
  end)

  -- Compact runtime types expose their instance fields directly in P.attr.
  -- Build the corresponding read-only descriptors only for introspection.
  local fields={
    code="co_name co_qualname co_argcount co_posonlyargcount co_kwonlyargcount co_flags co_filename co_firstlineno " ..
      "co_cellvars co_freevars co_varnames co_nlocals co_code co_names co_consts co_lnotab",
    frame="f_code f_globals f_back f_locals f_builtins f_lineno",
    traceback="tb_lineno tb_frame tb_next",
    generator="gi_code gi_frame gi_yieldfrom gi_running gi_suspended",
    method="__self__ __func__",
    builtin_function_or_method="__name__",
    ["function"]="__globals__ __builtins__ __code__ __closure__ __annotations__ __type_params__",
    GenericAlias="__args__ __parameters__ __origin__ __unpacked__",
    UnionType="__args__ __parameters__",
  }
  local members={
    code="co_name co_qualname co_argcount co_posonlyargcount co_kwonlyargcount co_flags co_filename co_firstlineno co_nlocals co_names co_consts",
    traceback="tb_frame",method="__self__ __func__",["function"]="__globals__ __builtins__ __closure__",
    GenericAlias="__args__ __origin__ __unpacked__",UnionType="__args__"
  }
  local function type_dict(cls)
    if cls.members then return cls.members end
    local items=P.dict()
    P.set(items,"__doc__",N)
    if cls == P.function_type then P.set(items, "__new__", P.function_new) end
    for key in (fields[cls.name] or ""):gmatch("%S+") do
      local names=" "..(members[cls.name] or "").." "
      P.set(items,key,P.compact_descriptor(cls,key,names:find(" "..key.." ",1,true)))
    end
    cls.members=items
    return items
  end
  function P.attr(x,name)
    local k=kind(x)
    if k=="native" and x.metadata and x.metadata[name]~=nil then return x.metadata[name] end
    if name=="__reduce__" and (k=="bound" or k=="native" and not x.name) then return P.reduce_attr(x) end
    if name=="__doc__" and k=="native" and x.slot_name then
      local op=x.slot_name:match("^__(%a+)__$")
      if op=="repr" or op=="hash" or op=="str" or op=="len" then return "Return "..op.."(self)." end
    end
    if name=="__doc__" and k=="native" then return N end
    if name=="__objclass__" and k=="native" and x.slot_owner then return x.slot_owner end
    if name=="__text_signature__" and (k=="native" or k=="class" or k=="type") then
      local text=R.need("python/native_signatures")(P,x)
      if text~=nil or k~="class" or x.namespace[name]==nil then return text or N end
    end
    if k=="type" or k=="native" and fields[x.name] then
      if name=="__dict__" then return P.mapping_proxy(type_dict(x)) end
      if x == P.function_type and name == "__new__" then return P.function_new end
      if name=="__doc__" then return N end
      if name~="__name__" and fields[x.name] and (" "..fields[x.name].." "):find(" "..name.." ",1,true) then
        return P.lookup(type_dict(x),name)
      end
    end
    if name=="__class_getitem__" and (k=="class" or k=="native") then
      local method=P.generic_method(x)
      if method then return method end
    end
    if k=="instance" or k=="class" or k=="super" then return P.object_attr(x,name) end
    if name=="__class__" then return typeof(x) end
    if k=="union" or k=="alias" then return P.typeexpr_attr(x,name) end
    if k=="type" or k=="none" or k=="ellipsis" or k=="notimpl" then
      local attr=P.singleton_attr and P.singleton_attr(x,name)
      if attr then return attr end
    end
    if name=="__get__" and (k=="function" or (k=="native" and x.descriptor)) then
      return P.native(function(a)
        if a[1]==N then return x end
        return {tag="bound",fn=x,receiver=a[1]}
      end)
    end
    if k=="native" and name=="__annotations__" and x.function_annotations then return x.function_annotations end
    if k=="native" and name=="__qualname__" and x.function_qualname then return x.function_qualname end
    if k=="native" and name=="__module__" and (x.module or x.function_module) then return x.module or x.function_module end
    if k=="native" and name=="__call__" then return P.native(function(a,kw) return P.call(x,a,kw) end) end
    if k == "native" and name == "__name__" then
      local declared = x.slot_name or x.function_name or x.method
      if declared then return declared end
    end
    if P.byte_kind(k) then
      if name=="fromhex" or name=="maketrans" then return P.class_attr(B[k],name) end
      local slot=B[k].namespace[name]
      if slot==N then return N end
      if kind(slot)=="native" and slot.descriptor then return {tag="bound",fn=P.named_descriptor(slot, name), receiver=x} end
    end
    if I.isint(x) or type(x)=="boolean" then
      if name=="real" or name=="numerator" then return integer(x) end
      if name=="denominator" then return 1 end
      if name=="imag" then return 0 end
    end
    if k=="view" and name=="mapping" then return P.mapping_proxy(x.source) end
    if k=="generator" then
      if name=="gi_code" then return x.code end
      if name=="gi_frame" then return x.state=="closed" and N or x.frame or N end
      if name=="__name__" then return x.name end
      if name=="__qualname__" then return x.qualname end
      if name=="gi_yieldfrom" then return x.delegate or N end
      if name=="gi_running" then return x.state=="running" end
      if name=="gi_suspended" then return x.state=="suspended" end
    end
    if k=="range" and (name=="start" or name=="stop" or name=="step") then return x[name] end
    if k=="slice" then
      if name=="start" then return x.lo end
      if name=="stop" then return x.hi end
      if name=="step" then return x.step end
    end
    if k=="traceback" then
      if name=="tb_lineno" then return x.line end
      if name=="tb_frame" then return x.frame end
      if name=="tb_next" then return x.next end
    elseif k=="frame" then
      if name=="f_code" then return x.code end
      if name=="f_globals" then return x.context.globals end
      if name=="f_back" then return x.parent or x.caller or N end
      if name=="f_locals" then return P.frame_locals(x) end
      if name=="f_builtins" then return x.context.builtins end
      if name=="f_lineno" then return x.line end
    elseif k=="code" then
      if name=="co_name" then return x.name end
      if name=="co_qualname" then return x.qualname or x.name end
      if name=="co_argcount" then return x.argcount or 0 end
      if name=="co_posonlyargcount" then return x.posonly or 0 end
      if name=="co_kwonlyargcount" then return x.kwonly or 0 end
      if name=="co_flags" then return (x.flags or 0) | (x.future_flags or 0) end
      if name=="co_filename" then return x.filename end
      if name=="co_firstlineno" then return x.firstline end
      if name=="co_cellvars" then return x.cells end
      if name=="co_freevars" then return x.free end
      if name=="co_varnames" then return x.fields end
      if name=="co_nlocals" then return x.fields.n end
      if x.info then
        local value = R.need("python/codeattrs")(P,x,name)
        if value ~= nil then return value end
      end
    end
    if k=="bound" and name=="__self__" then return x.receiver end
    if k=="bound" and name=="__func__" then return x.fn end
    if k=="bound" then return P.attr(x.fn,name) end
    if k=="function" then
      local value=P.function_attr(x,name)
      if value~=nil then return value end
    end
    if name=="__name__" and type(x)=="table" and x.name then return x.name end
    local method
    if k=="generator" then method=P.gen_attr(x,name)
    elseif k=="iterator" then method=P.iterator_attr(x,name)
    else method=P.method(x,name) end
    if method then
      method.receiver,method.method=x,name
      return method
    end
    local cls=typeof(x)
    if kind(cls)=="class" and cls.layout and cls~=B.type then
      local item=P.primitive_method(cls,x,name)
      if item~=nil then return item end
    end
    P.missing_field(x, name)
  end
  local function read_attr(x,name,default)
    local raw=P.payload(name)
    if type(raw)~="string" then fail("TypeError", P.bad_attribute_name(name)) end
    local ok,result=pcall(P.attr,x,kind(x)=="instance" and name or raw)
    if ok then return result end
    if default~=nil and type(result)=="table" and result.python and P.matches(result,B.AttributeError) then
      return default
    end
    error(result,0)
  end
  builtin("vars",0,1,function(obj)
    if obj==nil then return P.locals() end
    local missing={}
    local namespace=read_attr(obj,"__dict__",missing)
    if namespace==missing then fail("TypeError","vars() argument must have __dict__ attribute") end
    return namespace
  end)
  builtin("getattr",2,3,read_attr)
  builtin("hasattr",2,2,function(x,name)
    local missing={}
    return read_attr(x,name,missing)~=missing
  end)
  builtin("setattr",3,3,function(x,name,value)
    P.setattr(x,name,value)
    return N
  end)
  builtin("delattr",2,2,function(x,name)
    P.delattr(x,name)
    return N
  end)
end

return M
