-- SPDX-License-Identifier: MIT
-- Python imports email.header for decoding encoded words in header values.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  G.decode_header=P.native(function(a)
    local s,out,pos=a[1],{},1
    local function add(raw,charset)
      local prev=out[#out]
      if prev and P.get(prev,1)==charset then
        raw=P.get(prev,0).raw..raw
        table.remove(out)
      end
      out[#out+1]=P.tuple({P.bytes(raw),charset})
    end
    while true do
      local i,j,cs,enc,data=s:find("=%?([^?]+)%?([BbQq])%?(.-)%?=",pos)
      if not i then break end
      local before=s:sub(pos,i-1)
      if before:find("%S") then add(before,P.none) end
      if enc:lower()=="b" then
        data=H.method(P.import_module("base64",0),"b64decode",data..("="):rep((-#data)%4)).raw
      else
        data=data:gsub("_"," "):gsub("=(%x%x)",function(h) return string.char(tonumber(h,16)) end)
      end
      add(data,cs:lower())
      pos=j+1
    end
    if pos==1 then return P.list({P.tuple({s,P.none})}) end
    if pos<=#s then add(s:sub(pos),P.none) end
    return P.list(out)
  end)
end
return M
