-- SPDX-License-Identifier: MIT
-- Element storage, child mutations and traversal.
return function(P,G,H,ns)
  local _,bindArgs=R.need("python/nativeargs")(P)
  local N,B,nativeMethod=P.none,P.builtins,P.native_method
  local function check(child)
    if not P.isinstance(child,G.Element) then P.fail("TypeError","expected an Element") end
  end
  local function validate(children)
    for child in P.iter(children) do check(child) end
    return children
  end
  ns.__repr__=nativeMethod(function(a)
    return ("<Element %s at 0x%x>"):format(P.repr(P.attr(a[1],"tag")),H.call(B.id,a[1]))
  end)
  ns.makeelement=nativeMethod(function(a,k)
    bindArgs(a,k,{false,"tag","attrib"},3)
    return H.call(a[1].cls,a[2],a[3])
  end)
  local fields={"tag","attrib","text","tail"}
  ns.__copy__=nativeMethod(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    local obj=a[1]
    local result=P.instance(obj.cls)
    for _,key in ipairs(fields) do P.setattr(result,key,P.attr(obj,key)) end
    result.children=H.call(B.list,obj.children)
    return result
  end)
  ns.__deepcopy__=nativeMethod(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    local obj,memo=a[1],a[2]
    local result=P.instance(obj.cls)
    P.set(memo,H.call(B.id,obj),result)
    local copy=P.attr(P.import_module("copy",0),"deepcopy")
    for _,key in ipairs(fields) do P.setattr(result,key,H.call(copy,P.attr(obj,key),memo)) end
    local count=P.length(obj.children)
    result.children=validate(H.call(copy,obj.children,memo))
    if count>P.length(obj.children) then P.fail("RuntimeError","children changed during deepcopy") end
    return result
  end)
  ns.__getstate__=nativeMethod(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    local state=P.dict()
    for _,key in ipairs(fields) do P.set(state,key,P.attr(a[1],key)) end
    P.set(state,"_children",a[1].children)
    return state
  end)
  ns.__setstate__=nativeMethod(function(a,k)
    if #a~=2 or #k>0 then P.bad_call(a, k, 2, 2) end
    local obj,state=a[1],a[2]
    if P.kind(state)~="dict" then P.fail("TypeError", "Expected a mapping, got "..P.repr(state)) end
    local tag=P.get(state,"tag")
    local children=H.optional(P.lookup(state,"_children"),P.list({}))
    if P.kind(children)~="list" then
      P.fail("TypeError", "Expected a list of children, got "..P.repr(children))
    end
    obj.children=validate(children)
    P.setattr(obj,"tag",tag)
    P.setattr(obj,"attrib",H.optional(P.lookup(state,"attrib"),P.dict()))
    for _,key in ipairs({"text","tail"}) do P.setattr(obj,key,H.optional(P.lookup(state,key),N)) end
    return N
  end)
  ns.__len__=nativeMethod(function(a) return P.length(a[1].children) end)
  ns.__iter__=nativeMethod(function(a) return H.call(B.iter,a[1].children) end)
  ns.__getitem__=nativeMethod(function(a) return P.get(a[1].children,a[2]) end)
  ns.__delitem__=nativeMethod(function(a)
    P.delete(a[1].children,a[2])
    return N
  end)
  ns.__setitem__=nativeMethod(function(a)
    if P.kind(a[2])=="slice" then a[3]=validate(H.call(B.list,a[3]))
    else check(a[3]) end
    P.set(a[1].children,a[2],a[3])
    return N
  end)
  for _,key in ipairs({"append","extend","insert","remove"}) do
    ns[key]=nativeMethod(function(a,k)
      if #k>0 or #a~=(key=="insert" and 3 or 2) then
        P.bad_call(a,k,key=="insert" and 3 or 2,key=="insert" and 3 or 2)
      end
      if key=="extend" then a[2]=validate(H.call(B.list,a[2]))
      elseif key~="remove" then check(a[#a]) end
      return H.method(a[1].children,key,table.unpack(a,2))
    end)
  end
  for _,key in ipairs({"get","keys","items"}) do
    ns[key]=nativeMethod(function(a,k)
      if key=="get" then bindArgs(a,k,{false,"key","default"},2)
      elseif #k>0 then P.bad_call(a,k,1,1) end
      local v=H.method(P.attr(a[1],"attrib"),key,table.unpack(a,2))
      if key=="get" then return v end
      return H.call(B.list,v)
    end)
  end
  ns.set=nativeMethod(function(a)
    P.set(P.attr(a[1],"attrib"),a[2],a[3])
    return N
  end)
  ns.clear=nativeMethod(function(a)
    H.method(P.attr(a[1],"attrib"),"clear")
    H.method(a[1].children,"clear")
    P.setattr(a[1],"text",N)
    P.setattr(a[1],"tail",N)
    return N
  end)
  ns.__bool__=nativeMethod(function(a)
    local message="Testing an element's truth value will always return True in future versions.  "
      .."Use specific 'len(elem)' or 'elem is not None' test instead."
    H.method(P.import_module("warnings",0),"warn",message,B.DeprecationWarning)
    return P.length(a[1].children)>0
  end)
  local methods={__module__="xml.etree.ElementTree"}
  local iterator=H.class("_elementtree._element_iterator",methods)
  methods.__iter__=nativeMethod(function(a) return a[1] end)
  methods.__reduce__=nativeMethod(function() P.fail("TypeError","cannot pickle element iterator") end)
  methods.__next__=nativeMethod(function(a)
    local it=a[1]
    local stack=it.stack
    while #stack>0 do
      local frame=stack[#stack]
      local el=frame.node
      if frame.index==nil then
        frame.index=0
        local tag=P.attr(el,"tag")
        if it.text then
          if tag~=N and type(tag)~="string" then frame.skip=true
          else
            local value=P.attr(el,"text")
            if P.truth(value) then return value end
          end
        elseif it.filter==N or P.eq(tag,it.filter) then return el end
      elseif not frame.skip and frame.index<P.length(el.children) then
        local child=P.get(el.children,frame.index)
        frame.index=frame.index+1
        stack[#stack+1]={node=child}
      else
        stack[#stack]=nil
        if it.text and #stack>0 then
          local value=P.attr(el,"tail")
          if P.truth(value) then return value end
        end
      end
    end
    P.fail("StopIteration")
  end)
  local function iterate(el,tag,text)
    local it=P.instance(iterator)
    it.stack,it.text={{node=el}},text
    it.filter=tag=="*" and N or H.optional(tag,N)
    return it
  end
  ns.iter=nativeMethod(function(a,k)
    bindArgs(a,k,{false,"tag"},1)
    return iterate(a[1],a[2],false)
  end)
  ns.itertext=nativeMethod(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    return iterate(a[1],nil,true)
  end)
end
