-- SPDX-License-Identifier: MIT
-- Python imports _json for scanner, decoder and encoder helpers re-exported from the json package.
local M = {}
function M.init(P, G)
  for name,part in pairs({make_scanner="scanner",scanstring="decoder",
    encode_basestring="encoder",encode_basestring_ascii="encoder"}) do
    G[name]=P.attr(P.import_module("json."..part,0),name)
  end
end
return M
