-- SPDX-License-Identifier: MIT
-- Python imports dataclasses for field processing and generated class methods.
local raiseDirect = R.need("python/mod/native-helpers").raiseDirect
local M = {}
function M.init(P, G)
  local bindOptions = R.need("python/testargs")(P)
  local H = R.need("python/stdlib")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local missing = H.call(B.object)
  G.MISSING = missing
  local factory=P.instance(P.class("_HAS_DEFAULT_FACTORY_CLASS",{},{
    __repr__=nativeMethod(function() return "<factory>" end)
  }))
  G.Field = H.class("Field",{})
  G.FrozenInstanceError = P.class("FrozenInstanceError",{B.AttributeError},{})
  local function field(opts)
    local f = P.instance(G.Field)
    for k,v in pairs({default=missing,default_factory=missing,init=true,compare=true,repr=true,hash=N,kw_only=false,metadata=P.dict()}) do
      if opts[k] ~= nil then v = opts[k] end
      P.write_attribute(f,k,v)
    end
    if P.attr(f,"default") ~= missing and P.attr(f,"default_factory") ~= missing then
      P.fail("ValueError","cannot specify both default and default_factory")
    end
    return f
  end
  G.field = P.native(function(_,kw) return field(H.options(kw)) end)
  G.InitVar=P.class("InitVar",{},{__module__="dataclasses"})
  G.InitVar.generic=true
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
    if tp==G.InitVar then return "init" end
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
  G.is_dataclass = P.native(function(a) return H.get(a[1],"__dataclass_fields__") ~= N end)
  local function validateOptions(cls,o)
    for _,key in ipairs({"init","repr","eq","order","unsafe_hash","frozen","match_args","kw_only","slots","weakref_slot"}) do
      if o[key] ~= nil then o[key] = P.truth(o[key]) end
    end
    local frozen=o.frozen or false
    if o.order and o.eq==false then P.fail("ValueError","eq must be true if order is true") end
    if P.truth(o.weakref_slot or false) and not P.truth(o.slots or false) then
      P.fail("TypeError","weakref_slot is True but slots is False")
    end
    local ns=cls.namespace
    if o.slots and ns.__slots__~=nil then P.fail("TypeError",cls.name.." already specifies __slots__") end
    local function conflict(key)
      if ns[key]~=nil then P.fail("TypeError","Cannot overwrite attribute "..key.." in class "..cls.name) end
    end
    if frozen then
      conflict("__setattr__")
      conflict("__delattr__")
    end
    if o.order then
      for _,key in ipairs({"__lt__","__le__","__gt__","__ge__"}) do conflict(key) end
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
    for k in P.iter(annotations) do
      local v = cls.namespace[k]
      local f
      local mode=category(cls,P.get(annotations,k))
      if P.isinstance(v,G.Field) then
        f = v
        v = P.attr(f,"default")
        if v == missing then P.delattr(cls,k) else P.setattr(cls,k,v) end
      else
        local tag = P.kind(v)
        if not mode and (tag == "dict" or tag == "list" or tag == "set") then P.fail("ValueError","mutable default for field "..k) end
        f = field({default=v,kw_only=o.kw_only})
      end
      f.category=mode
      if mode and P.attr(f,"default_factory")~=missing then P.fail("TypeError","field "..k.." cannot have a default factory") end
      P.write_attribute(f,"name",k)
      P.write_attribute(f,"type",P.get(annotations,k))
      P.set(d,k,f)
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
        if t.default ~= missing or t.default_factory ~= missing then optional = true
        elseif optional then P.fail("TypeError","non-default argument '"..t.name.."' follows default argument") end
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

  local function installState(install)
    install("__getstate__",function(a)
      local values={}
      for _,f in ipairs(fields(a[1])) do values[#values+1]=P.attr(a[1],P.attr(f,"name")) end
      return P.list(values)
    end)
    install("__setstate__",function(a)
      local nextValue=P.iter(a[2])
      for _,f in ipairs(fields(a[1])) do
        local value=nextValue()
        if value==nil then break end
        H.method(B.object,"__setattr__",a[1],P.attr(f,"name"),value)
      end
      return N
    end)
  end

  local function installInitializer(ns,install,d,spec,positional,slots)
    install("__init__",function(a,kw)
      local params,postargs = H.options(kw),{}
      for i = 2,#a do
        local name = positional[i-1]
        if not name or params[name] ~= nil then P.fail("TypeError") end
        params[name] = a[i]
      end
      local allowed={}
      for _,t in ipairs(spec) do
        if t.init then allowed[t.name]=true end
        if t.init and params[t.name]==nil and t.default_factory==missing and t.default==missing then
          P.fail("TypeError","missing required argument "..P.repr(t.name))
        end
      end
      for key in pairs(params) do
        if not allowed[key] then P.fail("TypeError","unexpected keyword argument "..P.repr(key)) end
      end
      for _,t in ipairs(spec) do
        local v = params[t.name]
        if v == nil then
          if t.default_factory ~= missing then v = H.call(t.default_factory)
          elseif t.init or slots and t.default~=missing then
            if t.default == missing then P.fail("TypeError") end
            v = t.default
          end
        end
        if t.initvar then postargs[#postargs+1]=v
        elseif v ~= nil then H.method(B.object,"__setattr__",a[1],t.name,v) end
      end
      local post = H.get(a[1],"__post_init__")
      if post ~= N then P.call(post,postargs,{}) end
      return N
    end)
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
          return P.compare(op,values(a[1]),values(a[2]))
        end)
      end
    end
    if not explicit then
      if o.unsafe_hash or frozen and o.eq ~= false then
        P.setattr(cls,"__hash__",nativeMethod(function(a) return H.call(B.hash,values(a[1],true)) end))
      elseif o.eq ~= false then P.setattr(cls,"__hash__",N) end
    end
  end

  local function decorate(cls,o)
    local ns,frozen,explicit=validateOptions(cls,o)
    local d,spec,positional=collectFields(cls,o,frozen)
    if o.slots then
      cls=slotted(cls,spec,o.weakref_slot)
      ns=cls.namespace
    end
    local function install(key,fn)
      if cls.namespace[key] == nil then P.setattr(cls,key,nativeMethod(fn)) end
    end
    if o.match_args ~= false then P.setattr(cls,"__match_args__",P.tuple(positional)) end
    if o.init ~= false and ns.__init__==nil then
      installInitializer(ns,install,d,spec,positional,o.slots)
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
    if o.repr ~= false then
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
    end
    installComparisons(cls,o,install,spec,frozen,explicit)
    if o.frozen and o.slots then installState(install) end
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
  G.make_dataclass=P.native(function(a,k)
    local o=bindOptions(a,k,
      "cls_name fields bases namespace init repr eq order unsafe_hash frozen match_args kw_only slots weakref_slot module",2,2)
    local hints,body=P.dict(),P.dict()
    if o.namespace~=nil and o.namespace~=N then P.update(body,o.namespace) end
    for item in P.iter(o.fields) do
      local name,tp,value
      if type(item)=="string" then
        name,tp=item,P.attr(P.import_module("typing",0),"Any")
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
    local opts = H.options(kw)
    if a[1] then return decorate(a[1],opts) end
    return P.native(function(args) return decorate(args[1],opts) end)
  end)
  G.replace = P.native(function(a,kw)
    local obj,params = a[1],H.options(kw)
    for _,f in ipairs(fields(obj,true)) do
      local k = P.attr(f,"name")
      if not P.truth(P.attr(f,"init")) then
        if params[k] ~= nil then P.fail("ValueError","field "..k.." is declared with init=False") end
      elseif params[k]==nil and f.category=="init" and P.attr(f,"default")==missing then
        P.fail("ValueError","InitVar "..P.repr(k).." must be specified with replace()")
      elseif params[k] == nil then kw[#kw+1] = {k,P.attr(obj,k)} end
    end
    return P.call(obj.cls,{},kw)
  end)
  for _,key in ipairs({"asdict","astuple"}) do
    local dict = key == "asdict"
    G[key] = P.native(function(a,kw)
      local factory = H.options(kw)[dict and "dict_factory" or "tuple_factory"] or (dict and B.dict or B.tuple)
      local function convert(x)
        local tag = P.kind(x)
        if tag == "instance" and H.get(x,"__dataclass_fields__") ~= N then
          local parts = {}
          for i,f in ipairs(fields(x)) do
            local k = P.attr(f,"name")
            local v = convert(P.attr(x,k))
            if dict then v = P.tuple({k,v}) end
            parts[i] = v
          end
          return H.call(factory,P.list(parts))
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
      fields(a[1])
      return convert(a[1])
    end)
  end
end
return M
