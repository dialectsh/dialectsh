-- SPDX-License-Identifier: MIT
-- Python imports _sqlite3 for exports from sqlite3 under the extension name.
local M = {}
function M.init(P, G)
  local source = P.import_module("sqlite3",0).attributes
  R.need("python/mod/native-helpers").copyNonDunderNames(P,G,source)
end
return M
