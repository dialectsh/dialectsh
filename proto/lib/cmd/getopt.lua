-- SPDX-License-Identifier: MIT
-- util-linux getopt. The original form (optstring first) writes unquoted words.
local function parse(a)
  local o={long={},first=2}
  if a[2] and a[2]:sub(1,1)~="-" then
    o.raw=true
    o.spec=a[2]
    o.first=3
    return o
  end
  local i=2
  while a[i] do
    local x=a[i]
    i=i+1
    if x=="--" then break
    elseif x=="-T" or x=="--test" then return {test=true}
    elseif x=="-u" or x=="--unquoted" then o.raw=true
    elseif x=="-a" or x=="--alternative" then o.alt=true
    elseif x=="-q" or x=="--quiet" then o.quiet=true
    elseif x=="-Q" or x=="--quiet-output" then o.silent=true
    elseif x:sub(1,1)~="-" then
      i=i-1
      break
    else
      local k,v=x:match("^(%-%-[%a-]+)=(.*)$")
      if not k then k,v=x:match("^(%-[oln])(.+)$") end
      k=k or x
      if not v then
        v=a[i]
        i=i+1
      end
      if not v then return nil end
      if k=="-o" or k=="--options" then o.spec=v
      elseif k=="-n" or k=="--name" then o.name=v
      elseif k=="-l" or k=="--longoptions" then
        for spec in v:gmatch("[^,%s]+") do
          local name,colons=spec:match("^([%w_%-]+)(:?:?)$")
          if not name then return nil end
          o.long[name]=#colons
        end
      else return nil end
    end
  end
  if not o.spec then
    o.spec=a[i]
    i=i+1
  end
  if not o.spec then return {bad="missing optstring argument"} end
  if o.spec:sub(1,1)=="-" then return nil end
  o.first=i
  return o
end

local function run(S,a)
  local o=parse(a)
  if o.test then return 4 end
  if o.bad then
    vp.write(2,"getopt: "..o.bad.."\nTry 'getopt --help' for more information.\n")
    return 2
  end
  local short,opts,rest={},{},{}
  local strict=o.spec:sub(1,1)=="+" or S.vars.POSIXLY_CORRECT
  for c,colons in o.spec:gsub("^%+",""):gmatch("([^:])(:?:?)") do short[c]=#colons end
  local function quote(s)
    if o.raw then return s end
    return "'"..s:gsub("'","'\\''").."'"
  end
  local status=0
  local function bad(msg)
    status=1
    if not o.quiet then vp.write(2,(o.name or "getopt")..": "..msg.."\n") end
  end
  local i=o.first
  local function option(key,n,value)
    if not n then
      bad("unrecognized option '"..key.."'")
      return
    end
    if n==0 and value then
      bad("option '"..key.."' doesn't allow an argument")
      return
    end
    if n==1 and not value then
      value=a[i]
      if not value then
        bad("option '"..key.."' requires an argument")
        return
      end
      i=i+1
    end
    opts[#opts+1]=key
    if n>0 then opts[#opts+1]=quote(value or "") end
  end
  while a[i] do
    local x=a[i]
    i=i+1
    if x=="--" then break
    elseif x=="-" or x:sub(1,1)~="-" then
      rest[#rest+1]=quote(x)
      if strict then break end
    else
      local long=x:sub(1,2)=="--"
      local name,value=x:sub(long and 3 or 2):match("^([^=]*)(.*)$")
      local key=name
      if not o.long[name] and (long or o.alt) then
        local match
        for k in pairs(o.long) do
          if k:sub(1,#name)==name then
            if match then
              match=nil
              break
            end
            match=k
          end
        end
        key=match or name
      end
      if long or o.alt and o.long[key] and (#name>1 or not short[name]) then
        option("--"..key,o.long[key],value~="" and value:sub(2) or nil)
      else
        for j=2,#x do
          local c=x:sub(j,j)
          local n=short[c]
          local takes=n and n>0
          option("-"..c,n,takes and j<#x and x:sub(j+1) or nil)
          if takes then break end
        end
      end
    end
  end
  opts[#opts+1]="--"
  for j=i,#a do rest[#rest+1]=quote(a[j]) end
  table.move(rest,1,#rest,#opts+1,opts)
  if not o.silent then vp.write(1," "..table.concat(opts," ").."\n") end
  return status
end
local function accepts(a)
  local o=parse(a)
  return o and (o.test or o.bad or o.spec:match("^[%w_+:?%-]*$")~=nil)
end
return {accepts=accepts,run=run}
