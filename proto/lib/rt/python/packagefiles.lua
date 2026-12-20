-- SPDX-License-Identifier: MIT
-- Locate package files for pkgutil and importlib.
local dfs = require("dfs")
return function(P)
  local H = R.need("python/stdlib")(P)
  local function path(...)
    return H.call(P.attr(P.import_module("pathlib",0),"Path"),...)
  end
  local function search()
    return P.attr(P.import_module("sys",0),"path")
  end
  local function entries(dir)
    local names = {}
    if type(dir) == "string" and not dir:find("%z") then
      for _,row in ipairs(dfs.readdir(dir == "" and "." or dir) or {}) do
        names[#names+1] = row[1]
      end
      table.sort(names)
    end
    return names
  end
  local function regular(file)
    local st = vp.stat(file)
    return st and st.type == "f" or false
  end
  return path,search,entries,regular
end
