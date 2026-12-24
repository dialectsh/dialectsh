-- SPDX-License-Identifier: MIT
-- Python imports _thread for lock and thread primitives backed by threading.
local M = {}
function M.init(P, G)
  local T = P.import_module("threading",0)
  local H = R.need("python/stdlib")(P)
  G.LockType = P.attr(T,"Lock")
  G.allocate_lock = G.LockType
  G.get_ident = P.attr(T,"get_ident")
  G.start_new_thread = P.native(function(a,k)
    if #k ~= 0 or #a < 2 or #a > 3 or P.kind(a[2]) ~= "tuple" or
        (#a == 3 and P.kind(a[3]) ~= "dict") or not H.call(P.builtins.callable,a[1]) then
          if #k ~= 0 or #a < 2 or #a > 3 then P.bad_call(a,k,2,3) end
          P.fail("TypeError",P.kind(a[2]) ~= "tuple" and "2nd arg must be a tuple" or #a == 3 and P.kind(a[3]) ~= "dict" and "optional 3rd arg must be a dictionary" or "first arg must be callable")
        end
    local t = P.call(P.attr(T,"Thread"),{P.none,a[1],P.none,a[2],a[3]},{{"daemon",true}})
    H.method(t,"start")
    return t.attrs.ident
  end)
end
return M
