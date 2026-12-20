-- SPDX-License-Identifier: MIT
-- Python imports zipimport for loading modules from ZIP archives.
local raiseDirect = R.need("python/mod/native-helpers").raiseDirect
local M = {}
function M.init(P, G)
  G.ZipImportError = P.class("ZipImportError",{P.builtins.ImportError},{__module__="zipimport"})
  G.zipimporter = P.class("zipimporter",{},{__module__="zipimport"})
  G.zipimporter.constructor = P.native(function()
    raiseDirect(P, G.ZipImportError, "zip imports are unsupported")
  end)
end
return M
