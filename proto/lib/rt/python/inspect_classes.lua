-- SPDX-License-Identifier: MIT
-- Class attribute records, including descriptors and metaclass attributes.
return function(P,G,named)
  local H=R.need("python/stdlib")(P)
  local fn,_,get=R.need("python/nativeargs")(P)
  local B=P.builtins
  local missing={}
  local dynamic=P.attr(P.import_module("types",0),"DynamicClassAttribute")
  G.Attribute=H.call(named,"Attribute","name kind defining_class object")
  G.classify_class_attrs=fn({"cls"},1,function(cls)
    local bases=H.array(P.attr(cls,"__mro__"))
    local metas=H.array(P.attr(P.typeof(cls),"__mro__"))
    local result,delayed={},{}
    for name in P.iter(H.call(B.dir,cls)) do
      local value=get(cls,name,missing)
      local raw,owner=missing,nil
      for _,chain in ipairs({bases,metas}) do
        for _,base in ipairs(chain) do
          local dict=P.attr(base,"__dict__")
          if P.truth(H.call(P.attr(dict,"__contains__"),name)) then
            raw=P.get(dict,name)
            owner=base
            break
          end
        end
        if owner then break end
      end
      local virtual_owner
      if value~=missing and (not owner or P.isinstance(raw,dynamic)) then
        for _,meta in ipairs(metas) do
          local dict=P.attr(meta,"__dict__")
          local getter=H.call(P.attr(dict,"get"),"__getattr__",missing)
          if getter~=missing then
            local ok,found=pcall(H.call,getter,cls,name)
            if ok and rawequal(found,value) then virtual_owner=meta end
          end
        end
      end
      if virtual_owner then
        result[#result+1]=H.call(G.Attribute,name,"data",virtual_owner,value)
      end
      if owner then
        local kind="data"
        if P.isinstance(raw,B.staticmethod) or name=="__new__" then
          kind="static method"
          value=raw
        elseif P.isinstance(raw,B.classmethod) then
          kind="class method"
          value=raw
        elseif P.isinstance(raw,B.property) and not P.isinstance(raw,dynamic) then
          kind="property"
          value=raw
        elseif H.call(G.isroutine,raw) then
          kind="method"
        end
        if value==missing or P.isinstance(raw,dynamic) then value=raw end
        local target=P.isinstance(raw,dynamic) and delayed or result
        target[#target+1]=H.call(G.Attribute,name,kind,owner,value)
      end
    end
    for _,record in ipairs(delayed) do result[#result+1]=record end
    return P.list(result)
  end)
  G.getclasstree=fn({"classes","unique"},1,function(classes,unique)
    local nodes,children,roots,known={},{},{},{}
    for cls in P.iter(classes) do
      if not known[cls] then
        nodes[#nodes+1]=cls
        known[cls]=true
      end
    end
    local once=unique~=nil and P.truth(unique)
    for _,cls in ipairs(nodes) do
      local bases=P.attr(cls,"__bases__")
      if not P.truth(bases) then roots[cls]=true end
      for base in P.iter(bases) do
        children[base]=children[base] or {}
        table.insert(children[base],cls)
        if not known[base] then roots[base]=true end
        if once then break end
      end
    end
    local function tree(items)
      table.sort(items,function(a,b) return P.attr(a,"__name__")<P.attr(b,"__name__") end)
      local result={}
      for _,cls in ipairs(items) do
        result[#result+1]=P.tuple({cls,P.attr(cls,"__bases__")})
        if children[cls] then result[#result+1]=tree(children[cls]) end
      end
      return P.list(result)
    end
    local top={}
    for cls in pairs(roots) do top[#top+1]=cls end
    return tree(top)
  end)
end
