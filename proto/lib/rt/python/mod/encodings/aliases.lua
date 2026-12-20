-- SPDX-License-Identifier: MIT
local M={}
function M.init(P,G)
  G.aliases=P.dict()
  for alias,name in pairs(R.need("python/codec_names")) do
    if alias~=name and name~="idna" then P.set(G.aliases,alias,name) end
  end
end
return M
