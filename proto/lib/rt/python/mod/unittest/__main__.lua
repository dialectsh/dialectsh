-- SPDX-License-Identifier: MIT
-- Python imports unittest.__main__ for the unittest command-line entry point.
local M = {}
function M.init(P, G)
  local unittest=P.import_module("unittest",0)
  P.call(P.attr(unittest,"main"),{P.none},{})
end
M.entry = M.init
return M
