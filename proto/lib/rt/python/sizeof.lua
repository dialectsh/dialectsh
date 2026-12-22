-- SPDX-License-Identifier: MIT
-- Shallow sizes in the 64-bit Python 3.13 object model. Lua does not retain
-- spare Python allocation capacity, so use fresh storage for containers.
local function mapping_size(d)
  if d.n == 0 then return 48 end
  local slots = 8
  while slots*2//3 < d.n do slots = slots*2 end
  local width = slots < 256 and 1 or slots < 65536 and 2 or slots < 2^32 and 4 or 8
  local entry = 16
  for _,key in ipairs(d.keys) do
    if type(key) ~= "string" then entry = 24; break end
  end
  return 48 + 32 + width*slots + entry*(slots*2//3)
end

local function string_size(s,subclass)
  local max,n = 0,0
  for _,cp in utf8.codes(s,true) do max,n = math.max(max,cp),n+1 end
  local width = max < 256 and 1 or max < 65536 and 2 or 4
  local base = subclass and 64 or max < 128 and 40 or 56
  -- Cached single Latin-1 characters also own their UTF-8 bytes.
  if not subclass and n == 1 and max >= 128 and max < 256 then base = base+#s+1 end
  return base + (n+1)*width
end

local function storage(P,x,subclass)
  local tag = P.kind(x)
  if tag == "none" then return 16 end
  if tag == "boolean" then return 28 end
  if P.ints.isint(x) then return 24 + 4*math.max(1,(P.ints.bit_length(x)+29)//30) end
  if tag == "number" then return 24 end
  if tag == "complex" then return 32 end
  if tag == "string" then return string_size(x,subclass) end
  if tag == "bytes" then return 33+#x.raw end
  if tag == "bytearray" then return 56+(#x.raw > 0 and #x.raw+1 or 0) end
  if tag == "tuple" then return 24+8*x.n,16 end
  if tag == "list" then return 40+8*x.n,16 end
  if tag == "dict" then return mapping_size(x),16 end
  if tag == "range" then return 48 end
  if tag == "set" or tag == "frozenset" then
    local slots = 8
    while x.n*5 >= (slots-1)*3 do slots = slots*(slots > 65536 and 2 or 4) end
    return 200+(slots > 8 and 16*slots or 0),16
  end
end

return function(P,obj)
  local raw = P.payload(obj)
  local size,header = storage(P,raw,obj ~= raw)
  if P.kind(obj) == "instance" then
    local cls = obj.cls
    if cls == P.builtins.object then return 16 end
    header = 16 + (cls.has_dict and 16 or 0)
    local method = P.special(obj,"__sizeof__")
    if method ~= nil then
      size = P.index(P.call(method,{},{}))
      if size < 0 then P.fail("ValueError","__sizeof__() should return >= 0") end
    elseif cls.native_name == "collections.deque" and obj.items then
      header = 16
      size = 216 + 528*(1 + obj.items.n//64)
    elseif cls.order or size then
      size = (size or 16) + 8*(cls.slot_count or 0)
    end
  end
  if not size then P.fail("TypeError","size of object of type '"..P.typeof(obj).name.."' is unknown") end
  return P.ints.add(size,header or 0)
end
