-- SPDX-License-Identifier: MIT
-- A rolling sum over the last 4096 bytes forgets an insertion once it
-- leaves the window. Start independent gzip members at matching sums so
-- neither the dictionary nor the bit offset depends on earlier changes.
return function(C, input, output, level, header)
  local reader = C.reader(input)
  local size, encoded, sum = 0, 0, 0
  local window, chunks, length = "", {}, 0
  local function emit()
    local body, crc = C.deflate_str(table.concat(chunks), level)
    if not body then return nil, "mem", crc end
    local member = header .. body .. string.pack("<I4I4", crc, length)
    local ok, msg, code = C.write(output, member)
    if not ok then return nil, "write", msg, code end
    encoded = encoded + #member
    header = "\31\139\8\0\0\0\0\0" .. header:sub(9,10)
    chunks, length = {}, 0
    return true
  end
  while true do
    local data, msg, code = reader:bytes(65536)
    if not data then return nil, "read", msg, code end
    if data == "" then break end
    local block = window .. data
    local start = #window + 1
    for i = start, #block do
      sum = sum + block:byte(i)
      if i > 4096 then sum = sum - block:byte(i - 4096) end
      length = length + 1
      -- Bound both the overhead for runs of zeros and memory for long gaps.
      if length == 65536 or (i >= 4096 and length >= 1024 and sum % 4096 == 0) then
        chunks[#chunks+1] = block:sub(start, i)
        local ok, kind, why, eno = emit()
        if not ok then return nil, kind, why, eno end
        start = i + 1
      end
    end
    chunks[#chunks+1] = block:sub(start)
    window = block:sub(-4096)
    size = size + #data
  end
  if length > 0 or size == 0 then
    local ok, kind, why, eno = emit()
    if not ok then return nil, kind, why, eno end
  end
  return size, encoded
end
