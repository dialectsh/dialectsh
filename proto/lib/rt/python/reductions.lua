-- SPDX-License-Identifier: MIT
-- Reductions return the callable from the invoking frame's builtins.
return function(P)
  local function builtin(name)
    local frame=P.current_frame()
    if not frame then return P.builtins[name] end
    local ok,value=pcall(P.get,frame.context.builtins,name)
    if ok then return value end
    if type(value)=="table" and value.python and P.matches(value,P.builtins.KeyError) then
      P.fail("AttributeError",name)
    end
    error(value,0)
  end
  local function method(receiver,name)
    return P.tuple({builtin("getattr"),P.tuple({receiver,name})})
  end
  function P.reduce_attr(value)
    return P.native(function(a,k)
      if #a+#k~=0 then P.bad_call(a, k, 0, 0) end
      if P.kind(value)=="bound" then
        local fn=value.fn
        local name=P.attr(fn,"__name__")
        return method(value.receiver,name)
      end
      if value.slot_owner then return method(value.slot_owner,value.slot_name) end
      if value.receiver~=nil then return method(value.receiver,value.method) end
      if value.function_name then return value.function_name end
      for name,fn in pairs(P.builtins) do
        if fn==value then return name end
      end
      P.fail("TypeError","cannot pickle builtin function")
    end)
  end
  P.reduce_method=method
  P.reduce_builtin=builtin
end
