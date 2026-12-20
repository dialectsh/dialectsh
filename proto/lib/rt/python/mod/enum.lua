-- SPDX-License-Identifier: MIT
-- Python imports enum for enum class creation and member lookup.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local meta,common,flags = {},{},{}
  G.EnumType = P.class("EnumType",{B.type},meta)
  G.EnumMeta = G.EnumType
  G.auto = H.class("auto",{})
  local lookup=P.native(function(a,k)
    if #a~=2 or #k>0 or P.kind(a[1])~="class" or not a[1].members then P.fail("TypeError") end
    if a[1].constructing then
      P.fail("TypeError","do not use `super().__new__; call the appropriate __new__ directly")
    end
    return H.call(a[1],a[2])
  end)
  local function defineClass(name,bases,ns)
    local cls = P.class(name,bases,ns,nil,G.EnumType)
    cls.members,cls.canonical,cls.mask = P.dict(),P.list({}),0
    ns.__new__=lookup
    ns._member_type_ = cls.layout or B.object
    ns._new_member_ = P.attr(ns._member_type_,"__new__")
    G[name] = cls
  end
  defineClass("Enum",{},common)
  defineClass("Flag",{G.Enum},flags)
  common.__init_subclass__=H.call(B.classmethod,P.native(function(a,k)
    return P.call(B.object.namespace.__init_subclass__,{},k)
  end))
  local function property(key)
    return H.call(B.property,P.native(function(a) return a[1][key] end))
  end
  common.name,common.value = property("label"),property("value")
  common.__repr__ = nativeMethod(function(a)
    local x = a[1]
    if x.label==nil then P.fail("AttributeError","_name_") end
    local suffix = x.label ~= N and "."..x.label or ""
    return "<"..x.cls.name..suffix..": "..P.repr(x.value)..">"
  end)
  common.__str__ = nativeMethod(function(a)
    local x = a[1]
    if x.label==nil then P.fail("AttributeError","_name_") end
    if x.label == N then return x.cls.name.."("..P.show(x.value)..")" end
    return x.cls.name.."."..x.label
  end)
  common.__format__=nativeMethod(function(a) return H.call(B.format,P.show(a[1]),a[2]) end)
  local value_str=nativeMethod(function(a) return P.show(a[1].value) end)
  local value_format=nativeMethod(function(a)
    if a[2]=="" then return P.show(a[1]) end
    return H.call(B.format,a[1].value,a[2])
  end)
  common.__copy__ = nativeMethod(function(a) return a[1] end)
  common.__deepcopy__ = common.__copy__
  common.__reduce_ex__ = nativeMethod(function(a,k)
    if #a~=2 or #k>0 then P.fail("TypeError") end
    return P.tuple({a[1].cls,P.tuple({a[1].value})})
  end)
  local function integer(name,parent)
    local ns = {__repr__=common.__repr__,__str__=value_str,__format__=value_format}
    if parent == G.Flag then
      for k,v in pairs(flags) do ns[k] = v end
    end
    defineClass(name,{B.int,parent},ns)
  end
  local function member(cls,key,v)
    local obj = P.instance(cls)
    local mixin=cls.namespace._member_type_
    if mixin and mixin~=B.object and P.kind(v)=="instance" then
      for name,item in pairs(v) do
        if name~="cls" then obj[name]=item end
      end
    elseif mixin==B.float then obj.storage=v end
    obj.label,obj.value = key,v
    obj.attrs._name_,obj.attrs._value_=key,v
    if cls.layout == B.int then obj.storage = P.integer(v) end
    if cls.layout == B.float then obj.storage = H.call(B.float,v) end
    if cls.layout == B.str then
      if type(v)~="string" then P.fail("TypeError") end
      obj.storage = v
    end
    return obj
  end
  local function find(cls,v)
    if P.isinstance(v,cls) then return v end
    for key in P.iter(cls.members) do
      local x = P.get(cls.members,key)
      if P.eq(x.value,v) then return x end
    end
  end
  local function components(cls,v)
    local items = {}
    for x in P.iter(cls.canonical) do
      if x.value & v ~= 0 then items[#items+1] = x end
    end
    return items
  end
  meta.__bool__=nativeMethod(function() return true end)
  local function directory(cls,obj)
    local names=P.dict()
    local function add(name) P.set(names,name,true) end
    local mixin=cls.namespace._member_type_
    if mixin~=B.object then
      for name in P.iter(H.call(B.dir,mixin)) do add(name) end
    end
    local fields="__class__ __doc__ __module__ "
    if obj then
      fields=fields.."__eq__ __hash__ name value"
      for _,parent in ipairs(cls.mro) do
        for key in pairs(parent.namespace) do
          local field=parent.namespace[key]
          if key:sub(1,1)~="_" and (not P.has(cls.members,key) or P.isinstance(field,B.property)) then add(key) end
        end
      end
      for key in P.iter(P.attribute_dict(obj)) do
        if key:sub(1,1)~="_" then add(key) end
      end
    else
      fields=fields.."__contains__ __getitem__ __iter__ __len__ __members__ __name__ __qualname__"
      if cls.namespace._new_member_~=B.object.namespace.__new__ then add("__new__") end
      if P.attr(cls,"__init_subclass__")~=B.object.namespace.__init_subclass__ then add("__init_subclass__") end
      for item in P.iter(cls.canonical) do add(item.label) end
    end
    for name in fields:gmatch("%S+") do add(name) end
    return H.call(B.sorted,names)
  end
  meta.__dir__=nativeMethod(function(a) return directory(a[1]) end)
  common.__dir__=nativeMethod(function(a) return directory(a[1].cls,a[1]) end)
  meta.__reversed__=nativeMethod(function(a) return H.call(B.reversed,a[1].canonical) end)
  local function write(a)
    local cls,key=a[1],a[2]
    if cls.members and P.lookup(cls.members,key) then P.fail("AttributeError",key) end
    return P.class_write(cls,key,a[3])
  end
  meta.__setattr__,meta.__delattr__=nativeMethod(write),nativeMethod(write)
  meta.__iter__ = nativeMethod(function(a) return P.iter_object(a[1].canonical) end)
  meta.__len__ = nativeMethod(function(a) return a[1].canonical.n end)
  meta.__getitem__ = nativeMethod(function(a) return P.get(a[1].members,a[2]) end)
  meta.__contains__ = nativeMethod(function(a)
    local cls,v=a[1],a[2]
    if find(cls,v) then return true end
    if not P.issubclass(cls,G.Flag) or not cls.combos or math.type(v)~="integer" then return false end
    local policy=cls.namespace._boundary_
    if policy==G.KEEP or policy==G.CONFORM then return true end
    if v<0 then
      local bits=cls.mask
      for shift=0,5 do bits=bits | (bits >> (1 << shift)) end
      if v < ~bits then return false end
      v=v & bits
    end
    return v & ~cls.mask==0
  end)
  meta.__members__ = H.call(B.property,P.native(function(a) return P.mapping_proxy(a[1].members) end))
  meta.__repr__ = nativeMethod(function(a)
    return (P.issubclass(a[1],G.Flag) and "<flag '" or "<enum '")..a[1].name.."'>"
  end)
  local redirect=P.class("property",{B.property},{
    __get__=nativeMethod(function(a,k)
      if a[2]==N then return a[1].member end
      return P.call(B.property.namespace.__get__,a,k)
    end)
  })
  local function expose(cls,key,obj)
    for i=2,#cls.mro do
      local prop=cls.mro[i].namespace[key]
      if prop~=nil then
        if P.isinstance(prop,B.property) then
          local field=H.call(redirect,prop.getter,prop.setter,prop.deleter)
          field.member=obj
          return P.class_write(cls,key,field)
        end
        break
      end
    end
    P.class_write(cls,key,obj)
  end
  meta.__call__ = nativeMethod(function(a,kw)
    local cls,v = a[1],a[2]
    local opts=H.options(kw)
    if (a[3] or opts.type or cls.canonical.n==0) and type(v) == "string" then
      local names,values = a[3] or P.list({}),P.dict()
      if type(names) == "string" then names = H.method((names:gsub(","," ")),"split") end
      local index = H.options(kw).start or 1
      local generator=H.get(cls,"_generate_next_value_")
      local prior={}
      for k in P.iter(names) do
        if P.kind(names) == "dict" then P.set(values,k,P.get(names,k))
        elseif P.kind(k) == "tuple" then P.set(values,k.data[1],k.data[2])
        else
          local value=index
          if generator~=N then value=H.call(generator,k,opts.start or 1,#prior,P.list({table.unpack(prior)})) end
          prior[#prior+1]=value
          P.set(values,k,value)
          index = P.issubclass(cls,G.Flag) and index*2 or index+1
        end
      end
      local bases=opts.type and {opts.type,cls} or {cls}
      if opts.module then P.set(values,"__module__",opts.module) end
      local keys=opts.boundary and {{"boundary",opts.boundary}} or {}
      return P.call(G.EnumType,{v,P.tuple(bases),values},keys)
    end
    if v == nil then P.fail("TypeError") end
    if P.length(cls.members)==0 then P.fail("TypeError",P.repr(cls).." has no members") end
    local x = find(cls,v)
    if x then return x end
    if P.issubclass(cls,G.Flag) and math.type(v) == "integer" then
      if v < 0 then v = v & cls.mask end
      if cls.combos[v] then return cls.combos[v] end
      local extra = v & ~cls.mask
      local boundary=cls.namespace._boundary_
      if extra~=0 and boundary==G.EJECT then return v end
      if extra~=0 and boundary==G.CONFORM then return H.call(cls,v & cls.mask) end
      if extra == 0 or boundary==G.KEEP then
        local names = {}
        for i,part in ipairs(components(cls,v)) do names[i] = part.label end
        if extra ~= 0 and #names > 0 then names[#names+1] = tostring(extra) end
        x = member(cls,#names > 0 and table.concat(names,"|") or N,v)
        cls.combos[v] = x
        return x
      end
    end
    P.fail("ValueError",P.repr(v).." is not a valid "..cls.name)
  end)
  local function validateNamespace(namespace)
    local allowed={_generate_next_value_=true,_missing_=true,_ignore_=true,_order_=true,
      _numeric_repr_=true,_add_alias_=true,_add_value_alias_=true}
    for key in P.iter(namespace) do
      if key=="mro" or key=="" or key:match("^_[^_].*[^_]_$") and not allowed[key] and not key:match("^_repr_") then
        P.fail("ValueError","invalid enum name: "..key)
      end
    end
    local g=P.lookup(namespace,"_generate_next_value_")
    if P.kind(g)=="function" then P.set(namespace,"_generate_next_value_",H.call(B.staticmethod,g)) end
  end

  local function configureMembers(cls,opts)
    local mixin,direct=B.object,false
    for _,parent in ipairs(cls.bases) do
      if not parent.members then mixin,direct=parent,true
      elseif parent.namespace._member_type_ and parent.namespace._member_type_~=B.object then mixin=parent.namespace._member_type_ end
    end
    local ns=cls.namespace
    ns._value_repr_=mixin~=B.object and P.attr(mixin,"__repr__") or N
    if direct then
      local minimal=P.issubclass(cls,G.ReprEnum)
      ns.__repr__=ns.__repr__ or common.__repr__
      ns.__str__=ns.__str__ or (minimal and value_str or common.__str__)
      ns.__format__=ns.__format__ or (minimal and value_format or common.__format__)
    end
    cls.namespace._member_type_=mixin
    if ns.__new__ then cls.member_new=P.attr(cls,"__new__")
    else
      for _,parent in ipairs(cls.bases) do
        if parent.member_new then
          cls.member_new=parent.member_new
          break
        end
      end
    end
    ns._new_member_=cls.member_new or P.attr(mixin,"__new__")
    ns.__new__=lookup
    cls.namespace._boundary_=opts.boundary or (cls.layout==B.int and G.KEEP or G.STRICT)
    cls.members,cls.canonical,cls.mask,cls.combos = P.dict(),P.list({}),0,{}
    cls.namespace._member_map_=cls.members
    cls.namespace._member_names_=P.list({})
    return mixin
  end

  local function memberBuilder(cls,mixin)
    local flag = P.issubclass(cls,G.Flag)
    local generated,history={},{}
    local generator=H.get(cls,"_generate_next_value_")
    local nextvalue = 1
    local function resolveAuto(key,token)
      local v
      if generated[token]~=nil then v=generated[token]
      elseif generator~=N then v=H.call(generator,key,1,#history,P.list({table.unpack(history)}))
      elseif P.issubclass(cls,G.StrEnum) then v=key:lower()
      else v=nextvalue end
      generated[token]=v
      return v
    end

    local function constructMember(v)
      local custom,supplied
      if cls.member_new then
        local args=P.kind(v)=="tuple" and v.data or {v}
        cls.constructing=true
        custom=P.call(cls.member_new,{cls,table.unpack(args)},{})
        cls.constructing=nil
        if not P.isinstance(custom,cls) then P.fail("TypeError","invalid enum member") end
        supplied=P.read_attribute(custom,"_value_")
        if supplied~=nil then v=supplied end
      end
      return custom,supplied,v
    end

    local function registerMember(key,v,custom)
      local obj = find(cls,v)
      if not obj then
        if custom then
          obj=custom
          obj.label,obj.value=key,v
          P.write_attribute(obj,"_name_",key)
          P.write_attribute(obj,"_value_",v)
        else obj=member(cls,key,v) end
        if not flag or v > 0 and v & (v-1) == 0 then
          P.push(cls.canonical,obj)
          P.push(cls.namespace._member_names_,key)
        end
      end
      -- Aliases stay addressable by name. Only canonical members enter iteration.
      P.set(cls.members,key,obj)
      expose(cls,key,obj)
    end

    return function(key,v)
      if P.isinstance(v,G.auto) then v=resolveAuto(key,v) end
      local custom,supplied
      custom,supplied,v=constructMember(v)
      -- Future auto generators see the resolved value before mixin conversion.
      history[#history+1]=v
      if flag then
        v = P.index(v)
        cls.mask = cls.mask | v
        while nextvalue > 0 and nextvalue <= v do nextvalue = nextvalue << 1 end
      elseif math.type(v) == "integer" then nextvalue = math.max(nextvalue,v+1) end
      if supplied==nil and mixin~=B.object and not P.isinstance(v,mixin) then
        local args=P.kind(v)=="tuple" and v.data or {v}
        v=P.call(mixin,args,{})
      end
      registerMember(key,v,custom)
    end
  end

  meta.__new__ = P.native(function(a,kw)
    validateNamespace(a[4])
    local opts=H.options(kw)
    local cls = P.call(B.type.namespace.__new__,a,{})
    local mixin=configureMembers(cls,opts)
    local addMember=memberBuilder(cls,mixin)
    for key in P.iter(a[4]) do
      local v = P.get(a[4],key)
      local t = P.kind(v)
      if G.nonmember and P.isinstance(v,G.nonmember) then
        P.setattr(cls,key,v.attrs.value)
      elseif key:sub(1,1) ~= "_" and t ~= "function" and t ~= "native" and P.special(v,"__get__") == nil then
        if G.member and P.isinstance(v,G.member) then v=v.attrs.value end
        addMember(key,v)
      end
    end
    return cls
  end)
  G.unique = P.native(function(a)
    local cls,duplicates = a[1],{}
    for k in P.iter(cls.members) do
      local x = P.get(cls.members,k)
      if k ~= x.label then duplicates[#duplicates+1] = k.." -> "..x.label end
    end
    if #duplicates > 0 then P.fail("ValueError","duplicate values found in "..P.repr(cls)..": "..table.concat(duplicates,", ")) end
    return cls
  end)
  for key,op in pairs({__or__="BitOr",__and__="BitAnd",__xor__="BitXor"}) do
    flags[key] = nativeMethod(function(a)
      local x,y = a[1],a[2]
      if P.isinstance(y,x.cls) then y = y.value
      elseif x.cls.layout ~= B.int then return P.notimpl end
      return H.call(x.cls,P.bin(op,x.value,y))
    end)
    flags["__r"..key:sub(3)] = flags[key]
  end
  flags.__invert__ = nativeMethod(function(a) return H.call(a[1].cls,~a[1].value & a[1].cls.mask) end)
  flags.__bool__ = nativeMethod(function(a) return a[1].value ~= 0 end)
  flags.__contains__ = nativeMethod(function(a)
    if not P.isinstance(a[2],a[1].cls) then P.fail("TypeError") end
    return a[1].value & a[2].value == a[2].value
  end)
  flags.__iter__ = nativeMethod(function(a) return P.iter_object(P.list(components(a[1].cls,a[1].value))) end)
  flags.__len__ = nativeMethod(function(a) return #components(a[1].cls,a[1].value) end)
  defineClass("StrEnum",{B.str,G.Enum},{__repr__=common.__repr__,__str__=value_str,__format__=value_format})
  integer("IntEnum",G.Enum)
  integer("IntFlag",G.Flag)
  G.property=B.property
  defineClass("ReprEnum",{G.Enum},{})
  local function constants(name,values)
    local d=P.dict()
    for _,pair in ipairs(values) do P.set(d,pair[1],pair[2]) end
    local cls=H.call(G.StrEnum,name,d)
    G[name]=cls
    for _,pair in ipairs(values) do G[pair[1]]=P.get(cls,pair[1]) end
  end
  constants("FlagBoundary",{{"STRICT","strict"},{"CONFORM","conform"},{"EJECT","eject"},{"KEEP","keep"}})
  constants("EnumCheck",{{"UNIQUE","one name per value"},{"CONTINUOUS","no skipped integer values"},
    {"NAMED_FLAGS","multi-flag aliases may not contain unnamed flags"}})
  G._iter_bits_lsb=P.native(function(a)
    local v=P.index(a[1])
    if v<0 then P.fail("ValueError",v.." is not a positive integer") end
    local bits={}
    while v~=0 do
      bits[#bits+1]=v & -v
      v=v & (v-1)
    end
    return P.iter_object(P.list(bits))
  end)
  G.verify=P.native(function(checks)
    return P.native(function(a)
      local cls=a[1]
      local bits=0
      for x in P.iter(cls.canonical) do
        if math.type(x.value)=="integer" then bits=bits | x.value end
      end
      for _,check in ipairs(checks) do
        if check==G.UNIQUE then H.call(G.unique,cls)
        elseif check==G.NAMED_FLAGS and cls.mask & ~bits~=0 then
          P.fail("ValueError","unnamed flags in "..cls.name)
        elseif check==G.CONTINUOUS and cls.canonical.n>1 then
          local values={}
          for x in P.iter(cls.canonical) do values[#values+1]=P.index(x.value) end
          table.sort(values)
          for i=2,#values do
            local prev=values[i-1]
            if values[i]~=(P.issubclass(cls,G.Flag) and prev*2 or prev+1) then
              P.fail("ValueError","missing values in "..cls.name)
            end
          end
        end
      end
      return cls
    end)
  end)
  for _,name in ipairs({"member","nonmember"}) do
    G[name]=H.class(name,{__init__=nativeMethod(function(a)
      if #a~=2 then P.fail("TypeError") end
      a[1].attrs.value=a[2]
      return N
    end)})
  end
  G.EnumDict=P.class("EnumDict",{B.dict},{
    __init__=nativeMethod(function(a)
      a[1].attrs.member_names=P.list({})
      return N
    end),
    __setitem__=nativeMethod(function(a)
      local obj,key,v=table.unpack(a)
      if type(key)=="string" and key:sub(1,1)~="_" and not P.special(v,"__get__") then
        if P.lookup(obj.storage,key)~=nil then P.fail("TypeError") end
        P.push(obj.attrs.member_names,key)
      end
      P.set(obj.storage,key,v)
      return N
    end)
  })
  G._simple_enum=P.native(function(a,k)
    return P.native(function(args)
      local cls=args[1]
      local d=H.call(B.dict,P.attr(cls,"__dict__"))
      for _,key in ipairs({"__dict__","__weakref__"}) do H.method(d,"pop",key,N) end
      return P.call(G.EnumType,{cls.name,P.tuple({a[1]}),d},k)
    end)
  end)
  G._test_simple_enum=P.native(function(a)
    local x,y=a[1],a[2]
    if not P.eq(H.call(B.list,x.members),H.call(B.list,y.members)) then P.fail("TypeError","different member names") end
    for key in P.iter(x.members) do
      if not P.eq(P.get(x.members,key).value,P.get(y.members,key).value) then P.fail("TypeError","different values") end
    end
    return N
  end)
  G.global_enum=P.native(function(a)
    local cls=a[1]
    local mod=P.get(P.modules,P.attr(cls,"__module__"))
    for name in P.iter(cls.members) do P.setattr(mod,name,P.get(cls.members,name)) end
    return cls
  end)
end
return M
