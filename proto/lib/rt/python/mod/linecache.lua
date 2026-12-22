-- SPDX-License-Identifier: MIT
-- Python imports linecache to cache source lines for traceback display.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  G.cache = P.dict()
  G.clearcache = P.native(function()
    G.cache = P.dict()
    return P.none
  end)
  local function lines(file)
    local entry = P.lookup(G.cache,file)
    if entry then return P.get(entry,2) end
    local ok,f = pcall(H.call,P.builtins.open,file)
    if not ok then return P.list({}) end
    local data = H.method(f,"readlines")
    H.method(f,"close")
    if data.n == 0 then return P.list({"\n"}) end
    local last = data.data[data.n]
    if last:sub(-1) ~= "\n" then data.data[data.n] = last.."\n" end
    return data
  end
  G.getlines = P.native(function(a) return lines(a[1]) end)
  G.getline = P.native(function(a) return lines(a[1]).data[a[2]] or "" end)
end
return M
