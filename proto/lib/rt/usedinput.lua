-- SPDX-License-Identifier: MIT
-- usedinput: may a utility remove the input it has read (gzip, bzip2, zstd --rm)? Only the file that was read, and as it
-- was then: another one that took its name, or what was written to it since, is in no output.
-- (H, ST): the held name; the stat of the opened file before it was read, with dev, ino, size, mtime and mtime_ns
-- -> nil: it may (or there is nothing: the removal says so) | "replaced" | "changed"
return function(h, st)
  -- (a link that was followed is removed itself, so what it leads to is compared; it may lead to nothing by now)
  local now = h:stat()
  if not now then return h:stat(true) and "replaced" or nil end
  if now.dev ~= st.dev or now.ino ~= st.ino then return "replaced" end
  if now.size ~= st.size or now.mtime ~= st.mtime or now.mtime_ns ~= st.mtime_ns then return "changed" end
end
