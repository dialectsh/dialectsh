-- SPDX-License-Identifier: MIT
-- Python imports encodings.idna for conversion between Unicode and ASCII domain labels.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local info=H.method(P.import_module("codecs",0),"lookup","idna")
  G.getregentry=P.native(function() return info end)
  G.IncrementalEncoder,G.IncrementalDecoder=info.attrs.incrementalencoder,info.attrs.incrementaldecoder
  G.StreamReader,G.StreamWriter=info.attrs.streamreader,info.attrs.streamwriter
  G.ToASCII=P.native(function(a) return P.bytes(P.codec.encode(a[1],"idna")) end)
  G.ToUnicode=P.native(function(a) return P.codec.decode(P.buffer(a[1]),"idna") end)
end
return M
