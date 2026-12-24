-- SPDX-License-Identifier: MIT
-- Python imports importlib for programmatic access to the runtime importer.
local M = {package = true}

function M.init(P, G)
  local _,bindArgs = R.need("python/nativeargs")(P)
  local function expose(name, parameters, body)
    G[name] = P.native(function(args, kw)
      bindArgs(args,kw,parameters,1)
      return body(args[1], args[2])
    end)
  end

  expose("import_module", {"name", "package"}, function(name, package)
    name = P.payload(name)
    if type(name) ~= "string" then
      P.fail("TypeError", "'"..P.type_name(name).."' object has no attribute 'startswith'")
    end
    local level = #name:match("^%.*")
    if level > 0 and (package == nil or not P.truth(package)) then
      P.fail("TypeError", "the 'package' argument is required to perform a relative import for " .. P.repr(name))
    end
    return P.import_module(name:sub(level+1), level, P.payload(package))
  end)
  expose("reload", {"module"}, P.reload_module)
end

return M
