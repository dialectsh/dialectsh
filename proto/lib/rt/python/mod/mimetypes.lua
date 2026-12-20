-- SPDX-License-Identifier: MIT
-- Python imports mimetypes for guessing media types from filenames.
local M = {}
function M.init(P, G)
  local types={txt="text/plain",html="text/html",htm="text/html",png="image/png",jpg="image/jpeg",jpeg="image/jpeg",
    gif="image/gif",json="application/json",pdf="application/pdf",css="text/css",csv="text/csv",xml="application/xml",js="text/javascript"}
  G.guess_type=P.native(function(a)
    local ext=a[1]:lower():match("%.([%w]+)$")
    return P.tuple({types[ext] or P.none,P.none})
  end)
end
return M
