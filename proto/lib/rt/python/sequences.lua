-- SPDX-License-Identifier: MIT
-- Install namedtuple and sequence types for collections.
local M = {}
function M.init(P,G)
  local H = R.need("python/stdlib")(P)
  local B,N,m = P.builtins,P.none,P.native_method
  local getter = {__module__="collections"}
  G._tuplegetter = P.class("_tuplegetter",{},getter)
  G._tuplegetter.constructor = P.native(function(a,k)
    if #a ~= 2 or #k > 0 then P.bad_call(a, k, 2, 2) end
    local obj = P.instance(G._tuplegetter)
    obj.field_index,obj.doc = P.index(a[1]),a[2]
    return obj
  end)
  getter.__doc__ = H.call(B.property,
    P.native(function(a) return a[1].doc end),
    P.native(function(a) a[1].doc = a[2]; return N end))
  getter.__get__ = m(function(a,k)
    if #a < 2 or #a > 3 or #k > 0 then P.bad_call(a, k, 2, 3) end
    if a[2] == N then
      if a[3] == nil or a[3] == N then P.fail("TypeError","__get__(None, None) is invalid") end
      return a[1]
    end
    local value,index = P.payload(a[2]),a[1].field_index
    if P.kind(value) ~= "tuple" then
      P.fail("TypeError",
        "descriptor for index '" .. index .. "' for tuple subclasses doesn't apply to '" .. P.type_name(value) .. "' object")
    end
    if index < 0 or index >= value.n then P.fail("IndexError","tuple index out of range") end
    return value.data[index+1]
  end)
  getter.__set__ = m(function() P.fail("AttributeError","can't set attribute") end)
  getter.__delete__ = m(function() P.fail("AttributeError","can't delete attribute") end)
  getter.__repr__ = m(function(a)
    return "_tuplegetter("..a[1].field_index..", "..P.repr(P.attr(a[1],"__doc__"))..")"
  end)
  getter.__reduce__ = m(function(a)
    return P.tuple({G._tuplegetter,P.tuple({a[1].field_index,P.attr(a[1],"__doc__")})})
  end)
  local function bad_field(name,twice)
    local shown=P.repr(name)
    if not H.method(name,"isidentifier") then return "Type names and field names must be valid identifiers: "..shown end
    if name:sub(1,1)=="_" then return "Field names cannot start with an underscore: "..shown end
    if twice then return "Encountered duplicate field name: "..shown end
    return "Type names and field names cannot be a keyword: "..shown
  end
  local bind=R.need("python/testargs")(P)
  function P.create_namedtuple(a,kw,bases)
    local opts=bind(a,kw,"typename field_names rename defaults module",2,2)
    local name,fields=opts.typename,opts.field_names
    local keyword=P.attr(P.import_module("keyword",0),"iskeyword")
    if type(name)~="string" then
      P.fail("ValueError", "Type names and field names must be valid identifiers: " .. P.repr(P.show(name)))
    end
    if not H.method(name,"isidentifier") or H.call(keyword,name) then
      P.fail("ValueError",bad_field(name))
    end
    local rename=opts.rename~=nil and P.truth(opts.rename)
    if type(fields) == "string" then fields = H.method((fields:gsub(","," ")),"split") end
    fields = H.array(fields)
    local ns,indices,defaults = {},{},P.dict()
    local module=opts.module
    if not module or module==N then
      local frame=P.current_frame()
      if frame then module=P.lookup(frame.context.globals,"__name__") end
    end
    ns.__module__=module
    for i,k in ipairs(fields) do
      if type(k) ~= "string" then
        P.fail("ValueError", "Type names and field names must be valid identifiers: " .. P.repr(P.show(k)))
      end
      if indices[k] or k:sub(1,1) == "_" or not H.method(k,"isidentifier") or H.call(keyword,k) then
        if not rename then P.fail("ValueError",bad_field(k,indices[k])) end
        k = "_"..(i-1)
        fields[i] = k
      end
      indices[k] = i
      ns[k] = H.call(G._tuplegetter,i-1,"Alias for field number "..(i-1))
    end
    if opts.defaults~=nil and opts.defaults ~= N then
      local values = H.array(opts.defaults)
      if #values > #fields then P.fail("TypeError", "Got more default values than field names") end
      for i,v in ipairs(values) do P.set(defaults,fields[#fields-#values+i],v) end
    end
    ns.__slots__=P.tuple({})
    ns.__doc__=name.."("..table.concat(fields,", ")..")"
    ns._fields,ns._field_defaults = P.tuple(fields),defaults
    ns.__match_args__ = ns._fields
    local function make(owner,data)
      if P.kind(owner)~="class" or not P.issubclass(owner,B.tuple) then
        P.fail("TypeError", P.bad_allocation("tuple", owner))
      end
      if #data ~= #fields then P.fail("TypeError", "Expected " .. #fields .. " arguments, got " .. #data) end
      local obj = P.instance(owner)
      obj.storage = P.tuple(data)
      return obj
    end
    local names={"_cls",table.unpack(fields)}
    local globals,builtins=P.dict(),P.dict()
    P.set(globals,"__builtins__",builtins)
    P.set(globals,"_tuple_new",P.attr(B.tuple,"__new__"))
    local global_env,context=P.function_context(globals,builtins)
    context.filename="<string>"
    local qualname=name..".__new__"
    local code=P.code("__new__",1,{},{},names,context,qualname)
    local function construct(env)
      local data={}
      for i,key in ipairs(fields) do data[i]=env[key] end
      return {value=make(env._cls,data)}
    end
    local new=P.fn(names,#names,0,defaults.data,construct,code)
    new.qualname,new.module=qualname,module
    P.record_body(new,global_env,context,{})
    ns.__new__=new
    ns.__getnewargs__ = m(function(args,keys)
      if #args~=1 or #keys>0 then P.bad_call(args, keys, 1, 1) end
      return args[1].storage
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
    local order={"__doc__","__slots__","_fields","_field_defaults","__new__","_make","_replace",
      "__replace__","__repr__","_asdict","__getnewargs__","__match_args__"}
    for _,field in ipairs(fields) do order[#order+1]=field end
    order[#order+1]="__module__"
    return P.class(name,bases or {B.tuple},ns,order)
  end
  G.namedtuple=P.native(function(a,k) return P.create_namedtuple(a,k) end)
  local ns = {}
  ns.__module__="collections"
  G.deque = H.class("deque",ns)
  G.deque.native_name = "collections.deque"
  ns.__hash__ = N
  local function changed(d)
    d.version = (d.version or 0) + 1
  end
  ns.__init__ = m(function(a,kw)
    changed(a[1])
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
  local function deque_iterator(d,reverse)
    local version,left = d.version,d.items.n
    local result = P.iterator(function()
      if reverse and left==0 then return nil end
      if d.version~=version then
        left=0
        P.fail("RuntimeError","deque mutated during iteration")
      end
      if left==0 then return nil end
      local index = reverse and left or d.items.n-left+1
      left=left-1
      return d.items.data[index]
    end)
    result.length_hint = function() return left end
    return result
  end
  ns.__iter__ = m(function(a) return deque_iterator(a[1],false) end)
  ns.__reversed__ = m(function(a) return deque_iterator(a[1],true) end)
  local function place(a)
    local size,i = a[1].items.n,P.index(a[2])
    if i < -size or i >= size then P.fail("IndexError","deque index out of range") end
    return i
  end
  ns.__getitem__ = m(function(a) return P.get(a[1].items,place(a)) end)
  ns.__setitem__ = m(function(a)
    P.set(a[1].items,place(a),a[3])
    return N
  end)
  ns.__delitem__ = m(function(a)
    P.delete(a[1].items,place(a))
    changed(a[1])
    return N
  end)
  for _,key in ipairs({"clear","reverse","count","index","remove","insert"}) do
    ns[key] = m(function(a)
      if key == "insert" and a[1].limit == a[1].items.n then P.fail("IndexError","deque already at its maximum size") end
      local size = a[1].items.n
      local ok,value = pcall(H.method,a[1].items,key,table.unpack(a,2))
      if not ok then
        if (key == "index" or key == "remove") and P.is_exception(value) and P.matches(value,B.ValueError) then
          P.fail("ValueError",P.repr(a[2]).." is not in deque")
        end
        error(value,0)
      end
      if size ~= a[1].items.n then changed(a[1]) end
      return value
    end)
  end
  for _,suffix in ipairs({"","left"}) do
    local left = suffix == "left"
    local function append(d,x)
      changed(d)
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
      changed(a[1])
      return H.method(a[1].items,"pop",left and 0 or -1)
    end)
  end
  ns.rotate = m(function(a)
    local data = a[1].items
    local n = P.index(a[2] or 1)
    if data.n > 1 then
      changed(a[1])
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
