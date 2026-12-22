-- SPDX-License-Identifier: MIT
-- The shared read buffer size of the compressed file classes (bz2.BZ2File reads it on every refill, as CPython's
-- DecompressReader does, so a program may change it) and their base class.
local M = {}
function M.init(P,G)
  local io = P.import_module("io",0)
  G.BUFFER_SIZE = P.attr(io,"DEFAULT_BUFFER_SIZE")
  G.BaseStream = P.class("BaseStream",{P.BufferedIOBase},{__module__="_compression"})
end
return M
