-- SPDX-License-Identifier: MIT
-- Python imports xml.parsers.expat for parser and error types re-exported from pyexpat.
local M = {package = true}
function M.init(P, G)
  local expat=P.import_module("pyexpat",0)
  for _,key in ipairs({"ParserCreate","ExpatError","error","version_info","XMLParserType","errors",
                      "XML_PARAM_ENTITY_PARSING_NEVER","XML_PARAM_ENTITY_PARSING_UNLESS_STANDALONE",
                      "XML_PARAM_ENTITY_PARSING_ALWAYS"}) do
    G[key]=P.attr(expat,key)
  end
  P.set(P.modules,"xml.parsers.expat.errors",G.errors)
end
return M
