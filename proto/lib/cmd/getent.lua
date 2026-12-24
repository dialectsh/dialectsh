-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
local function run(S,a)
  if a[2]=="--version" then vp.write(1,"getent (dialectsh) "..R.VERSION.."\n") return 0 end
  local db=a[2]
  if db=="ahosts" or db=="ahostsv4" or db=="ahostsv6" then
    local status=0
    for i=3,#a do
      local addr=a[i]
      local name=addr
      if addr=="localhost" then
        local found,seen={},{}
        for line in (H.read("/etc/hosts") or ""):gmatch("[^\n]+") do
          local ip,aliases=line:gsub("#.*", ""):match("^(%S+)%s+(.*)")
          for alias in (aliases or ""):gmatch("%S+") do
            if alias==name and not seen[ip]
                and (db=="ahosts" or (db=="ahostsv6")==not not ip:find(":",1,true)) then found[#found+1]=ip seen[ip]=true end
          end
        end
        table.sort(found,function(x,y) return x:find(":",1,true) and not y:find(":",1,true) end)
        for _,ip in ipairs(found) do
          for j,kind in ipairs{"STREAM","DGRAM","RAW"} do
            vp.write(1,("%-15s %-6s %s\n"):format(ip,kind,j==1 and name or ""))
          end
        end
        if #found==0 then status=2 end
        goto next_address
      end
      local valid=addr:match("^%d+%.%d+%.%d+%.%d+$")
      if db=="ahostsv6" and not addr:find(":",1,true) then valid=false end
      if db=="ahostsv4" and addr:find(":",1,true) then valid=false end
      if valid then
        for octet in addr:gmatch("%d+") do if tonumber(octet)>255 then valid=false end end
      end
      if addr:find(":",1,true) then
        local groups=0
        valid=addr:match("^[%x:]+$")~=nil
        for group in addr:gmatch("[^:]+") do
          groups=groups+1
          if #group>4 then valid=false end
        end
        local compressed=addr:find("::",1,true)
        if groups>8 or not compressed and groups~=8 or compressed and groups>=8
            or compressed and addr:find("::",compressed+2,true) or addr:find(":::",1,true) then valid=false end
      end
      if db=="ahostsv6" and not addr:find(":",1,true) then valid=false end
      if db=="ahostsv4" and addr:find(":",1,true) then valid=false end
      if valid then
        for j,kind in ipairs{"STREAM","DGRAM","RAW"} do
          vp.write(1,("%-15s %-6s %s\n"):format(addr,kind,j==1 and name or ""))
        end
      else status=2 end
      ::next_address::
    end
    return a[3] and status or 3
  end
  if db~="passwd" and db~="group" and db~="hosts" and db~="services" then
    -- (glibc's getent prints its hint on standard output)
    vp.write(1,"Try `getent --help' or `getent --usage' for more information.\n")
    if db:match("^%-") then R.need("hints_util").refuse("getent",db) end
    H.fail("Unknown database: "..db,1)
  end
  local records={}
  local data=H.read("/etc/"..db) or H.input("/usr/etc/"..db)
  for line in data:gmatch("[^\n]+") do
    if db=="services" then
      local name,port,proto,aliases=line:match("^(%S+)%s+(%d+)/(%S+)%s*(.*)")
      if name and name:sub(1,1)~="#" then
        local keys={[name]=true,[port]=true,[port.."/"..proto]=true,[name.."/"..proto]=true}
        local names={}
        for alias in aliases:gsub("#.*",""):gmatch("%S+") do
          names[#names+1]=alias
          keys[alias]=true
          keys[alias.."/"..proto]=true
        end
        local text=("%-21s %s/%s"):format(name,port,proto)
        if #names>0 then text=text.."          "..table.concat(names," ") end
        records[#records+1]={text=text,keys=keys}
      end
    elseif db=="hosts" then
      local fields={}
      for s in line:gsub("#.*",""):gmatch("%S+") do fields[#fields+1]=s end
      if #fields>=2 then
        local ip=fields[1]
        local keys={[ip]=true}
        for i=2,#fields do keys[fields[i]:lower()]=true end
        local text=("%-15s %s"):format(ip,table.concat(fields," ",2))
        records[#records+1]={text=text,keys=keys,v6=ip:find(":")~=nil,fields=fields}
      end
    else
      local name,id=line:match("^([^:#]+):[^:]*:(%d+):")
      if id then records[#records+1]={text=line,keys={[name]=true,[id]=true}} end
    end
  end
  local status=0
  if not a[3] then
    for _,r in ipairs(records) do
      if not r.v6 then vp.write(1,r.text.."\n") end
    end
  end
  for i=3,#a do
    local k=a[i]
    if db=="hosts" then k=k:lower()
    elseif k:match("^%d+$") then k=k:gsub("^0+(%d)","%1") end
    local matches={}
    local address=k:find(":") or k:match("^%d+%.%d+%.%d+%.%d+$")
    for _,r in ipairs(records) do
      if r.keys[k] then
        if db~="hosts" or address then matches={r} break end
        if r.v6 and matches[1] and not matches[1].v6 then matches={} end
        if not matches[1] or r.v6==matches[1].v6 then matches[#matches+1]=r end
      end
    end
    if #matches==0 then status=2
    elseif #matches==1 then vp.write(1,matches[1].text.."\n")
    else
      local names={table.concat(matches[1].fields," ",2)}
      for j=2,#matches do
        local f=matches[j].fields
        for n=3,#f do names[#names+1]=f[n] end
        if f[2]~=matches[1].fields[2] then names[#names+1]=f[2] end
      end
      for _,r in ipairs(matches) do vp.write(1,("%-15s %s\n"):format(r.fields[1],table.concat(names," "))) end
    end
  end
  return status
end
return {run=run}
