-- SPDX-License-Identifier: MIT
-- File names between Python strings and the system's bytes (os.fsencode, os.fsdecode). To bytes, the lone surrogates that surrogateescape decoding makes of
-- bytes 0x80 to 0xFF turn back into those bytes. Another lone surrogate names no file: UnicodeEncodeError.
local M = {}
function M.encode(P, name)
  if not name:find("\xed", 1, true) then return name end
  -- (tested before the conversion, which can put bytes together that look like a surrogate)
  if name:find("\xed[\xa0-\xb1][\x80-\xbf]") then P.codec.encode(name, "utf-8", "surrogateescape") end
  name = name:gsub("\xed([\xb2\xb3])([\x80-\xbf])", function(high, low)
    return string.char((high == "\xb2" and 0 or 64) + low:byte())
  end)
  return name
end
-- The string for a name read from the system: valid UTF-8 as it is, other bytes as lone surrogates.
function M.decode(P, bytes)
  if utf8.len(bytes) then return bytes end
  return P.codec.decode(bytes, "utf-8", "surrogateescape")
end
return M
