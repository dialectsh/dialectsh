-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
-- Linux utmp records with 32-bit timeval fields.
local function field(s,pos,len)
  return s:sub(pos,pos+len-1):match("^[^%z]*")
end
return {run=function(S,a)
  if a[2]=="--version" then vp.write(1,"who (dialectsh) "..R.VERSION.."\n") return 0 end
  local mine=#a==3 and a[2]=="am" and (a[3]=="i" or a[3]=="I")
  local tty=mine and require("dfs").readlink("/proc/self/fd/0")
  if mine and not tty then return 0 end
  if tty then tty=tty:gsub("^/dev/","") end
  local quick,boot,path,heading
  for i=2,mine and 1 or #a do
    local x=a[i]
    if x=="-H" or x=="--heading" then heading=true
    elseif x=="-q" or x=="--count" then quick=true
    elseif x=="-b" or x=="--boot" then boot=true
    elseif path or x:match("^%-") then
      R.need("hints_util").refuse("who",x)
      H.fail("who: invalid argument "..x)
    else path=x end
  end
  local bytes=path and H.read(path) or H.read("/run/utmp") or ""
  if heading and not quick then vp.write(1,"NAME     LINE         TIME         COMMENT\n") end
  local users={}
  for i=1,#bytes-383,384 do
    local kind=string.unpack("i2",bytes,i)
    local name=field(bytes,i+44,32)
    local function stamp()
      local loc=H.locale(S)
      local fmt=(loc=="C" or loc=="POSIX" or loc:match("^C%.")) and "%b %e %H:%M" or "%Y-%m-%d %H:%M"
      return os.date(fmt,(string.unpack("i4",bytes,i+340)))
    end
    if boot and kind==2 then vp.write(1,"         system boot  "..stamp().."\n")
    elseif not boot and kind==7 and name~="" and (not mine or field(bytes,i+8,32)==tty) then
      users[#users+1]=name
      if not quick then
        local host=field(bytes,i+76,256)
        vp.write(1,("%-8s %-12s %s%s\n"):format(name,field(bytes,i+8,32),stamp(),host~="" and " ("..host..")" or ""))
      end
    end
  end
  if quick then vp.write(1,table.concat(users," ").."\n# users="..#users.."\n") end
  return 0
end}
