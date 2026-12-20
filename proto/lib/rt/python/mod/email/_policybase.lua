-- SPDX-License-Identifier: MIT
-- Python imports email._policybase for the legacy Compat32 message policy.
local M = {}
function M.init(P, G)
  local policy=P.import_module("email.policy",0)
  G.compat32=P.attr(policy,"compat32")
  G.Compat32=P.attr(policy,"Compat32")
end
return M
