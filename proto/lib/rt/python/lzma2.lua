-- SPDX-License-Identifier: MIT
-- Raw LZMA2 blocks. Each compressed chunk starts a new range decoder.
-- Probability models, recent distances and the dictionary can span chunks.
local M = {}

local function range_decoder(raw,probs,invalid)
  if #raw < 5 or raw:byte(1) ~= 0 then invalid() end
  local code,i = string.unpack(">I4",raw,2)
  local range = 0xffffffff
  local function normalize()
    if range < 0x1000000 then
      if i > #raw then invalid() end
      range,code,i = range << 8,(code << 8) | raw:byte(i),i+1
    end
  end
  local function bit(key)
    normalize()
    if key == nil then
      range = range >> 1
      if code < range then return 0 end
      code = code-range
      return 1
    end
    local prob = probs[key] or 1024
    local split = (range >> 11)*prob
    if code < split then
      range = split
      probs[key] = prob+((2048-prob) >> 5)
      return 0
    end
    code,range = code-split,range-split
    probs[key] = prob-(prob >> 5)
    return 1
  end
  local function tree(base,n,reverse)
    local node,value = 1,0
    for shift=0,n-1 do
      local digit = bit(base+node)
      node = node*2+digit
      if reverse then value = value | (digit << shift) end
    end
    return reverse and value or node-(1 << n)
  end
  local function finish()
    normalize()
    if i ~= #raw+1 or code ~= 0 then invalid() end
  end
  return bit,tree,finish
end

local function unpack_chunk(d,raw,count,invalid)
  local bit,tree,finish = range_decoder(raw,d.probs,invalid)
  local state,r0,r1,r2,r3 = d.state,table.unpack(d.reps)
  local function length(base,pos)
    if bit(base) == 0 then return 2+tree(base+2+8*pos,3) end
    if bit(base+1) == 0 then return 10+tree(base+130+8*pos,3) end
    return 18+tree(base+258,8)
  end
  local function distance(len)
    local slot = tree(1500+64*math.min(len-2,3),6)
    if slot < 4 then return slot+1 end
    local n = (slot >> 1)-1
    local value = 2+(slot & 1)
    if slot < 14 then return (value << n)+tree(1800+32*slot,n,true)+1 end
    for _=1,n-4 do value = value*2+bit() end
    return (value << 4)+tree(2250,4,true)+1
  end
  local function literal()
    local prev = d.pos > 0 and d.back(1) or 0
    local ctx = ((d.pos & d.lpmask) << d.lc) | (prev >> (8-d.lc))
    local base,node = 2304+ctx*768,1
    if state >= 7 then
      local match = d.back(r0)
      for shift=7,0,-1 do
        local expected = (match >> shift) & 1
        local digit = bit(base+(expected+1)*256+node)
        node = node*2+digit
        if digit ~= expected then break end
      end
    end
    while node < 256 do node = node*2+bit(base+node) end
    d.put(node-256)
    if state < 4 then state = 0
    elseif state < 10 then state = state-3
    else state = state-6 end
  end
  local stop = d.pos+count
  while d.pos < stop do
    local pos = d.pos & d.pbmask
    local index = state*16+pos
    if bit(index) == 0 then
      literal()
    else
      local len
      if bit(192+state) == 0 then
        len = length(432,pos)
        r0,r1,r2,r3 = distance(len),r0,r1,r2
        state = state < 7 and 7 or 10
      else
        if bit(204+state) == 0 then
          if bit(240+index) == 0 then len = 1 end
        elseif bit(216+state) == 0 then
          r0,r1 = r1,r0
        elseif bit(228+state) == 0 then
          r0,r1,r2 = r2,r0,r1
        else
          r0,r1,r2,r3 = r3,r0,r1,r2
        end
        if len then state = state < 7 and 9 or 11
        else
          len = length(960,pos)
          state = state < 7 and 8 or 11
        end
      end
      if d.pos+len > stop then invalid() end
      for _=1,len do d.put(d.back(r0)) end
    end
  end
  finish()
  d.state,d.reps = state,{r0,r1,r2,r3}
end

-- Store completed dictionary pages as strings. The current page is also
-- the scratch space for overlapping copies within a single match.
function M.decoder(window,invalid)
  local d = {need_dict=true,need_state=true}
  local pages,page,parts = {},{},{}
  local page_count = (window+4095)//4096+1
  function d.put(byte)
    page[#page+1] = string.char(byte)
    d.pos = d.pos+1
    if #page == 4096 then
      local text = table.concat(page)
      pages[(d.pos//4096-1)%page_count] = text
      parts[#parts+1] = text
      page = {}
    end
  end
  function d.back(dist)
    if dist > d.pos or dist > window then invalid() end
    local at = d.pos-dist
    local index = at%4096+1
    if at//4096 == d.pos//4096 then return page[index]:byte() end
    return pages[(at//4096)%page_count]:byte(index)
  end
  return function(raw,i)
    local control = raw:byte(i)
    if not control then return end
    if control == 0 then return "",i+1,true end
    local compressed = control >= 128
    local props = control >= 192
    local reset = control == 1 or control >= 224
    if not compressed and control > 2 or d.need_dict and not reset then invalid() end
    if compressed and not props and not d.lc then invalid() end
    if compressed and control < 160 and d.need_state then invalid() end
    local header = props and 6 or compressed and 5 or 3
    if #raw < i+header-1 then return end
    local count = string.unpack(">I2",raw,i+1)+1
    local size = count
    if compressed then
      count = count+((control & 31) << 16)
      size = string.unpack(">I2",raw,i+3)+1
    end
    local nextpos = i+header+size
    if #raw < nextpos-1 then return end
    if reset then
      pages,page,d.pos,d.need_dict,d.lc = {},{},0,false,nil
    end
    if props then
      local p = raw:byte(i+5)
      local lc,lp,pb = p%9,(p//9)%5,p//45
      if lc+lp > 4 or pb > 4 then invalid() end
      d.lc,d.lpmask,d.pbmask = lc,(1 << lp)-1,(1 << pb)-1
    end
    local data = raw:sub(i+header,nextpos-1)
    local skip = #page
    parts = {}
    if compressed then
      if control >= 160 then d.state,d.reps,d.probs = 0,{1,1,1,1},{} end
      d.need_state = false
      unpack_chunk(d,data,count,invalid)
    else
      d.need_state = true
      for j=1,#data do d.put(data:byte(j)) end
    end
    parts[#parts+1] = table.concat(page)
    return table.concat(parts):sub(skip+1),nextpos,false
  end
end
return M
