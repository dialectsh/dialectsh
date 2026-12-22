-- SPDX-License-Identifier: MIT
-- Share implemented primitive objects with the public module.
local M = {}
function M.init(P, G)
  local module = P.import_module("collections", 0)
  G.OrderedDict = P.read_attribute(module, "OrderedDict")
  G._count_elements = P.read_attribute(module, "_count_elements")
  G._deque_iterator = P.read_attribute(module, "_deque_iterator")
  G._deque_reverse_iterator = P.read_attribute(module, "_deque_reverse_iterator")
  G._tuplegetter = P.read_attribute(module, "_tuplegetter")
  G.defaultdict = P.read_attribute(module, "defaultdict")
  G.deque = P.read_attribute(module, "deque")
end
return M
