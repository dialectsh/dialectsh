-- SPDX-License-Identifier: MIT
-- TypedDict classes describe keys at runtime, but construct plain dictionaries.
return function(P,G,H)
  local B=P.builtins
  local function qualifiers(hint,total)
    local readonly=false
    while P.kind(hint)=="alias" do
      local form=hint.origin
      if form==G.Required then total=true
      elseif form==G.NotRequired then total=false
      elseif form==G.ReadOnly then readonly=true
      elseif form~=G.Annotated then break end
      hint=hint.args.data[1]
    end
    return hint,total,readonly
  end
  local function build(meta,name,bases,body,total)
    if type(name)~="string" then P.fail("TypeError", P.must_be("type.__new__() argument 1","str",name)) end
    local ns,annotations,required,readonly={},P.dict(),{},{}
    for key in P.iter(body) do ns[key]=P.get(body,key) end
    local generic=false
    local contexts={}
    for _,base in ipairs(bases.data) do
      if base==G.Generic then generic=true
      elseif base.typed_dict then
        generic=generic or base.parameters~=nil
        local parent=base.namespace
        for key in P.iter(parent.__annotations__) do
          contexts[key]=base.hint_globals[key]
          required[key]=P.has(parent.__required_keys__,key)
          readonly[key]=P.has(parent.__readonly_keys__,key)
        end
        P.update(annotations,parent.__annotations__)
      elseif base~=G.TypedDict then
        P.fail("TypeError","cannot inherit from both a TypedDict type and a non-TypedDict base class")
      end
    end
    local own=ns.__annotations__ or P.dict()
    for key in P.iter(own) do
      contexts[key]=P.current_context().globals
      local _,needed,locked=qualifiers(P.get(own,key),total)
      if locked and readonly[key]==false then P.fail("TypeError","Cannot override mutable key "..P.repr(key).." with read-only key") end
      required[key],readonly[key]=needed,locked
    end
    P.update(annotations,own)
    local function keys(flags,expected)
      local result={}
      for key in P.iter(annotations) do
        if flags[key]==expected then result[#result+1]=key end
      end
      return H.call(B.frozenset,P.list(result))
    end
    ns.__required_keys__,ns.__optional_keys__=keys(required,true),keys(required,false)
    ns.__readonly_keys__,ns.__mutable_keys__=keys(readonly,true),keys(readonly,false)
    ns.__annotations__,ns.__total__=annotations,total
    ns.__orig_bases__=ns.__orig_bases__ or bases
    if generic then
      for _,base in ipairs(ns.__orig_bases__.data) do
        if P.kind(base)=="alias" and base.origin==G.Generic then
          local declared={}
          for _,param in ipairs(P.type_parameters(base.args).data) do declared[param]=true end
          for _,param in ipairs(P.type_parameters(ns.__orig_bases__).data) do
            if not declared[param] then P.fail("TypeError","Type variable missing from Generic parameters") end
          end
        end
      end
    end
    ns.__module__=ns.__module__ or P.lookup(P.current_context().globals,"__name__")
    local cls=P.class(name,generic and {G.Generic,B.dict} or {B.dict},ns,nil,meta)
    cls.typed_dict=true
    cls.hint_globals=contexts
    if generic then P.generic_class(cls) end
    return cls
  end
  local function no_check() P.fail("TypeError","TypedDict does not support instance and class checks") end
  local meta=P.class("_TypedDictMeta",{B.type},{
    __instancecheck__=P.native_method(no_check),
    __subclasscheck__=P.native_method(no_check),
    __new__=P.native(function(a,k)
      local opts=H.bind({},k,{}, {total=true})
      return build(a[1],a[2],a[3],a[4],P.truth(H.optional(opts.total,true)))
    end),
    __call__=P.native_method(function(a,k)
      if a[1]~=G.TypedDict then return P.call(B.dict,{table.unpack(a,2)},k) end
      if #a<2 or #a>3 then P.bad_call(a, nil, 2, 3) end
      local fields=H.optional(a[3],P.dict())
      if fields==P.none then fields=P.dict() end
      local opts=H.bind({},k,{}, {total=true})
      if #a==2 or a[3]==P.none then
        local prefix=#a==2 and "Failing to pass a value for" or "Passing `None` as"
        local message=prefix.." the 'fields' parameter is deprecated and will be disallowed in Python 3.15. "..
          "To create a TypedDict class with 0 fields using the functional syntax, pass an empty dictionary, e.g. `"..
          P.str_object(a[2]).." = TypedDict("..P.repr(a[2])..", {})`."
        H.method(P.import_module("warnings",0),"warn",message,B.DeprecationWarning)
      end
      local body=P.dict()
      P.set(body,"__annotations__",H.call(B.dict,fields))
      return build(a[1].meta,a[2],P.tuple({a[1]}),body,P.truth(H.optional(opts.total,true)))
    end)
  })
  G.TypedDict=P.class("TypedDict",{},{__module__="typing"},nil,meta)
  return qualifiers
end
