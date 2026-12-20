-- SPDX-License-Identifier: MIT
-- Toybox uses SHA3-224 by default.
local R=...
local function accepts(a)
  for i=2,#a do
    if a[i]=="--" then break end
    if a[i]:match("^%-.") then return false end
  end
  return true
end

local function hex(c)
  return string.format("%02x",c:byte())
end

local function run(S,a)
  local digest=R.need("keccak")
  local first=a[2]=="--" and 3 or 2
  local status=0
  for i=first,math.max(first,#a) do
    local path=a[i] or "-"
    local fd,e
    if path=="-" then fd=0 else fd,e=vp.open(path,"r") end
    local sum
    if fd then
      sum,e=digest(function() return vp.read(fd,32768) end,144,28)
      if fd~=0 then vp.close(fd) end
    end
    if sum then
      if not vp.write(1,sum:gsub(".",hex).."  "..path.."\n") then return 1 end
    else
      vp.write(2,"sha3sum: "..path..": "..tostring(e).."\n")
      status=1
    end
  end
  return status
end
return {accepts=accepts,run=run}
