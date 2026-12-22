-- SPDX-License-Identifier: MIT
-- Convert the two halves of a context or normal hunk to unified lines.
local function range(line,pattern)
  local first,last = line:match(pattern)
  if not first then return end
  first,last = tonumber(first),tonumber(last) or tonumber(first)
  if last < first then return end
  return first,first == 0 and 0 or last-first+1
end

local function half(lines,i,count,pattern,op)
  local out = {}
  for j=1,count do
    local tag,text = (lines[i] or ""):match(pattern)
    if not tag then return end
    i = i+1
    if (lines[i] or ""):match("^\\ ") then
      text = text..lines[i]
      i = i+1
    end
    out[j] = (tag == " " and " " or op)..text
  end
  return out,i
end

local function merge(out,a,n,b,m,left,right)
  out[#out+1] = ("@@ -%d,%d +%d,%d @@\n"):format(a,n,b,m)
  local i,j = 1,1
  while left[i] or right[j] do
    local x,y = left[i],right[j]
    if x and x:sub(1,1) == "-" then
      out[#out+1] = x
      i = i+1
    elseif y and y:sub(1,1) == "+" then
      out[#out+1] = y
      j = j+1
    else
      -- A pure insertion or deletion omits the unchanged half.
      if #left ~= 0 and #right ~= 0 and x ~= y then return end
      out[#out+1] = x or y
      i,j = i+1,j+1
    end
  end
  return true
end

local function context(lines,i,out)
  local a,n = range(lines[i+1] or "","^%*%*%* (%d+),?(%d*) %*%*%*%*")
  if not a then return end
  i = i+2
  local left,right = {},{}
  local header = "^%-%-%- (%d+),?(%d*) %-%-%-%-"
  if not (lines[i] or ""):match(header) then
    left,i = half(lines,i,n,"^([ !%-]) (.*\n)$","-")
    if not left then return end
  end
  local b,m = range(lines[i] or "",header)
  if not b then return end
  i = i+1
  if (lines[i] or ""):match("^[ !+] ") then
    right,i = half(lines,i,m,"^([ !+]) (.*\n)$","+")
    if not right then return end
  end
  if merge(out,a,n,b,m,left,right) then return i end
end

local command = "^(%d+,?%d*)([acd])(%d+,?%d*)\n$"
local function normal(lines,i,out)
  local l,op,r = lines[i]:match(command)
  local a,n = range(l,"^(%d+),?(%d*)$")
  local b,m = range(r,"^(%d+),?(%d*)$")
  if not a or not b then return end
  if op == "a" then n = 0 end
  if op == "d" then m = 0 end
  local left,right
  left,i = half(lines,i+1,n,"^(<) (.*\n)$","-")
  if not left then return end
  if op == "c" then
    if lines[i] ~= "---\n" then return end
    i = i+1
  end
  right,i = half(lines,i,m,"^(>) (.*\n)$","+")
  if right and merge(out,a,n,b,m,left,right) then return i end
end

local function convert(lines,i)
  local out = {}
  while lines[i] do
    if lines[i]:match("^%*%*%*%*%*%*%*%*") then i = context(lines,i,out)
    elseif lines[i]:match(command) then i = normal(lines,i,out)
    else return end
    if not i then return end
  end
  return out
end
return {convert=convert,command=command}
