-- SPDX-License-Identifier: MIT
-- Python imports ujson for JSON encoding and decoding with ujson options.
local MAX_INDENT = 65535
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local bindExtension = R.need("python/extargs")(P)
  local json = P.import_name("json",nil,0)
  G.JSONDecodeError = P.attr(json,"JSONDecodeError")
  local options = " ensure_ascii encode_html_chars escape_forward_slashes sort_keys indent allow_nan"
  local function encode(obj,ascii,html,slashes,sort,indent,nan)
    indent = P.index(H.optional(indent,0))
    if indent > MAX_INDENT then P.fail("OverflowError", "indent is too large") end
    local pretty = indent > 0
    local escape,entities = H.enabled(slashes),P.truth(H.optional(html,false))
    local kw = {
      {"ensure_ascii",H.enabled(ascii)},{"sort_keys",P.truth(H.optional(sort,false))},
      {"allow_nan",H.enabled(nan)},{"indent",pretty and indent or P.none},
      {"separators",P.tuple({",",pretty and ": " or ":"})}
    }
    local s = P.call(P.attr(json,"dumps"),{obj},kw)
    if escape then s = s:gsub("/","\\/") end
    if entities then
      s = s:gsub("[<>&]",function(c) return ("\\u%04x"):format(c:byte()) end)
    end
    return s
  end
  G.dumps = bindExtension("obj"..options,1,encode)
  G.dump = bindExtension("obj fp"..options,2,function(obj,fp,...)
    local text = encode(obj,...)
    H.method(fp,"write",text)
    return P.none
  end)
  G.loads = bindExtension("s",1,function(s) return H.method(json,"loads",s) end)
  G.load = bindExtension("fp",1,function(fp) return H.method(json,"loads",H.method(fp,"read")) end)
  G.encode,G.decode = G.dumps,G.loads
end
return M
