-- SPDX-License-Identifier: MIT
-- GNU's C.UTF-8 collation has no non-ASCII range endpoints.
local M={}
local function invalid(pattern)
  local i=1
  while i<=#pattern do
    local c=pattern:sub(i,i)
    if c=="\\" then i=i+2
    elseif c=="[" then
      local tokens={}
      i=i+1
      if pattern:sub(i,i)=="^" then i=i+1 end
      if pattern:sub(i,i)=="]" then tokens[1]="]" i=i+1 end
      while i<=#pattern and pattern:sub(i,i)~="]" do
        c=pattern:sub(i,i)
        if c=="\\" then
          tokens[#tokens+1]="\\"..pattern:sub(i+1,i+1)
          i=i+2
        else
          local char=pattern:match("^[%z\1-\127\194-\244][\128-\191]*",i) or c
          tokens[#tokens+1]=char
          i=i+#char
        end
      end
      if i<=#pattern then
        for k=2,#tokens-1 do
          if tokens[k]=="-" and (tokens[k-1]:byte()>127 or tokens[k+1]:byte()>127) then return true end
        end
      end
      i=i+1
    else i=i+1 end
  end
  return false
end
function M.check(a,S,R)
  local function env(k) local v=R.get(S,k) return v and v~="" and v or nil end
  local loc=env("LC_ALL") or env("LC_COLLATE") or env("LANG") or "C"
  if not loc:lower():match("^c%.utf%-?8$") then return end
  local pats,files={},{}
  local positional,explicit=false,false
  local i=2
  while a[i] do
    local x=a[i]
    local value=x:match("^%-%-regexp=(.*)$")
    if value then pats[#pats+1]=value explicit=true
    elseif x=="--" then
      if not explicit and not positional and a[i+1] then pats[#pats+1]=a[i+1] end
      break
    elseif x=="-F" or x=="--fixed-strings" then return
    elseif x:sub(1,2)=="--" then
      if x=="--regexp" or x=="--file" then
        i=i+1 explicit=true
        if a[i] then
          local target=x=="--file" and files or pats
          target[#target+1]=a[i]
        end
      elseif not x:find("=",1,true) and ({["--label"]=true,["--include"]=true,["--exclude"]=true,
        ["--exclude-dir"]=true,["--max-count"]=true,["--after-context"]=true,["--before-context"]=true,
        ["--context"]=true})[x] then i=i+1 end
    elseif x:sub(1,1)=="-" and #x>1 then
      local k=2
      while k<=#x do
        local c=x:sub(k,k)
        if c=="F" then return end
        if c:match("[efmABC]") then
          value=x:sub(k+1)
          if value=="" then i=i+1 value=a[i] end
          if value and (c=="e" or c=="f") then
            explicit=true
            local target=c=="f" and files or pats
            target[#target+1]=value
          end
          break
        end
        k=k+1
      end
    elseif not positional then
      if not explicit then pats[#pats+1]=x end
      positional=true
    end
    i=i+1
  end
  for _,path in ipairs(files) do
    -- Reading stdin here would consume the applet's pattern input.
    if path~="-" then
      local fd=vp.open(path,"r")
      if fd then
        local chunks={}
        while true do
          local d=vp.read(fd,65536)
          if not d or d=="" then break end
          chunks[#chunks+1]=d
        end
        vp.close(fd)
        pats[#pats+1]=table.concat(chunks)
      end
    end
  end
  for _,pattern in ipairs(pats) do
    if invalid(pattern) then return "Invalid collation character" end
  end
end
return M
