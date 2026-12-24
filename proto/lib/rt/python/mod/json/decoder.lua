-- SPDX-License-Identifier: MIT
-- Python imports json.decoder for the JSON decoder and string scanner.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  G.scanstring=P.native(function(a,k)
    if #k>0 or #a<2 or #a>3 or type(P.payload(a[1]))~="string" then
      if #k>0 or #a<2 or #a>3 then P.bad_call(a,k,2,3) end
      P.fail("TypeError","first argument must be a string, not "..P.type_name(a[1]))
    end
    return P.json_read(a[1],{strict=H.enabled(a[3]),error_class=G.JSONDecodeError},P.index(a[2]),true)
  end)
  G.scanstring.function_name="scanstring"
  G.scanstring.function_module="json.decoder"
end
return M
