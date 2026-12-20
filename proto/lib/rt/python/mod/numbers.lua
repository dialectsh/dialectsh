-- SPDX-License-Identifier: MIT
-- Python imports numbers for abstract numeric types.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B = P.builtins
  local meta = P.attr(P.import_module("abc",0),"ABCMeta")
  local bases = {}
  for _,name in ipairs({"Number","Complex","Real","Rational","Integral"}) do
    local cls = P.class(name,bases,{__module__="numbers"},nil,meta)
    G[name],bases = cls,{cls}
  end
  H.method(G.Complex,"register",B.complex)
  H.method(G.Real,"register",B.float)
  H.method(G.Integral,"register",B.int)
  H.method(G.Integral,"register",B.bool)
end
return M
