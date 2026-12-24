-- SPDX-License-Identifier: MIT
-- Python imports abc for abstract class construction and abstract method tracking.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local ns,registry = {},{}
  local meta = P.class("ABCMeta",{B.type},ns)
  G.ABCMeta = meta
  G.update_abstractmethods = P.native(function(a) return a[1] end)
  G.ABC = P.class("ABC",{}, {},nil,meta)
  G.abstractmethod = P.native(function(a)
    P.setattr(a[1],"__isabstractmethod__",true)
    return a[1]
  end)
  local protocols = setmetatable({}, {__mode="k"})
  local function satisfies(base,cls)
    local cache=protocols[base]
    if not cache then
      cache=setmetatable({}, {__mode="k"})
      protocols[base]=cache
    end
    if cache[cls]==nil then cache[cls]=base.protocol(cls) end
    return cache[cls]
  end
  local function matches(base,cls,seen)
    if cls == base then return true end
    if not P.is_type(cls) then P.fail("TypeError","issubclass() arg 1 must be a class") end
    if P.kind(base) ~= "class" then return false end
    for _,owner in ipairs(base.mro) do
      if owner==B.object then break end
      if owner.namespace.__subclasshook__~=nil then
        local answer=H.method(base,"__subclasshook__",cls)
        if answer==true or answer==false then return answer end
        if answer~=P.notimpl then P.fail("AssertionError","__subclasshook__ must return either False, True, or NotImplemented") end
        break
      end
    end
    if P.kind(cls) == "class" and P.issubclass(cls,base) then return true end
    if seen[base] then return false end
    seen[base] = true
    if base.protocol and cls.mro and satisfies(base,cls) then return true end
    for candidate,items in pairs(registry) do
      if P.issubclass(candidate,base) then
        for other in pairs(items) do
          if matches(other,cls,seen) then return true end
        end
      end
    end
    return false
  end
  local generation = 0
  G.get_cache_token = P.native(function(a,k)
    if #a+#k>0 then P.bad_call(a,k,0,0) end
    return generation
  end)
  ns._abc_registry_clear = nativeMethod(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    if registry[a[1]] then
      registry[a[1]]=nil
      generation=generation+1
    end
    return N
  end)
  ns._abc_caches_clear = nativeMethod(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    protocols[a[1]]=nil
    return N
  end)
  ns.register = nativeMethod(function(a)
    local base,cls = a[1],a[2]
    if not P.is_type(cls) then P.fail("TypeError","Can only register classes") end
    if matches(base,cls,{}) then return cls end
    if matches(cls,base,{}) then P.fail("RuntimeError","Refusing to create an inheritance cycle") end
    registry[base] = registry[base] or {}
    registry[base][cls] = true
    generation = generation + 1
    return cls
  end)
  ns.__instancecheck__ = nativeMethod(function(a)
    local base,obj = a[1],a[2]
    -- A proxy can advertise a different class. ABCMeta checks that class
    -- first, then falls back to the real type even when __class__ is absent.
    local advertised = P.optional_attr(obj,"__class__")
    local actual = P.typeof(obj)
    if advertised ~= nil and advertised ~= actual and matches(base,advertised,{}) then return true end
    if base.instance_protocol and base.instance_protocol(obj) then return true end
    return matches(base,actual,{})
  end)
  ns.__subclasscheck__ = nativeMethod(function(a) return matches(a[1],a[2],{}) end)
  ns.__call__ = nativeMethod(function(a,kw)
    local cls,seen,missing = a[1],{},{}
    for _,base in ipairs(cls.mro) do
      for key,v in pairs(base.namespace) do
        if not seen[key] then
          seen[key] = true
          local t = P.kind(v)
          if t == "native" and v.abstract then
            missing[#missing+1] = P.repr(key)
          elseif t == "instance" or t == "function" then
            local raw = H.get(v,"__func__")
            if raw == N then raw = H.get(v,"fget") end
            if H.get(raw ~= N and raw or v,"__isabstractmethod__") == true then
              missing[#missing+1] = P.repr(key)
            end
          end
        end
      end
    end
    if #missing > 0 then
      table.sort(missing)
      local suffix = #missing > 1 and "s " or " "
      local msg = "Can't instantiate abstract class "..cls.name.." without an implementation for abstract method"
      P.fail("TypeError",msg..suffix..table.concat(missing,", "))
    end
    return P.instantiate(cls,{table.unpack(a,2)},kw)
  end)
end
return M
