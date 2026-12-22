-- SPDX-License-Identifier: MIT
-- Expand objects with a known representation only after they exceed the line.
return function(P,H)
  local function matches(v,module,name)
    local mod=P.lookup(P.modules,module)
    if not mod or mod==P.none then return end
    local cls=P.read_attribute(mod,name)
    if P.kind(cls)=="class" and P.issubclass(v.cls,cls) and
        P.special_raw(v,"__repr__")==cls.namespace.__repr__ then return cls end
  end
  return function(v,col,extra,level,render)
    local repr=P.special_raw(v,"__repr__")
    local spec=P.kind(repr)=="native" and repr.dataclass_fields
    local namespace=matches(v,"types","SimpleNamespace")
    local name=v.cls.name
    if spec then name=v.cls.qualname end
    if namespace==v.cls then name="namespace" end
    local prefix=name.."("
    local start=col+utf8.len(prefix)
    local sep=",\n"..string.rep(" ",start)
    local function child(value,label,tail)
      return label..render(value,start+utf8.len(label,1,-1,true),tail,level+1)
    end
    if spec or namespace then
      local items={}
      if spec then
        for _,field in ipairs(spec) do
          if field.repr then items[#items+1]={field.name,P.attr(v,field.name)} end
        end
      else
        local d=P.attribute_dict(v)
        for key in P.iter(d) do
          if type(key)=="string" then items[#items+1]={key,P.get(d,key)} end
        end
      end
      local lines={}
      for i,pair in ipairs(items) do
        lines[i]=child(pair[2],pair[1].."=",i==#items and extra+1 or 1)
      end
      return prefix..table.concat(lines,sep)..")"
    end
    local function container(data,ordered)
      return prefix..render(data,start,extra+1,level+1,ordered)..")"
    end
    if matches(v,"types","MappingProxyType") then
      return container(v.original or v.mapping)
    end
    local function collection(kind) return matches(v,"collections",kind) end
    if collection("ChainMap") then
      local maps=H.array(P.attr(v,"maps"))
      local lines={}
      for i,m in ipairs(maps) do
        lines[i]=child(m,"",i==#maps and extra+1 or 1)
      end
      return prefix..table.concat(lines,sep)..")"
    end
    if collection("deque") then
      local items=H.call(P.builtins.list,v)
      local max=P.attr(v,"maxlen")
      if max==P.none then return container(items) end
      if items.n==0 then return end
      return prefix..child(items,"",1)..sep.."maxlen="..P.repr(max)..")"
    end
    if not v.storage or v.storage.n==0 then return end
    if collection("OrderedDict") then
      return container(H.call(P.builtins.list,H.method(v,"items")))
    end
    if collection("defaultdict") then
      return prefix..P.repr(P.attr(v,"default_factory"))..sep..child(v.storage,"",extra+1)..")"
    end
    if collection("Counter") then
      return container(H.call(P.builtins.dict,H.method(v,"most_common")),true)
    end
  end
end
