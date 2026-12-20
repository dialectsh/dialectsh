-- SPDX-License-Identifier: MIT
-- Python imports pathlib._local for concrete and pure path classes re-exported from pathlib.
local M = {}
function M.init(P, G)
  local paths=P.import_module("pathlib",0)
  for _,name in ipairs({"Path","PosixPath","PurePosixPath","PurePath","WindowsPath","PureWindowsPath"}) do
    G[name]=P.attr(paths,name)
  end
end
return M
