-- SPDX-License-Identifier: MIT
-- Python imports typing for runtime type aliases and generic annotations.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local nativeMethod = P.native_method
  G.TYPE_CHECKING = false
  G.cast = P.native(function(a,k)
    if a[2] ~= nil then return a[2] end
    return H.options(k).val
  end)
  local dummy = P.native(function() P.fail("NotImplementedError","You should not call an overloaded function.") end)

  G.final = P.native(function(a) return a[1] end)
  G.no_type_check=G.final
  local function parameter(obj,opts)
    obj.attrs.__module__=P.lookup(P.current_context().globals,"__name__") or N
    if obj.unpack then return obj end
    local variance=0
    for _,key in ipairs({"covariant","contravariant","infer_variance"}) do
      local flag=opts[key]~=nil and P.truth(opts[key])
      obj.attrs["__"..key.."__"]=flag
      if flag then variance=variance+1 end
    end
    if variance>1 then P.fail("ValueError","incompatible variance flags") end
    return obj
  end
  local function defer(x)
    if x ~= nil then
      return function() return x end
    end
  end
  for _,form in ipairs({"ParamSpec","TypeVarTuple","TypeVar"}) do
    local cls = P.type_parameter("T",form).cls
    G[form] = cls
    cls.namespace.__reduce__=nativeMethod(function(a) return a[1].attrs.__name__ end)
    if form ~= "TypeVar" then
      cls.constructor = P.native(function(a,k)
        local extra={default=true}
        if form=="ParamSpec" then extra={default=true,bound=true,covariant=true,contravariant=true,infer_variance=true} end
        local opts=H.bind(a,k,{"name"},extra)
        local name=opts.name
        if type(name)~="string" then P.fail("TypeError") end
        return parameter(P.type_parameter(name,form,defer(opts.bound),nil,defer(opts.default)),opts)
      end)
    end
    if form ~= "TypeVarTuple" then
      cls.namespace.__repr__ = nativeMethod(function(a)
        local attrs = a[1].attrs
        if type(attrs.__name__)~="string" then P.fail("TypeError") end
        local prefix = attrs.__infer_variance__ and "" or attrs.__covariant__ and "+" or attrs.__contravariant__ and "-" or "~"
        return prefix..attrs.__name__
      end)
    end
  end
  local param = P.type_parameter("P","ParamSpec")
  for _,key in ipairs({"args","kwargs"}) do P.attr(param,key).cls.namespace.__hash__ = N end
  G.TypeVar.constructor = P.native(function(a,k)
    local opts=H.bind({a[1]},k,{"name"},{bound=true,default=true,covariant=true,contravariant=true,infer_variance=true})
    if type(opts.name)~="string" then P.fail("TypeError") end
    if #a==2 then P.fail("TypeError","A single constraint is not allowed") end
    local constraints
    if #a>1 then
      if opts.bound~=nil and opts.bound~=N then P.fail("TypeError","Constraints cannot be combined with bound") end
      constraints=P.tuple({table.unpack(a,2)})
    end
    return parameter(P.type_parameter(opts.name,"TypeVar",defer(opts.bound),defer(constraints),defer(opts.default)),opts)
  end)
  G.TypeVar.namespace.__typing_subst__=nativeMethod(function(a,k)
    checkPositional(P, a, k, 2)
    local x=a[2]
    local origin=P.kind(x)=="alias" and x.origin or x
    if P.kind(x)=="tuple" or origin==G.Generic or origin==G.Protocol or origin==G.Final or origin==G.ClassVar
      or x==G.Union or x==G.Optional or x==G.Literal then P.fail("TypeError","invalid type argument") end
    if x==N then return P.typeof(N) end
    if type(x)=="string" then return H.call(G.ForwardRef,x) end
    return x
  end)
  G.ParamSpec.namespace.__typing_subst__=nativeMethod(function(a,k)
    checkPositional(P, a, k, 2)
    local x=a[2]
    if x==B.Ellipsis or P.isinstance(x,G.ParamSpec) or P.kind(x)=="alias" and x.origin==G.Concatenate then return x end
    if P.kind(x)~="list" and P.kind(x)~="tuple" then P.fail("TypeError","invalid parameter expression") end
    local items={}
    for i,v in ipairs(x.data) do items[i]=v==N and P.typeof(N) or v end
    return P.tuple(items)
  end)
  local function generic(cls)
    cls.namespace.__class_getitem__ = H.call(B.classmethod,P.native(function(a) return P.alias(a[1],a[2]) end))
    return cls
  end
  G.Generic = generic(P.generic_base({},P.tuple({}))[1].origin)
  G.Generic.typing_form = true
  G.Protocol = generic(P.class("Protocol",{G.Generic},{__module__="typing"}))
  G._GenericAlias = P.typing_alias
  G.ForwardRef = H.class("ForwardRef",{
    __module__="typing",
    __init__=nativeMethod(function(a,k)
      if type(a[2]) ~= "string" then P.fail("TypeError") end
      local x = a[1]
      x.forward = true
      x.attrs.__forward_arg__ = a[2]
      x.attrs.__forward_module__ = a[4] or H.options(k).module or N
      x.attrs.__forward_evaluated__ = false
      x.attrs.__forward_value__ = N
      return N
    end),
    __eq__=nativeMethod(function(a)
      if not P.isinstance(a[2],G.ForwardRef) then return P.notimpl end
      local x,y = a[1].attrs,a[2].attrs
      return x.__forward_arg__ == y.__forward_arg__ and x.__forward_module__ == y.__forward_module__
    end),
    __hash__=nativeMethod(function(a) return H.call(B.hash,a[1].attrs.__forward_arg__) end),
    __repr__=nativeMethod(function(a) return "ForwardRef("..P.repr(a[1].attrs.__forward_arg__)..")" end)
  })
  local function invalid()
    P.fail("TypeError","invalid operation on a typing special form")
  end
  local meta = P.class("_SpecialForm",{B.type},{
    __iter__=nativeMethod(invalid),
    __subclasscheck__=nativeMethod(function(a)
      if a[1].typing_origin then return H.call(B.issubclass,a[2],a[1].typing_origin) end
      if a[1].special_form then invalid() end
      return P.issubclass(a[2],a[1])
    end),
    __instancecheck__=nativeMethod(function(a)
      if a[1].typing_origin then return H.call(B.isinstance,a[2],a[1].typing_origin) end
      if a[1].special_form or a[1]==G.Any then invalid() end
      return P.isinstance(a[2],a[1])
    end),
    __repr__=nativeMethod(function(a) return "typing."..a[1].name end),
    __getitem__=nativeMethod(function(a)
      local cls,key = a[1],a[2]
      local count=P.kind(key)=="tuple" and key.n or 1
      if cls.no_subscript or cls.unary_form and count~=1 or cls==G.Annotated and count<2
        or cls==G.Union and count==0 then invalid() end
      if cls ~= G.Literal then
        local items = P.kind(key) == "tuple" and key.data or {key}
        local args = {}
        for i,v in ipairs(items) do
          if cls ~= G.Annotated or i == 1 then
            if type(v) == "string" then v = H.call(G.ForwardRef,v) end
            if v == N then v = P.typeof(N) end
          end
          if i == 1 and cls == G.Annotated and P.kind(v) == "alias" and v.origin == cls then
            for _,item in ipairs(v.args.data) do args[#args+1] = item end
          else args[#args+1] = v end
        end
        key = #args == 1 and args[1] or P.tuple(args)
      end
      if cls == G.Optional then return P.make_union(key,N,true) end
      if cls == G.Union then
        if P.kind(key) ~= "tuple" then return key end
        local result = key.data[1]
        for _,v in ipairs(key.data) do
          result = P.make_union(result,v,true)
        end
        return result
      end
      return P.alias(cls,key)
    end)
  })
  local names = [[Any Optional Union List Dict Tuple Set FrozenSet Callable Iterable Iterator Generator
    Literal Final ClassVar Type Mapping MutableMapping Sequence MutableSequence MutableSet
    Awaitable AsyncIterable AsyncIterator AsyncGenerator SupportsInt SupportsFloat SupportsIndex Collection Container
    Annotated Required NotRequired NoReturn Never Self TypeAlias IO TextIO BinaryIO Pattern Match
    AbstractSet ByteString Hashable ItemsView KeysView MappingView Sized ValuesView Coroutine Reversible
    SupportsAbs SupportsBytes SupportsComplex SupportsRound ContextManager AsyncContextManager
    ChainMap Counter DefaultDict OrderedDict Deque LiteralString ReadOnly TypeGuard TypeIs Unpack Concatenate]]
  for name in names:gmatch("%S+") do G[name] = P.class(name,{},{__module__="typing"},nil,meta) end
  for name in names:gmatch("%S+") do G[name].typing_form = true end
  meta.final=true
  meta.constructor=P.native(invalid)
  P.typing_alias.final=true
  P.typing_alias.constructor=P.native(invalid)
  local unary="Optional Final ClassVar Required NotRequired ReadOnly TypeGuard TypeIs Unpack"
  local bare="NoReturn Never Self TypeAlias LiteralString"
  for key in unary:gmatch("%S+") do G[key].unary_form=true end
  for key in bare:gmatch("%S+") do G[key].no_subscript=true end
  for key in (unary.." "..bare.." Annotated Literal Union Concatenate"):gmatch("%S+") do
    local form=G[key]
    form.special_form,form.final,form.constructor=true,true,P.native(invalid)
  end
  G.Any.no_subscript,G.Any.constructor=true,P.native(invalid)
  G.Annotated.annotated = true
  P.typing_union = G.Union
  local origins = {[G.List]=B.list,[G.Dict]=B.dict,[G.Tuple]=B.tuple,[G.Set]=B.set,[G.FrozenSet]=B.frozenset,[G.Type]=B.type}
  local abc = P.import_module("collections.abc",0)
  local containers = [[Callable Iterable Iterator Generator Mapping MutableMapping Sequence MutableSequence
    MutableSet Awaitable AsyncIterable AsyncIterator AsyncGenerator Collection Container
    ByteString Hashable ItemsView KeysView MappingView Sized ValuesView Coroutine Reversible]]
  for name in containers:gmatch("%S+") do origins[G[name]] = P.attr(abc,name) end
  origins[G.AbstractSet]=P.attr(abc,"Set")
  local collections=P.import_module("collections",0)
  for _,key in ipairs({"ChainMap","Counter","DefaultDict","OrderedDict","Deque"}) do
    local name=key=="DefaultDict" and "defaultdict" or key=="Deque" and "deque" or key
    local cls=P.attr(collections,name)
    origins[G[key]]=cls
    G[key].constructor=cls
  end
  for form,origin in pairs(origins) do form.typing_origin = origin end
  G.get_origin = P.native(function(a)
    local x = a[1]
    if P.kind(x) == "union" then return x.typing and G.Union or P.typeexpr_types.union end
    if P.kind(x) == "alias" then return origins[x.origin] or x.origin end
    return origins[x] or N
  end)
  G.get_args = P.native(function(a)
    if P.kind(a[1]) == "alias" or P.kind(a[1]) == "union" then return a[1].args end
    return P.tuple({})
  end)
  G.get_type_hints = P.native(function(a,k)
    local opts = H.options(k)
    local hints,out = H.get(a[1],"__annotations__"),P.dict()
    if hints == N then return out end
    local globals = a[2] or opts.globalns or H.get(a[1],"__globals__")
    for key in P.iter(hints) do
      local x = P.get(hints,key)
      if type(x) == "string" then x = H.call(B.eval,x,globals,a[3] or opts.localns or N) end
      if P.kind(x) == "alias" and x.origin == G.Annotated and not opts.include_extras then x = x.args.data[1] end
      if x == N then x = P.typeof(N) end
      P.set(out,key,x)
    end
    return out
  end)
  local function record(name,hints,body,typed)
    local cls
    if typed then
      cls = P.class(name,{B.dict},{})
      cls.constructor = B.dict
      cls.typed_dict=true
      cls.namespace.__init_subclass__=P.native(function(a,k)
        for _,pair in ipairs(k) do
          if pair[1]~="total" then P.fail("TypeError") end
        end
        return N
      end)
    else
      local fields,defaults = {},{}
      for key in P.iter(hints) do
        fields[#fields+1] = key
        if body and P.has(body,key) then defaults[#defaults+1] = P.get(body,key) end
      end
      local factory = P.attr(P.import_module("collections",0),"namedtuple")
      cls = P.call(factory,{name,P.list(fields)},{{"defaults",P.list(defaults)}})
    end
    if body then
      for key in P.iter(body) do
        if not P.has(hints,key) then cls.namespace[key] = P.get(body,key) end
      end
    end
    cls.namespace.__annotations__ = hints
    return cls
  end
  for _,name in ipairs({"TypedDict","NamedTuple"}) do
    local typed = name == "TypedDict"
    local factory = P.class("_"..name.."Meta",{B.type},{
      __new__=P.native(function(a)
        return record(a[2],P.lookup(a[4],"__annotations__") or P.dict(),a[4],typed)
      end),
      __call__=nativeMethod(function(a,k)
        local hints = P.call(B.dict,{a[3]},k)
        return record(a[2],hints,nil,typed)
      end)
    })
    G[name] = P.class(name,{}, {},nil,factory)
  end
  R.need("python/typing_api")(P,G,H,param,dummy)
end
return M
