-- SPDX-License-Identifier: MIT
-- Python imports select for file descriptor readiness polling.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local check = R.need("python/oshost").new(P,G).check
  G.PIPE_BUF = 4096
  G.POLLIN,G.POLLPRI,G.POLLOUT = 1,2,4
  G.POLLERR,G.POLLHUP,G.POLLNVAL = 8,16,32
  local function descriptor(v)
    if not P.ints.isint(P.payload(v)) then
      local method = H.get(v,"fileno")
      if method==P.none then P.fail("TypeError") end
      v = H.call(method)
    end
    local fd = P.index(v)
    if fd<0 then P.fail("ValueError") end
    if fd>2147483647 then P.fail("OverflowError") end
    return fd
  end
  local function valid(fd)
    return fd<=2 or P.tempfds and P.tempfds[fd] or P.sockfds and P.sockfds[fd]
  end
  local function timeout(value,scale)
    if value==nil or value==P.none then return -1 end
    if type(value)=="string" or P.kind(value)=="bytes" then P.fail("TypeError") end
    local t = H.call(P.builtins.float,value)
    if t~=t then P.fail("ValueError") end
    if t<0 then
      if scale==1 then return -1 end
      P.fail("ValueError")
    end
    if t*scale>2147483647 then P.fail("OverflowError") end
    return math.ceil(t*scale)
  end
  G.select = P.native(function(a,k)
    if #k>0 or #a<3 or #a>4 then P.fail("TypeError") end
    local ms = timeout(a[4],1000)
    local fds,result = {},{{},{},{}}
    for i=1,3 do
      for obj in P.iter(a[i]) do
        if i==3 then P.fail("NotImplementedError","exceptional descriptors") end
        local fd = descriptor(obj)
        fds[#fds+1] = {fd=fd,w=i==2,obj=obj,out=result[i]}
      end
    end
    for _,f in ipairs(fds) do
      if not valid(f.fd) then check(nil,nil,nil,vp.strerror(9),9) end
    end
    local ready = check(nil,nil,vp.poll(fds,ms))
    for i,f in ipairs(fds) do
      if ready[i] then f.out[#f.out+1] = f.obj end
    end
    return P.tuple({P.list(result[1]),P.list(result[2]),P.list(result[3])})
  end)
  local ns = {}
  local Poll = P.class("poll",{},ns)
  G.poll = P.native(function(a,k)
    checkPositional(P, a, k, 0)
    local obj = P.instance(Poll)
    obj.masks = {}
    return obj
  end)
  for _,op in ipairs({"register","modify","unregister"}) do
    ns[op] = P.native_method(function(a,k)
      if #k>0 or #a<2 or #a>3 or (op=="unregister" and #a~=2) or (op=="modify" and #a~=3) then P.fail("TypeError") end
      local masks,fd = a[1].masks,descriptor(a[2])
      if op~="register" and not masks[fd] then
        if op=="unregister" then P.fail("KeyError") end
        check(nil,nil,nil,vp.strerror(2),2)
      end
      if op=="unregister" then masks[fd] = nil
      else
        local mask = P.index(H.optional(a[3],7))
        if mask<0 or mask>65535 then P.fail("OverflowError") end
        if mask & 5 == 0 then P.fail("NotImplementedError","poll needs POLLIN or POLLOUT") end
        masks[fd] = mask
      end
      return P.none
    end)
  end
  ns.poll = P.native_method(function(a,k)
    if #k>0 or #a>2 then P.fail("TypeError") end
    local ms,fds,out = timeout(a[2],1),{},{}
    for fd,mask in pairs(a[1].masks) do
      if valid(fd) then fds[#fds+1] = {fd=fd,r=mask & 1 ~= 0,w=mask & 4 ~= 0}
      else out[#out+1] = P.tuple({fd,G.POLLNVAL}) end
    end
    local ready = check(nil,nil,vp.waitset({fds=fds,ms=#out>0 and 0 or ms}))
    for i,f in ipairs(fds) do
      if ready[i] then out[#out+1] = P.tuple({f.fd,ready[i]}) end
    end
    return P.list(out)
  end)
end
return M
