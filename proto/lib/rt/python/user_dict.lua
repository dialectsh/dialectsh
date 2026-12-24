-- SPDX-License-Identifier: MIT
-- collections.UserDict: a mutable mapping around a dict. What is not here comes from MutableMapping and goes through
-- the item methods, so that a subclass that changes one of those changes all.
return function(P,G,H,abc)
  local B,N,m = P.builtins,P.none,P.native_method
  local bind = R.need("python/testargs")(P)
  local ns = {__module__="collections"}
  local cls = P.class("UserDict",{abc.MutableMapping},ns)
  cls.has_dict = true
  G.UserDict = cls
  ns.__dict__ = H.call(B.property,P.native(function(a) return P.attribute_dict(a[1]) end))
  local function data(obj) return P.attr(obj,"data") end
  local function plain(x) return P.isinstance(x,cls) and data(x) or x end

  ns.__init__ = m(function(a,k)
    if #a > 2 then P.too_many(#a,1,2) end
    P.write_attribute(a[1],"data",P.dict())
    if a[2] ~= nil and a[2] ~= N then H.method(a[1],"update",a[2]) end
    if #k > 0 then P.call(P.attr(a[1],"update"),{},k) end
    return N
  end)
  ns.__len__ = m(function(a) return P.length(data(a[1])) end)
  ns.__iter__ = m(function(a) return P.iter_object(data(a[1])) end)
  ns.__repr__ = m(function(a) return P.repr(data(a[1])) end)
  ns.__contains__ = m(function(a) return P.contains(data(a[1]),a[2]) end)
  ns.__getitem__ = m(function(a)
    local items,key = data(a[1]),a[2]
    if P.contains(items,key) then return P.get(items,key) end
    local missing = P.special(a[1],"__missing__")
    if missing then return H.call(missing,key) end
    P.fail("KeyError",key)
  end)
  ns.__setitem__ = m(function(a)
    P.set(data(a[1]),a[2],a[3])
    return N
  end)
  ns.__delitem__ = m(function(a)
    P.delete(data(a[1]),a[2])
    return N
  end)
  -- (a key that is not there is not asked of __missing__)
  ns.get = m(function(a,k)
    local o = bind(a,k,"self key default",2)
    if P.contains(o.self,o.key) then return P.get(o.self,o.key) end
    return H.optional(o.default,N)
  end)
  local function union(x,y)
    if not H.call(B.isinstance,y,P.tuple({B.dict,cls})) then return nil end
    return P.bin("BitOr",plain(x),plain(y))
  end
  ns.__or__ = m(function(a)
    local both = union(a[1],a[2])
    return both and H.call(a[1].cls,both) or P.notimpl
  end)
  ns.__ror__ = m(function(a)
    if not union(a[1],a[2]) then return P.notimpl end
    return H.call(a[1].cls,union(a[2],a[1]))
  end)
  ns.__ior__ = m(function(a)
    H.method(data(a[1]),"__ior__",plain(a[2]))
    return a[1]
  end)
  local function duplicate(obj)
    local copy = H.method(obj.cls,"__new__",obj.cls)
    local attrs = P.attribute_dict(obj)
    for key in P.iter(attrs) do P.set(P.attribute_dict(copy),key,P.get(attrs,key)) end
    P.set(P.attribute_dict(copy),"data",H.method(data(obj),"copy"))
    return copy
  end
  ns.__copy__ = m(function(a) return duplicate(a[1]) end)
  ns.copy = m(function(a,k)
    bind(a,k,"self",1)
    local obj,items = a[1],data(a[1])
    if obj.cls == cls then return H.call(cls,items) end
    P.write_attribute(obj,"data",P.dict())
    local ok,copy = pcall(H.call,P.attr(P.import_module("copy",0),"copy"),obj)
    P.write_attribute(obj,"data",items)
    if not ok then error(copy,0) end
    H.method(copy,"update",obj)
    return copy
  end)
  ns.fromkeys = H.call(B.classmethod,P.native(function(a,k)
    local o = bind(a,k,"cls iterable value",2)
    local made = H.call(o.cls)
    for key in P.iter(o.iterable) do P.set(made,key,H.optional(o.value,N)) end
    return made
  end))
end
