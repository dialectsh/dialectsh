-- SPDX-License-Identifier: MIT
-- compress stores eight little-endian codes per group. A width change
-- or CLEAR discards the rest of that group, including any padding.
return function(reader, fd, flags, write)
  local bits, block = flags & 31, flags & 128 ~= 0
  if bits < 9 or bits > 16 then return nil, "corrupt" end
  local prefix, suffix, stack = {}, {}, {}
  for i = 0, 255 do suffix[i] = string.char(i) end
  local width, nextcode, previous, first = 9, block and 257 or 256
  local buffer, total = {}, 0
  local function flush()
    local data = table.concat(buffer)
    if fd >= 0 then
      local ok, msg, code = write(fd, data)
      if not ok then return nil, "write", msg, code end
    end
    total = total + #data
    buffer = {}
    return total
  end
  local function corrupt(kind)
    local n, reason, msg, code = flush()
    if not n then return nil, reason, msg, code end
    return nil, kind
  end
  while true do
    local group, msg, errno = reader:bytes(width)
    if not group then return nil, "read", msg, errno end
    if group == "" then return flush() end
    for offset = 0, #group * 8 - width, width do
      local a, b, c = group:byte(offset // 8 + 1, offset // 8 + 3)
      local code = ((a | b << 8 | (c or 0) << 16) >> (offset % 8)) & ((1 << width) - 1)
      if block and code == 256 then
        width, nextcode, previous = 9, 257, nil
        break
      end
      if not previous and code >= 256 then return corrupt("corrupt-first") end
      if code > nextcode then return corrupt("corrupt") end
      local index = code
      if code == nextcode then
        stack[1], index = first, previous
      end
      while index >= 256 do
        stack[#stack+1] = suffix[index]
        index = prefix[index]
      end
      first = suffix[index]
      stack[#stack+1] = first
      for i = #stack, 1, -1 do
        buffer[#buffer+1], stack[i] = stack[i], nil
      end
      if #buffer >= 32768 then
        local n, kind, why, eno = flush()
        if not n then return nil, kind, why, eno end
      end
      if previous and nextcode < 1 << bits then
        prefix[nextcode], suffix[nextcode] = previous, first
        nextcode = nextcode + 1
      end
      previous = code
      if nextcode == 1 << width and width < bits then
        width = width + 1
        break
      end
    end
  end
end
