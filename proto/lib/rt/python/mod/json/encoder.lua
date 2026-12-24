-- SPDX-License-Identifier: MIT
-- Python imports json.encoder for JSON string quoting through json.dumps.
local M = {}
function M.init(P, G)
  for _,name in ipairs({"encode_basestring","encode_basestring_ascii"}) do
    G[name]=P.native(function(a,k)
      if #a~=1 or #k>0 or type(a[1])~="string" then
        if #a~=1 or #k>0 then P.bad_call(a,k,1,1) end
        P.fail("TypeError","first argument must be a string, not "..P.type_name(a[1]))
      end
      local dumps=P.attr(P.import_module("json",0),"dumps")
      return P.call(dumps,a,{{"ensure_ascii",name=="encode_basestring_ascii"}})
    end)
    G[name].function_name=name
    G[name].function_module="json.encoder"
  end
end
return M
