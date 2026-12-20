-- SPDX-License-Identifier: MIT
-- Resolve annotations in the namespace of the object that defined them.
return function(P,G,H,qualifiers)
  local B,N=P.builtins,P.none
  local function module_globals(name)
    local mod=P.lookup(P.modules,name)
    return mod and mod.attributes or N
  end
  local function resolve(x,env,locals,extras,active,parameters)
    if x==N then return P.typeof(N) end
    if type(x)=="string" then x=H.call(G.ForwardRef,x) end
    if P.kind(x)=="instance" and x.forward then
      local fields=x.attrs
      local name=fields.__forward_arg__
      if active[name] then return x end
      active[name]=true
      local scope=module_globals(fields.__forward_module__)
      if scope~=N then env=scope end
      local value=resolve(H.call(B.eval,x.code,env,locals),env,locals,extras,active)
      active[name]=nil
      fields.__forward_evaluated__,fields.__forward_value__=true,value
      return value
    end
    local kind=P.kind(x)
    if kind~="alias" and kind~="union" and not (parameters and kind=="tuple") then return x end
    if x.origin==G.Literal then return x end
    local args,changed={},false
    for i,arg in ipairs(parameters and kind=="tuple" and x.data or x.args.data) do
      if i>1 and x.origin==G.Annotated then args[i]=arg
      else args[i]=resolve(arg,env,locals,extras,active,i==1 and x.origin==G.Callable) end
      changed=changed or args[i]~=arg
    end
    if kind=="tuple" then return changed and P.tuple(args) or x end
    if changed then
      if kind=="union" then
        local typing=x.typing
        x=args[1]
        for i=2,#args do x=P.make_union(x,args[i],typing) end
      elseif x.origin==G.Callable then
        x=P.callable_alias(x.origin,P.tuple(args))
      elseif x.origin==G.Annotated then
        x=P.get(G.Annotated,P.tuple(args))
      else
        x=P.alias(x.origin,P.tuple(args),x.unpacked)
      end
    end
    if not extras then x=qualifiers(x) end
    return x
  end
  return P.native(function(a,k)
    local opts=H.bind(a,k,{"obj","globalns","localns","include_extras"})
    local obj,out=opts.obj,P.dict()
    if obj==nil then P.fail("TypeError") end
    if P.truth(H.get(obj,"__no_type_check__")) then return out end
    local extras=P.truth(H.optional(opts.include_extras,false))
    local function collect(owner,hints)
      if hints==N then return end
      local env=H.optional(opts.globalns,N)
      local contexts=P.kind(owner)=="class" and owner.hint_globals
      if env==N then
        if P.kind(owner)=="instance" and owner.module_name then env=owner.attributes
        else
          env=H.get(owner,"__globals__")
          if env==N then env=module_globals(H.get(owner,"__module__")) end
        end
      else contexts=nil end
      local locals=H.optional(opts.localns,N)
      if P.kind(owner)=="class" and locals==N and not contexts then
        locals=H.call(B.dict,P.attr(owner,"__dict__"))
        if opts.globalns==nil and env~=N then env,locals=locals,env end
      end
      for key in P.iter(hints) do
        local scope=contexts and contexts[key] or env
        P.set(out,key,resolve(P.get(hints,key),scope,locals,extras,{}))
      end
    end
    if P.kind(obj)=="class" then
      for i=#obj.mro,1,-1 do
        local base=obj.mro[i]
        collect(base,base.namespace.__annotations__ or N)
      end
    else
      local hints=H.get(obj,"__annotations__")
      if hints==N and not H.call(B.callable,obj) and not (P.kind(obj)=="instance" and obj.module_name) then
        P.fail("TypeError","expected a module, class, method or function")
      end
      collect(obj,hints)
    end
    return out
  end)
end
