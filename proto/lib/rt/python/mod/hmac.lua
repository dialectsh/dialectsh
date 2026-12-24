-- SPDX-License-Identifier: MIT
-- Python imports hmac for keyed message digests and digest comparison.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local hashes=P.import_name("hashlib",nil,0)
  local ns={__module__="hmac"}
  local cls=H.class("HMAC",ns)
  G.HMAC,G.digest_size=cls,P.none
  local function make(key,msg,mod)
    if mod==nil or not P.truth(mod) then P.fail("TypeError","Missing required argument 'digestmod'.") end
    if not P.byte_kind(P.kind(P.payload(key))) then
      P.fail("TypeError", "key: expected bytes or bytearray, but got "..P.repr(P.type_name(key)))
    end
    local obj=P.instance(cls)
    local function hash()
      if type(mod)=="string" then return H.method(hashes,"new",mod) end
      if H.call(P.builtins.callable,mod) then return H.call(mod) end
      return H.method(mod,"new")
    end
    local inside,outside=hash(),hash()
    local block=H.get(inside,"block_size")
    if block==P.none or block<16 then
      local reason=block==P.none and "No block_size attribute" or "block_size too small"
      H.method(P.import_module("warnings",0),"warn",reason..", using 64 instead",P.builtins.RuntimeWarning)
      block=64
    end
    local raw=P.buffer(key)
    if #raw>block then
      local tmp=hash()
      H.method(tmp,"update",key)
      raw=P.buffer(H.method(tmp,"digest"))
    end
    raw=raw..("\0"):rep(block-#raw)
    local function pad(x)
      return P.bytes((raw:gsub(".",function(c) return string.char(c:byte()~x) end)))
    end
    H.method(inside,"update",pad(0x36))
    H.method(outside,"update",pad(0x5c))
    if msg~=nil and msg~=P.none then H.method(inside,"update",msg) end
    obj.inner,obj.outer=inside,outside
    obj.attrs._inner,obj.attrs._outer,obj.attrs._hmac=inside,outside,P.none
    obj.attrs.name="hmac-"..P.attr(inside,"name")
    obj.attrs.block_size,obj.attrs.digest_size=block,P.attr(inside,"digest_size")
    return obj
  end
  G.new=P.native(function(a,k)
    local v=P.bind_slots(a,k,3,{key=1,msg=2,digestmod=3})
    return make(v[1],v[2],v[3])
  end)
  cls.constructor=G.new
  ns._init_old=P.native_method(function(a,k)
    local v=P.bind_slots(a,k,4,{key=2,msg=3,digestmod=4})
    local obj=make(v[2],v[3],v[4])
    a[1].inner,a[1].outer,a[1].attrs=obj.inner,obj.outer,obj.attrs
    return P.none
  end)
  ns.update=P.native_method(function(a) return H.method(a[1].inner,"update",a[2]) end)
  ns.copy=P.native_method(function(a)
    local o=P.instance(cls)
    o.inner,o.outer=H.method(a[1].inner,"copy"),H.method(a[1].outer,"copy")
    for key,v in pairs(a[1].attrs) do o.attrs[key]=v end
    o.attrs._inner,o.attrs._outer=o.inner,o.outer
    return o
  end)
  for _,method in ipairs({"digest","hexdigest"}) do
    ns[method]=P.native_method(function(a)
      local outer=H.method(a[1].outer,"copy")
      H.method(outer,"update",H.method(a[1].inner,"digest"))
      return H.method(outer,method)
    end)
  end
  G.digest=P.native(function(a,k)
    local v=P.bind_slots(a,k,3,{key=1,msg=2,digest=3})
    return H.method(make(v[1],v[2],v[3]),"digest")
  end)
  G.compare_digest=P.native(function(a)
    local x,y=P.payload(a[1]),P.payload(a[2])
    if type(x)=="string" and type(y)=="string" then
      if (x..y):find("[\128-\255]") then P.fail("TypeError","comparing strings with non-ASCII characters is not supported") end
    else x,y=P.buffer(x),P.buffer(y) end
    local diff=#x~#y
    for i=1,#y do diff=diff | ((x:byte(i) or 0)~y:byte(i)) end
    return diff==0
  end)
end
return M
