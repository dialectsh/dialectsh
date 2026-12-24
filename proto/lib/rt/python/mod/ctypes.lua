-- SPDX-License-Identifier: MIT
-- In-process Python buffers only. No raw addresses or external libraries.
local M = {}
function M.init(P,G)
  local H = R.need("python/stdlib")(P)
  local B,N,fail = P.builtins,P.none,P.fail
  local function check(a,k,n,m)
    if #k>0 or #a<n or #a>(m or n) then P.bad_call(a,k,n,m or n) end
  end
  local function property(read,write)
    return H.call(B.property,P.native(function(a) return read(a[1]) end),
      P.native(function(a) write(a[1],a[2]); return N end))
  end
  -- Keep the export alive, including the resize lock. A storage window
  -- reads the current bytes on every access and writes through to its owner.
  local function window(view,offset,n)
    local owner = view.data.window_owner or view.data
    local i = (view.data.window_offset or 0)+view.offset+offset
    local storage = {tag="bytearray",window_owner=owner,window_offset=i-1,export=view}
    return setmetatable(storage,{
      __index=function(_,key)
        if key=="raw" then return owner.raw:sub(i,i+n-1) end
      end,
      __newindex=function(t,key,v)
        if key~="raw" then rawset(t,key,v); return end
        if #v~=n then fail("BufferError", "byte string has the wrong length") end
        local raw = owner.raw
        owner.raw = raw:sub(1,i-1)..v..raw:sub(i+n)
      end
    })
  end
  local function instance(cls,storage)
    local obj = P.instance(cls)
    obj.storage = storage
    storage.array_format,storage.width = "<"..cls.code,cls.width
    return obj
  end
  local function from_buffer(copy)
    return P.native_method(function(a,k)
      check(a,k,2,3)
      local cls,offset = a[1],P.index(H.optional(a[3],0))
      if offset<0 then fail("ValueError","offset cannot be negative") end
      local view = H.call(B.memoryview,a[2])
      local function reject(kind,msg)
        H.method(view,"release")
        fail(kind,msg)
      end
      if not copy and view.readonly then reject("TypeError","underlying buffer is not writable") end
      if not P.attr(view,"c_contiguous") then
        reject(copy and "BufferError" or "TypeError","underlying buffer is not C contiguous")
      end
      if view.nbytes-offset<cls.bytes then reject("ValueError","Buffer size too small") end
      local storage = window(view,offset,cls.bytes)
      if copy then
        storage = P.bytearray(storage.raw)
        H.method(view,"release")
      end
      return instance(cls,storage)
    end)
  end
  local function pack(code,value)
    if code=="i" then return string.pack("<I4",P.ints.mod(P.wide_index(value),0x100000000)) end
    local v = P.payload(value)
    if P.byte_kind(P.kind(v)) then
      if #v.raw==1 then return v.raw end
    else
      local n = P.index(value)
      if n>=0 and n<=255 then return string.char(n) end
    end
    fail("TypeError","one character bytes, bytearray or integer expected")
  end
  local function unpack_value(obj,i)
    local s = obj.storage.raw
    if obj.cls.code=="c" then return P.bytes(s:sub(i+1,i+1)) end
    return (string.unpack("<i4",s,i*4+1))
  end
  local function index(cls,x)
    local i = P.index(x)
    if i<0 then i=i+cls.count end
    if i<0 or i>=cls.count then fail("IndexError","invalid index") end
    return i
  end
  local function set_item(obj,i,value)
    local raw = pack(obj.cls.code,value)
    local s,at = obj.storage.raw,i*obj.cls.width
    obj.storage.raw = s:sub(1,at)..raw..s:sub(at+#raw+1)
  end
  local function set_string(obj,value,terminated)
    if terminated and P.kind(P.payload(value))~="bytes" then
      fail("TypeError", "bytes expected instead of "..P.type_name(value).." instance")
    end
    local raw,size = P.buffer(value),obj.cls.bytes
    if #raw>size then fail("ValueError","byte string too long") end
    if terminated and #raw<size then raw=raw.."\0" end
    obj.storage.raw = raw..obj.storage.raw:sub(#raw+1)
  end
  local chars = {
    raw=property(function(obj) return P.bytes(obj.storage.raw) end,
      function(obj,value) set_string(obj,value,false) end),
    value=property(function(obj) return P.bytes(obj.storage.raw:match("^[^%z]*")) end,
      function(obj,value) set_string(obj,value,true) end)
  }
  G.Array = P.class("Array",{},{
    __module__="_ctypes",
    __len__=P.native_method(function(a) return a[1].cls.count end),
    __getitem__=P.native_method(function(a)
      local obj,key = a[1],a[2]
      if P.kind(key)~="slice" then return unpack_value(obj,index(obj.cls,key)) end
      if obj.cls.code=="c" then return P.get(P.bytes(obj.storage.raw),key) end
      local items = {}
      for i in P.iter(P.get(H.call(B.range,obj.cls.count),key)) do items[#items+1]=unpack_value(obj,i) end
      return P.list(items)
    end),
    __setitem__=P.native_method(function(a)
      local obj,key,value = a[1],a[2],a[3]
      if P.kind(key)=="slice" then
        local indices = P.get(H.call(B.range,obj.cls.count),key)
        if P.length(indices)~=P.length(value) then fail("ValueError","Can only assign sequence of same size") end
        local j = 0
        for i in P.iter(indices) do
          set_item(obj,i,P.get(value,j))
          j = j+1
        end
      else set_item(obj,index(obj.cls,key),value) end
      return N
    end)
  })
  G.Array.constructor = P.native(function() fail("TypeError","abstract class") end)
  local function install(cls,code,count)
    cls.code,cls.count,cls.width = code,count,code=="c" and 1 or 4
    if count>math.maxinteger//cls.width then fail("OverflowError", "array too large") end
    cls.bytes = cls.width*count
    cls.constructor = P.native(function(a,k)
      if #a>count then fail(cls.arrays and "TypeError" or "IndexError","too many initializers") end
      if cls.bytes>0x10000000 then fail("MemoryError") end
      local parts = {}
      for i,value in ipairs(a) do parts[i]=pack(code,value) end
      parts[#parts+1]=("\0"):rep(cls.bytes-#a*cls.width)
      return instance(cls,P.bytearray(table.concat(parts)))
    end)
    return cls
  end
  local function meta(name)
    return P.class(name,{B.type},{
      __module__="_ctypes",from_buffer=from_buffer(false),from_buffer_copy=from_buffer(true)
    })
  end
  local array_meta = meta("PyCArrayType")
  local function array_type(base,n)
    if n<0 then fail("ValueError","Array length must be >= 0") end
    if base.arrays[n] then return base.arrays[n] end
    local ns = {_length_=n,_type_=base}
    if base.code=="c" then ns.raw,ns.value=chars.raw,chars.value end
    local cls = P.class(base.name.."_Array_"..n,{G.Array},ns,nil,array_meta)
    base.arrays[n] = install(cls,base.code,n)
    return cls
  end
  local simple_meta = meta("PyCSimpleType")
  simple_meta.namespace.__mul__ = P.native_method(function(a) return array_type(a[1],P.index(a[2])) end)
  simple_meta.namespace.__rmul__ = simple_meta.namespace.__mul__
  local function scalar(name,code)
    local ns = {__module__="ctypes",_type_=code,
      value=property(function(obj) return unpack_value(obj,0) end,
        function(obj,v) set_item(obj,0,v) end)}
    local cls = P.class(name,{},ns,nil,simple_meta)
    cls.arrays = setmetatable({},{__mode="v"})
    G[name] = install(cls,code,1)
  end
  scalar("c_char","c")
  scalar("c_int","i")
  G.sizeof = P.native(function(a,k)
    check(a,k,1)
    local cls = P.kind(a[1])=="class" and a[1] or P.typeof(a[1])
    if cls.meta~=simple_meta and cls.meta~=array_meta then fail("TypeError","this type has no size") end
    return cls.bytes
  end)
  G.create_string_buffer = P.native(function(a,k)
    local v = H.bind(a,k,{"init","size"})
    if v.init==nil then P.missing_arguments(v, {"init"}, 1) end
    local data = P.kind(P.payload(v.init))=="bytes"
    local n = v.size
    if not data then n=v.init elseif n==nil or n==N then n=#P.buffer(v.init)+1 end
    local obj = H.call(array_type(G.c_char,P.index(n)))
    if data then set_string(obj,v.init,true) end
    return obj
  end)
end
return M
