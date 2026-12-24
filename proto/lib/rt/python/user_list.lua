-- SPDX-License-Identifier: MIT
-- collections.UserList: a mutable sequence around a list.
return function(P,G,H,abc)
  local B,N,m = P.builtins,P.none,P.native_method
  local bind = R.need("python/testargs")(P)
  local ns = {__module__="collections",__hash__=N}
  local cls = P.class("UserList",{abc.MutableSequence},ns)
  cls.has_dict = true
  G.UserList = cls
  ns.__dict__ = H.call(B.property,P.native(function(a) return P.attribute_dict(a[1]) end))
  local function data(obj) return P.attr(obj,"data") end
  local function plain(x) return P.isinstance(x,cls) and data(x) or x end
  local function list(x) return H.call(B.list,plain(x)) end
  local function wrap(obj,items) return H.call(obj.cls,items) end

  ns.__init__ = m(function(a,k)
    local o = bind(a,k,"self initlist",1)
    local from = H.optional(o.initlist,N)
    P.write_attribute(o.self,"data",from == N and P.list({}) or H.call(B.list,plain(from)))
    return N
  end)
  ns.__repr__ = m(function(a) return P.repr(data(a[1])) end)
  ns.__len__ = m(function(a) return P.length(data(a[1])) end)
  ns.__contains__ = m(function(a) return P.contains(data(a[1]),a[2]) end)
  for name,op in pairs({eq="Eq",lt="Lt",le="LtE",gt="Gt",ge="GtE"}) do
    ns["__"..name.."__"] = m(function(a) return P.compare(op,data(a[1]),plain(a[2])) end)
  end
  ns.__getitem__ = m(function(a)
    local item = P.get(data(a[1]),a[2])
    return P.kind(a[2]) == "slice" and wrap(a[1],item) or item
  end)
  ns.__setitem__ = m(function(a)
    P.set(data(a[1]),a[2],a[3])
    return N
  end)
  ns.__delitem__ = m(function(a)
    P.delete(data(a[1]),a[2])
    return N
  end)
  ns.__add__ = m(function(a) return wrap(a[1],P.bin("Add",data(a[1]),list(a[2]))) end)
  ns.__radd__ = m(function(a) return wrap(a[1],P.bin("Add",list(a[2]),data(a[1]))) end)
  ns.__mul__ = m(function(a) return wrap(a[1],P.bin("Mult",data(a[1]),a[2])) end)
  ns.__rmul__ = ns.__mul__
  ns.__iadd__ = m(function(a)
    H.method(data(a[1]),"extend",plain(a[2]))
    return a[1]
  end)
  ns.__imul__ = m(function(a)
    local items = data(a[1])
    P.write_attribute(a[1],"data",H.method(items,"__imul__",a[2]))
    return a[1]
  end)
  -- name and parameters: * has to be given
  for spec in ("append *item|clear|count *item|insert *i *item|pop i|remove *item|reverse|extend *other"):gmatch("[^|]+") do
    local name,params = spec:match("^(%w+)%s*(.-)$")
    local required = select(2,params:gsub("%*",""))
    local names = "self "..params:gsub("%*","")
    ns[name] = m(function(a,k)
      local o,args = bind(a,k,names,required+1),{}
      for key in params:gmatch("%w+") do args[#args+1] = o[key] end
      if name == "extend" then args[1] = plain(args[1]) end
      return H.method(data(o.self),name,table.unpack(args))
    end)
  end
  for _,name in ipairs({"index","sort"}) do
    ns[name] = m(function(a,k) return P.call(P.attr(data(a[1]),name),{table.unpack(a,2)},k) end)
  end
  ns.copy = m(function(a,k)
    bind(a,k,"self",1)
    return wrap(a[1],a[1])
  end)
  ns.__copy__ = m(function(a)
    local copy = H.method(a[1].cls,"__new__",a[1].cls)
    local attrs = P.attribute_dict(a[1])
    for key in P.iter(attrs) do P.set(P.attribute_dict(copy),key,P.get(attrs,key)) end
    P.set(P.attribute_dict(copy),"data",H.call(B.list,data(a[1])))
    return copy
  end)
end
