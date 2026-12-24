-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
local width=vp.libload(DSH_LIB.."/clitools/unicode.lua",_ENV)().width
local function fail(s) H.fail("column: "..s) end

local function fields(s,sep,limit)
  local row,p={},1
  if not sep then p=s:find("%S") or #s+1 end
  while p<=#s or sep and p==#s+1 do
    if limit and #row+1==limit then row[#row+1]=s:sub(p) break end
    local i,j
    if sep then i,j=s:find("["..sep:gsub("(%W)","%%%1").."]",p)
    else i,j=s:find("%s+",p) end
    row[#row+1]=s:sub(p,i and i-1 or #s)
    if not i then break end
    p=j+1
  end
  return row
end

local function quote(s)
  if not s or s=="" then return "null" end
  return '"'..s:gsub('[%c"\\]',function(c)
    if c=='"' or c=='\\' then return '\\'..c end
    return ("\\u%04x"):format(c:byte())
  end)..'"'
end

local function json(rows,names)
  local items={}
  for _,row in ipairs(rows) do
    local pairs={}
    for i,k in ipairs(names) do pairs[i]="         "..quote(k:lower())..": "..quote(row[i]) end
    items[#items+1]="{\n"..table.concat(pairs,",\n").."\n      }"
  end
  return '{\n   "table": [\n      '..table.concat(items,",")..'\n   ]\n}\n'
end

local function grid(lines,cols,across)
  local widest=0
  for _,s in ipairs(lines) do widest=math.max(widest,width(s)) end
  local step=(widest//8+1)*8
  local n=math.max(1,cols//step)
  local height=(#lines+n-1)//n
  for i=1,height do
    local row={}
    for j=1,n do
      local s=lines[across and (i-1)*n+j or (j-1)*height+i]
      if not s then break end
      if j>1 then row[j-1]=row[j-1]..("\t"):rep(step//8-width(row[j-1])//8) end
      row[j]=s
    end
    vp.write(1,table.concat(row).."\n")
  end
end

local long={table="t",separator="s",["output-separator"]="o",["table-columns"]="N",json="J",
  ["table-noheadings"]="d",["table-right"]="R",["table-hide"]="H",["table-columns-limit"]="l",
  ["output-width"]="c",["fillrows"]="x",["keep-empty-lines"]="L",["table-order"]="O"}
-- util-linux column's long options, in the order its messages list them
local GNULONG={"fillrows","help","json","keep-empty-lines","output-separator","output-width","separator","table",
  "table-columns","table-column","table-columns-limit","table-hide","table-name","table-maxout","table-noextreme",
  "table-noheadings","table-order","table-right","table-truncate","table-wrap","table-empty-lines",
  "table-header-repeat","tree","tree-id","tree-parent","use-spaces","version"}
local function usage(msg) fail(msg.."\nTry 'column --help' for more information.") end
-- a long name or an unambiguous start of one, as getopt reads it
local function longname(x,key)
  local hits={}
  for _,l in ipairs(GNULONG) do
    if l==key then return l end
    if l:sub(1,#key)==key then hits[#hits+1]=l end
  end
  if #hits==0 then
    R.need("hints_util").refuse("column",x)
    usage("unrecognized option '"..x.."'")
  end
  if #hits>1 then usage("option '"..x:match("^[^=]*").."' is ambiguous; possibilities: '--"..table.concat(hits,"' '--").."'") end
  return hits[1]
end
local function run(S,a)
  local o,paths,i,stop={},{},2
  while i<=#a do
    local x=a[i]
    if stop or not x:match("^%-.") then paths[#paths+1]=x
    elseif x=="--" then stop=true
    elseif x=="--tree" then fail("options --tree-id and --tree-parent are required for tree formatting")
    else
      local key,arg=x:match("^%-%-([^=]+)=?(.*)")
      if key then key=longname(x,key) end
      if key=="tree" then fail("options --tree-id and --tree-parent are required for tree formatting") end
      if key and long[key] then x="-"..long[key]..arg end
      for j=2,#x do
        local k=x:sub(j,j)
        if k:match("[txJdL]") then o[k]=true
        elseif k:match("[soNcRHlO]") then
          local v=x:sub(j+1)
          if v=="" then i=i+1 v=a[i] end
          if not v then fail("missing argument") end
          o[k]=v
          break
        else
          R.need("hints_util").refuse("column",key and "--"..key or "-"..k)
          if not key and not k:match("[cdeEhilLnNoOprRsStTVWxJH]") then usage("invalid option -- '"..k.."'") end
          fail("invalid option "..x)
        end
      end
    end
    i=i+1
  end
  if o.J and not o.N then fail("table columns required for --json") end
  if not (o.t or o.J) and (o.N or o.O or o.R or o.H) then fail("option --table required for all --table-*") end
  if #paths==0 then paths[1]="-" end
  local lines={}
  for _,path in ipairs(paths) do
    local s,e=H.read(path)
    if not s then fail(path..": "..tostring(e)) end
    s=s:gsub("%z[^\n]*", "")
    local escaped={}
    local pos=1
    while pos<=#s do
      local ok,code=pcall(utf8.codepoint,s,pos,pos)
      local len=ok and utf8.char(code):len() or 1
      escaped[#escaped+1]=ok and s:sub(pos,pos+len-1) or ("\\x%02x"):format(s:byte(pos))
      pos=pos+len
    end
    s=table.concat(escaped)
    if s~="" and s:sub(-1)~="\n" then s=s.."\n" end
    for line in s:gmatch("([^\n]*)\n") do
      if o.L or line:find("%S") then lines[#lines+1]=line end
    end
  end
  if not (o.t or o.J) then
    grid(lines,tonumber(o.c or R.get(S,"COLUMNS") or "") or 80,o.x)
    return 0
  end
  local names=o.N and fields(o.N,",") or {}
  local rows,sizes={},{}
  if o.N and not o.d and not o.J then rows[1]=names end
  for _,line in ipairs(lines) do rows[#rows+1]=fields(line,o.s,tonumber(o.l)) end
  if o.J then return vp.write(1,json(rows,names)) and 0 or 1 end
  local function selected(list,j)
    for k in (list or ""):gmatch("[^,]+") do if tonumber(k)==j or names[j]==k then return true end end
  end
  for _,row in ipairs(rows) do
    for j,s in ipairs(row) do sizes[j]=math.max(sizes[j] or 0,width(s)) end
  end
  local visible={}
  for j in ipairs(sizes) do if not selected(o.H,j) then visible[#visible+1]=j end end
  if o.O then
    local ordered,seen={},{}
    for key in o.O:gmatch("[^,]+") do
      for _,j in ipairs(visible) do
        if tonumber(key)==j or names[j]==key then
          if not seen[j] then ordered[#ordered+1]=j seen[j]=true end
        end
      end
    end
    for _,j in ipairs(visible) do if not seen[j] then ordered[#ordered+1]=j end end
    visible=ordered
  end
  for _,row in ipairs(rows) do
    local parts={}
    for k,j in ipairs(visible) do
      local s=row[j] or ""
      local pad=(" "):rep(sizes[j]-width(s))
      if selected(o.R,j) then s=pad..s elseif k<#visible then s=s..pad end
      parts[k]=s
    end
    if not vp.write(1,(table.concat(parts,o.o or "  "):match("^.*[^ ]") or "").."\n") then return 1 end
  end
  return 0
end
return {run=run}
