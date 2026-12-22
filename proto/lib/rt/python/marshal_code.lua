-- SPDX-License-Identifier: MIT
-- CPython 3.13 code records with no parameters, locals or exception table.
-- Only RESUME 0 followed by RETURN_CONST maps to an execution template.
local M = {}

local function valid_flags(flags)
  local base = flags & ~0x1fe0000
  return base == 0 or base == 3 or base == 19
end

-- Locations without column data. One entry spans one or two instructions.
local function locations(lines, first)
  local result = {}
  for i = 1, #lines-1, 2 do
    local delta = lines[i+1] - first
    local n = delta < 0 and -2*delta+1 or 2*delta
    result[#result+1] = string.char(0xe8 + (lines[i+2]-lines[i])//2 - 1)
    while n >= 64 do
      result[#result+1] = string.char(64 | (n & 63))
      n = n >> 6
    end
    result[#result+1] = string.char(n)
    first = lines[i+1]
  end
  return table.concat(result)
end

function M.write(P, code, emit, write, depth, invalid)
  local attr = R.need("python/codeattrs")
  local raw = attr(P, code, "co_code")
  local flags = (code.flags or 0) | (code.future_flags or 0)
  if not raw or not code.info.return_slot or code.fields.n + code.cells.n + code.free.n ~= 0
      or not valid_flags(flags) then invalid() end
  emit(string.pack("<i4i4i4i4i4",0,0,0,1,flags))
  write(raw,depth)
  write(attr(P, code, "co_consts"),depth)
  write(attr(P, code, "co_names"),depth)
  write(code.fields,depth)
  write(P.bytes(""),depth)
  write(code.filename,depth)
  write(code.name,depth)
  write(code.qualname or code.name,depth)
  emit(string.pack("<i4",code.firstline))
  write(P.bytes(code.info.locations or locations(code.info.lines,code.firstline)),depth)
  write(P.bytes(""),depth)
end

local function decode_locations(raw, line, bad)
  local lines, offset, pos = {},0,1
  while pos <= #raw do
    local b = raw:byte(pos)
    if b < 128 then bad() end
    local form = (b >> 3) & 15
    local stop = raw:find("[\128-\255]",pos+1) or #raw+1
    if form >= 10 and form <= 12 then line = line+form-10
    elseif form == 13 or form == 14 then
      local n,shift = 0,0
      repeat
        pos = pos+1
        if pos >= stop or shift > 30 then bad() end
        local v = raw:byte(pos)
        n = n | ((v & 63) << shift)
        shift = shift+6
      until v < 64
      line = line + (n >> 1) * (n & 1 == 0 and 1 or -1)
    elseif form == 15 then bad() end
    if lines[#lines] ~= line then
      lines[#lines+1],lines[#lines+2] = offset,line
    end
    offset = offset + ((b & 7)+1)*2
    pos = stop
  end
  if offset ~= 4 then bad() end
  lines[#lines+1] = offset
  return lines
end

function M.read(P, int, read, depth, bad)
  for _ = 1,3 do if int() ~= 0 then bad() end end
  if int() ~= 1 then bad() end
  local flags = int()
  if not valid_flags(flags) then bad() end
  local function field(kind)
    local x = read(depth)
    if P.kind(x) ~= kind then bad() end
    return x
  end
  local bytes = field("bytes")
  local raw = bytes.raw
  if #raw ~= 4 or raw:sub(1,3) ~= "\149\0\103" then bad() end
  local slot = raw:byte(4)+1
  local constants = field("tuple")
  if constants.n < slot then bad() end
  if field("tuple").n ~= 0 or field("tuple").n ~= 0 or field("bytes").raw ~= "" then bad() end
  local filename, name, qualname = field("string"),field("string"),field("string")
  local first = int()
  local locations = field("bytes").raw
  if field("bytes").raw ~= "" then bad() end
  local info = {raw=raw, bytes=bytes, return_slot=slot, constants=constants.data,
    const_tuple=constants, names={}, locations=locations, lines=decode_locations(locations,first,bad)}
  local context = {filename=filename, future_flags=flags & 0x1fe0000}
  local code = P.code(name,first,{},{},{},context,qualname,flags & 16 ~= 0,{},{},info)
  code.flags = flags & 19
  R.need("python/constant_body")(P, code)
  return code
end

return M
