-- SPDX-License-Identifier: MIT
-- Explicit suggestion requests preserve the caller's candidate ordering.
local M = {}
function M.init(P,G)
  local closest = R.need("python/suggestions").closest
  G._generate_suggestions = P.native(function(a,k)
    if #k > 0 or #a ~= 2 then P.bad_call(a, k, 2, 2) end
    local candidates,key = P.payload(a[1]),P.payload(a[2])
    if type(key) ~= "string" then P.fail("TypeError","_generate_suggestions() argument 2 must be str, not "..P.typeof(a[2]).name) end
    if P.kind(candidates) ~= "list" then P.fail("TypeError","candidates must be a list") end
    local names = {}
    for i=1,candidates.n do
      local value = P.payload(candidates.data[i])
      if type(value) ~= "string" then P.fail("TypeError","all elements in 'candidates' must be strings") end
      if candidates.n < 750 then names[i] = value end
    end
    local best = closest(key,names)
    if best then
      for i,name in ipairs(names) do
        if name == best then return candidates.data[i] end
      end
    end
    return P.none
  end)
end
return M
