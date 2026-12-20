-- SPDX-License-Identifier: MIT
-- Python imports _bisect for bisect functions without the public aliases.
local M = {}
function M.init(P, G)
  R.need("python/mod/bisect").init(P,G)
  G.bisect,G.insort = nil,nil
end
return M
