-- SPDX-License-Identifier: MIT
local R=...
local iohelp=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
local encodings=[[ANSI_X3.4-1968//
ANSI_X3.4-1986//
ASCII//
CP367//
CP819//
CSASCII//
CSISOLATIN1//
CSUCS4//
IBM367//
IBM819//
ISO-IR-6//
ISO-IR-100//
ISO646-US//
ISO_646.IRV:1991//
ISO_8859-1//
ISO_8859-1:1987//
L1//
UCS-2BE//
UCS-2LE//
UCS-4//
UCS-4BE//
UCS-4LE//
US//
WCHAR_T//
ASCII//
BIG5//
CP1252//
EUC-JP//
EUC-KR//
GB18030//
GBK//
ISO-2022-JP//
ISO-8859-1//
ISO-8859-15//
LATIN1//
SHIFT_JIS//
UCS-2//
US-ASCII//
UTF-8//
UTF-16//
UTF-16BE//
UTF-16LE//
UTF-32//
UTF-32BE//
UTF-32LE//
UTF8//
]]
local function listing()
  local names={}
  for name in encodings:gmatch("([^\n]+)") do names[name]=true end
  local function modules(path)
    local data=iohelp.read(path)
    for line in (data or ""):gmatch("[^\n]+") do
      local alias=line:match("^alias%s+(%S+)")
      if alias then names[alias]=true end
      local from,to=line:match("^module%s+(%S+)%s+(%S+)")
      if from then names[from]=true names[to]=true end
    end
  end
  for _,dir in ipairs{"/usr/lib/gconv","/usr/lib64/gconv","/usr/lib/x86_64-linux-gnu/gconv",
      "/usr/lib/aarch64-linux-gnu/gconv"} do
    modules(dir.."/gconv-modules")
    for _,file in ipairs(vp.readdir(dir.."/gconv-modules.d") or {}) do
      if file:match("%.conf$") then modules(dir.."/gconv-modules.d/"..file) end
    end
  end
  names["INTERNAL"]=nil
  names["INTERNAL//"]=nil
  local sorted={}
  for name in pairs(names) do sorted[#sorted+1]=name end
  table.sort(sorted)
  return table.concat(sorted,"\n").."\n"
end
-- S without the bytes that are not UTF-8, for -c -> the rest, were there any, does S end within a character
local function valid(s)
  local kept,at={},1
  while true do
    local n,bad=utf8.len(s,at)
    if n then break end
    kept[#kept+1]=s:sub(at,bad-1)
    at=bad+1
    local rest=#s-bad<3 and s:sub(bad) or ""
    if rest:find("^[\194-\223]$") or rest:find("^[\224-\239][\128-\191]?$")
        or rest:find("^[\240-\244][\128-\191]?[\128-\191]?$") then
      return table.concat(kept),true,true
    end
  end
  kept[#kept+1]=s:sub(at)
  return table.concat(kept),#kept>1,false
end
local function run(S,a)
  if a[2]=="--version" then vp.write(1,"iconv (dialectsh) "..R.VERSION.."\n") return 0 end
  local av,files={"iconv","--dropped-status"},{}
  local from,to,out,stop,omit
  local i=2
  while i<=#a do
    local x=a[i]
    if stop or x=="-" or x:sub(1,1)~="-" then files[#files+1]=x
    elseif x=="--" then stop=true
    elseif x=="-l" or x=="--list" then return vp.write(1,listing()) and 0 or 1
    else
      x=x:gsub("^%-%-output=?","-o"):gsub("^%-%-from%-code=?","-f"):gsub("^%-%-to%-code=?","-t")
      local k,v=x:match("^%-([oft])(.*)")
      if k then
        if v=="" then i=i+1 v=a[i] end
        if not v then iohelp.fail("iconv: missing option argument") end
        if k=="o" then out=v
        else
          av[#av+1]="-"..k
          av[#av+1]=v
          if k=="f" then from=v else to=v end
        end
      else
        av[#av+1]=x
        omit=omit or x:find("^%-s*c")
      end
    end
    i=i+1
  end
  if out=="-" then out=nil end
  local charset=vp.codeset(iohelp.locale(S)) or "ANSI_X3.4-1968"
  if not from then av[#av+1]="-f" av[#av+1]=charset end
  if not to then av[#av+1]="-t" av[#av+1]=charset end
  if stop then av[#av+1]="--" end
  for _,p in ipairs(files) do av[#av+1]=p end
  local loc=iohelp.locale(S)
  local dest=(to or ""):upper():gsub("[-_]","")
  if (loc=="C" or loc=="POSIX") and (from or ""):upper():match("^UTF%-?8$")
      and (dest=="ASCII//TRANSLIT" or dest=="USASCII//TRANSLIT") then
    if #files==0 then files[1]="-" end
    local chunks,st,cut={},0,false
    for _,p in ipairs(files) do
      local s,dropped=iohelp.input(p),false
      if omit then s,dropped,cut=valid(s)
      elseif not utf8.len(s) then iohelp.fail("iconv: illegal input sequence") end
      if dropped then st=1 end
      chunks[#chunks+1]=s:gsub("[\194-\244][\128-\191]+",function(c)
        return ({["ß"]="ss",["€"]="EUR"})[c] or "?"
      end)
      if cut then break end
    end
    local s=table.concat(chunks)
    if cut then
      if not out then vp.write(1,s) end
      iohelp.fail("iconv: incomplete character or shift sequence at end of buffer")
    end
    if out then
      local ok,e=iohelp.write(out,s)
      if not ok then iohelp.fail("iconv: "..out..": "..tostring(e)) end
      return st
    end
    return vp.write(1,s) and st or 1
  end
  -- (the applet's status when -c dropped characters and nothing else failed)
  local DROPPED=4
  if not out then
    local st=R.launch(S,"applet",nil,av,nil,true)
    return st==DROPPED and 1 or st
  end
  -- Finish reading before opening the destination, which can alias an input.
  local tmp=R.opentmp(S,R.get(S,"TMPDIR") or "/tmp",true)
  local saved=vp.save(1)
  if not tmp or not saved or not vp.dup2(tmp,1) then iohelp.fail("iconv: cannot stage output") end
  local ok,st=pcall(R.launch,S,"applet",nil,av,nil,true)
  vp.dup2(saved,1)
  vp.close(saved)
  if ok and (st==0 or st==DROPPED) then
    if st==DROPPED then st=1 end
    local fd,e=vp.open(out,"w")
    if fd and vp.seek(tmp,0) then
      while true do
        local s
        s,e=vp.read(tmp,65536)
        if not s or s=="" then break end
        local wrote
        wrote,e=vp.write(fd,s)
        if not wrote then break end
      end
    end
    if fd then
      local closed,why=vp.close(fd)
      if not closed then e=e or why end
    end
    if not fd or e then
      vp.write(2,"iconv: "..out..": "..tostring(e).."\n")
      st=1
    end
  end
  vp.close(tmp)
  if not ok then error(st,0) end
  return st
end
return {run=run}
