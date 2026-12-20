-- SPDX-License-Identifier: MIT
-- Python imports dis for the Positions record of source locations.
local M = {}
function M.init(P, G)
  local named = P.attr(P.import_module("collections",0),"namedtuple")
  local n = P.none
  G.Positions = P.call(named,{"Positions","lineno end_lineno col_offset end_col_offset"},{{"defaults",P.tuple({n,n,n,n})}})
end
return M
