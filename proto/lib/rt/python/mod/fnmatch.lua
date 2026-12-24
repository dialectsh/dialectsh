-- SPDX-License-Identifier: MIT
-- Python imports fnmatch for shell wildcard matching against filenames.
local function bracket(s,i)
  local start = i
  local neg = s:sub(i,i) == "!"
  if neg then i=i+1 end
  local first = i
  if s:sub(i,i) == "]" then i=i+1 end
  local stop = s:find("]",i,true)
  if not stop then return "\\[",start end
  local chars = {}
  for c in s:sub(first,stop-1):gmatch(utf8.charpattern) do chars[#chars+1]=c end
  local function quote(c) return (c:gsub("[\\&~|%-%[]","\\%0")) end
  local out = {}
  i=1
  while i <= #chars do
    local c = chars[i]
    if chars[i+1]=="-" and chars[i+2] then
      if c <= chars[i+2] then out[#out+1]=quote(c).."-"..quote(chars[i+2]) end
      i=i+3
    else
      out[#out+1]=quote(c)
      i=i+1
    end
  end
  local body=table.concat(out)
  if body=="" then return neg and "." or "(?!)",stop+1 end
  if body:sub(1,1)=="^" then body="\\"..body end
  return "["..(neg and "^" or "")..body.."]",stop+1
end

local function translate(s,unit)
  local i,parts,lit=1,{},{}
  while i<=#s do
    local c=s:sub(i,i)
    i=i+1
    if c=="*" then
      parts[#parts+1]=table.concat(lit)
      lit={}
      while s:sub(i,i)=="*" do i=i+1 end
    elseif c=="[" then
      lit[#lit+1],i=bracket(s,i)
    elseif c=="?" then
      lit[#lit+1]=unit or "."
    else
      lit[#lit+1]=c:gsub("[](){}.+%^$|\\%-%&#~%s]","\\%0")
    end
  end
  if unit then
    parts[#parts+1]=table.concat(lit)
    return table.concat(parts,unit.."*")
  end
  local out={parts[1] or ""}
  for j=2,#parts do out[j]="(?>.*?"..parts[j]..")" end
  if #parts>0 then out[#out+1]=".*" end
  return "(?s:"..table.concat(out)..table.concat(lit)..")\\Z"
end

local M = {}
function M.init(P, G)
  local H=R.need("python/oshost").new(P,G)
  local re=P.import_name("re",nil,0)
  local match=P.attr(re,"match")
  local function pattern(p)
    if type(p)=="string" then return translate(p) end
    if P.kind(p)=="bytes" then return P.bytes(translate(p.raw)) end
    P.fail("TypeError", "expected str, bytes or os.PathLike object, not "..P.type_name(p))
  end
  H.define("translate",1,1,function(a)
    if type(a[1])~="string" then P.fail("TypeError", P.must_be("translate() argument","str",a[1])) end
    return translate(a[1])
  end,{pat=1})
  H.define("fnmatchcase",2,2,function(a)
    return P.call(match,{pattern(a[2]),a[1]}, {})~=P.none
  end,{name=1,pat=2})
  G.fnmatch=G.fnmatchcase
  H.define("filter",2,2,function(a)
    local result,pat={},pattern(a[2])
    for name in P.iter(a[1]) do
      if P.call(match,{pat,name},{})~=P.none then result[#result+1]=name end
    end
    return P.list(result)
  end,{names=1,pat=2})
end
M.translate = translate
return M
