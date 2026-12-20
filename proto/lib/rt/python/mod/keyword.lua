-- SPDX-License-Identifier: MIT
-- Python imports keyword for keyword lists and soft keyword tests.
local M = {}
function M.init(P, G)
  local function words(source)
    local list,lookup = {},{}
    for word in source:gmatch("%S+") do
      list[#list+1] = word
      lookup[word] = true
    end
    return P.list(list),P.native(function(a) return lookup[a[1]] == true end)
  end
  G.kwlist,G.iskeyword = words([[False None True and as assert async await break class continue def del elif else
    except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield]])
  G.softkwlist,G.issoftkeyword = words("_ case match type")
end
return M
