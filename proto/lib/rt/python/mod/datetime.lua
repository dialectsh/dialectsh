-- SPDX-License-Identifier: MIT
-- Python imports datetime for public date and time classes from _pydatetime.
local M = {}
function M.init(P, G)
  local source = P.import_module("_pydatetime",0).attributes
  R.need("python/mod/native-helpers").copyNonDunderNames(P,G,source)
end
return M
