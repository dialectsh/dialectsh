-- SPDX-License-Identifier: MIT
-- Python imports json.decoder for the JSON decoder and string scanner.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  G.scanstring=P.native(function(a,k)
    if #k>0 or #a<2 or #a>3 or type(a[1])~="string" then P.fail("TypeError") end
    local decoder=P.call(G.JSONDecoder,{},{{"strict",H.enabled(a[3])}})
    return H.method(decoder,"raw_decode",a[1],P.index(a[2])-1)
  end)
end
return M
