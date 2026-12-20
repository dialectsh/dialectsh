-- SPDX-License-Identifier: MIT
-- Python imports importlib.util for module specification lookup.
local M = {}
function M.init(P, G)
  G.find_spec = P.native(function(a) return P.find_spec(a[1]) end)
end
return M
