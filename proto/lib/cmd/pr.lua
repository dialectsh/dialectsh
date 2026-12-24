-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
local unicode=vp.libload(DSH_LIB.."/clitools/unicode.lua",_ENV)()
local dfs=require "dfs"
local function fail(s) H.fail("pr: "..s) end
local function options(a)
  local o={files={},cols=1,length=66,width=72}
  local i,stop=2,false
  while i<=#a do
    local x=a[i]
    if stop or not x:match("^%-.") then o.files[#o.files+1]=x
    elseif x=="--" then stop=true
    else
      x=x:gsub("^%-%-columns=","-"):gsub("^%-%-omit%-header$","-t"):gsub("^%-%-merge$","-m")
      x=x:gsub("^%-%-across$","-a"):gsub("^%-%-number%-lines=?","-n"):gsub("^%-%-separator=?","-s")
      x=x:gsub("^%-%-double%-space$","-d"):gsub("^%-%-form%-feed$","-F"):gsub("^%-%-date%-format=?","-D")
      local j=2
      while j<=#x do
        local k,v=x:sub(j,j),x:sub(j+1)
        if k:match("%d") then
          local n=x:match("^%d+",j)
          o.cols=tonumber(n)
          j=j+#n-1
        elseif k:match("[tamTd]") then o[k]=true
        elseif k=="F" or k=="f" then o.F=true
        elseif k=="n" then
          local sep,num=v:match("^(%D?)(%d*)$")
          if not sep then fail("invalid numbering") end
          o.n=tonumber(num) or 5
          o.ns=sep~="" and sep or "\t"
          break
        elseif k=="s" or k=="S" then
          o.sep=k=="s" and v=="" and "\t" or v
          o.compact=k=="s"
          break
        elseif k:match("[hlwWoND]") then
          if v=="" then i=i+1 v=a[i] end
          if not v then fail("missing argument") end
          if k=="h" then o.title=v
          elseif k=="D" then o.datefmt=v
          else
            local n=math.tointeger(tonumber(v) or -1)
            if not n or n<=0 then fail("invalid number") end
            if k=="N" then o.start=n
            elseif k=="l" then o.length=n
            elseif k=="o" then o.margin=n
            else o.width=n o.truncate=k=="W" o.explicit=true end
          end
          break
        else
          R.need("hints_util").refuse("pr",x)
          fail("invalid option "..x)
        end
        j=j+1
      end
    end
    i=i+1
  end
  if #o.files==0 then o.files[1]="-" end
  if o.m and (o.a or o.cols~=1) then fail("invalid combination of options") end
  if o.m then o.cols=#o.files end
  if o.cols<1 or o.cols>math.maxinteger//o.length then fail("page width too narrow") end
  o.header=not (o.t or o.T) and o.length>10
  o.height=o.length-(o.header and 10 or 0)
  -- (-d: every line is followed by an empty one, so a page holds half as many)
  if o.d then o.height=math.max(1,o.height//2) end
  return o
end

local function lines(path,omit)
  local s=H.input(path)
  if omit then
    s=s:gsub("\f\n", "\f"):gsub("([^\n\f])\f+", "%1\n"):gsub("\f+", "")
  end
  local rows={}
  if s=="" then return rows end
  if s:sub(-1)~="\n" then s=s.."\n" end
  for line in s:gmatch("([^\n]*)\n") do rows[#rows+1]=line end
  return rows
end

local function tabs(s,pos)
  return (s:gsub("([^ ]*)( +)",function(word,space)
    pos=pos+unicode.width(word)
    local target=pos+#space
    local n=target//8-pos//8
    pos=target
    if n==0 or #space==1 then return word..space end
    return word..("\t"):rep(n)..(" "):rep(target%8)
  end))
end

-- the date of a page header: the file's time (path), or now; the number of seconds when its year does not fit the C
-- library's, as GNU pr
local function header_date(format,path)
  local st=path and dfs.stat(path)
  local seconds=st and st.mtime_s or os.time()
  local known,date=pcall(os.date,format,seconds)
  return known and date or ("%d.%09d"):format(seconds,st and st.mtime_n or 0)
end

local function render(o,inputs,path)
  local multi=o.cols>1
  local sep=o.sep or " "
  local flexible=o.compact and not o.explicit
  local col=(o.width+1)//o.cols
  if col<2 and not flexible and multi then fail("page width too narrow") end
  local total=#inputs[1]
  if o.m then for _,rows in ipairs(inputs) do total=math.max(total,#rows) end end
  local height=o.height
  local page,first=1,1
  local stat=o.header and path and path~="-" and vp.stat(path)
  local date=o.header and header_date(o.datefmt or "%Y-%m-%d %H:%M",stat and path)
  local title=o.title or (stat and path or "")
  local function number(n)
    local digits=tostring(n+(o.start or 1)-1):sub(-o.n)
    local ns=o.ns
    if multi and ns=="\t" then ns=(" "):rep(8-o.n%8) end
    return (" "):rep(o.n-#digits)..digits..ns
  end
  while first<=total do
    if o.header then
      local last="Page "..page
      local gap=math.max(0,o.width-#date-#last-#title)
      vp.write(1,"\n\n"..date..(" "):rep(gap//2)..title..(" "):rep(gap-gap//2)..last.."\n\n\n")
    end
    local count=math.min(total-first+1,height*(o.m and 1 or o.cols))
    local high=o.m and count or (count+o.cols-1)//o.cols
    local base,extra=count//o.cols,count%o.cols
    for r=0,high-1 do
      local parts={}
      for c=0,o.cols-1 do
        local index=first+r
        if not o.m then
          if o.a then index=first+r*o.cols+c
          else
            if r>=base+(c<extra and 1 or 0) then break end
            index=index+c*base+math.min(c,extra)
          end
          if index>=first+count then break end
        end
        local s=inputs[o.m and c+1 or 1][index] or ""
        if multi or o.truncate then
          local pos,expanded=0,{}
          for _,code in utf8.codes(s) do
            local n=code==9 and 8-pos%8 or math.max(0,unicode.wcwidth(code))
            pos=pos+n
            expanded[#expanded+1]=code==9 and (" "):rep(n) or utf8.char(code)
          end
          s=table.concat(expanded)
        end
        if multi and o.n and (not o.m or c==0) then s=number(index)..s end
        if not flexible and (multi or o.truncate) then
          local limit=multi and col-1 or math.max(1,o.width-(o.n and (o.ns=="\t" and 8 or o.n+#o.ns) or 0))
          if unicode.width(s)>limit then
            local used=0
            for pos,code in utf8.codes(s) do
              used=used+math.max(0,unicode.wcwidth(code))
              if used>limit then s=s:sub(1,pos-1):gsub(" +$","") break end
            end
          end
          if multi and c+1<o.cols then s=s..(" "):rep(math.max(0,limit-unicode.width(s))) end
        end
        if not multi and o.n then s=number(index)..s end
        parts[#parts+1]=s
      end
      if #parts<o.cols and not flexible then parts[#parts]=parts[#parts]:gsub(" +$","") end
      local pos=o.margin or 0
      if multi then
        for j,part in ipairs(parts) do
          if j<#parts then part=part..sep end
          parts[j]=tabs(part,pos)
          pos=pos+unicode.width(part)
        end
      end
      local line=(" "):rep(o.margin or 0)..table.concat(parts,multi and "" or sep)
      if not vp.write(1,line..(o.d and "\n\n" or "\n")) then return 1 end
    end
    -- (-F: a form feed ends the page instead of the blank lines that fill it)
    if o.F and o.header then vp.write(1,"\f")
    elseif o.header then vp.write(1,("\n"):rep((o.d and 2 or 1)*(height-high)+5)) end
    page=page+1
    first=first+count
  end
  return 0
end
return {run=function(S,a)
  if a[2]=="--version" then vp.write(1,"pr (dialectsh) "..R.VERSION.."\n") return 0 end
  local o=options(a)
  local inputs={}
  for i,path in ipairs(o.files) do
    if o.m then inputs[i]=lines(path,o.T or o.length==1)
    elseif render(o,{lines(path,o.T or o.length==1)},path)~=0 then return 1 end
  end
  if o.m then return render(o,inputs) end
  return 0
end}
