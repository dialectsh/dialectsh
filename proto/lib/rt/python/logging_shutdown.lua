-- SPDX-License-Identifier: MIT
-- Close live handlers, including user-defined handlers, in reverse order.
return function(P,G,H,handler)
  local N,B=P.none,P.builtins
  local bind=R.need("python/testargs")(P)
  local threading=P.import_module("threading",0)
  G._lock=H.method(threading,"RLock")
  G.weakref=P.import_module("weakref",0)
  handler.createLock=P.native_method(function(a)
    P.setattr(a[1],"lock",H.method(threading,"RLock"))
    return N
  end)
  for _,key in ipairs({"acquire","release"}) do
    handler[key]=P.native_method(function(a)
      local lock=P.attr(a[1],"lock")
      if P.truth(lock) then H.method(lock,key) end
      return N
    end)
  end
  local function close(h)
    H.method(h,"acquire")
    if P.truth(H.call(B.getattr,h,"flushOnClose",true)) then H.method(h,"flush") end
    H.method(h,"close")
  end
  local function shutdown(h)
    local ok,err=pcall(close,h)
    H.method(h,"release")
    if not ok and not (P.is_exception(err) and (P.matches(err,B.OSError) or P.matches(err,B.ValueError))) then
      error(err,0)
    end
  end
  G.shutdown=P.native(function(a,k)
    local o=bind(a,k,"handlerList",0)
    local refs=H.array(H.optional(o.handlerList,G._handlerList))
    for i=#refs,1,-1 do
      local h=H.call(refs[i])
      if h~=N then
        local ok,err=pcall(shutdown,h)
        if not ok and (not P.is_exception(err) or P.truth(G.raiseExceptions)) then error(err,0) end
      end
    end
    return N
  end)
end
