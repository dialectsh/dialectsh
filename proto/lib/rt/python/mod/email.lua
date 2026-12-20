-- SPDX-License-Identifier: MIT
-- Python imports email for message factories that delegate to email.parser.
local M = {package = true}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  for _,kind in ipairs({"string","bytes","file","binary_file"}) do
    G["message_from_"..kind]=P.native(function(a,k)
      local parser=P.import_module("email.parser",0)
      local binary=kind=="bytes" or kind=="binary_file"
      local cls=P.attr(parser,binary and "BytesParser" or "Parser")
      local obj=P.call(cls,{table.unpack(a,2)},k)
      return H.method(obj,kind:find("file") and "parse" or (binary and "parsebytes" or "parsestr"),a[1])
    end)
    G["message_from_"..kind].function_name="message_from_"..kind
  end
end
return M
