-- SPDX-License-Identifier: MIT
-- Decode sparse file information for tarfile.
local M={}
function M.old(map,block,pos,count,bad)
  for _=1,count do
    local offset=block:sub(pos,pos+11):match("^[^%z]*")
    local length=block:sub(pos+12,pos+23):match("^[^%z]*")
    if offset=="" and length=="" then break end
    offset,length=tonumber(offset,8),tonumber(length,8)
    if not offset or not length then bad() end
    map[#map+1]=offset
    map[#map+1]=length
    pos=pos+24
  end
end

function M.expand(raw,pax,map,total,remaining,bad)
  local skip=0
  if pax["GNU.sparse.map"] then
    for field in (pax["GNU.sparse.map"]..","):gmatch("(.-),") do
      if not field:match("^%d+$") then bad() end
      map[#map+1]=tonumber(field)
    end
  elseif pax["GNU.sparse.major"]=="1" then
    local pos=1
    local function field()
      local digits,nextpos=raw:match("^(%d+)\n()",pos)
      if not digits then bad() end
      pos=nextpos
      return tonumber(digits)
    end
    local n=field()
    if n>#raw//4 then bad() end
    for i=1,n*2 do map[i]=field() end
    skip=((pos-2)//512+1)*512
  end
  total=total or tonumber(pax["GNU.sparse.size"] or pax["GNU.sparse.realsize"])
  if math.type(total)~="integer" or total<0 or total>remaining or #map%2~=0 then bad() end
  local chunks,at,pos={},0,skip
  for i=1,#map,2 do
    local start,len=map[i],map[i+1]
    if math.type(start)~="integer" or math.type(len)~="integer" then bad() end
    if start<at or len<0 or start>total or len>total-start or len>#raw-pos then bad() end
    chunks[#chunks+1]=string.rep("\0",start-at)
    chunks[#chunks+1]=raw:sub(pos+1,pos+len)
    pos,at=pos+len,start+len
  end
  if pos~=#raw then bad() end
  chunks[#chunks+1]=string.rep("\0",total-at)
  return table.concat(chunks),skip
end
return M
