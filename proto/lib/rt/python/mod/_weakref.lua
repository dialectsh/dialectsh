-- SPDX-License-Identifier: MIT
-- Share implemented primitive objects with the public module.
local M = {}
function M.init(P, G)
  local module = P.import_module("weakref", 0)
  G.CallableProxyType = P.read_attribute(module, "CallableProxyType")
  G.ProxyType = P.read_attribute(module, "ProxyType")
  G.ReferenceType = P.read_attribute(module, "ReferenceType")
  G._remove_dead_weakref = P.read_attribute(module, "_remove_dead_weakref")
  G.getweakrefcount = P.read_attribute(module, "getweakrefcount")
  G.getweakrefs = P.read_attribute(module, "getweakrefs")
  G.proxy = P.read_attribute(module, "proxy")
  G.ref = P.read_attribute(module, "ref")
end
return M
