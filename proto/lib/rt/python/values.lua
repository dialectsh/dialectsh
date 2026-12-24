-- SPDX-License-Identifier: MIT
-- Install Python values and ordered key storage for the runtime. iter.lua walks the keys.
local M = {}
local T = R.need("python/textindex")

function M.install(P)
  local kind, integer, fail = P.kind, P.integer, P.fail
  local N, B = P.none, P.builtins
  local I = P.ints

  function P.list(values) return {tag="list", data=values, n=#values} end
  local empty_tuple = {tag="tuple", data={}, n=0}
  function P.tuple(values)
    if #values == 0 then return empty_tuple end
    return {tag="tuple", data=values, n=#values}
  end
  function P.dict() return {tag="dict", data={}, keys={}, n=0} end
  function P.setof(values)
    local self = P.dict()
    self.tag = "set"
    for _,v in ipairs(values) do P.push(self,v) end
    return self
  end
  function P.length(v)
    if v ~= nil and v == P.ascii_line then return #v end
    local tag = kind(v)
    if tag=="view" then return v.source.n end
    if tag=="string" then
      if #v<=T.SHORT then return (utf8.len(v,1,-1,true)) end
      return T.length(v)
    end
    if P.byte_kind(tag) then return #v.raw end
    if tag=="range" and type(v.n)=="table" then fail("OverflowError", "range is too large") end
    if tag=="list" or tag=="tuple" or tag=="dict" or tag=="set" or tag=="frozenset" or tag=="range" then return v.n end
    local f = P.special(v,"__len__")
    if f then
      local n = P.wide_index(P.call(f,{},{}))
      if I.negative(n) then fail("ValueError","__len__() should return >= 0") end
      if type(n)=="table" then fail("OverflowError", "cannot fit 'int' into an index-sized integer") end
      return n
    end
    fail("TypeError", "object of type '" .. P.type_name(v) .. "' has no len()")
  end
  function P.truth(v)
    if v==N or v==false or v==0 or v=="" then return false end
    if v == true or type(v) ~= "table" then return true end
    local tag=v.tag
    if tag=="view" then return v.source.n~=0 end
    if P.byte_kind(tag) then return #v.raw~=0 end
    if tag=="instance" or tag=="class" then
      local test=P.special(v,"__bool__")
      if test then
        local answer=P.call(test,{},{})
        if type(answer)~="boolean" then
          fail("TypeError", "__bool__ should return bool, returned " .. P.type_name(answer))
        end
        return answer
      end
      if P.special_raw(v,"__len__")~=nil then return P.length(v)>0 end
    elseif tag=="list" or tag=="tuple" or tag=="dict" or tag=="set" or tag=="frozenset" or tag=="range" then
      return v.n~=0
    end
    return true
  end
  local function eq_slot(obj)
    local op, receiver = P.special(obj, "__eq__", true)
    if op ~= nil then return op, receiver end
    local k = kind(obj)
    if k == "view" and P.view_slot then return P.view_slot(obj, "__eq__") end
    if k ~= "instance" and k ~= "class" then
      local cls = P.typeof(obj)
      if kind(cls) == "class" and cls.layout and cls ~= B.type then
        return P.primitive_method(cls, obj, "__eq__")
      end
    end
  end

  function P.eq(a,b)
    local left,right=kind(a),kind(b)
    if left=="instance" or right=="instance" or left=="class" or right=="class" then
      local ta = left == "instance" and a.cls or P.typeof(a)
      local tb = right == "instance" and b.cls or P.typeof(b)
      if ta~=tb and kind(ta)=="class" and kind(tb)=="class" and P.issubclass(tb,ta) then
        a,b=b,a
      end
      for _=1,2 do
        local op, receiver = eq_slot(a)
        if op then
          local x
          if receiver then x = P.positional(op, receiver, b)
          else x = P.call(op, {b}, {}) end
          if x~=P.notimpl then return x end
        end
        a,b=b,a
      end
      return P.identical(a,b)
    end
    if left=="number" and right=="number" then return I.cmp(a,b)==0 end
    if P.identical(a,b) then return true end
    if P.byte_kind(left) and P.byte_kind(right) then return a.raw==b.raw end
    if left=="boolean" then a=integer(a) end
    if right=="boolean" then b=integer(b) end
    if P.setlike(a) and P.setlike(b) then return P.set_compare("Eq",a,b) end
    if left~=right then return a==b end
    if left=="union" or left=="alias" then return P.typeexpr_equal(a,b) end
    if left=="slice" then return P.eq(P.slice_parts(a),P.slice_parts(b)) end
    if left=="range" then
      return I.cmp(a.n,b.n)==0 and (a.n==0 or (I.cmp(a.start,b.start)==0 and (a.n==1 or I.cmp(a.step,b.step)==0)))
    end
    if left=="bound" then return a.receiver==b.receiver and a.fn==b.fn end
    if left=="native" then return a.receiver~=nil and a.receiver==b.receiver and a.method==b.method end
    if left=="list" or left=="tuple" then
      if a.n~=b.n then return false end
      return P.guarded_compare(function()
        local i=1
        while i<=a.n and i<=b.n do
          local x,y=a.data[i],b.data[i]
          if not P.identical(x,y) and not P.truth(P.eq(x,y)) then return false end
          i=i+1
        end
        return a.n==b.n
      end)
    end
    if left=="dict" then
      if a.n~=b.n then return false end
      return P.guarded_compare(function()
        local keys=table.move(a.keys,1,a.n,1,{})
        for _,k in ipairs(keys) do
          local value=P.lookup(b,k,a)
          if value==nil then return false end
          local original=P.stored(a,k)
          if original==nil then return false end
          if not P.identical(original,value) and not P.truth(P.eq(original,value)) then return false end
        end
        return a.n==b.n
      end)
    end
    return false
  end

  -- Lua floats are unboxed. Preserve aliases by giving each constructed
  -- quiet NaN its own payload. Save nonstandard binary payloads separately
  -- so that writing a float back to bytes preserves the original bits.
  local quiet, serial = 0x7ff8000000000000, 0
  local payloads = {}
  function P.new_nan(negative, bits)
    serial = serial + 1
    local tag = quiet | serial
    if bits and bits ~= quiet then payloads[tag] = bits end
    if negative then tag = tag | math.mininteger end
    return (string.unpack("d", string.pack("i8", tag)))
  end
  function P.read_float(x)
    if x == x then return x end
    local bits = string.unpack("i8", string.pack("d", x))
    return P.new_nan(bits < 0, bits & math.maxinteger)
  end
  function P.write_float(x)
    if x == x then return x end
    local bits = string.unpack("i8", string.pack("d", x))
    local tag = bits & math.maxinteger
    if tag <= quiet or tag > quiet + serial then return x end
    local raw = payloads[tag] or quiet
    return (string.unpack("d", string.pack("i8", raw | (bits & math.mininteger))))
  end

  -- Retain the first inserted key. A direct index handles normal scalar keys.
  -- The first lookup needing a computed or supplied hash creates buckets.
  -- Save hashes so existing keys never need to run __hash__ again.

  -- A NaN cannot be a Lua table key. Intern a token while a dictionary
  -- still holds the key, in a namespace separate from Python strings.
  local nan_keys = setmetatable({}, {__mode="v"})
  local HASH_BITS = 61
  local HASH_MODULUS = (1 << HASH_BITS) - 1
  local HASH_INF = 314159

  local function normalize(k)
    if k==true then return 1 end
    if k==false then return 0 end
    if k~=k then
      local bits = string.pack("d", k)
      local token = nan_keys[bits] or {}
      nan_keys[bits] = token
      return token
    end
    return k
  end
  local function int_hash(x)
    local h=I.mod(x, HASH_MODULUS)
    if I.negative(x) and h~=0 then h = h - HASH_MODULUS end
    if h==-1 then return -2 end
    return h
  end
  local function scalar_hash(x)
    if x==N then return 0xfca86420 end
    if kind(x)=="bytes" then x=x.raw end
    if kind(x)=="union" or kind(x)=="alias" then return P.typeexpr_hash(x) end
    -- Only equality and the signed hash contract are portable. CPython's
    -- randomized string hash values are intentionally process-specific.
    if type(x)=="string" then
      local h=#x
      for i=1,#x do h=(h*1000003) ~ x:byte(i) end
      h=h ~ #x
      if h==-1 then return -2 end
      return h
    end
    if I.isint(x) then return int_hash(x) end
    if math.type(x)=="float" then
      if x~=x then return P.object_id(x) end
      if math.abs(x)==math.huge then return x<0 and -HASH_INF or HASH_INF end
      if x%1==0 then return int_hash(I.trunc(x)) end
      -- Write the finite value as an integer times a power of two. Modulo
      -- 2^61-1, multiplication by a power of two is a bit rotation.
      local magnitude, shift=math.abs(x), 0
      while magnitude >= 2.0^53 do
        magnitude = magnitude / 2.0
        shift = shift + 1
      end
      while not math.tointeger(magnitude) do
        magnitude = magnitude * 2.0
        shift = shift - 1
      end
      local m=math.tointeger(magnitude)
      shift = shift % HASH_BITS
      local h = ((m << shift) & HASH_MODULUS) | (m >> (HASH_BITS - shift))
      if x<0 then h=-h end
      if h==-1 then return -2 end
      return h
    end
  end
  local function user_hash(k)
    local f, receiver = P.special(k, "__hash__", true)
    if f==N then
      local cls=P.typeof(k)
      local name=cls.native_name or cls.name
      fail("TypeError","unhashable type: '" .. name .. "'")
    end
    if f~=nil then
      local h
      if receiver then h = P.positional(f, receiver)
      else h = P.call(f, {}, {}) end
      if math.type(h) ~= "integer" then
        if not I.isint(P.payload(h)) and type(h) ~= "boolean" then fail("TypeError", "__hash__ method should return an integer") end
        h = integer(h)
      end
      if type(h)=="table" then return int_hash(h) end
      if h==-1 then return -2 end
      return h
    end
  end
  -- Structural keys and native subclasses take the same hash/equality path.
  -- Values are stable within an environment, not CPython's per-process secrets.
  local function value_hash(k)
    local tag=kind(k)
    if tag=="instance" then return user_hash(k) or P.object_id(k) end
    if tag=="list" or tag=="dict" or tag=="set" or tag=="bytearray" or (tag=="view" and k.view~="values") then
      fail("TypeError","unhashable type: '"..tag.."'")
    end
    local h = scalar_hash(type(k) == "boolean" and integer(k) or k)
    if h == nil then h = user_hash(k) end
    if h~=nil then return h end
    if tag=="slice" then return value_hash(P.slice_parts(k)) end
    if tag=="tuple" then
      h=k.n
      for _,v in ipairs(k.data) do h=(h*1000003) ~ value_hash(v) end
    elseif tag=="frozenset" then
      if k.cached_hash then return k.cached_hash end
      h=k.n
      for _,v in ipairs(k.keys) do
        local part=k.hashes and k.hashes[normalize(v)] or value_hash(v)
        h=h ~ ((part ~ (part << 16) ~ 89869747) * 3644798167)
      end
      if h==-1 then h=-2 end
      k.cached_hash=h
    elseif tag=="range" then
      h=value_hash(P.tuple({k.n,k.n~=0 and k.start or N,k.n~=0 and k.n~=1 and k.step or N}))
    elseif tag=="bound" then
      h=P.object_id(k.fn) ~ P.object_id(k.receiver)
    elseif tag=="native" and k.receiver~=nil then
      h=P.object_id(k.receiver) ~ scalar_hash(k.method)
    else
      return P.object_id(k)
    end
    if h==-1 then return -2 end
    return h
  end
  B.hash=P.native(function(args,kw)
    if #args~=1 or #kw~=0 then P.bad_call(args, kw, 1, 1) end
    return value_hash(args[1])
  end)
  -- The ordered vector serves iteration. Once a key needs Python hashing,
  -- keep a second index from a hash to only the keys that can compare equal.
  local function remember(d,key,id,h)
    d.hashes[id]=h
    local chain=d.buckets[h]
    if chain then chain[#chain+1]=key
    else d.buckets[h]={key} end
  end

  local function forget(d,id)
    local hash=d.hashes[id]
    local chain=d.buckets[hash]
    if #chain==1 then d.buckets[hash]=nil
    else
      for i,key in ipairs(chain) do
        if normalize(key)==id then
          table.remove(chain,i)
          break
        end
      end
    end
    d.hashes[id]=nil
  end

  -- Return the storage key and optional hash. Equal hits retain the existing
  -- key's identity, even when the caller supplied a different object.
  -- hash_source is a source container or a record carrying known_hash.
  local function key_id(d,requested_key,hash_source)
    local lookup_id=normalize(requested_key)
    local hash
    if hash_source then
      hash=hash_source.known_hash or (hash_source.hashes and hash_source.hashes[lookup_id])
    end
    if hash==nil then
      if not d.hashes and type(lookup_id)~="table" then return lookup_id end
      hash=value_hash(requested_key)
    end
    if not d.hashes then
      d.hashes,d.buckets={},{}
      for _,candidate in ipairs(d.keys) do
        local candidate_id=normalize(candidate)
        remember(d,candidate,candidate_id,scalar_hash(candidate_id))
      end
    end
    while true do
      local chain=d.buckets[hash]
      if not chain then return lookup_id,hash end
      local retry=false
      for _,candidate in ipairs(chain) do
        local candidate_id=normalize(candidate)
        if P.identical(candidate,requested_key) then return candidate_id,hash end
        local version=d.version
        local equal=P.truth(P.eq(candidate,requested_key))
        -- Equality can remove the matched key or replace the entire table.
        if d.version ~= version then
          retry = true
          break
        end
        if equal then return candidate_id,hash end
      end
      if not retry then return lookup_id,hash end
    end
  end
  function P.stored(d,requested_key) return d.data[normalize(requested_key)] end
  function P.lookup(d,requested_key,hash_source)
    if not d.hashes and not hash_source then
      local t = type(requested_key)
      if t == "string" or (t == "number" and requested_key == requested_key) then return d.data[requested_key], nil end
    end
    local lookup_id,hash = key_id(d,requested_key,hash_source)
    return d.data[lookup_id],hash
  end
  -- Compiler names are exact strings. Reuse the live Lua table until
  -- Python hashing, insertion bookkeeping or change hooks are needed.
  function P.read_name(d, name)
    if not d.hashes then return d.data[name] end
    return (P.lookup(d, name))
  end
  function P.has(d,k) return P.lookup(d,k)~=nil end
  local function insert(d,requested_key,v,keep,hash_source)
    local lookup_id,hash=key_id(d,requested_key,hash_source)
    if d.data[lookup_id]==nil then
      d.n=d.n+1
      d.keys[d.n]=requested_key
      if d.positions then
        d.tail=d.tail+1
        d.positions[d.n]=d.tail
      end
      if d.hashes then remember(d,requested_key,lookup_id,hash) end
    elseif keep then return d.data[lookup_id] end
    if P.note_store then P.note_store(v,d.data[lookup_id]) end
    d.data[lookup_id]=v
    if d.changed then d.changed(requested_key,v) end
    return v
  end
  -- Exact strings and non-NaN Lua numbers can share the name store path.
  function P.store_name(d, name, value)
    if d.hashes or d.changed or d.positions then
      insert(d, name, value)
      return
    end
    local old = d.data[name]
    if old == nil then
      d.n = d.n + 1
      d.keys[d.n] = name
    end
    if type(value) == "table" and P.note_store then P.note_store(value,old) end
    d.data[name] = value
  end
  function P.insert_known(d,k,v,hash_source) return insert(d,k,v,false,hash_source) end
  function P.setdefault(d,k,v) return insert(d,k,v,true) end
  function P.dict_clear(d)
    d.positions, d.tail = nil, nil
    if d.n > 0 then
      if d.changed then
        for _, key in ipairs(d.keys) do d.changed(key, nil) end
      end
      d.data, d.keys, d.n = {}, {}, 0
      if d.hashes then d.hashes, d.buckets = {}, {} end
      d.version = (d.version or 0) + 1
    end
    return N
  end
  function P.dict_copy(d)
    local copy = P.dict()
    copy.n = d.n
    if d.hashes then copy.hashes, copy.buckets = {}, {} end
    -- Copy stored keys and hashes without calling user code.
    for i, key in ipairs(d.keys) do
      local id = normalize(key)
      copy.keys[i], copy.data[id] = key, d.data[id]
      if copy.hashes then remember(copy, key, id, d.hashes[id]) end
    end
    return copy
  end
  local function remove_entry(d, id, index, pop_last)
    -- Dense storage shifts keys left on deletion. Preserve their logical
    -- positions for iterators that survive a same-size delete and insert.
    if d.tag == "dict" and not pop_last and not d.positions then
      d.positions, d.tail = {}, d.n
      for i=1,d.n do d.positions[i]=i end
    end
    if d.positions then
      local old = table.remove(d.positions, index)
      if pop_last then d.tail = old - 1 end
    end
    local value = d.data[id]
    d.data[id] = nil
    if d.hashes then forget(d,id) end
    if d.changed then d.changed(d.keys[index], nil) end
    table.remove(d.keys, index)
    d.n = d.n - 1
    d.version = (d.version or 0) + 1
    return value
  end
  function P.pop(d,k,default,hash_source)
    local id=key_id(d,k,hash_source)
    if d.data[id]==nil then
      if default~=nil then return default end
      fail("KeyError",k)
    end
    for i,key in ipairs(d.keys) do
      if normalize(key)==id then return remove_entry(d, id, i) end
    end
    fail("SystemError","dict or set lost stored key")
  end
  function P.dict_popitem(d)
    local i = d.n
    if i == 0 then fail("KeyError", "popitem(): dictionary is empty") end
    local key = d.keys[i]
    return P.tuple({key, remove_entry(d, normalize(key), i, true)})
  end
  function P.push(v,x)
    if v.tag=="set" then insert(v,x,true)
    else
      v.n=v.n+1
      v.data[v.n]=x
    end
  end
  function P.slice(lo,hi,step) return {tag="slice",lo=lo,hi=hi,step=step} end
  function P.slice_parts(s) return P.tuple({s.lo,s.hi,s.step}) end
  -- Converting a slice and materializing its replacement may both run Python
  -- and resize the target. Normalize bounds against the resulting length.
  local function slice_index(value)
    if not I.isint(P.payload(value)) and type(value)~="boolean" and not P.special_raw(value,"__index__") then
      fail("TypeError","slice indices must be integers or None or have an __index__ method")
    end
    return P.wide_index(value)
  end
  local function unpack_slice(s)
    local step=s.step==N and 1 or slice_index(s.step)
    if step==0 then fail("ValueError","slice step cannot be zero") end
    local start,stop
    if s.lo~=N then start=slice_index(s.lo) end
    if s.hi~=N then stop=slice_index(s.hi) end
    return start,stop,step
  end
  local function bounds(n,start,stop,step)
    local low,high=0,n
    local backward=I.negative(step)
    if backward then low,high=-1,I.sub(n,1) end
    local function limit(k,default)
      if k==nil then return default end
      if I.negative(k) then k=I.add(k,n) end
      if I.cmp(k,low)<0 then return low end
      if I.cmp(k,high)>0 then return high end
      return k
    end
    return limit(start,backward and high or low),limit(stop,backward and low or high),step
  end
  function P.slice_indices(s,n)
    n=P.wide_index(n)
    if I.negative(n) then fail("ValueError","length should not be negative") end
    return P.tuple({bounds(n,unpack_slice(s))})
  end
  local function range_get(v,k)
    local function at(i) return I.add(v.start,I.mul(i,v.step)) end
    if kind(k)=="slice" then
      local start,stop,step=bounds(v.n,unpack_slice(k))
      return P.call(B.range,{at(start),at(stop),I.mul(step,v.step)},{})
    end
    if math.type(k)~="integer" and not I.isint(P.payload(k)) and type(k)~="boolean" and not P.special_raw(k,"__index__") then
      fail("TypeError","range indices must be integers or slices, not "..P.type_name(k))
    end
    local i=P.wide_index(k)
    if I.negative(i) then i=I.add(i,v.n) end
    if I.negative(i) or I.cmp(i,v.n)>=0 then fail("IndexError","range object index out of range") end
    return at(i)
  end
  local function position(v,k,message)
    if math.type(k)~="integer" and not I.isint(P.payload(k)) and type(k)~="boolean" and not P.special_raw(k,"__index__") then
      if type(P.payload(v))=="string" then fail("TypeError","string indices must be integers, not '"..P.type_name(k).."'") end
      local name=P.type_name(v)
      fail("TypeError",(name=="bytes" and "byte" or name).." indices must be integers or slices, not "..P.type_name(k))
    end
    k=P.wide_index(k)
    if type(k)=="table" then fail("IndexError","cannot fit 'int' into an index-sized integer") end
    local n=P.length(v)
    if k<0 then k=k+n end
    if k<0 or k>=n then fail("IndexError",message) end
    return k+1
  end
  P.position,P.slice_bounds,P.unpack_slice=position,bounds,unpack_slice
  local function sequence_slice(value, tag, slice)
    local start,stop,step=unpack_slice(slice)
    start,stop=bounds(P.length(value),start,stop,step)
    if tag=="tuple" and start==0 and stop==value.n and step==1 then return value end
    if P.byte_kind(tag) and step==1 then
      if tag=="bytes" and start==0 and stop==#value.raw then return value end
      return P[tag](value.raw:sub(start+1,stop))
    end
    step=P.clip_index(step)
    if tag=="string" then return T.slice(value,start,stop,step) end
    local limit = stop - (step > 0 and 1 or -1)
    local data={}
    if P.byte_kind(tag) then
      for i=start,limit,step do data[#data+1]=value.raw:sub(i+1,i+1) end
      return P[tag](table.concat(data))
    end
    for i=start,limit,step do data[#data+1]=P.get(value,i) end
    return P[tag](data)
  end

  function P.get(v,k)
    local tag=kind(v)
    if (tag=="list" or tag=="tuple") and math.type(k)=="integer" then
      local at=k<0 and k+v.n or k
      if at>=0 and at<v.n then return v.data[at+1] end
    end
    if tag=="string" and math.type(k)=="integer" then
      return T.char(v,k) or fail("IndexError","string index out of range")
    end
    if tag=="dict" then
      -- Before hash buckets exist, only plain scalar storage keys can hit.
      -- A miss can still match, for example True looking up 1.
      if not v.hashes then
        local value=v.data[k]
        if value~=nil then return value end
      end
      local value=P.lookup(v,k)
      if value==nil then fail("KeyError",k) end
      return value
    end
    if tag=="alias" or tag=="union" then return P.substitute(v,k) end
    if tag=="class" or tag=="native" or tag=="type" then return P.class_subscription(v,k) end
    if tag=="instance" then
      local get=P.special(v,"__getitem__")
      if get then return P.call(get,{k},{}) end
    elseif tag=="range" then return range_get(v,k)
    elseif tag=="string" or tag=="list" or tag=="tuple" or P.byte_kind(tag) then
      if kind(k)=="slice" then return sequence_slice(v, tag, k) end
      local at=position(v,k,tag.." index out of range")
      if P.byte_kind(tag) then return v.raw:byte(at) end
      if tag=="string" then return T.char(v,at-1) end
      return v.data[at]
    end
    fail("TypeError", "'" .. P.type_name(v) .. "' object is not subscriptable")
  end
  local function replace(v,k,x)
    local start,stop,step=unpack_slice(k)
    local values={}
    if x~=nil then
      if not P.iterable(x) then
        fail("TypeError","must assign iterable to extended slice")
      end
      P.extend(values,x)
    end
    local lo,hi=bounds(v.n,start,stop,step)
    step=P.clip_index(step)
    if step==1 then
      hi=math.max(lo,hi)
      local data=table.move(v.data,1,lo,1,{})
      table.move(values,1,#values,lo+1,data)
      table.move(v.data,hi+1,v.n,lo+#values+1,data)
      v.data,v.n=data,#data
    else
      local indexes={}
      local limit = hi - (step > 0 and 1 or -1)
      for i=lo,limit,step do indexes[#indexes+1]=i+1 end
      if x==nil then
        table.sort(indexes,function(a,b) return a>b end)
        for _,i in ipairs(indexes) do table.remove(v.data,i) end
        v.n=#v.data
      else
        if #indexes~=#values then
          fail("ValueError",
            "attempt to assign sequence of size " .. #values .. " to extended slice of size " .. #indexes)
        end
        for i,j in ipairs(indexes) do v.data[j]=values[i] end
      end
    end
  end
  -- A sequence slot still converts an integer key before rejecting a write.
  -- User classes have sequence slots even if they define no item methods.
  local sequence = {tuple=true, string=true, bytes=true, range=true, set=true, frozenset=true}
  local function unsupported_write(v,k,deleting)
    local tag=kind(v)
    local indexed=sequence[tag] or (tag=="instance" and v.cls~=B.object)
    indexed=indexed and (I.isint(P.payload(k)) or type(k)=="boolean" or P.special_raw(k,"__index__")~=nil)
    if indexed and type(P.wide_index(k))=="table" then
      fail("IndexError","cannot fit '"..P.typeof(k).name.."' into an index-sized integer")
    end
    -- __index__ can rename the class, so resolve the name last.
    local verb=deleting and indexed and "doesn't" or "does not"
    local action=deleting and "deletion" or "assignment"
    fail("TypeError","'"..P.typeof(v).name.."' object "..verb.." support item "..action)
  end
  function P.set(v,k,x)
    local tag=kind(v)
    if tag=="dict" then
      local t=type(k)
      if t=="string" or (t=="number" and k==k) then return P.store_name(v,k,x) end
      insert(v,k,x)
    elseif tag=="bytearray" then P.replace_bytes(v,k,x)
    elseif tag=="list" then
      if math.type(k)=="integer" then
        local at=k<0 and k+v.n or k
        if at<0 or at>=v.n then fail("IndexError","list assignment index out of range") end
        v.data[at+1]=x
      elseif kind(k)=="slice" then replace(v,k,x)
      else
        local at=position(v,k,"list assignment index out of range")
        v.data[at]=x
      end
    else
      local set=P.special(v,"__setitem__")
      if not set then unsupported_write(v,k,false) end
      P.call(set,{k,x},{})
    end
  end
  function P.delete(v,k)
    if kind(v)=="bytearray" then P.replace_bytes(v,k,nil)
    elseif kind(v)=="list" then
      if kind(k)=="slice" then replace(v,k,nil)
      else
        local at=position(v,k,"list assignment index out of range")
        table.remove(v.data,at)
        v.n=v.n-1
      end
    elseif kind(v)=="dict" then
      P.pop(v,k)
    else
      local del=P.special(v,"__delitem__")
      if not del then unsupported_write(v,k,true) end
      P.call(del,{k},{})
    end
  end
end

return M
