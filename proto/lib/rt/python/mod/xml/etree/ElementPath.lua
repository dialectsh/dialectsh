-- SPDX-License-Identifier: MIT
-- Python imports xml.etree.ElementPath for path searches delegated to element methods.
local M = {}
function M.init(P, G)
  G._cache=P.dict()
  for _,name in ipairs({"find","findall","findtext","iterfind"}) do
    G[name]=P.native(function(a,k)
      if #a<1 then P.fail("TypeError") end
      return P.call(P.attr(a[1],name),{table.unpack(a,2)},k)
    end)
  end
end
return M
