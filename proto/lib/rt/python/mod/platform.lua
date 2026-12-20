-- SPDX-License-Identifier: MIT
-- Python imports platform for system and interpreter information.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}

function M.init(P, G)
  local function constant(value)
    return P.native(function(args, kw)
      checkPositional(P, args, kw, 0)
      return value
    end)
  end
  G.libc_ver=P.native(function(a,k)
    local v=P.bind_slots(a,k,4,{executable=1,lib=2,version=3,chunksize=4})
    return P.tuple({v[2] or "",v[3] or ""})
  end)
  G.python_implementation = constant("dialectsh")
  G.python_version = constant("3.13.0")
  G.win32_is_iot = constant(false)
end

return M
