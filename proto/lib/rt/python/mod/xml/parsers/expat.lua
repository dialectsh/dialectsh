-- SPDX-License-Identifier: MIT
-- Python imports xml.parsers.expat for parser and error types re-exported from pyexpat.
local M = {package = true}
function M.init(P, G)
  local expat=P.import_module("pyexpat",0)
  for _,key in ipairs({"ParserCreate","ExpatError","error","version_info","XMLParserType"}) do
    G[key]=P.attr(expat,key)
  end
end
return M
