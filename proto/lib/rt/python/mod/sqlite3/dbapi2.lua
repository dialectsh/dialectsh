-- SPDX-License-Identifier: MIT
-- Share DB-API types and registries with the public sqlite3 package.
local M={}
function M.init(P,G)
  local data=P.attr(P.import_module("sqlite3",0),"__dict__")
  for key in P.iter(data) do
    if key:sub(1,1)~="_" or key=="__getattr__" then G[key]=P.get(data,key) end
  end
end
return M
