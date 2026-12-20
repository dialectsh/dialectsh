-- SPDX-License-Identifier: MIT
-- Python imports genericpath for file metadata and path tests re-exported from posixpath.
local M = {}
function M.init(P, G)
  local path = P.import_module("posixpath",0)
  for key in ("exists isfile isdir getsize getmtime getatime getctime commonprefix samefile"):gmatch("%w+") do
    G[key] = P.attr(path,key)
  end
end
return M
