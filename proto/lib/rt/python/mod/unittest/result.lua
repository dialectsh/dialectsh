-- SPDX-License-Identifier: MIT
-- Shared result class and pluggable traceback formatter.
local M={}
function M.init(P,G)
  G.TestResult=P.attr(P.import_module("unittest",0),"TestResult")
  G.traceback=P.import_module("traceback",0)
end
return M
