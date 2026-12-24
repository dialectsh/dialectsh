-- SPDX-License-Identifier: MIT
-- XZ container framing for LZMA2. Recover the index from the blocks as
-- they are decoded so it can be checked without trusting its size fields.
local M = {}
local magic = "\xfd7zXZ\0"
local function crc_table(poly)
  local t = {}
  for n=0,255 do
    local v = n
    for _=1,8 do v = (v>>1) ~ (v&1 == 1 and poly or 0) end
    t[n] = v
  end
  return t
end
local small,large = crc_table(0xedb88320),crc_table(0xc96c5795d7870f42)
M.supported = {[0]=true,[1]=true,[4]=true,[10]=true}
local function checksum(kind)
  if kind == 0 then return function() return "" end end
  if kind == 10 then
    local init,update,_,digest = R.need("python/digest")("sha256",32)
    local state = {state=init("sha256"),count=0,tail=""}
    return function(data)
      if data then update(state,data) else return digest(state) end
    end
  end
  local t = kind == 1 and small or large
  local mask = kind == 1 and 0xffffffff or -1
  local x = mask
  return function(data)
    if not data then return string.pack(kind == 1 and "<I4" or "<i8",x ~ mask) end
    for i=1,#data do x = (x>>8) ~ t[(x ~ data:byte(i))&255] end
  end
end
local function crc(s)
  local sum = checksum(1)
  sum(s)
  return sum()
end
local function vli(n)
  local text = ""
  while n >= 128 do
    text,n = text .. string.char(128 | (n&127)),n>>7
  end
  return text .. string.char(n)
end
local function padding(size) return ("\0"):rep((-size)%4) end
local function ending(records,flags)
  local index = "\0" .. vli(#records) .. table.concat(records)
  index = index .. padding(#index)
  local footer = string.pack("<I4",#index//4) .. flags
  return index .. crc(index) .. crc(footer) .. footer .. "YZ"
end
local function window(prop)
  if prop == 40 then return 0xffffffff end
  return (2 | (prop&1)) << (11+prop//2)
end

-- What follows a complete stream. DATA is its beginning and READ gives more, "" at the end. Zero bytes in a multiple of
-- four are padding, and another stream may come after them; nothing else may. The result is what is to be read as that
-- stream, or nil at the end, and then whether zero bytes in another number are there, which is damage. CPython ignores
-- what is no stream, and with it a stream whose first bytes are damaged: its data is lost.
function M.following(data,read)
  local zeros = 0
  while true do
    local n = #data:match("^%z*")
    zeros,data = zeros+n,data:sub(n+1)
    if data ~= "" then break end
    data = read()
    if data == "" then break end
  end
  if zeros%4 ~= 0 then return nil,true end
  return data ~= "" and data or nil
end

function M.encoder(dict,kind)
  local flags = string.char(0,kind)
  local header = magic .. flags .. crc(flags)
  local prop = 0
  while window(prop) < dict do prop = prop+1 end
  local block = "\2\0\33\1" .. string.char(prop) .. "\0\0\0"
  local sum = checksum(kind)
  local size,stored = 0,0
  return function(data,raw,final)
    local prefix = header
    header = ""
    if size == 0 and data ~= "" then prefix = prefix .. block .. crc(block) end
    size,stored = size+#data,stored+#raw
    sum(data)
    if not final then return prefix .. raw end
    if size == 0 then return prefix .. ending({},flags) end
    local check = sum()
    local record = vli(12+stored+#check) .. vli(size)
    return prefix .. raw .. padding(stored) .. check .. ending({record},flags)
  end
end

function M.decoder(attrs,limit,invalid)
  local records,flags = {},nil
  local chunk,sum,header_size,stored,size,expected_stored,expected_size,tail
  local function parse_block(header)
    local n,b = #header,header:byte(2)
    if n < 8 or crc(header:sub(1,-5)) ~= header:sub(-4) then invalid() end
    if b&63 ~= 0 then invalid("Invalid or unsupported options") end
    local at = 3
    local function number()
      local value = 0
      for shift=0,56,7 do
        if at > n-4 then invalid() end
        local c = header:byte(at)
        at = at+1
        if shift>0 and c==0 then invalid() end
        value = value | ((c&127)<<shift)
        if c<128 then return value end
      end
      invalid()
    end
    expected_stored = b&64 ~= 0 and number() or nil
    expected_size = b&128 ~= 0 and number() or nil
    if number() ~= 33 or number() ~= 1 or at>n-4 then invalid("Invalid or unsupported options") end
    local prop = header:byte(at)
    if prop > 40 or header:sub(at+1,-5):find("[^%z]") then invalid() end
    if limit and window(prop)>limit then invalid("Memory usage limit exceeded") end
    chunk = R.need("python/lzma2").decoder(window(prop),invalid)
    sum = checksum(flags:byte(2))
    header_size,stored,size = n,0,0
  end
  return function(raw,i)
    if not flags then
      if #raw-i+1 < 12 then return end
      if raw:sub(i,i+5) ~= magic then invalid("Input format not supported by decoder") end
      flags = raw:sub(i+6,i+7)
      if crc(flags) ~= raw:sub(i+8,i+11) then invalid() end
      if flags:byte() ~= 0 or not M.supported[flags:byte(2)] then invalid("Invalid or unsupported options") end
      attrs.check = flags:byte(2)
      return "",i+12
    end
    if tail then
      if #raw-i+1 < #tail then return end
      if raw:sub(i,i+#tail-1) ~= tail then invalid() end
      local nextpos = i+#tail
      tail = nil
      return "",nextpos
    end
    if chunk then
      local data,j,done = chunk(raw,i)
      if not data then return end
      stored,size = stored+j-i,size+#data
      sum(data)
      if done then
        if expected_stored and expected_stored ~= stored or expected_size and expected_size ~= size then invalid() end
        local check = sum()
        records[#records+1] = vli(header_size+stored+#check) .. vli(size)
        tail = padding(stored) .. check
        chunk = nil
      end
      return data,j
    end
    local first = raw:byte(i)
    if not first then return end
    if first == 0 then
      local footer = ending(records,flags)
      if #raw-i+1 < #footer then return end
      if raw:sub(i,i+#footer-1) ~= footer then invalid() end
      return "",i+#footer,true
    end
    local n = (first+1)*4
    if #raw-i+1 < n then return end
    parse_block(raw:sub(i,i+n-1))
    return "",i+n
  end
end
return M
