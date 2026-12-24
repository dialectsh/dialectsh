-- SPDX-License-Identifier: MIT
-- bz2 as CPython 3.13's: one-shot functions, BZ2File and open over _bz2's compressor and decompressor (libbzip2 in
-- process). BZ2File and open are in bz2-file.lua.
local M = {}
function M.init(P,G)
  local low = P.import_module("_bz2",0)
  G.BZ2Compressor,G.BZ2Decompressor = P.attr(low,"BZ2Compressor"),P.attr(low,"BZ2Decompressor")
  local H = R.need("python/stdlib")(P)
  local fail = P.fail
  local following = R.need("python/mod/bz2-file").following
  G.compress = P.native(function(a,k)
    local v = H.bind(a,k,{"data","compresslevel"})
    if v.data == nil then P.missing_arguments(v, {"data"}, 1) end
    local c = H.call(G.BZ2Compressor,H.optional(v.compresslevel,9))
    local out = P.buffer(H.method(c,"compress",v.data))
    return P.bytes(out..P.buffer(H.method(c,"flush")))
  end)
  G.decompress = P.native(function(a,k)
    local v = H.bind(a,k,{"data"})
    if v.data == nil then P.missing_arguments(v, {"data"}, 1) end
    local data,out = P.buffer(v.data),{}
    while #data > 0 do
      local d = H.call(G.BZ2Decompressor)
      out[#out+1] = P.buffer(H.method(d,"decompress",P.bytes(data)))
      if not P.truth(P.attr(d,"eof")) then
        fail("ValueError","Compressed data ended before the end-of-stream marker was reached")
      end
      data = following(P.buffer(P.attr(d,"unused_data")),function() return "" end)
    end
    return P.bytes(table.concat(out))
  end)
  R.need("python/mod/bz2-file").install(P,G,H)
end
return M
