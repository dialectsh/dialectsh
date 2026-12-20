-- SPDX-License-Identifier: MIT
-- Stream redirected output and page piped input from commands such as zmore.
local function accepts(a)
  if vp.isatty(1) then return #a==1 and not vp.isatty(0) end
  for i=2,#a do
    if a[i]:match("^[-+]") then return false end
  end
  return true
end

local function copy(fd)
  while true do
    local data,err=vp.read(fd,32768)
    if not data then return nil,err end
    if data=="" then return true end
    local ok,e=vp.write(1,data)
    if not ok then return nil,e end
  end
end

local function prompt(fd,tty)
  local mode=tty.readmode(fd,false,false)
  local restore <close> = setmetatable({},{__close=function()
    if mode then tty.setmode(fd,mode) end
    vp.close(fd)
  end})
  vp.write(1,"--More--")
  local key=vp.read(fd,1)
  vp.write(1,"\r        \r")
  return key
end

local function page()
  local tty=require("dtty")
  local _,rows=tty.size(1)
  local lines=math.max(1,rows-1)
  while true do
    local data=vp.read(0,8192)
    if not data then return 1 end
    if data=="" then return 0 end
    local pos=1
    while pos<=#data do
      if lines==0 then
        local fd=vp.open("/dev/tty","r")
        if not fd then
          if not vp.write(1,data:sub(pos)) then return 1 end
          return copy(0) and 0 or 1
        end
        local key=prompt(fd,tty)
        if not key or key=="" or key=="q" or key=="Q" then return 0 end
        lines=key=="\n" and 1 or math.max(1,rows-1)
      end
      local nl=data:find("\n",pos,true)
      if not vp.write(1,data:sub(pos,nl)) then return 1 end
      if not nl then break end
      lines=lines-1
      pos=nl+1
    end
  end
end

local function run(S,a)
  if vp.isatty(1) then return page() end
  if #a==1 then return copy(0) and 0 or 1 end
  local bar="::::::::::::::\n"
  for i=2,#a do
    local path=a[i]
    local fd,e=vp.open(path,"r")
    if not fd then
      vp.write(2,"more: cannot open "..path..": "..tostring(e).."\n")
    else
      local st=vp.stat(path)
      local ok
      if st and st.type=="d" then
        ok=vp.write(1,"\n*** "..path..": directory ***\n\n")
      else
        ok=vp.write(1,bar..path.."\n"..bar) and copy(fd)
      end
      vp.close(fd)
      if not ok then return 1 end
    end
  end
  return 0
end

return {accepts=accepts,run=run}
