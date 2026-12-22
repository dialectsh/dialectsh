-- SPDX-License-Identifier: MIT
-- Share implemented primitive objects with the public module.
local M = {}
function M.init(P, G)
  local module = P.import_module("functools", 0)
  G._lru_cache_wrapper = P.read_attribute(module, "_lru_cache_wrapper")
  G.cmp_to_key = P.read_attribute(module, "cmp_to_key")
  G.partial = P.read_attribute(module, "partial")
  G.reduce = P.read_attribute(module, "reduce")
end
return M
