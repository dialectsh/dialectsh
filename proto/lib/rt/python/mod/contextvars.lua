-- SPDX-License-Identifier: MIT
-- Python imports contextvars for context variables, reset tokens and context snapshots.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,nativeMethod = P.none,P.native_method
  local var,ctx,token = {},{},{}
  G.ContextVar = P.class("ContextVar",{},var)
  G.Context = P.class("Context",{},ctx)
  G.Token = P.class("Token",{},token)
  G.ContextVar.generic,G.Token.generic = true,true
  token.MISSING = H.call(P.builtins.object)
  local function check(a,k,lo,hi)
    if #k>0 or #a<lo or #a>(hi or lo) then P.bad_call(a,k,lo,hi or lo) end
  end
  local function new(src)
    local c = P.instance(G.Context)
    c.data = src and P.dict_copy(src.data) or P.dict()
    return c
  end
  local function owner()
    return P.scheduler and P.scheduler.current or P
  end
  local function current()
    local o = owner()
    o.contextvars = o.contextvars or new()
    return o.contextvars
  end
  -- Make c the context of the running task or thread and return the one it replaces (nil: none yet).
  function P.swap_context(c)
    local o = owner()
    local old = o.contextvars
    o.contextvars = c
    return old
  end
  G.Context.constructor = P.native(function(a,k)
    check(a,k,0)
    return new()
  end)
  G.ContextVar.constructor = P.native(function(a,k)
    if #a~=1 or type(P.payload(a[1]))~="string" or #k>1 or (#k==1 and k[1][1]~="default") then
      if #a~=1 then P.bad_call(a,nil,1,1) end
      if #k>1 or #k==1 and k[1][1]~="default" then P.bad_keyword(k[#k][1]) end
      P.fail("TypeError","context variable name must be a str")
    end
    local x = P.instance(G.ContextVar)
    x.attrs.name,x.default = a[1],H.options(k).default
    return x
  end)
  G.Token.constructor = P.native(function() P.fail("TypeError", "Tokens can only be created by ContextVars") end)
  G.copy_context = P.native(function(a,k)
    check(a,k,0)
    return new(current())
  end)
  var.get = nativeMethod(function(a,k)
    check(a,k,1,2)
    local value = H.optional(P.lookup(current().data,a[1]),H.optional(a[2],a[1].default))
    if value==nil then P.fail("LookupError", a[1]) end
    return value
  end)
  var.set = nativeMethod(function(a,k)
    check(a,k,2)
    local t = P.instance(G.Token)
    t.context,t.attrs.var = current(),a[1]
    t.previous = P.lookup(t.context.data,a[1])
    t.attrs.old_value = H.optional(t.previous,token.MISSING)
    P.set(t.context.data,a[1],a[2])
    return t
  end)
  var.reset = nativeMethod(function(a,k)
    check(a,k,2)
    local t = a[2]
    if not P.isinstance(t,G.Token) then
      P.fail("TypeError", P.must_be("reset() argument","an instance of Token",t))
    end
    if t.used then P.fail("RuntimeError", P.repr(t).." has already been used once") end
    if t.context~=current() or t.attrs.var~=a[1] then
      P.fail("ValueError",
        P.repr(t).." was created "..(t.attrs.var~=a[1] and "by a different ContextVar" or "in a different Context"))
    end
    t.used = true
    if t.previous~=nil then P.set(t.context.data,a[1],t.previous)
    elseif P.has(t.context.data,a[1]) then P.delete(t.context.data,a[1]) end
    return N
  end)
  ctx.run = nativeMethod(function(a,k)
    if #a<2 then P.bad_call(a, nil, 2) end
    local c,o,old = a[1],owner(),current()
    if c.entered then P.fail("RuntimeError","context already entered") end
    c.entered,o.contextvars = true,c
    local guard <close> = setmetatable({},{__close=function() c.entered,o.contextvars = false,old end})
    return P.call(a[2],{table.unpack(a,3)},k)
  end)
  ctx.copy = nativeMethod(function(a,k)
    check(a,k,1)
    return new(a[1])
  end)
  ctx.__hash__ = N
  ctx.__eq__ = nativeMethod(function(a,k)
    check(a,k,2)
    if not P.isinstance(a[2],G.Context) then return P.notimpl end
    return P.eq(a[1].data,a[2].data)
  end)
  ctx.__len__ = nativeMethod(function(a) return a[1].data.n end)
  ctx.__iter__ = nativeMethod(function(a) return H.call(P.builtins.iter,a[1].data) end)
  for _,name in ipairs({"keys","values","items","get","__getitem__","__contains__"}) do
    ctx[name] = nativeMethod(function(a,k)
      if name=="keys" or name=="values" or name=="items" then
        check(a,k,1)
        return H.method(a[1].data,name)
      end
      check(a,k,2,name=="get" and 3 or 2)
      if not P.isinstance(a[2],G.ContextVar) then
        P.fail("TypeError", "a ContextVar key was expected, got "..P.repr(a[2]))
      end
      if name=="get" then return H.optional(P.lookup(a[1].data,a[2]),H.optional(a[3],N)) end
      if name=="__contains__" then return P.has(a[1].data,a[2]) end
      return P.get(a[1].data,a[2])
    end)
  end
end
return M
