-- SPDX-License-Identifier: MIT
-- Python imports dbm for database detection and backend selection.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {package = true}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local dumb=P.import_module("dbm.dumb",0)
  G.error=P.tuple({P.builtins.OSError})
  G.open=P.native(function(a,k)
    local opts=H.bind(a,k,{"file","flag","mode"})
    if opts.file==nil then P.missing_arguments(opts, {"file"}, 1) end
    return H.method(dumb,"open",opts.file,H.optional(opts.flag,"r"),H.optional(opts.mode,438))
  end)
  G.whichdb=P.native(function(a,k)
    checkPositional(P, a, k, 1)
    local path=H.method(P.import_module("os",0),"fsdecode",a[1])
    local paths=P.import_module("os.path",0)
    if H.method(paths,"isfile",path..".dat") and H.method(paths,"isfile",path..".dir") then return "dbm.dumb" end
    if H.method(paths,"isfile",path) then return "" end
    return P.none
  end)
end
return M
