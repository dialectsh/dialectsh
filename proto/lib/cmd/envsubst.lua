-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
-- Scan one dollar at a time so an incomplete reference leaves the next one visible.
local function scan(s,replace)
  local out,i={},1
  while true do
    local p=s:find("$",i,true)
    if not p then break end
    out[#out+1]=s:sub(i,p-1)
    local name,j=s:match("^%$([a-zA-Z_][a-zA-Z_0-9]*)()",p)
    if not name then name,j=s:match("^%${([a-zA-Z_][a-zA-Z_0-9]*)}()",p) end
    out[#out+1]=name and replace(name,s:sub(p,j-1)) or "$"
    i=j or p+1
  end
  out[#out+1]=s:sub(i)
  return table.concat(out)
end

local function finish()
  local saved=vp.save(1)
  if not saved then return 1 end
  local ok,e=vp.close(1)
  vp.dup2(saved,1)
  vp.close(saved)
  if not ok then vp.write(2,"envsubst: write error: "..tostring(e).."\n") end
  return ok and 0 or 1
end
local HELP=[[
Usage: envsubst [OPTION] [SHELL-FORMAT]

Copy standard input to standard output, replacing references to environment
variables ($NAME or ${NAME}) with their values; with SHELL-FORMAT, only the
variables it names.

  -v, --variables   print the variables named in SHELL-FORMAT, one per line
  -h, --help        print this help and exit
  -V, --version     print the version and exit
]]

local function usage(msg)
  H.fail("envsubst: "..msg.."\nTry 'envsubst --help' for more information.")
end

-- an option as GNU getopt reads it: -v, -h, -V, and the long names or any unambiguous start of them
local function option(x)
  if x=="-v" then return "v" elseif x=="-h" then return "h" elseif x=="-V" then return "V" end
  local name=x:match("^%-%-(.+)$")
  if not name then usage("invalid option -- '"..x:sub(2,2).."'") end
  local hits={}
  for _,l in ipairs{"help","variables","version"} do
    if l==name then return l:sub(1,1)=="v" and (l=="variables" and "v" or "V") or "h" end
    if l:sub(1,#name)==name then hits[#hits+1]=l end
  end
  if #hits==0 then usage("unrecognized option '"..x.."'") end
  if #hits>1 then usage("option '"..x.."' is ambiguous; possibilities: '--"..table.concat(hits,"' '--").."'") end
  return hits[1]=="help" and "h" or hits[1]=="variables" and "v" or "V"
end

return {run=function(S,a)
  local args={a[1]}
  local operands,stop,list={},false,false
  for j=2,#a do
    if not stop and a[j]=="--" then stop=true
    elseif not stop and a[j]:match("^%-.") then
      local k=option(a[j])
      if k=="h" then vp.write(1,HELP) return 0 end
      if k=="V" then vp.write(1,"envsubst (dialectsh) "..R.VERSION.."\n") return 0 end
      list=true
    else operands[#operands+1]=a[j] end
  end
  if list then args[#args+1]="-v" elseif stop then args[#args+1]="--" end
  for _,v in ipairs(operands) do args[#args+1]=v end
  a=args
  local list=a[2]=="-v" or a[2]=="--variables"
  local i=(list or a[2]=="--") and 3 or 2
  if a[i+1] or list and not a[i] then H.fail("envsubst: expected one shell format") end
  local names,env={},{}
  local wrote=true
  if a[i] then
    scan(a[i],function(n)
      names[n]=true
      if list then wrote=vp.write(1,n.."\n") and wrote end
      return ""
    end)
  end
  if list then return wrote and finish() or 1 end
  for _,pair in ipairs(R.environ(S)) do
    local k,v=pair:match("^([^=]+)=(.*)$")
    if k then env[k]=v end
  end
  local pending=""
  local function replace(n,raw)
    if a[i] and not names[n] then return raw end
    return env[n] or ""
  end
  while true do
    local chunk,e=vp.read(0,4096)
    if not chunk then H.fail("envsubst: "..tostring(e)) end
    local s=pending..chunk
    pending=""
    if chunk~="" then
      local start=s:find("%$%{?[a-zA-Z_][a-zA-Z_0-9]*$") or s:find("%$%{?$")
      if start then pending=s:sub(start) s=s:sub(1,start-1) end
    end
    if not vp.write(1,scan(s,replace)) then return 1 end
    if chunk=="" then return finish() end
  end
end}
