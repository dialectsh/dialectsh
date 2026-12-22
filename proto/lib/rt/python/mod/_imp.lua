-- SPDX-License-Identifier: MIT
-- Inspect the staged Python image without executing its module initializers.
local M = {}
function M.init(P,G)
  local modules = R.need("python/frozen").modules
  local check = R.need("python/mod/native-helpers").checkPositional
  G._frozen_module_names = P.native(function(a,k)
    check(P,a,k,0)
    local names = {}
    for name in pairs(modules) do names[#names+1] = name end
    table.sort(names)
    return P.list(names)
  end)
  for _,method in ipairs({"is_frozen","is_frozen_package"}) do
    G[method] = P.native(function(a,k)
      check(P,a,k,1)
      local name = P.payload(a[1])
      if type(name) ~= "string" then
        local actual = a[1] == P.none and "None" or P.typeof(a[1]).name
        P.fail("TypeError",method.."() argument must be str, not "..actual)
      end
      local record = modules[name]
      if method == "is_frozen" then return record ~= nil end
      if not record then P.fail("ImportError","No such frozen object named "..P.repr(name)) end
      return record.package == true
    end)
  end
end
return M
