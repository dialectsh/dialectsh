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
  local function checkArgument(x,outer)
    local alias=P.kind(x)=="alias"
    local origin=alias and x.origin or x
    if P.kind(origin)~="class" then return end
    if origin.generic_marker or not alias and origin.special_form and not origin.no_subscript
      or origin.qualifier and outer~=G.ClassVar and outer~=G.Final and outer~=G.Annotated
      or not outer and origin.unpack_form then
      P.fail("TypeError","invalid type argument")
    end
  end
  local function bound(value)
    if value==nil or value==N then return nil end
    if P.kind(value)=="tuple" then P.fail("TypeError","Bound must be a type. Got "..P.repr(value)..".") end
    checkArgument(value)
    if type(value)=="string" then value=H.call(G.ForwardRef,value) end
    return defer(value)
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
        if type(name)~="string" then
          P.fail("TypeError",
            name==nil and form:lower().."() missing required argument 'name' (pos 1)" or P.must_be(form:lower().."() argument 'name'","str",name))
        end
        return parameter(P.type_parameter(name,form,defer(opts.bound),nil,defer(opts.default)),opts)
      end)
    end
    if form ~= "TypeVarTuple" then
      cls.namespace.__repr__ = nativeMethod(function(a)
        local attrs = a[1].attrs
        if type(attrs.__name__)~="string" then P.fail("TypeError", "attribute name must be a string") end
        local prefix = attrs.__infer_variance__ and "" or attrs.__covariant__ and "+" or attrs.__contravariant__ and "-" or "~"
        return prefix..attrs.__name__
      end)
    end
  end
  local param = P.type_parameter("P","ParamSpec")
  for _,key in ipairs({"args","kwargs"}) do P.attr(param,key).cls.namespace.__hash__ = N end
  G.TypeVar.constructor = P.native(function(a,k)
    local opts=H.bind({a[1]},k,{"name"},{bound=true,default=true,covariant=true,contravariant=true,infer_variance=true})
    if type(opts.name)~="string" then
      P.fail("TypeError",
        opts.name==nil and "typevar() missing required argument 'name' (pos 1)" or P.must_be("typevar() argument 'name'","str",opts.name))
    end
    if #a==2 then P.fail("TypeError","A single constraint is not allowed") end
    local constraints
    if #a>1 then
      if opts.bound~=nil and opts.bound~=N then P.fail("TypeError","Constraints cannot be combined with bound") end
      constraints=P.tuple({table.unpack(a,2)})
    end
    return parameter(P.type_parameter(opts.name,"TypeVar",bound(opts.bound),defer(constraints),defer(opts.default)),opts)
  end)
  G.TypeVar.namespace.__typing_subst__=nativeMethod(function(a,k)
    checkPositional(P, a, k, 2)
    local x=a[2]
    if P.kind(x)=="tuple" then P.fail("TypeError","invalid type argument") end
    checkArgument(x)
    if x==N then return P.typeof(N) end
    if type(x)=="string" then return H.call(G.ForwardRef,x) end
    return x
  end)
  G.ParamSpec.namespace.__typing_subst__=nativeMethod(function(a,k)
    checkPositional(P, a, k, 2)
    local x=a[2]
    if P.parameter_expression(x) then return x end
    if P.kind(x)~="list" and P.kind(x)~="tuple" then P.fail("TypeError","Expected a list of types, an ellipsis, ParamSpec, or Concatenate. Got "..P.repr(x)) end
    local items={}
    for i,v in ipairs(x.data) do items[i]=v==N and P.typeof(N) or v end
    return P.tuple(items)
  end)
  local function generic(cls)
    cls.namespace.__class_getitem__ = H.call(B.classmethod,P.native(function(a,k)
      checkPositional(P,a,k,2)
      local base,key=a[1],a[2]
      if base==G.Generic or base==G.Protocol then
        local items=P.kind(key)=="tuple" and key.data or {key}
        local seen={}
        local variadic,defaulted=false,false
        if #items==0 then P.fail("TypeError","Parameter list cannot be empty") end
        for _,item in ipairs(items) do
          if type(item)=="string" then H.call(G.ForwardRef,item) end
          local param=P.kind(item)=="instance" and (item.param or item)
          if not param or not param.parameter or param.unpack and param.unpack~=item then
            P.fail("TypeError","Parameters to "..base.name.." must be type variables")
          end
          if seen[param] then P.fail("TypeError","Parameters to "..base.name.." must all be unique") end
          seen[param]=true
          if param.default then
            if variadic then P.fail("TypeError","Type parameter with a default follows TypeVarTuple") end
            defaulted=true
          elseif defaulted then
            P.fail("TypeError","Type parameter "..P.repr(param).." without a default follows type parameter with a default")
          end
          if param.unpack then variadic=true end
        end
      end
      return P.alias(base,key)
    end))
    return cls
  end
  G.Generic = generic(P.generic_base({},P.tuple({}))[1].origin)
  G.Generic.typing_form = true
  G.Protocol = generic(P.class("Protocol",{G.Generic},{__module__="typing"}))
  G._GenericAlias = P.typing_alias
  G.ForwardRef = H.class("ForwardRef",{
    __module__="typing",
    __init__=nativeMethod(function(a,k)
      if type(a[2]) ~= "string" then
        P.fail("TypeError", "Forward reference must be a string -- got "..P.repr(a[2]))
      end
      local x = a[1]
      local expr=a[2]
      if expr:sub(1,1)=="*" then expr="("..expr..",)[0]" end
      x.code=H.call(B.compile,expr,"<string>","eval")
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
      if x.__forward_arg__~=y.__forward_arg__ or x.__forward_module__~=y.__forward_module__ then return false end
      if x.__forward_value__==a[1] and y.__forward_value__==a[2] then
        P.fail("RecursionError","maximum recursion depth exceeded in comparison")
      end
      return not (x.__forward_evaluated__ and y.__forward_evaluated__) or P.eq(x.__forward_value__,y.__forward_value__)
    end),
    __hash__=nativeMethod(function(a)
      local x=a[1].attrs
      return H.call(B.hash,P.tuple({x.__forward_arg__,x.__forward_module__}))
    end),
    __or__=nativeMethod(function(a) return P.get(G.Union,P.tuple({a[1],a[2]})) end),
    __ror__=nativeMethod(function(a) return P.get(G.Union,P.tuple({a[2],a[1]})) end),
    __repr__=nativeMethod(function(a)
      local x=a[1].attrs
      local suffix=x.__forward_module__==N and "" or ", module="..P.repr(x.__forward_module__)
      return "ForwardRef("..P.repr(x.__forward_arg__)..suffix..")"
    end)
  })
  local function invalid()
    P.fail("TypeError","invalid operation on a typing special form")
  end
  local caches={}
  G._cleanups=P.list({P.native(function(a,k)
    if #a+#k>0 then P.bad_call(a,k,0,0) end
    caches={}
    P.clear_specializations()
    return N
  end)})
  local function intern(form,value)
    local args=value.args
    if form==G.Union then value.union_origin=form end
    if form==G.Literal or form==G.Annotated then
      local typed={}
      for i,x in ipairs(args.data) do typed[i]=P.tuple({P.typeof(x),x}) end
      args=P.tuple(typed)
    end
    local cache=caches[form]
    if not cache or cache.n>=128 then
      cache=P.dict()
      caches[form]=cache
    end
    local ok,result=pcall(P.setdefault,cache,args,value)
    if ok then return result end
    if P.is_exception(result) and P.matches(result,B.TypeError) then return value end
    error(result,0)
  end
  local meta = P.class("_SpecialForm",{B.type},{
    __iter__=N,
    __subclasscheck__=nativeMethod(function(a)
      if a[1].typing_origin then
        local cls=a[2]
        if P.kind(cls)=="class" then cls=cls.typing_origin or cls end
        return H.call(B.issubclass,cls,a[1].typing_origin)
      end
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
      if cls==G.Concatenate then
        if count==0 then P.fail("TypeError","Cannot take a Concatenate of no types.") end
        local last=key
        if P.kind(key)=="tuple" then last=key.data[count] end
        if last~=B.Ellipsis and not P.isinstance(last,G.ParamSpec) then
          P.fail("TypeError","The last parameter to Concatenate should be a ParamSpec variable or ellipsis.")
        end
      end
      if cls==G.Annotated then
        if count<2 then P.fail("TypeError","Annotated[...] should be used with at least two arguments (a type and an annotation).") end
        local first=key.data[1]
        if P.kind(first)=="instance" and first.param and first.param.unpack==first
            or P.kind(first)=="alias" and (first.origin==G.Unpack or first.unpacked) then
          P.fail("TypeError","Annotated[...] should not be used with an unpacked TypeVarTuple")
        end
      end
      if cls.no_subscript or cls.unary_form and count~=1
        or cls==G.Union and count==0 then invalid() end
      if cls==G.Literal then
        local items=P.kind(key)=="tuple" and key.data or {key}
        local args={}
        for _,item in ipairs(items) do
          local group=P.kind(item)=="alias" and item.origin==cls and item.args.data or {item}
          for _,value in ipairs(group) do
            if not P.literal_contains(args,value) then args[#args+1]=value end
          end
        end
        key=P.tuple(args)
      else
        local items = P.kind(key) == "tuple" and key.data or {key}
        local args = {}
        for i,v in ipairs(items) do
          if cls ~= G.Annotated or i == 1 then
            checkArgument(v,cls)
            if type(v) == "string" then v = H.call(G.ForwardRef,v) end
            if v == N then v = P.typeof(N) end
          end
          if i == 1 and cls == G.Annotated and P.kind(v) == "alias" and v.origin == cls then
            for _,item in ipairs(v.args.data) do args[#args+1] = item end
          else args[#args+1] = v end
        end
        local limit=cls.arity
        if limit then
          local minimum=cls.argument_default and 1 or limit
          if count<minimum or count>limit then
            local name="typing."..cls.name
            if limit==0 then P.fail("TypeError",name.." is not a generic class") end
            local what=count<minimum and "few" or "many"
            local expected=minimum==limit and tostring(limit) or "at least "..minimum
            P.fail("TypeError","Too "..what.." arguments for "..name.."; actual "..count..", expected "..expected)
          end
          for i=count+1,limit do args[i]=cls.argument_default end
        end
        key = #args == 1 and args[1] or P.tuple(args)
      end
      if cls == G.Unpack and P.kind(key) == "instance" and key.unpack then return key.unpack end
      if cls == G.Optional then
        local result=P.make_union(key,N,true)
        if P.kind(result)=="union" then return intern(G.Union,result) end
        return result
      end
      if cls == G.Union then
        if P.kind(key)=="union" then key=key.args end
        if P.kind(key) ~= "tuple" then return key end
        local result = key.data[1]
        for _,v in ipairs(key.data) do
          result = P.make_union(result,v,true)
        end
        if P.kind(result)=="union" then return intern(G.Union,result) end
        return result
      end
      if cls==G.Callable then return intern(cls,P.callable_alias(cls,key)) end
      return intern(cls,P.alias(cls,key))
    end)
  })
  local names = [[Any Optional Union List Dict Tuple Set FrozenSet Callable Iterable Iterator Generator
    Literal Final ClassVar Type Mapping MutableMapping Sequence MutableSequence MutableSet
    Awaitable AsyncIterable AsyncIterator AsyncGenerator Collection Container
    Annotated Required NotRequired NoReturn Never Self TypeAlias Pattern Match
    AbstractSet ByteString Hashable ItemsView KeysView MappingView Sized ValuesView Coroutine Reversible
    ContextManager AsyncContextManager
    ChainMap Counter DefaultDict OrderedDict Deque LiteralString ReadOnly TypeGuard TypeIs Unpack Concatenate]]
  for name in names:gmatch("%S+") do G[name] = P.class(name,{},{__module__="typing"},nil,meta) end
  for name in names:gmatch("%S+") do G[name].typing_form = true end
  meta.typing_internal,P.typing_alias.typing_internal=true,true
  local arities={
    [0]="ByteString Hashable Sized",
    [[List Set FrozenSet Iterable Iterator Type Sequence MutableSequence MutableSet Awaitable AsyncIterable
      AsyncIterator Collection Container Pattern Match AbstractSet KeysView MappingView ValuesView Reversible Counter Deque]],
    [[Dict Mapping MutableMapping AsyncGenerator ItemsView ContextManager AsyncContextManager ChainMap DefaultDict OrderedDict]],
    "Generator Coroutine"
  }
  for count,group in pairs(arities) do
    for name in group:gmatch("%S+") do G[name].arity=count end
  end
  G.Generator.argument_default=P.typeof(N)
  G.AsyncGenerator.argument_default=P.typeof(N)
  G.ContextManager.argument_default=P.make_union(B.bool,N,false)
  G.AsyncContextManager.argument_default=G.ContextManager.argument_default
  G.Literal.literal_form=true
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
  G.Generic.generic_marker,G.Protocol.generic_marker=true,true
  G.ClassVar.qualifier,G.Final.qualifier=true,true
  G.Unpack.unpack_form=true
  local anyMeta=P.class("_AnyMeta",{B.type},{
    __instancecheck__=nativeMethod(function(a)
      if a[1]==G.Any then P.fail("TypeError","typing.Any cannot be used with isinstance()") end
      return P.isinstance(a[2],a[1])
    end),
    __repr__=nativeMethod(function(a)
      if a[1]==G.Any then return "typing.Any" end
      local cls=a[1]
      local module=cls.namespace.__module__
      local prefix=type(module)=="string" and module~="builtins" and module.."." or ""
      return "<class '"..prefix..P.payload(cls.qualname).."'>"
    end)
  })
  G.Any.meta=anyMeta
  G.Any.constructor=P.native(invalid)
  G.Annotated.annotated = true
  G.Annotated.constructor=P.native(function() P.fail("TypeError","Cannot instantiate typing.Annotated") end)
  G.Callable.callable_form=true
  G.Callable.callable_alias=true
  G.ParamSpec.param_spec=true
  G.Concatenate.concatenate=true
  -- TypeVar survives a fresh import. Resolve the current Union at call time.
  local function unionOf(left,right)
    return P.get(P.attr(P.import_module("typing",0),"Union"),P.tuple({left,right}))
  end
  G.TypeVar.namespace.__or__=nativeMethod(function(a) return unionOf(a[1],a[2]) end)
  G.TypeVar.namespace.__ror__=nativeMethod(function(a) return unionOf(a[2],a[1]) end)
  P.typing_union = G.Union
  local origins = {[G.List]=B.list,[G.Dict]=B.dict,[G.Tuple]=B.tuple,[G.Set]=B.set,[G.FrozenSet]=B.frozenset,[G.Type]=B.type}
  for form,origin in pairs(origins) do
    form.constructor = P.native(function()
      P.fail("TypeError","Type "..form.name.." cannot be instantiated; use "..origin.name.."() instead")
    end)
  end
  local abc = P.import_module("collections.abc",0)
  local regex=P.import_module("re",0)
  origins[G.Pattern],origins[G.Match]=P.attr(regex,"Pattern"),P.attr(regex,"Match")
  local contexts=P.import_module("contextlib",0)
  origins[G.ContextManager]=P.attr(contexts,"AbstractContextManager")
  origins[G.AsyncContextManager]=P.attr(contexts,"AbstractAsyncContextManager")
  local containers = [[Callable Iterable Iterator Generator Mapping MutableMapping Sequence MutableSequence
    MutableSet Awaitable AsyncIterable AsyncIterator AsyncGenerator Collection Container
    ByteString Hashable ItemsView KeysView MappingView Sized ValuesView Coroutine Reversible]]
  for name in containers:gmatch("%S+") do origins[G[name]] = P.attr(abc,name) end
  origins[G.AbstractSet]=P.attr(abc,"Set")
  G.AbstractSet.constructor = P.native(invalid)
  for name in containers:gmatch("%S+") do
    if not name:match("View$") then G[name].constructor = P.native(invalid) end
  end
  local collections=P.import_module("collections",0)
  for _,key in ipairs({"ChainMap","Counter","DefaultDict","OrderedDict","Deque"}) do
    local name=key=="DefaultDict" and "defaultdict" or key=="Deque" and "deque" or key
    local cls=P.attr(collections,name)
    origins[G[key]]=cls
    G[key].constructor=cls
  end
  for form,origin in pairs(origins) do
    form.typing_origin,form.typing_generic = origin,G.Generic
  end
  G.get_origin = P.native(function(a,k)
    checkPositional(P,a,k,1)
    local x = a[1]
    if x==G.Generic then return x end
    if P.kind(x)=="instance" then
      if x.param and x.param.unpack==x then return G.Unpack end
      if x.cls==G.ParamSpecArgs or x.cls==G.ParamSpecKwargs then return x.origin end
    end
    if P.kind(x) == "union" then return x.typing and G.Union or P.typeexpr_types.union end
    if P.kind(x) == "alias" then return origins[x.origin] or x.origin end
    return origins[x] or N
  end)
  G.get_args = P.native(function(a,k)
    checkPositional(P,a,k,1)
    local x=a[1]
    if P.kind(x)=="instance" and x.param and x.param.unpack==x then return P.tuple({x.param}) end
    if P.kind(a[1]) == "alias" or P.kind(a[1]) == "union" then return P.callable_args(a[1],false) end
    return P.tuple({})
  end)
  local qualifiers=R.need("python/typed_dict")(P,G,H)
  G.get_type_hints = R.need("python/type_hints")(P,G,H,qualifiers)
  local reserved = {__new__=true,__init__=true,__slots__=true,__getnewargs__=true,_fields=true,
    _field_defaults=true,_make=true,_replace=true,_asdict=true,_source=true}
  local function record(name,hints,body,bases)
    local fields,defaults = {},{}
    for key in P.iter(hints) do
      fields[#fields+1] = key
      if body and P.has(body,key) then
        defaults[#defaults+1] = P.get(body,key)
      elseif #defaults>0 then
        P.fail("TypeError","Non-default namedtuple field "..key.." cannot follow default fields")
      end
    end
    local cls = P.create_namedtuple({name,P.list(fields)},{{"defaults",P.list(defaults)}},bases)
    cls.namespace.__orig_bases__ = P.tuple({G.NamedTuple})
    if body then
      for key in P.iter(body) do
        if reserved[key] then P.fail("AttributeError","Cannot overwrite NamedTuple attribute "..key) end
        if not P.has(hints,key) then cls.namespace[key] = P.get(body,key) end
      end
      cls.qualname=P.lookup(body,"__qualname__") or name
      if #bases>1 then P.generic_class(cls) end
      for key in P.iter(body) do
        P.set_descriptor_name(cls,key,P.get(body,key))
      end
    end
    cls.namespace.__annotations__ = hints
    cls.namespace.__new__.annotations=hints
    cls.namespace.__new__.module=cls.namespace.__module__
    return cls
  end
  local factory = P.class("_NamedTupleMeta",{B.type},{
    __new__=P.native(function(a)
      local found,bases = false,{}
      for base in P.iter(a[3]) do
        bases[#bases+1]=base==G.NamedTuple and B.tuple or base
        if base == G.NamedTuple and not found then found = true
        elseif base ~= G.Generic then P.fail("TypeError","can only inherit from a NamedTuple type and Generic") end
      end
      return record(a[2],P.lookup(a[4],"__annotations__") or P.dict(),a[4],bases)
    end),
    __call__=nativeMethod(function(a,k)
      local name,fields = a[2],a[3]
      if name==nil then P.fail("TypeError","NamedTuple() missing 1 required positional argument: 'typename'") end
      if #a>3 then P.fail("TypeError","NamedTuple() takes from 1 to 2 positional arguments but "..(#a-1).." were given") end
      if type(name)~="string" then P.fail("TypeError","typename must be a string") end
      local warning
      if #k>0 then
        if fields==N then P.fail("TypeError","Cannot pass `None` as the 'fields' parameter and also specify fields using keyword arguments") end
        if fields~=nil then P.fail("TypeError","Either list of fields or keywords can be provided to NamedTuple, not both") end
        warning="Creating NamedTuple classes using keyword arguments is deprecated and will be disallowed in Python 3.15."
      elseif fields==nil or fields==N then
        local reason=fields==N and "Passing `None` as the 'fields' parameter" or "Failing to pass a value for the 'fields' parameter"
        warning=reason.." is deprecated and will be disallowed in Python 3.15. "
          .."To create a NamedTuple class with 0 fields using the functional syntax, pass an empty list, e.g. `"
          ..name.." = NamedTuple("..P.repr(name)..", [])`."
      end
      local hints=P.call(B.dict,fields~=N and {fields} or {},k)
      for key in P.iter(hints) do
        if type(key)=="string" and key:sub(1,1)=="_" then
          P.fail("ValueError","Field names cannot start with an underscore: "..P.repr(key))
        end
      end
      if warning then H.method(P.import_module("warnings",0),"warn",warning,B.DeprecationWarning) end
      return record(name,hints)
    end)
  })
  G.NamedTuple = P.class("NamedTuple",{}, {},nil,factory)
  R.need("python/typing_api")(P,G,H,param,dummy)
end
return M
