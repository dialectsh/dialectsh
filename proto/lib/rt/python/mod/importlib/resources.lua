-- SPDX-License-Identifier: MIT
-- Python imports importlib.resources for package resource paths and file contexts.
local M = {}
function M.init(P, G)
  local fn,_,get = R.need("python/nativeargs")(P)
  local H = R.need("python/stdlib")(P)
  local path = R.need("python/packagefiles")(P)
  local function files(anchor,package)
    if package ~= nil then
      if anchor ~= nil then P.fail("TypeError", "files() got multiple values for argument 'anchor'") end
      anchor = package
    end
    if anchor == nil or anchor == P.none then anchor = P.lookup(P.current_context().globals,"__name__") end
    if type(anchor) == "string" then anchor = P.import_module(anchor,0) end
    local file = get(anchor,"__file__")
    if file ~= P.none then return P.attr(path(file),"parent") end
    for dir in P.iter(P.attr(anchor,"__path__")) do return path(dir) end
    P.fail("FileNotFoundError", "the package "..P.repr(anchor).." has no directory")
  end
  G.files = fn({"anchor","package"},0,files,1)
  G.as_file = fn({"path"},1,function(p)
    return H.method(P.import_module("contextlib",0),"nullcontext",p)
  end)
end
return M
