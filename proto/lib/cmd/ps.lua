-- SPDX-License-Identifier: MIT
local R=...
local ps=R.need("bash_ps")

-- Keep native selection and formatting for columns outside the strand-aware subset.
local function native(a)
  local args={"ps"}
  local hide,format
  for i=2,#a do
    if a[i]=="--no-headers" or a[i]=="--no-heading" then hide=true
    else args[#args+1]=a[i] end
  end
  local function header(item)
    if hide then item=item:match("^[^=]*").."=" end
    if item=="cmd" then return "cmdline=CMD" end
    if item:match("^cmd=") then return item:gsub("^cmd", "cmdline") end
    return item=="comm" and "comm=COMMAND" or item
  end
  for i=2,#args do
    if args[i]:match("^%-[Ae]?o$") and args[i+1] then
      args[i+1]=args[i+1]:gsub("[^, ]+",header)
      format=true
    end
  end
  if hide and not format then
    args[#args+1]="-o"
    args[#args+1]="pid=,tty=,time=,cmd="
  end
  return args
end
return {wraps=true,run=function(S,a)
  if a[2]=="--version" then vp.write(1,"ps (dialectsh) "..R.VERSION.."\n") return 0 end
  if #R.hooks==0 and ps.parse(a) then return ps.pscmd(S,a) end
  for i=2,#a do
    if a[i]=="--forest" or i==2 and a[i]:match("^%a+$") then R.need("hints_util").refuse("ps",a[i]) end
  end
  local long,full=false,false
  for i=2,#a do
    if a[i]:match("^%-[A-Za-z]+$") and not a[i]:find("o") then
      long=long or a[i]:find("l")~=nil
      full=full or a[i]:find("f")~=nil
    end
  end
  local fd=R.opentmp(S,R.get(S,"TMPDIR") or "/tmp",true)
  local saved=vp.save(1)
  if not fd or not saved then return 1 end
  vp.dup2(fd,1)
  local ok,status=pcall(R.launch,S,"applet",nil,native(a),nil,true)
  vp.dup2(saved,1)
  vp.close(saved)
  vp.seek(fd,0)
  local headers={}
  local chunks={}
  while true do
    local chunk=vp.read(fd,65536)
    if not chunk or chunk=="" then break end
    chunks[#chunks+1]=chunk
  end
  local data=table.concat(chunks)
  vp.close(fd)
  if not ok then error(status,0) end
  local row=0
  data=data:gsub("[^\n]+",function(line)
    row=row+1
    local words={}
    for word in line:gmatch("%S+") do words[#words+1]=word end
    if row==1 then
      for j,word in ipairs(words) do headers[word]=j end
      return line:gsub("%f[%w]BIT%f[%W]","ADDR"):gsub(" +$", "")
    end
    local pid=words[headers.PID or 0]
    local stat=pid and io.open("/proc/"..pid.."/stat","r")
    local fields={}
    if stat then
      local text=stat:read("a") stat:close()
      for word in (text:match("%) (.*)") or ""):gmatch("%S+") do fields[#fields+1]=word end
    end
    local j=0
    return line:gsub("%S+",function(word)
      j=j+1
      if j==headers.PRI then return tostring((tonumber(fields[16]) or 20)+60) end
      if j==headers.BIT then return "-" end
      if j==headers.WCHAN then return word:sub(1,6) end
      if j==headers.STIME then return word:gsub("^(%d%d:%d%d):%d%d$","%1") end
      return word
    end)
  end)
  local start,tail=data:match("^[^\n]-()USER( +)")
  if start and #tail>4 then
    -- (the column as procps sizes it, 8 wide and a blank: the blanks every line has after it are cut down to
    -- that, so the columns after it stay aligned; a longer name leaves the layout alone)
    local cut,long=nil,false
    for line in data:gmatch("[^\n]+") do
      local word,gap=line:match("^(%S*)( *)",start)
      if #word>8 then long=true end
      if gap and line:sub(start+#word+#gap,start+#word+#gap)~="" then
        local at=#word+#gap
        cut=cut and math.min(cut,at) or at
      end
    end
    if cut and cut>9 and not long then
      local k=cut-9
      data=data:gsub("[^\n]+",function(line) return line:sub(1,start+8)..line:sub(start+9+k) end)
    end
  end
  if not vp.write(1,data) then return 1 end
  return status
end}
