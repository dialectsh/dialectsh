-- SPDX-License-Identifier: MIT
-- Greedy paragraph wrapping. A change of indentation starts a new paragraph.
local unicode=vp.libload((DSH_LIB or ".").."/clitools/unicode.lua",_ENV)()
local function parse(a)
  local width,files=75,{}
  local i,options=2,true
  while a[i] do
    local x=a[i]
    if options and x=="--" then
      options=false
    elseif options and x~="-" and x:sub(1,1)=="-" then
      local n=x:match("^%-w?(%d+)$") or x:match("^%-%-width=(%d+)$")
      if x=="-w" or x=="--width" then
        i=i+1
        n=a[i]
      end
      if not n or not n:match("^%d+$") or tonumber(n)<1 then return nil end
      width=tonumber(n)
    else
      files[#files+1]=x
    end
    i=i+1
  end
  if #files==0 then files[1]="-" end
  return width,files
end

local function wrap(fd,width)
  local indent,columns,line,used
  local function flush()
    if line then
      if not vp.write(1,indent..table.concat(line," ").."\n") then return false end
      line=nil
    end
    return true
  end
  while true do
    local s,more,err=vp.readline(fd)
    if err then return false,err end
    if not more and s=="" then break end
    local prefix=s:match("^[ \t]*")
    local n=0
    for c in prefix:gmatch(".") do n=n+(c=="\t" and 8-n%8 or 1) end
    if n~=columns or #prefix==#s then
      if not flush() then return false end
      indent,columns=prefix,n
    end
    if #prefix==#s then
      if not vp.write(1,"\n") then return false end
      columns=nil
    end
    for word in s:gmatch("[^ \t]+") do
      local size=unicode.width(word)
      if line and used+1+size>=width and not flush() then return false end
      if not line then
        line={}
        used=n-1
      end
      line[#line+1]=word
      used=used+1+size
    end
    if not more then break end
  end
  return flush()
end

local function run(S,a)
  local width,files=parse(a)
  local status=0
  for _,path in ipairs(files) do
    local fd,e=0
    if path~="-" then fd,e=vp.open(path,"r") end
    if fd then
      local ok,err=wrap(fd,width)
      if path~="-" then vp.close(fd) end
      if not ok and not err then return 1 end
      e=err
    end
    if e then
      vp.write(2,"fmt: "..path..": "..e.."\n")
      status=1
    end
  end
  return status
end
return {accepts=function(a) return parse(a)~=nil end,run=run}
