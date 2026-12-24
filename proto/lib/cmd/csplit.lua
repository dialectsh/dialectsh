-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
-- Quote ERE operators that are ordinary characters in basic regular expressions.
local function basic(s)
  local out,escaped,bracket={},false,false
  for c in s:gmatch(".") do
    if escaped then
      out[#out+1]=c:match("[+?(){}|]") and c or "\\"..c
      escaped=false
    elseif c=="\\" then escaped=true
    else
      if c=="[" then bracket=true elseif c=="]" then bracket=false end
      out[#out+1]=not bracket and c:match("[+?(){}|]") and "\\"..c or c
    end
  end
  return table.concat(out)
end

return {run=function(S,a)
  if a[2]=="--version" then vp.write(1,"csplit (dialectsh) "..R.VERSION.."\n") return 0 end
  local prefix,width,i="xx",2,2
  local silent,keep,empty,suffixFormat
  while a[i] and a[i]:match("^%-.") do
    local x=a[i]
    i=i+1
    if x=="--" then break
    elseif x=="--quiet" or x=="--silent" then silent=true
    elseif x=="--keep-files" then keep=true
    elseif x=="--elide-empty-files" then empty=true
    elseif x:match("^%-[sqkz]+$") then
      silent=silent or x:find("[sq]")
      keep=keep or x:find("k")
      empty=empty or x:find("z")
    elseif x=="-b" or x=="--suffix-format" or x:match("^%-%-suffix%-format=") or x:match("^%-b.") then
      local v=x:match("^%-%-suffix%-format=(.*)$") or x:match("^%-b(.+)$")
      if not v then v=a[i] i=i+1 end
      if not v or not v:match("^([^%%]*)%%0?%d*[douxX]([^%%]*)$") then H.fail("csplit: invalid suffix format") end
      suffixFormat=v
    elseif x:match("^%-[fn]") then
      local v=x:sub(3)
      if v=="" then v=a[i] i=i+1 end
      if not v then H.fail("csplit: missing option argument") end
      if x:sub(2,2)=="f" then prefix=v
      else
        width=math.tointeger(tonumber(v) or -1)
        if not width or width<0 or width>255 then H.fail("csplit: invalid suffix length") end
      end
    else
      R.need("hints_util").refuse("csplit",x)
      H.fail("csplit: invalid option "..x)
    end
  end
  if not a[i+1] then H.fail("csplit: missing operand") end
  local data=H.input(a[i])
  local starts={1}
  for p in data:gmatch("\n()") do starts[#starts+1]=p end
  if starts[#starts]~=#data+1 then starts[#starts+1]=#data+1 end
  local first,search,created=1,1,{}
  local split
  local function fail(msg)
    if msg:find("out of range",1,true) or msg:find("match not found",1,true) then split(#starts) end
    if not keep then
      for _,p in ipairs(created) do os.remove(p) end
    end
    H.fail("csplit: "..msg)
  end
  split=function(at,skip)
    if at<first or at>#starts then fail("line number out of range") end
    if not skip and (not empty or at>first) then
      local suffix=tostring(#created)
      if #suffix>width and not suffixFormat then fail("output file suffixes exhausted") end
      local path=prefix..(suffixFormat and suffixFormat:format(#created) or ("0"):rep(math.max(0,width-#suffix))..suffix)
      local part=data:sub(starts[first],starts[at]-1)
      local ok,e=H.write(path,part)
      if not ok then fail(path..": "..tostring(e)) end
      created[#created+1]=path
      if not silent then vp.write(1,#part.."\n") end
    end
    first=at
  end
  i=i+1
  while a[i] do
    local x=a[i]
    local num=tonumber(x:match("^%d+$") or "")
    local delim,pat,offset=x:match("^([/%%])(.*)%1([+-]?%d*)$")
    if not num and not delim or num==0 then fail("invalid pattern "..x) end
    local times=(a[i+1] or ""):match("^{(%d+)}$") or (a[i+1]=="{*}" and "*")
    if times then i=i+1 end
    local at=num
    for j=0,times=="*" and #starts or tonumber(times) or 0 do
      if num then
        if at>=#starts then
          if times=="*" then break end
          fail(x..": line number out of range")
        end
        split(at)
        at=at+num
      else
        search=math.max(first,search)
        local re=basic(pat)
        while search<#starts do
          local line=data:sub(starts[search],starts[search+1]-1):gsub("\n$","")
          local match,e=vp.regex(re,line)
          if match then break end
          if e then fail(e) end
          search=search+1
        end
        if search>=#starts then
          if times=="*" then break end
          fail(x..": match not found")
        end
        split(search+(tonumber(offset) or 0),delim=="%")
        search=search+1
      end
    end
    i=i+1
  end
  split(#starts)
  return 0
end}
