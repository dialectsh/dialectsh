-- SPDX-License-Identifier: MIT
-- Python imports html for escaping markup and resolving character references.
local M = {package = true}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local references = R.need("python/html_references")
  G.escape=P.native(function(a,k)
    local s=a[1]:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;")
    if H.enabled(H.optional(a[2],H.options(k).quote)) then s=s:gsub('"',"&quot;"):gsub("'","&#x27;") end
    return s
  end)
  G.unescape=P.native(function(a) return references.resolve(a[1]) end)
  G._unescape_attribute=P.native(function(a) return references.resolve(a[1],true) end)
end
return M
