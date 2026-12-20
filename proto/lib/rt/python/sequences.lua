-- SPDX-License-Identifier: MIT
-- Install namedtuple and sequence types for collections.
local M = {}
function M.init(P,G)
  local fill_keywords = P.fill_keywords
  local H = R.need("python/stdlib")(P)
  local B,N,m = P.builtins,P.none,P.native_method
  G.namedtuple = P.native(function(a,kw)
    local name,fields,opts = a[1],a[2],H.options(kw)
    if type(fields) == "string" then fields = H.method((fields:gsub(","," ")),"split") end
    fields = H.array(fields)
    local ns,indices,defaults = {},{},P.dict()
    local cls = P.class(name,{B.tuple},ns)
    for i,k in ipairs(fields) do
      if type(k) ~= "string" then P.fail("TypeError") end
      if indices[k] or k:sub(1,1) == "_" or not H.method(k,"isidentifier") then
        if not opts.rename then P.fail("ValueError","Invalid field name: "..k) end
        k = "_"..(i-1)
        fields[i] = k
      end
      indices[k] = i
      ns[k] = H.call(B.property,P.native(function(args) return args[1].storage.data[i] end))
    end
    if opts.defaults and opts.defaults ~= N then
      local values = H.array(opts.defaults)
      if #values > #fields then P.fail("TypeError") end
      for i,v in ipairs(values) do P.set(defaults,fields[#fields-#values+i],v) end
    end
    ns._fields,ns._field_defaults = P.tuple(fields),defaults
    ns.__match_args__ = ns._fields
    local function make(owner,data)
      if #data ~= #fields then P.fail("TypeError") end
      local obj = P.instance(owner)
      obj.storage = P.tuple(data)
      return obj
    end
    ns.__new__ = P.native(function(args,keys)
      local data = {table.unpack(args,2)}
      fill_keywords(data, keys, function(name) return indices[name] end)
      for i,k in ipairs(fields) do
        if data[i] == nil then data[i] = P.lookup(defaults,k) end
        if data[i] == nil then P.fail("TypeError") end
      end
      return make(args[1],data)
    end)
    ns._make = H.call(B.classmethod,P.native(function(args) return make(args[1],H.array(args[2])) end))
    ns._asdict = m(function(args)
      local d = P.dict()
      for i,k in ipairs(fields) do P.set(d,k,args[1].storage.data[i]) end
      return d
    end)
    ns._replace = m(function(args,keys)
      local data = H.array(args[1])
      for _,pair in ipairs(keys) do
        local i = indices[pair[1]]
        if not i then P.fail("TypeError","unexpected field name: "..P.repr(pair[1])) end
        data[i] = pair[2]
      end
      return make(args[1].cls,data)
    end)
    ns.__replace__ = ns._replace
    ns.__repr__ = m(function(args)
      local parts = {}
      for i,k in ipairs(fields) do parts[i] = k.."="..P.repr(args[1].storage.data[i]) end
      return args[1].cls.name.."("..table.concat(parts,", ")..")"
    end)
    return cls
  end)
  local ns = {}
  G.deque = H.class("deque",ns)
  G.deque.native_name = "collections.deque"
  ns.__hash__ = N
  ns.__init__ = m(function(a,kw)
    local limit = H.options(kw).maxlen or a[3] or N
    if limit ~= N and P.index(limit) < 0 then P.fail("ValueError","maxlen must be non-negative") end
    a[1].items,a[1].limit = P.list({}),limit
    if a[2] ~= nil then H.method(a[1],"extend",a[2]) end
    return N
  end)
  ns.maxlen = H.call(B.property,P.native(function(a) return a[1].limit end))
  ns.__repr__ = m(function(a)
    local d = a[1]
    return "deque("..P.repr(d.items)..(d.limit ~= N and ", maxlen="..P.show(d.limit) or "")..")"
  end)
  for key,op in pairs({__eq__="Eq",__lt__="Lt",__le__="LtE",__gt__="Gt",__ge__="GtE"}) do
    ns[key] = m(function(a)
      if not P.isinstance(a[2],G.deque) then return P.notimpl end
      return P.compare(op,a[1].items,a[2].items)
    end)
  end
  ns.__add__ = m(function(a)
    if not P.isinstance(a[2],G.deque) then return P.notimpl end
    return H.call(G.deque,P.bin("Add",a[1].items,a[2].items),a[1].limit)
  end)
  ns.__mul__ = m(function(a)
    local d,n = a[1],P.index(a[2])
    if d.limit ~= N and d.items.n > 0 then n = math.min(n,1+d.limit//d.items.n) end
    return H.call(G.deque,P.bin("Mult",d.items,n),d.limit)
  end)
  ns.__rmul__ = ns.__mul__
  ns.__deepcopy__ = m(function(a)
    local d,memo = a[1],a[2]
    local result = H.call(G.deque,P.tuple({}),d.limit)
    P.set(memo,H.call(B.id,d),result)
    result.items = H.method(H.call(B.__import__,"copy"),"deepcopy",d.items,memo)
    return result
  end)
  ns.__len__ = m(function(a) return a[1].items.n end)
  ns.__iter__ = m(function(a) return P.iter_object(a[1].items) end)
  ns.__reversed__ = m(function(a) return H.call(B.reversed,a[1].items) end)
  ns.__getitem__ = m(function(a) return P.get(a[1].items,P.index(a[2])) end)
  ns.__setitem__ = m(function(a)
    P.set(a[1].items,P.index(a[2]),a[3])
    return N
  end)
  ns.__delitem__ = m(function(a)
    P.delete(a[1].items,P.index(a[2]))
    return N
  end)
  for _,key in ipairs({"clear","reverse","count","index","remove","insert"}) do
    ns[key] = m(function(a)
      if key == "insert" and a[1].limit == a[1].items.n then P.fail("IndexError","deque already at its maximum size") end
      return H.method(a[1].items,key,table.unpack(a,2))
    end)
  end
  for _,suffix in ipairs({"","left"}) do
    local left = suffix == "left"
    local function append(d,x)
      if left then H.method(d.items,"insert",0,x) else P.push(d.items,x) end
      if d.limit ~= N and d.items.n > d.limit then H.method(d.items,"pop",left and -1 or 0) end
      return N
    end
    ns["append"..suffix] = m(function(a) return append(a[1],a[2]) end)
    ns["extend"..suffix] = m(function(a)
      local src = a[2]
      if src == a[1] then src = H.call(B.list,src) end
      for x in P.iter(src) do append(a[1],x) end
      return N
    end)
    ns["pop"..suffix] = m(function(a)
      if a[1].items.n == 0 then P.fail("IndexError","pop from an empty deque") end
      return H.method(a[1].items,"pop",left and 0 or -1)
    end)
  end
  ns.rotate = m(function(a)
    local data = a[1].items
    local n = P.index(a[2] or 1)
    if data.n > 0 then
      local copy = {}
      for i,v in ipairs(data.data) do copy[(i-1+n%data.n)%data.n+1] = v end
      data.data = copy
    end
    return N
  end)
  ns.copy = m(function(a) return H.call(G.deque,a[1],a[1].limit) end)
  ns.__copy__ = ns.copy
end
return M
