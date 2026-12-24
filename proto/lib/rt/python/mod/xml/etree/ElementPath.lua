-- SPDX-License-Identifier: MIT
-- Python imports xml.etree.ElementPath for path searches delegated to element methods.
local M = {}
function M.init(P, G)
  G._cache=P.dict()
  local H=R.need("python/stdlib")(P)
  local path=R.need("python/xml_path")
  G.xpath_tokenizer=P.native(function(a,k)
    local opts=H.bind(a,k,{"pattern","namespaces"})
    return H.call(P.builtins.iter,path.tokens(P,opts.pattern,opts.namespaces))
  end)
  for _,name in ipairs({"find","findall","findtext","iterfind"}) do
    G[name]=P.native(function(a,k)
      if #a<1 then P.bad_call(a, nil, 1) end
      return P.call(P.attr(a[1],name),{table.unpack(a,2)},k)
    end)
  end
end
return M
