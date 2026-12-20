-- SPDX-License-Identifier: MIT
local M={}
function M.init(P,G)
  local unittest=P.import_module("unittest",0)
  G.TestLoader=P.attr(unittest,"TestLoader")
  G.defaultTestLoader=P.attr(unittest,"defaultTestLoader")
end
return M
