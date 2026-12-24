-- SPDX-License-Identifier: MIT
-- Read on in the decompressed stream S (gzip, bz2, lzma) to the place TARGET, or to its end when that comes first.
return function(s,target)
  while s.tell() < target do
    if s.at > #s.buf then
      local chunk = s.pull()
      if chunk == "" then break end
      s.buf,s.at,s.plain = chunk,1,nil
    end
    s.at = s.at+math.min(#s.buf-s.at+1,target-s.tell())
  end
  return s.tell()
end
