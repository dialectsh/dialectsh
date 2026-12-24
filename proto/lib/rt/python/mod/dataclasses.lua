-- SPDX-License-Identifier: MIT
-- Python imports dataclasses for field processing and generated class methods.
local raiseDirect = R.need("python/mod/native-helpers").raiseDirect
local M = {}
function M.init(P, G)
  local bindOptions = R.need("python/testargs")(P)
  local H = R.need("python/stdlib")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  G._MISSING_TYPE = H.class("_MISSING_TYPE",{__module__="dataclasses"})
  local missing = H.call(G._MISSING_TYPE)
  G.MISSING = missing
  G.KW_ONLY = H.call(B.object)
  local options={"init","repr","eq","order","unsafe_hash","frozen","match_args","kw_only","slots","weakref_slot"}
  local defaults={init=true,repr=true,eq=true,match_args=true}
  G._DataclassParams=P.class("_DataclassParams",{},{
    __module__="dataclasses",
    __slots__=P.tuple(options),
    __repr__=P.checked_method(1,function(obj)
      local parts={}
      for i,key in ipairs(options) do parts[i]=key.."="..P.repr(P.attr(obj,key)) end
      return "_DataclassParams("..table.concat(parts,",")..")"
    end)
  })
  local function parameters(o)
    local result=P.instance(G._DataclassParams)
    for _,key in ipairs(options) do result.attrs[key]=H.optional(o[key],defaults[key] or false) end
    return result
  end
  local factory=P.instance(P.class("_HAS_DEFAULT_FACTORY_CLASS",{},{
    __repr__=nativeMethod(function() return "<factory>" end)
  }))
  local fieldKind=H.class("_FIELD_BASE",{
    __repr__=nativeMethod(function(a) return a[1].label end)
  })
  for _,name in ipairs({"_FIELD","_FIELD_INITVAR","_FIELD_CLASSVAR"}) do
    G[name]=P.instance(fieldKind)
    G[name].label=name
  end
  local rendering={}
  G.Field = H.class("Field",{
    __repr__=nativeMethod(function(a)
      local f=a[1]
      if rendering[f] then return "..." end
      rendering[f]=true
      local guard <close> = setmetatable({}, {__close=function() rendering[f]=nil end})
      local parts={}
      for key in ("name type default default_factory init repr hash compare metadata kw_only _field_type"):gmatch("%S+") do
        parts[#parts+1]=key.."="..P.repr(P.attr(f,key))
      end
      return "Field("..table.concat(parts,",")..")"
    end),
    __set_name__=nativeMethod(function(a,k)
      local o=bindOptions(a,k,"self owner name",3)
      P.set_descriptor_name(o.owner,o.name,P.attr(o.self,"default"))
      return N
    end)
  })
  G.FrozenInstanceError = P.class("FrozenInstanceError",{B.AttributeError},{})
  local Metadata=P.class("mappingproxy",{},{
    __len__=nativeMethod(function(a) return H.call(B.len,a[1].source) end),
    __getitem__=nativeMethod(function(a) return P.get(a[1].source,a[2]) end),
    __iter__=nativeMethod(function(a) return P.iter_object(a[1].source) end)
  })
  local function metadata(v)
    if v==N then v=P.dict() end
    local data=P.mapping_data(v) or P.payload(v)
    if P.kind(data)=="dict" then return P.mapping_proxy(data) end
    if not P.special(v,"__getitem__") or P.kind(data)=="list" or P.kind(data)=="tuple" then
      P.fail("TypeError","metadata must be a mapping")
    end
    local view=P.instance(Metadata)
    view.source=v
    return view
  end
  local function field(opts)
    local f = P.instance(G.Field)
    for _,key in ipairs({"name","type","_field_type"}) do P.write_attribute(f,key,N) end
    for k,v in pairs({default=missing,default_factory=missing,init=true,compare=true,repr=true,hash=N,kw_only=missing,metadata=P.dict()}) do
      if opts[k] ~= nil then v = opts[k] end
      if k=="metadata" then v=metadata(v) end
      P.write_attribute(f,k,v)
    end
    if P.attr(f,"default") ~= missing and P.attr(f,"default_factory") ~= missing then
      P.fail("ValueError","cannot specify both default and default_factory")
    end
    return f
  end
  G.field = P.native(function(a,kw)
    return field(bindOptions(a,kw,"default default_factory init repr hash compare metadata kw_only",0,0))
  end)
  local initvar={__module__="dataclasses"}
  G.InitVar=P.class("InitVar",{},initvar)
  initvar.__init__=P.checked_method(2,function(self,tp)
    self.attrs.type=tp
    return N
  end)
  initvar.__class_getitem__=H.call(B.classmethod,P.native(function(a)
    return H.call(a[1],a[2])
  end))
  initvar.__repr__=P.checked_method(1,function(self)
    local tp=self.attrs.type
    local text=P.is_type(tp) and P.attr(tp,"__name__") or P.repr(tp)
    return "dataclasses.InitVar["..text.."]"
  end)
  local function category(cls,tp)
    if type(tp)=="string" then
      local first=tp:match("^%s*([%w_]+)")
      local second=tp:match("^%s*[%w_]+%s*%.%s*([%w_]+)")
      local module=P.lookup(P.modules,cls.namespace.__module__ or "__main__")
      if not module or not first then return end
      tp=H.get(module,first)
      if second and type(tp)=="table" and tp.attributes and tp.module_name then tp=H.get(tp,second) end
    end
    if P.kind(tp)=="alias" then tp=tp.origin end
    if tp==G.KW_ONLY then return "keyword" end
    if tp==G.InitVar or P.isinstance(tp,G.InitVar) then return "init" end
    if P.kind(tp)=="class" and tp.typing_form and tp.name=="ClassVar" then return "class" end
  end
  local function fields(x,init)
    local d = H.get(x,"__dataclass_fields__")
    if d == N then P.fail("TypeError","must be called with a dataclass type or instance") end
    local result={}
    for f in P.iter(H.method(d,"values")) do
      if not f.category or init and f.category=="init" then result[#result+1]=f end
    end
    return result
  end
  G.fields = P.native(function(a) return P.tuple(fields(a[1])) end)
  local function isDataclass(cls)
    return H.get(cls,"__dataclass_fields__")~=N
  end
  G.is_dataclass = P.native(function(a,kw)
    local obj=bindOptions(a,kw,"obj",1).obj
    return isDataclass(P.is_type(obj) and obj or P.typeof(obj))
  end)
  local function validateOptions(cls,o)
    for _,key in ipairs(options) do
      if o[key] ~= nil then o[key] = P.truth(o[key]) end
    end
    local frozen=o.frozen or false
    if o.order and o.eq==false then P.fail("ValueError","eq must be true if order is true") end
    if P.truth(o.weakref_slot or false) and not P.truth(o.slots or false) then
      P.fail("TypeError","weakref_slot is True but slots is False")
    end
    local ns=cls.namespace
    if o.slots and ns.__slots__~=nil then P.fail("TypeError",cls.name.." already specifies __slots__") end
    local function conflict(key,ordering)
      if ns[key]~=nil then
        local hint=ordering and " Consider using functools.total_ordering" or ""
        P.fail("TypeError","Cannot overwrite attribute "..key.." in class "..cls.name..hint)
      end
    end
    if frozen then
      conflict("__setattr__")
      conflict("__delattr__")
    end
    if o.order then
      for _,key in ipairs({"__lt__","__le__","__gt__","__ge__"}) do conflict(key,true) end
    end
    local explicit=ns.__hash__~=nil and not (ns.__hash__==N and ns.__eq__~=nil)
    if explicit and o.unsafe_hash then conflict("__hash__") end
    return ns,frozen,explicit
  end

  local function collectFields(cls,o,frozen)
    local d = P.dict()
    for i = #cls.mro,2,-1 do
      local inherited = cls.mro[i].namespace.__dataclass_fields__
      if inherited then
        local parent=cls.mro[i].dataclass_frozen
        if parent~=nil and parent~=frozen then
          if parent then P.fail("TypeError","cannot inherit non-frozen dataclass from a frozen one") end
          P.fail("TypeError","cannot inherit frozen dataclass from a non-frozen one")
        end
        P.update(d,inherited)
      end
    end
    local annotations = P.attr(cls,"__annotations__")
    for name,value in pairs(cls.namespace) do
      if P.isinstance(value,G.Field) and not P.has(annotations,name) then
        P.fail("TypeError",P.repr(name).." is a field but has no type annotation")
      end
    end
    local keyword,marker=o.kw_only or false,false
    local replacements={}
    for k in P.iter(annotations) do
      local mode=category(cls,P.get(annotations,k))
      if mode=="keyword" then
        if marker then P.fail("TypeError",P.repr(k).." is KW_ONLY, but KW_ONLY has already been specified") end
        keyword,marker=true,true
      else
        local v=P.optional_attr(cls,k)
        if v~=nil and P.typeof(v)==P.member_type then v=nil end
        local f
        if P.isinstance(v,G.Field) then
          f=v
          v=P.attr(f,"default")
          replacements[k]=v
        else
          f=field({default=v})
        end
        local tag=P.kind(P.payload(v))
        if not mode and (tag=="dict" or tag=="list" or tag=="set"
            or P.optional_attr(P.typeof(v),"__hash__")==N) then
          P.fail("ValueError","mutable default "..P.repr(P.typeof(v)).." for field "..k.." is not allowed: use default_factory")
        end
        f.category=mode
        local marker=mode=="class" and G._FIELD_CLASSVAR or mode=="init" and G._FIELD_INITVAR or G._FIELD
        P.write_attribute(f,"_field_type",marker)
        if mode and P.attr(f,"default_factory")~=missing then P.fail("TypeError","field "..k.." cannot have a default factory") end
        if mode=="class" then
          if P.attr(f,"kw_only")~=missing then P.fail("TypeError","field "..k.." is a ClassVar but specifies kw_only") end
        elseif P.attr(f,"kw_only")==missing then
          P.write_attribute(f,"kw_only",keyword)
        end
        P.write_attribute(f,"name",k)
        P.write_attribute(f,"type",P.get(annotations,k))
        P.set(d,k,f)
      end
    end
    for name,value in pairs(replacements) do
      if value==missing then P.delattr(cls,name) else P.setattr(cls,name,value) end
    end
    cls.dataclass_frozen=frozen
    P.setattr(cls,"__dataclass_fields__",d)
    local spec,positional,optional = {},{},false
    for _,f in ipairs(fields(cls,true)) do
      local t = {initvar=f.category=="init"}
      for k in P.iter(P.attribute_dict(f)) do t[k] = P.attr(f,k) end
      for _,key in ipairs({"init","repr","compare","kw_only"}) do t[key] = P.truth(t[key]) end
      if t.initvar then t.compare,t.repr=false,false end
      spec[#spec+1] = t
      if t.init and not t.kw_only then
        positional[#positional+1] = t.name
        if t.default ~= missing or t.default_factory ~= missing then optional = t.name
        elseif optional then P.fail("TypeError","non-default argument '"..t.name.."' follows default argument "..P.repr(optional)) end
      end
    end
    return d,spec,positional
  end

  local function slotted(cls,spec,weak)
    local inherited,names={},{}
    for i=2,#cls.mro do
      local base=cls.mro[i]
      local slots=base.namespace.__slots__
      if base.weakref then inherited.__weakref__=true end
      if type(slots)=="string" then inherited[slots]=true
      elseif slots~=nil then
        if H.call(B.iter,slots)==slots then P.fail("TypeError","Slots of '"..base.name.."' cannot be determined") end
        for key in P.iter(slots) do inherited[key]=true end
      end
    end
    local body=H.call(B.dict,P.attr(cls,"__dict__"))
    P.pop(body,"__dict__",N)
    P.pop(body,"__weakref__",N)
    for _,t in ipairs(spec) do
      if not t.initvar then
        P.pop(body,t.name,N)
        if not inherited[t.name] then names[#names+1]=t.name end
      end
    end
    if weak and not inherited.__weakref__ then names[#names+1]="__weakref__" end
    P.set(body,"__slots__",P.tuple(names))
    P.set(body,"__qualname__",cls.qualname)
    local result=H.call(P.typeof(cls),cls.name,P.attr(cls,"__bases__"),body)
    result.dataclass_frozen=cls.dataclass_frozen
    return result
  end

  G._dataclass_getstate=nativeMethod(function(a)
    local values={}
    for _,f in ipairs(fields(a[1])) do values[#values+1]=P.attr(a[1],P.attr(f,"name")) end
    return P.list(values)
  end)
  G._dataclass_setstate=nativeMethod(function(a)
    local nextValue=P.iter(a[2])
    for _,f in ipairs(fields(a[1])) do
      local value=nextValue()
      if value==nil then break end
      H.method(B.object,"__setattr__",a[1],P.attr(f,"name"),value)
    end
    return N
  end)

  local function installInitializer(cls,ns,install,d,spec,positional,slots)
    local prefix=P.attr(cls,"__qualname__")..".__init__() "
    local function required(names,kind)
      local count=#names
      if count==0 then return end
      local text=names[1]
      if count>1 then
        local sep=count==2 and " and " or ", and "
        text=table.concat(names,", ",1,count-1)..sep..names[count]
      end
      local noun=count==1 and " argument: " or " arguments: "
      P.fail("TypeError",prefix.."missing "..count.." required "..kind..noun..text)
    end
    install("__init__",function(a,kw)
      local params,postargs = H.options(kw),{}
      for i = 2,#a do
        local name = positional[i-1]
        if not name then
          local n=#positional+1
          local label=n==1 and "argument" or "arguments"
          P.fail("TypeError","__init__() takes "..n.." positional "..label.." but "..#a.." were given")
        end
        if params[name] ~= nil then P.fail("TypeError",prefix.."got multiple values for argument "..P.repr(name)) end
        params[name] = a[i]
      end
      local allowed,pos,keys={},{},{}
      for _,t in ipairs(spec) do
        if t.init then allowed[t.name]=true end
        if t.init and params[t.name]==nil and t.default_factory==missing and t.default==missing then
          local names=t.kw_only and keys or pos
          names[#names+1]=P.repr(t.name)
        end
      end
      for _,pair in ipairs(kw) do
        if not allowed[pair[1]] then P.fail("TypeError",prefix.."got an unexpected keyword argument "..P.repr(pair[1])) end
      end
      required(pos,"positional")
      required(keys,"keyword-only")
      for _,t in ipairs(spec) do
        local v = params[t.name]
        if v == nil then
          if t.default_factory ~= missing then v = H.call(t.default_factory)
          elseif t.init or slots and t.default~=missing then
            if t.default == missing then
              P.fail("TypeError", "__init__() missing 1 required positional argument: "..P.repr(t.name))
            end
            v = t.default
          end
        end
        if t.initvar then postargs[#postargs+1]=v
        elseif v~=nil then
          if cls.dataclass_frozen then H.method(B.object,"__setattr__",a[1],t.name,v)
          else P.setattr(a[1],t.name,v) end
        end
      end
      local post = H.get(a[1],"__post_init__")
      if post ~= N then P.call(post,postargs,{}) end
      return N
    end)
    local annotations=P.dict()
    for _,field in ipairs(spec) do
      if field.init then P.set(annotations,field.name,field.type) end
    end
    P.set(annotations,"return",N)
    ns.__init__.function_annotations=annotations
    ns.__init__.function_module=ns.__module__
    ns.__init__.parameters=function(add)
      add(P.has(d,"self") and "__dataclass_self__" or "self",1)
      for _,kw in ipairs({false,true}) do
        for _,t in ipairs(spec) do
          if t.init and t.kw_only==kw then
            local default=t.default
            if default==missing then default=nil end
            if t.default_factory~=missing then default=factory end
            add(t.name,kw and 3 or 1,default,t.type)
          end
        end
      end
      return N
    end
  end

  local function installComparisons(cls,o,install,spec,frozen,explicit)
    local function values(obj,hashing)
      local data = {}
      for _,t in ipairs(spec) do
        local include=t.compare
        if hashing and t.hash~=N then include=P.truth(t.hash) end
        if include and not t.initvar then data[#data+1] = P.attr(obj,t.name) end
      end
      return P.tuple(data)
    end
    for key,op in pairs({__eq__="Eq",__lt__="Lt",__gt__="Gt",__le__="LtE",__ge__="GtE"}) do
      if op == "Eq" and o.eq ~= false or o.order then
        install(key,function(a)
          if P.typeof(a[2]) ~= a[1].cls then return P.notimpl end
          if op=="Eq" then
            if a[1]==a[2] then return true end
            local result=true
            for _,t in ipairs(spec) do
              if t.compare and not t.initvar then
                if not P.truth(result) then return result end
                result=P.compare("Eq",P.attr(a[1],t.name),P.attr(a[2],t.name))
              end
            end
            return result
          end
          return P.compare(op,values(a[1]),values(a[2]))
        end)
      end
    end
    if not explicit then
      if o.unsafe_hash or frozen and o.eq ~= false then
        local hash=nativeMethod(function(a) return H.call(B.hash,values(a[1],true)) end)
        hash.function_qualname=cls.qualname..".__hash__"
        P.setattr(cls,"__hash__",hash)
      elseif o.eq ~= false then P.setattr(cls,"__hash__",N) end
    end
  end

  local function decorate(cls,o)
    local ns,frozen,explicit=validateOptions(cls,o)
    local d,spec,positional=collectFields(cls,o,frozen)
    P.setattr(cls,"__dataclass_params__",parameters(o))
    if o.slots then
      cls=slotted(cls,spec,o.weakref_slot)
      ns=cls.namespace
    end
    local function install(key,fn)
      if cls.namespace[key]~=nil then return end
      local method=nativeMethod(fn)
      method.function_qualname=cls.qualname.."."..key
      P.setattr(cls,key,method)
    end
    if o.match_args ~= false and ns.__match_args__==nil then P.setattr(cls,"__match_args__",P.tuple(positional)) end
    if o.init ~= false and ns.__init__==nil then
      installInitializer(cls,ns,install,d,spec,positional,o.slots)
    end
    if ns.__doc__==nil or ns.__doc__==N then
      local inspect=P.import_module("inspect",0)
      local ok,s=pcall(H.method,inspect,"signature",cls)
      if ok then
        P.setattr(cls,"__doc__",cls.name..P.show(s):gsub(" %-> None$",""))
      elseif P.is_exception(s) and P.matches(s,B.ValueError) then
        P.setattr(cls,"__doc__",cls.name)
      else error(s,0) end
    end
    if o.repr ~= false and cls.namespace.__repr__==nil then
      local active = {}
      install("__repr__",function(a)
        if active[a[1]] then return "..." end
        active[a[1]] = true
        local guard <close> = setmetatable({}, {__close=function() active[a[1]] = nil end})
        local parts = {}
        for _,t in ipairs(spec) do
          if t.repr then parts[#parts+1] = t.name.."="..P.repr(P.attr(a[1],t.name)) end
        end
        return a[1].cls.qualname.."("..table.concat(parts,", ")..")"
      end)
      cls.namespace.__repr__.dataclass_fields=spec
    end
    installComparisons(cls,o,install,spec,frozen,explicit)
    if o.frozen and o.slots then
      if ns.__getstate__==nil then P.setattr(cls,"__getstate__",G._dataclass_getstate) end
      if ns.__setstate__==nil then P.setattr(cls,"__setstate__",G._dataclass_setstate) end
    end
    if o.frozen then
      for key,action in pairs({__setattr__="assign to",__delattr__="delete"}) do
        install(key,function(a)
          if a[1].cls~=cls and not P.has(d,a[2]) then
            return P.call(P.attr(P.super(cls,a[1]),key),{table.unpack(a,2)},{})
          end
          raiseDirect(P, G.FrozenInstanceError, "cannot "..action.." field "..P.repr(a[2]))
        end)
      end
    end
    install("__replace__",function(a,k) return P.call(G.replace,a,k) end)
    return cls
  end
  local function check_options(name,k,extra)
    local allowed=extra or {}
    for _,key in ipairs(options) do allowed[key]=true end
    for _,pair in ipairs(k) do
      if not allowed[pair[1]] then
        P.fail("TypeError",name.."() got an unexpected keyword argument "..P.repr(pair[1]))
      end
    end
  end
  G.make_dataclass=P.native(function(a,k)
    check_options("make_dataclass",k,{cls_name=true,fields=true,bases=true,namespace=true,module=true})
    local o=bindOptions(a,k,"cls_name fields bases namespace module "..table.concat(options," "),2,2)
    local hints,body=P.dict(),P.dict()
    if o.namespace~=nil and o.namespace~=N then P.update(body,o.namespace) end
    for item in P.iter(o.fields) do
      local name,tp,value
      if type(item)=="string" then
        name,tp=item,"typing.Any"
      else
        if H.get(item,"__len__")==N then
          P.fail("TypeError","object of type '"..P.typeof(item).name.."' has no len()")
        end
        local count=H.call(P.builtins.len,item)
        if count~=2 and count~=3 then P.fail("TypeError","Invalid field: "..P.repr(item)) end
        name,tp,value=table.unpack(H.array(item))
      end
      if type(name)~="string" or not H.method(name,"isidentifier") then
        P.fail("TypeError","Field names must be valid identifiers: "..P.repr(name))
      end
      if H.method(P.import_module("keyword",0),"iskeyword",name) then
        P.fail("TypeError","Field names must not be keywords: "..P.repr(name))
      end
      if P.has(hints,name) then P.fail("TypeError","Field name duplicated: "..P.repr(name)) end
      P.set(hints,name,tp)
      if value~=nil then P.set(body,name,value) end
    end
    P.set(body,"__annotations__",hints)
    local mod=o.module
    if mod==nil or mod==N then mod=P.lookup(P.current_context().globals,"__name__") or N end
    P.set(body,"__module__",mod)
    local function populate(args)
      P.update(args[1],body)
      return N
    end
    local cls=H.method(P.import_module("types",0),"new_class",o.cls_name,o.bases or P.tuple({}),N,P.native(populate))
    return decorate(cls,o)
  end)
  G.dataclass = P.native(function(a,kw)
    check_options("dataclass",kw)
    if #a>1 then P.bad_call(a, nil, 0, 1) end
    local opts=H.options(kw)
    if #a==1 and a[1]~=N then return decorate(a[1],opts) end
    return P.native(function(args,k)
      if #args~=1 or #k~=0 then P.bad_call(args, k, 1, 1) end
      return decorate(args[1],opts)
    end)
  end)
  G.dataclass.parameters=function(add)
    add("cls",0,N)
    for _,key in ipairs(options) do add(key,3,defaults[key] or false) end
  end
  G.replace = P.native(function(a,kw)
    local obj,params = a[1],H.options(kw)
    if #a~=1 or not isDataclass(P.typeof(obj)) then
      P.fail("TypeError","replace() should be called on dataclass instances")
    end
    for _,f in ipairs(fields(obj,true)) do
      local k = P.attr(f,"name")
      if not P.truth(P.attr(f,"init")) then
        if params[k] ~= nil then P.fail("TypeError","field "..k.." is declared with init=False, it cannot be specified with replace()") end
      elseif params[k]==nil and f.category=="init" and P.attr(f,"default")==missing then
        P.fail("TypeError","InitVar "..P.repr(k).." must be specified with replace()")
      elseif params[k] == nil then kw[#kw+1] = {k,P.attr(obj,k)} end
    end
    return P.call(obj.cls,{},kw)
  end)
  for _,key in ipairs({"asdict","astuple"}) do
    local dict = key == "asdict"
    G[key] = P.native(function(a,kw)
      local option=dict and "dict_factory" or "tuple_factory"
      local o=bindOptions(a,kw,"obj "..option,1,1)
      if not isDataclass(P.typeof(o.obj)) then P.fail("TypeError",key.."() should be called on dataclass instances") end
      local factory=H.optional(o[option],dict and B.dict or B.tuple)
      local function convert(x)
        local tag = P.kind(x)
        if tag == "instance" and isDataclass(P.typeof(x)) then
          local parts = {}
          for i,f in ipairs(fields(x)) do
            local k = P.attr(f,"name")
            local v = convert(P.attr(x,k))
            if dict then v = P.tuple({k,v}) end
            parts[i] = v
          end
          return H.call(factory,P.list(parts))
        elseif tag=="instance" and P.isinstance(x,B.tuple) and P.optional_attr(x,"_fields")~=nil then
          local data={}
          for v in P.iter(x) do data[#data+1]=convert(v) end
          return P.call(P.typeof(x),data,{})
        elseif tag == "list" or tag == "tuple" then
          local data = {}
          for v in P.iter(x) do data[#data+1] = convert(v) end
          return P[tag](data)
        elseif tag == "dict" then
          local d = P.dict()
          for k in P.iter(x) do P.set(d,convert(k),convert(P.get(x,k))) end
          return d
        end
        return H.method(H.call(B.__import__,"copy"),"deepcopy",x)
      end
      return convert(o.obj)
    end)
  end
end
return M
