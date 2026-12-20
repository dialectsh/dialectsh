-- SPDX-License-Identifier: MIT
-- Python imports charset_normalizer to detect ASCII and UTF-8 buffers.
local M = {prefer_source=true}
function M.init(P, G)
  G.__version__="3.5.3"
  G.detect=P.native(function(a)
    local s=P.buffer(a[1])
    local result=P.dict()
    local encoding=P.none
    if not s:find("[\128-\255]") then encoding="ascii"
    elseif utf8.len(s) then encoding="utf-8" end
    P.set(result,"encoding",encoding)
    P.set(result,"confidence",encoding==P.none and 0.0 or 1.0)
    P.set(result,"language","")
    return result
  end)
end
return M
