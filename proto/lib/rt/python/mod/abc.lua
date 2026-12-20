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
  local function matches(base,cls,seen)
    if cls == base then return true end
    if not P.is_type(cls) then P.fail("TypeError") end
    if P.kind(base) ~= "class" then return false end
    if P.kind(cls) == "class" and P.issubclass(cls,base) then return true end
    if seen[base] then return false end
    seen[base] = true
    if base.protocol and cls.mro and base.protocol(cls) then return true end
    for candidate,items in pairs(registry) do
      if P.issubclass(candidate,base) then
        for other in pairs(items) do
          if matches(other,cls,seen) then return true end
        end
      end
    end
    return false
  end
  ns.register = nativeMethod(function(a)
    local base,cls = a[1],a[2]
    if not P.is_type(cls) then P.fail("TypeError","Can only register classes") end
    if base ~= cls and matches(cls,base,{}) then P.fail("RuntimeError","Refusing to create an inheritance cycle") end
    registry[base] = registry[base] or {}
    registry[base][cls] = true
    return cls
  end)
  ns.__instancecheck__ = nativeMethod(function(a)
    local base,obj = a[1],a[2]
    if base.instance_protocol and base.instance_protocol(obj) then return true end
    return matches(base,P.typeof(obj),{})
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
