-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
-- Reuse the same BLAKE2b implementation as hashlib. Only digest_size is supplied.
local function digest(data,bits)
  local function identity(v) return v end
  local adapter={index=identity,truth=identity}
  local _,hash=R.need("python/blake2")(adapter,true,{[2]=bits//8})
  return (hash(data):gsub(".",function(c) return ("%02x"):format(c:byte()) end))
end
return {run=function(S,a)
  if a[2]=="--version" then vp.write(1,"b2sum (dialectsh) "..R.VERSION.."\n") return 0 end
  local files,bits,i={},512,2
  local binary,zero,check,stop,quiet,tag,strict,statusOnly,warn
  while i<=#a do
    local x=a[i]
    if stop or not x:match("^%-.") then files[#files+1]=x
    elseif x=="--" then stop=true
    elseif x=="-b" or x=="--binary" then binary=true
    elseif x=="-t" or x=="--text" then binary=false
    elseif x=="-z" or x=="--zero" then zero=true
    elseif x=="-c" or x=="--check" then check=true
    elseif x=="--tag" then tag=true
    elseif x=="--quiet" then quiet=true
    elseif x=="--strict" then strict=true
    elseif x=="--status" then statusOnly=true
    elseif x=="-w" or x=="--warn" then warn=true
    else
      if x=="-l" or x=="--length" then i=i+1 x=a[i]
      else x=x:match("^%-l(%d+)$") or x:match("^%-%-length=(%d+)$") end
      bits=tonumber(x)
      if not bits or bits<0 or bits>512 or bits%8~=0 then H.fail("b2sum: invalid length") end
      if bits==0 then bits=512 end
    end
    i=i+1
  end
  if #files==0 then files[1]="-" end
  local status=0
  for _,file in ipairs(files) do
    local s,e=H.read(file)
    if not s then
      vp.write(2,"b2sum: "..file..": "..tostring(e).."\n")
      status=1
    elseif check then
      local count,malformed,mismatch,unread,lineno=0,0,0,0,0
      local single
      for line in s:gmatch("[^\n]+") do
        lineno=lineno+1
        local escaped=line:sub(1,1)=="\\"
        if escaped then line=line:sub(2) end
        if single==nil and line:match("^%x+ ") then single=not line:match("^%x+ [ *]") end
        local sum,path
        if single then sum,path=line:match("^(%x+) (.+)$")
        else sum,path=line:match("^(%x+) [ *](.+)$") end
        local label,name,hex=line:match("^BLAKE2b(%-?%d*) %((.*)%) = (%x+)$")
        if hex then
          sum,path=hex,name
          if #hex*4~=(tonumber(label:match("%d+")) or 512) then sum=nil end
        end
        if escaped and path then
          local invalid=false
          path=path:gsub("\\(.)",function(c)
            if c=="\\" then return "\\" elseif c=="n" then return "\n" elseif c=="r" then return "\r" end
            invalid=true
            return c
          end)
          if invalid then sum=nil end
        end
        if sum and #sum<=128 and #sum%2==0 then
          count=count+1
          local data,e=H.read(path)
          local ok=data and digest(data,#sum*4)==sum:lower()
          if not ok then status=1 end
          if not data then
            unread=unread+1
            vp.write(2,"b2sum: "..path..": "..tostring(e).."\n")
          elseif not ok then mismatch=mismatch+1 end
          -- (a name with a backslash or a line end is reported escaped, after a backslash, as coreutils)
          local shown=path
          if path:find("[\\\n\r]") then shown="\\"..path:gsub("\\","\\\\"):gsub("\n","\\n"):gsub("\r","\\r") end
          if not statusOnly and not (quiet and ok) then vp.write(1,shown..(ok and ": OK\n" or data and ": FAILED\n" or ": FAILED open or read\n")) end
        else
          malformed=malformed+1
          if warn and not statusOnly then
            vp.write(2,"b2sum: "..file..": "..lineno..": improperly formatted BLAKE2b checksum line\n")
          end
        end
      end
      if malformed>0 and strict then status=1 end
      if not statusOnly then
        local function warning(n,one,many)
          if n>0 then vp.write(2,"b2sum: WARNING: "..n.." "..(n==1 and one or many).."\n") end
        end
        warning(malformed,"line is improperly formatted","lines are improperly formatted")
        warning(unread,"listed file could not be read","listed files could not be read")
        warning(mismatch,"computed checksum did NOT match","computed checksums did NOT match")
      end
      if count==0 then H.fail("b2sum: "..file..": no properly formatted checksum lines found") end
    else
      local escaped=not zero and file:find("[\\\n\r]")
      if escaped then file=file:gsub("\\","\\\\"):gsub("\n","\\n"):gsub("\r","\\r") end
      local line=(escaped and "\\" or "")..digest(s,bits)..(binary and " *" or "  ")..file
      if tag then
        line=(escaped and "\\" or "").."BLAKE2b"..(bits==512 and "" or "-"..bits).." ("..file..") = "..digest(s,bits)
      end
      if not vp.write(1,line..(zero and "\0" or "\n")) then return 1 end
    end
  end
  return status
end}
