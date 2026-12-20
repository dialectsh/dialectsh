-- SPDX-License-Identifier: MIT
-- The accelerator names share the native Lua codec and its stream Pickler and Unpickler.
local M = {}
function M.init(P, G)
  local codec=P.import_module("pickle",0)
  local names={"dump","dumps","load","loads","PickleError","PicklingError","UnpicklingError","Pickler","Unpickler","PickleBuffer"}
  for _,key in ipairs(names) do
    G[key]=P.attr(codec,key)
  end
end
return M
