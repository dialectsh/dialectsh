-- SPDX-License-Identifier: MIT
-- Python imports json.scanner to build the scanner of a JSON decoder.
local M = {}
function M.init(P, G)
  G.make_scanner=P.native(function(a)
    return P.attr(a[1],"raw_decode")
  end)
  G.make_scanner.function_name="make_scanner"
  G.make_scanner.function_module="json.scanner"
end
return M
