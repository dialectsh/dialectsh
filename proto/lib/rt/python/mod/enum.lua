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
    if #a~=2 or #k>0 or P.kind(a[1])~="class" or not a[1].members then
      if #a~=2 or #k>0 then P.bad_call(a,k,2,2) end
      P.fail("TypeError",P.repr(a[1]).." is not an enumeration")
    end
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
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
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
    if cls.layout == B.tuple then obj.storage=P.payload(v) end
    if cls.layout == B.float then obj.storage = H.call(B.float,v) end
    if cls.layout == B.str then
      if type(v)~="string" then P.fail("TypeError", P.repr(v).." is not a string") end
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
    for _,pair in ipairs(cls.value_aliases or {}) do
      if P.eq(pair[1],v) then return pair[2] end
    end
  end
  local combine=R.need("python/enum_flags")(P,G,H,member,find,meta,flags)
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
    if cls.members and P.lookup(cls.members,key) then
      P.fail("AttributeError",(a[3]==nil and "cannot delete member " or "cannot reassign member ")..P.repr(key))
    end
    return P.class_write(cls,key,a[3])
  end
  meta.__setattr__,meta.__delattr__=nativeMethod(write),nativeMethod(write)
  meta.__iter__ = nativeMethod(function(a) return P.iter_object(a[1].canonical) end)
  meta.__len__ = nativeMethod(function(a) return a[1].canonical.n end)
  meta.__getitem__ = nativeMethod(function(a) return P.get(a[1].members,a[2]) end)
  meta.__members__ = H.call(B.property,P.native(function(a) return P.mapping_proxy(a[1].members) end))
  meta.__repr__ = nativeMethod(function(a)
    return (P.issubclass(a[1],G.Flag) and "<flag '" or "<enum '")..a[1].name.."'>"
  end)
  local redirect=P.class("property",{B.property},{
    __get__=nativeMethod(function(a,k)
      if a[2]==N then return a[1].member end
      if a[1].inherited then return P.attr(P.super(a[1].member.cls,a[2]),a[1].inherited) end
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
        elseif P.kind(prop)=="function" or P.kind(prop)=="native" or P.special(prop,"__get__") then
          local field=H.call(redirect)
          field.member,field.inherited=obj,key
          return P.class_write(cls,key,field)
        end
        break
      end
    end
    P.class_write(cls,key,obj)
  end
  common._add_alias_=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","name"})
    local cls,key=o.self.cls,o.name
    if type(key)~="string" then P.fail("TypeError", P.must_be("name","str",key)) end
    local old=P.lookup(cls.members,key)
    if old and old~=o.self then P.fail("NameError",key.." is already bound") end
    if not old then
      expose(cls,key,o.self)
      P.set(cls.members,key,o.self)
    end
    return N
  end)
  common._add_value_alias_=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","value"})
    local cls=o.self.cls
    local old=find(cls,o.value)
    if old and old~=o.self then P.fail("ValueError",P.repr(o.value).." is already bound") end
    if not old then
      cls.value_aliases=cls.value_aliases or {}
      table.insert(cls.value_aliases,{o.value,o.self})
    end
    return N
  end)
  meta.__call__ = nativeMethod(function(a,kw)
    local cls,v = a[1],a[2]
    local opts=H.options(kw)
    if #a>2 and P.length(cls.members)>0 then
      v=P.tuple({table.unpack(a,2)})
    elseif P.length(cls.members)==0 and type(v) == "string" then
      if #a>3 or a[3]~=nil and opts.names~=nil then
        P.fail("TypeError",
          #a>3 and "too many arguments for the names of a new enumeration" or "got multiple values for argument 'names'")
      end
      for key in pairs(opts) do
        if key~="names" and key~="type" and key~="module" and key~="qualname" and key~="boundary" and key~="start" then
          P.fail("TypeError","unexpected keyword argument "..P.repr(key))
        end
      end
      local names,values = a[3],P.dict()
      if names==nil then names=opts.names end
      if names==nil then names=P.list({}) end
      if math.type(names)=="integer" or P.isinstance(names,B.int) then P.fail("TypeError",P.repr(P.typeof(names).name).." object is not iterable") end
      if type(names) == "string" then names = H.method((names:gsub(","," ")),"split") end
      local index = H.options(kw).start or 1
      local generator=H.get(cls,"_generate_next_value_")
      local prior={}
      for k in P.iter(names) do
        if P.kind(P.payload(names)) == "dict" then P.set(values,k,P.get(names,k))
        elseif P.kind(k) == "tuple" then P.set(values,k.data[1],k.data[2])
        else
          local value=index
          if generator~=N then value=H.call(generator,k,opts.start or 1,#prior,P.list({table.unpack(prior)}))
          elseif P.issubclass(cls,G.StrEnum) then value=H.method(k,"lower") end
          prior[#prior+1]=value
          P.set(values,k,value)
          index = P.issubclass(cls,G.Flag) and index*2 or index+1
        end
      end
      local bases=opts.type and opts.type~=N and {opts.type,cls} or {cls}
      if opts.qualname and opts.qualname~=N then P.set(values,"__qualname__",opts.qualname) end
      if opts.module and opts.module~=N then P.set(values,"__module__",opts.module) end
      local keys=opts.boundary and {{"boundary",opts.boundary}} or {}
      return P.call(G.EnumType,{v,P.tuple(bases),values},keys)
    end
    if v == nil then
      P.fail("TypeError", "EnumType.__call__() missing 1 required positional argument: 'value'")
    end
    if P.length(cls.members)==0 then P.fail("TypeError",P.repr(cls).." has no members") end
    local x = find(cls,v)
    if x then return x end
    local missing=H.get(cls,"_missing_")
    if missing~=N then
      local ok,result=pcall(H.call,missing,v)
      if ok and P.isinstance(result,cls) then
        if result.label==nil then
          result.label=P.read_attribute(result,"_name_")
          result.value=P.read_attribute(result,"_value_")
        end
        return result
      end
      local invalid=P.make_exception(B.ValueError,{P.repr(v).." is not a valid "..cls.name})
      if ok and result==N then P.raise(invalid) end
      if ok then result=P.make_exception(B.TypeError,{"error in "..cls.name.."._missing_: returned "..P.repr(result)}) end
      if P.is_exception(result) then result.context=invalid end
      error(result,0)
    end
    local source
    if P.issubclass(cls,G.IntFlag) and P.isinstance(v,G.IntFlag) then
      source,v=v.cls,v.value
    end
    if P.issubclass(cls,G.Flag) and P.ints.isint(v) and cls.combos then return combine(cls,v,source) end
    P.fail("ValueError",P.repr(v).." is not a valid "..cls.name)
  end)
  local bind=R.need("python/testargs")(P)
  local function wrapped(key,edge)
    local n=#edge
    return #key>2*n and key:sub(1,n)==edge and key:sub(-n)==edge
      and key:sub(n+1,n+1)~="_" and key:sub(-n-1,-n-1)~="_"
  end
  local function private(cls,key)
    local prefix="_"..cls.."__"
    return key:sub(1,#prefix)==prefix and key:sub(-2)~="__"
  end
  local function descriptor(obj)
    return H.call(B.hasattr,obj,"__get__") or H.call(B.hasattr,obj,"__set__") or H.call(B.hasattr,obj,"__delete__")
  end
  for name,edge in pairs({_is_dunder="__",_is_sunder="_"}) do
    G[name]=P.native(function(a,k)
      local key=bind(a,k,"name",1).name
      if type(key)~="string" then
        P.fail("TypeError", "'"..P.type_name(key).."' object is not subscriptable")
      end
      return wrapped(key,edge)
    end)
  end
  G._is_private=P.native(function(a,k)
    local o=bind(a,k,"cls_name name",2)
    if type(o.cls_name)~="string" or type(o.name)~="string" then
      P.fail("TypeError",
        P.must_be(type(o.name)~="string" and "name" or "cls_name","str",type(o.name)~="string" and o.name or o.cls_name))
    end
    return private(o.cls_name,o.name)
  end)
  G._is_descriptor=P.native(function(a,k) return descriptor(bind(a,k,"obj",1).obj) end)
  local memberBuilder,resolver=R.need("python/enum_members")(P,G,H,member,find,expose)
  local validateNamespace,isMember=R.need("python/enum_namespace")(P,G,H,meta,wrapped,private,descriptor,resolver)
  local function configureMembers(cls,opts)
    local mixin,direct=B.object,false
    for _,parent in ipairs(cls.bases) do
      local data=parent.namespace._member_type_
      if not parent.members then
        direct=true
        for _,base in ipairs(parent.mro) do
          if base==B.object then break end
          if base.layout or base.namespace.__new__ or base.namespace.__dataclass_fields__ then
            data=parent
            break
          end
        end
      end
      if data and data~=B.object then
        if mixin~=B.object and mixin~=data then P.fail("TypeError","too many data types for "..cls.name) end
        mixin=data
      end
    end
    local ns=cls.namespace
    ns._value_repr_=mixin~=B.object and P.attr(mixin,"__repr__") or N
    if direct and mixin~=B.object then
      local minimal=P.issubclass(cls,G.ReprEnum) or P.issubclass(cls,G.IntEnum)
        or P.issubclass(cls,G.IntFlag) or P.issubclass(cls,G.StrEnum)
      ns.__reduce_ex__=ns.__reduce_ex__ or common.__reduce_ex__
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
    if P.issubclass(cls,G.Flag) then
      local inherited=P.attr(cls,"_boundary_")
      ns._boundary_=opts.boundary and opts.boundary~=N and opts.boundary or inherited
      ns._singles_mask_,ns._flag_mask_,ns._all_bits_=0,0,0
      if direct then
        for key,fn in pairs(flags) do
          if key=="__invert__" or key:match("^__r?[aox]") then ns[key]=ns[key] or fn end
        end
      end
    end
    cls.members,cls.canonical,cls.mask,cls.combos = P.dict(),P.list({}),0,{}
    cls.namespace._member_map_=cls.members
    cls.namespace._member_names_=P.list({})
    return mixin
  end


  meta.__new__ = P.native(function(a,kw)
    validateNamespace(a[4],a[2])
    local enumBase,lastBase
    for parent in P.iter(a[3]) do
      lastBase=parent
      if parent.members then
        enumBase=true
        if parent.canonical.n>0 then
          P.fail("TypeError","<enum '"..a[2].."'> cannot extend <enum '"..parent.name.."'>")
        end
      end
    end
    if enumBase and not lastBase.members then
      P.fail("TypeError","new enumerations must end with an enum base")
    end
    local opts=H.options(kw)
    local cls = P.call(B.type.namespace.__new__,a,{})
    local mixin=configureMembers(cls,opts)
    local addMember=memberBuilder(cls,mixin)
    for key in P.iter(a[4]) do
      local v = P.get(a[4],key)
      if key=="_generate_next_value_" then addMember(key,v)
      elseif G.nonmember and P.isinstance(v,G.nonmember) then
        P.setattr(cls,key,v.attrs.value)
      elseif isMember(cls.name,key,v) then
        if G.member and P.isinstance(v,G.member) then v=v.attrs.value end
        addMember(key,v)
      end
    end
    local order=P.lookup(P.payload(a[4]),"_order_")
    if order~=nil then
      local names={}
      if type(order)=="string" then
        for name in order:gmatch("[^,%s]+") do names[#names+1]=name end
      else
        for name in P.iter(order) do names[#names+1]=name end
      end
      local filtered={}
      for _,name in ipairs(names) do
        local item=P.lookup(cls.members,name)
        if item==nil or item.label==name and
            (not P.issubclass(cls,G.Flag) or item.value~=N and not P.ints.negative(item.value) and P.ints.bit_count(item.value)==1) then
          filtered[#filtered+1]=name
        end
      end
      if not P.eq(P.list(filtered),cls.namespace._member_names_) then
        P.fail("TypeError","member order does not match _order_")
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
  defineClass("StrEnum",{B.str,G.Enum},{__repr__=common.__repr__,__str__=value_str,__format__=value_format})
  integer("IntEnum",G.Enum)
  integer("IntFlag",G.Flag)
  G.property=B.property
  defineClass("ReprEnum",{G.Enum},{})
  local function constants(name,values)
    local d=P.dict()
    for _,pair in ipairs(values) do P.set(d,pair[1],pair[2]) end
    local cls=P.call(G.StrEnum,{name,d},{{"module","enum"}})
    G[name]=cls
    for _,pair in ipairs(values) do G[pair[1]]=P.get(cls,pair[1]) end
  end
  constants("FlagBoundary",{{"STRICT","strict"},{"CONFORM","conform"},{"EJECT","eject"},{"KEEP","keep"}})
  G.Flag.namespace._boundary_=G.STRICT
  G.IntFlag.namespace._boundary_=G.KEEP
  constants("EnumCheck",{{"UNIQUE","one name per value"},{"CONTINUOUS","no skipped integer values"},
    {"NAMED_FLAGS","multi-flag aliases may not contain unnamed flags"}})
  R.need("python/enum_verify")(P,G,H)
  for _,name in ipairs({"member","nonmember"}) do
    G[name]=H.class(name,{__init__=nativeMethod(function(a)
      if #a~=2 then P.bad_call(a, nil, 2, 2) end
      a[1].attrs.value=a[2]
      return N
    end)})
  end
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
  G.pickle_by_global_name=nativeMethod(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    return P.attr(a[1],"_name_")
  end)
  G._reduce_ex_by_global_name=G.pickle_by_global_name
  G.pickle_by_enum_name=nativeMethod(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    return P.tuple({B.getattr,P.tuple({P.typeof(a[1]),P.attr(a[1],"_name_")})})
  end)
  G._make_class_unpicklable=P.native(function(a,k)
    local target=bind(a,k,"obj",1).obj
    local put=P.kind(P.payload(target))=="dict" and P.set or P.setattr
    put(target,"__reduce_ex__",nativeMethod(function(args)
      P.fail("TypeError", "cannot pickle "..P.repr(args[1]))
    end))
    put(target,"__module__","<unknown>")
    return N
  end)
  local function publish(cls,mod)
    for name in P.iter(cls.members) do P.setattr(mod,name,P.get(cls.members,name)) end
  end
  local function globalName(x)
    return x.label==N and x.cls.name.."("..P.show(x.value)..")" or x.label
  end
  G.global_str=nativeMethod(function(a) return globalName(a[1]) end)
  local function prefix(x)
    return P.attr(x.cls,"__module__"):match("[^.]+$").."."
  end
  G.global_enum_repr=nativeMethod(function(a)
    return prefix(a[1])..globalName(a[1])
  end)
  G.global_flag_repr=nativeMethod(function(a)
    local x=a[1]
    if x.label==N then return prefix(x)..globalName(x) end
    local parts={}
    for part in x.label:gmatch("[^|]+") do
      parts[#parts+1]=part:match("^%d+$") and part or prefix(x)..part
    end
    return table.concat(parts,"|")
  end)
  G.__all__=P.list({"EnumType","EnumMeta","EnumDict","Enum","IntEnum","StrEnum","Flag","IntFlag",
    "ReprEnum","auto","unique","property","verify","member","nonmember","FlagBoundary","STRICT",
    "CONFORM","EJECT","KEEP","global_flag_repr","global_enum_repr","global_str","global_enum",
    "EnumCheck","CONTINUOUS","NAMED_FLAGS","UNIQUE","pickle_by_global_name","pickle_by_enum_name"})
  G.global_enum=P.native(function(a,k)
    local o=bind(a,k,"cls update_str",1)
    local cls=o.cls
    local module=P.attr(cls,"__module__")
    local mod=P.get(P.modules,module)
    local update=o.update_str~=nil and P.truth(o.update_str)
    P.class_write(cls,"__repr__",P.issubclass(cls,G.Flag) and G.global_flag_repr or G.global_enum_repr)
    if update or not (P.issubclass(cls,G.IntEnum) or P.issubclass(cls,G.IntFlag) or P.issubclass(cls,G.StrEnum) or P.issubclass(cls,G.ReprEnum)) then
      P.class_write(cls,"__str__",G.global_str)
    end
    publish(cls,mod)
    return cls
  end)
  common._convert_=H.call(B.classmethod,P.native(function(a,k)
    local o=bind(a,k,"cls name module filter source boundary as_global",4,5)
    if type(o.name)~="string" or type(o.module)~="string" or not H.call(B.callable,o.filter) then
      P.fail("TypeError",
        type(o.name)~="string" and P.must_be("name","str",o.name) or type(o.module)~="string" and P.must_be("module","str",o.module) or "'"..P.type_name(o.filter).."' object is not callable")
    end
    local global=o.as_global~=nil and P.truth(o.as_global)
    local mod=P.get(P.modules,o.module)
    local source=o.source
    if source==nil or source==N then source=mod end
    local fields=P.attr(source,"__dict__")
    local selected={}
    for key in P.iter(fields) do
      if P.truth(H.call(o.filter,key)) then selected[#selected+1]=P.tuple({P.get(fields,key),key}) end
    end
    local ok,ordered=pcall(H.call,B.sorted,P.list(selected))
    if not ok then
      if not P.matches(ordered,B.TypeError) then error(ordered,0) end
      table.sort(selected,function(x,y) return x.data[2]<y.data[2] end)
      ordered=P.list(selected)
    end
    local values=P.dict()
    for pair in P.iter(ordered) do P.set(values,pair.data[2],pair.data[1]) end
    local kw={{"module",o.module}}
    if o.boundary~=nil and o.boundary~=N then kw[#kw+1]={"boundary",o.boundary} end
    local cls=P.call(o.cls,{o.name,values},kw)
    if global then H.call(G.global_enum,cls) else publish(cls,mod) end
    P.setattr(mod,o.name,cls)
    return cls
  end))
end
return M
