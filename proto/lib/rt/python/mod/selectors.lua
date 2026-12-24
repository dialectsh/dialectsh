-- SPDX-License-Identifier: MIT
-- Python imports selectors for registering descriptors and reporting readiness events.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,nativeMethod = P.none,P.native_method
  local sel = P.import_module("select",0)
  G.EVENT_READ,G.EVENT_WRITE = 1,2
  G.SelectorKey = H.method(P.import_module("collections",0),"namedtuple","SelectorKey","fileobj fd events data")
  local ns = {}
  G.SelectSelector = H.class("SelectSelector",ns)
  G.DefaultSelector = G.SelectSelector
  local function descriptor(x)
    if not P.ints.isint(P.payload(x)) then x = H.method(x,"fileno") end
    local fd = P.index(x)
    if fd<0 then P.fail("ValueError", "Invalid file descriptor: "..fd) end
    return fd
  end
  ns.__init__ = nativeMethod(function(a,k)
    checkPositional(P, a, k, 1)
    a[1].keys = {}
    return N
  end)
  ns.register = nativeMethod(function(a,k)
    if #a<3 or #a>4 or #k>1 or (#k==1 and (k[1][1]~="data" or #a==4)) then
      P.bad_call(a,nil,3,4)
      P.bad_keyword(k[1][1],k[1][1]=="data")
    end
    local keys,fd,mask = a[1].keys,descriptor(a[2]),P.index(a[3])
    if mask<1 or mask>3 then P.fail("ValueError", "Invalid events: "..P.repr(a[3])) end
    if keys[fd] then P.fail("KeyError", P.repr(a[2]).." (FD "..fd..") is already registered") end
    local data = H.optional(a[4],H.optional(H.options(k).data,N))
    keys[fd] = H.call(G.SelectorKey,a[2],fd,mask,data)
    return keys[fd]
  end)
  ns.unregister = nativeMethod(function(a,k)
    checkPositional(P, a, k, 2)
    local keys,fd = a[1].keys,descriptor(a[2])
    local key = keys[fd]
    if not key then P.fail("KeyError", P.repr(a[2]).." is not registered") end
    keys[fd] = nil
    return key
  end)
  ns.select = nativeMethod(function(a,k)
    if #a>2 or #k>1 or (#k==1 and (k[1][1]~="timeout" or #a==2)) then
      P.bad_call(a,nil,1,2)
      P.bad_keyword(k[1][1],k[1][1]=="timeout")
    end
    local timeout = H.optional(a[2],H.optional(H.options(k).timeout,N))
    if type(timeout)=="number" and timeout<0 then timeout = 0 end
    local keys,r,w = a[1].keys,{},{}
    for fd,key in pairs(keys) do
      local events = P.attr(key,"events")
      if events & 1 ~= 0 then r[#r+1] = fd end
      if events & 2 ~= 0 then w[#w+1] = fd end
    end
    local lists = H.method(sel,"select",P.list(r),P.list(w),P.list({}),timeout)
    local masks,out = {},{}
    for i=1,2 do
      for fd in P.iter(lists.data[i]) do masks[fd] = (masks[fd] or 0) | i end
    end
    for fd,mask in pairs(masks) do out[#out+1] = P.tuple({keys[fd],mask}) end
    return P.list(out)
  end)
  ns.close = nativeMethod(function(a)
    a[1].keys = {}
    return N
  end)
  ns.__enter__ = nativeMethod(function(a) return a[1] end)
  ns.__exit__ = ns.close
end
return M
