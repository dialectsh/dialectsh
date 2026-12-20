-- SPDX-License-Identifier: MIT
-- Python imports ast for literal evaluation.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B = P.builtins
  G.literal_eval = P.native(function(a)
    local s = a[1]
    if type(s) == "string" then
      s = s:match("^%s*(.-)%s*$")
      if s == "True" then return true end
      if s == "False" then return false end
      if s == "None" then return P.none end
      if s:match("^[+-]?%d[%w_]*$") then
        local ok,value = pcall(H.call,B.int,s,0)
        if ok then return value end
      end
      if s:match("^[%d_eE.+%-]+$") then return H.call(B.float,s) end
    end
    P.fail("ValueError","malformed node or string")
  end)
end
return M
