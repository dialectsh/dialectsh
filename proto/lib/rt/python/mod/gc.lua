-- SPDX-License-Identifier: MIT
-- Python imports gc for garbage collection controls.
local M = {}
function M.init(P, G)
  local N = P.none
  local enabled = true
  G.enable = P.native(function()
    enabled = true
    return N
  end)
  G.disable = P.native(function()
    enabled = false
    return N
  end)
  G.isenabled = P.native(function() return enabled end)
  G.collect = P.native(function(a)
    local generation = P.index(a[1] or 2)
    if generation < 0 or generation > 2 then P.fail("ValueError","invalid generation") end
    collectgarbage("collect")
    if P.collect_refs then P.collect_refs() end
    return 0
  end)
end
return M
