-- SPDX-License-Identifier: MIT
-- The frozen UTF-8 demonstration module.
local M = {origin="frozen"}
function M.init(P,G)
  G.initialized = true
  for i,suffix in ipairs({"1","2","4"}) do
    local name = "TestFrozenUtf8_"..suffix
    G[name] = P.class(name,{},{
      __module__=G.__name__, __doc__=({"¶","π","😀"})[i], __firstlineno__=3*i,
      __static_attributes__=P.tuple({})
    })
  end
  G.main = P.native(function(a,k)
    if #a+#k ~= 0 then P.fail("TypeError") end
    P.call(P.builtins.print,{"Hello world!"},{})
    return P.none
  end)
end
return M
