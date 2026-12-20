-- SPDX-License-Identifier: MIT
-- Python imports gettext for untranslated messages and singular or plural selection.
local M = {}
function M.init(P, G)
  G.gettext = P.native(function(a) return a[1] end)
  G.ngettext = P.native(function(a) return P.eq(a[3],1) and a[1] or a[2] end)
end
return M
