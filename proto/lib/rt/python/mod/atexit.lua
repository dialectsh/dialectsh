-- SPDX-License-Identifier: MIT
-- Python imports atexit for per-run exit callback registration.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local stack = {}
  G.register = P.native(function(a,k)
    local f = table.remove(a,1)
    if not H.call(B.callable,f) then P.fail("TypeError","the first argument must be callable") end
    stack[#stack+1] = {f,a,k}
    return f
  end)
  G.unregister = P.native(function(a)
    for _,entry in ipairs(stack) do
      if entry[1] and P.truth(P.eq(entry[1],a[1])) then entry[1] = nil end
    end
    return N
  end)
  function P.run_exit()
    for i=#stack,1,-1 do
      local item = stack[i]
      if item[1] then
        local ok,err = P.pcall(P.call,item[1],item[2],item[3])
        if not ok then
          if not P.is_exception(err) then error(err,0) end
          P.unraisable(err,item[1])
        end
      end
    end
  end
end
return M
