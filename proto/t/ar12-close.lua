-- SPDX-License-Identifier: MIT
local real=vp
local writes={}
local fake={}
for k,v in pairs(real) do fake[k]=v end
fake.save=function() return 99 end
fake.close=function(fd)
  if fd==1 then return nil,"No space left on device" end
  return true
end
fake.dup2=function() return true end
fake.write=function(fd,s) writes[fd]=(writes[fd] or "")..s return true end
local module=real.libload(DSH_LIB.."/cmd/envsubst.lua",setmetatable({vp=fake},{__index=_ENV}))({})
assert(module.run({}, {"envsubst","-v","$A"})==1)
assert(writes[1]=="A\n")
assert(writes[2]:find("No space left on device",1,true))
print("ok envsubst close-only error")
