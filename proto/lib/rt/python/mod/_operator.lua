-- SPDX-License-Identifier: MIT
-- Python imports _operator for operator exports and the digest comparison hook.
local copyNonDunderNames = R.need("python/mod/native-helpers").copyNonDunderNames
local M = {}
function M.init(P, G)
  local source = P.import_module("operator",0).attributes
  copyNonDunderNames(P, G, source)
  G._compare_digest = P.attr(P.import_module("hmac",0),"compare_digest")
end
return M
