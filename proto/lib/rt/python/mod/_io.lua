-- SPDX-License-Identifier: MIT
-- Share implemented primitive objects with the public module.
local M = {}
function M.init(P, G)
  local module = P.import_module("io", 0)
  G.BlockingIOError = P.read_attribute(module, "BlockingIOError")
  G.BufferedRWPair = P.read_attribute(module, "BufferedRWPair")
  G.BufferedRandom = P.read_attribute(module, "BufferedRandom")
  G.BufferedReader = P.read_attribute(module, "BufferedReader")
  G.BufferedWriter = P.read_attribute(module, "BufferedWriter")
  G.BytesIO = P.read_attribute(module, "BytesIO")
  G.DEFAULT_BUFFER_SIZE = P.read_attribute(module, "DEFAULT_BUFFER_SIZE")
  G.FileIO = P.read_attribute(module, "FileIO")
  G.IncrementalNewlineDecoder = P.read_attribute(module, "IncrementalNewlineDecoder")
  G.StringIO = P.read_attribute(module, "StringIO")
  G.TextIOWrapper = P.read_attribute(module, "TextIOWrapper")
  G.UnsupportedOperation = P.read_attribute(module, "UnsupportedOperation")
  G._BufferedIOBase = P.read_attribute(module, "BufferedIOBase")
  G._BytesIOBuffer = P.read_attribute(module, "_BytesIOBuffer")
  G._IOBase = P.read_attribute(module, "IOBase")
  G._RawIOBase = P.read_attribute(module, "RawIOBase")
  G._TextIOBase = P.read_attribute(module, "TextIOBase")
  G.open = P.read_attribute(module, "open")
  G.open_code = P.read_attribute(module, "open_code")
  G.text_encoding = P.read_attribute(module, "text_encoding")
end
return M
