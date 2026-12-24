-- SPDX-License-Identifier: MIT
-- Convert the two halves of a context or normal hunk to unified lines. A function that finds its hunk damaged
-- returns nil and the number of the offending line.
local function range(line,pattern)
  local first,last = line:match(pattern)
  if not first then return end
  first,last = tonumber(first),tonumber(last) or tonumber(first)
  if last < first then return end
  return first,first == 0 and 0 or last-first+1
end

-- BLANK: an empty line is a context line whose blanks were stripped on the way
local function half(lines,i,count,pattern,op,blank)
  local out = {}
  for j=1,count do
    local line = lines[i] or ""
    local tag,text = line:match(pattern)
    if blank and line == "\n" then tag,text = " ",line end
    if not tag then return nil,i end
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

-- the lines that a half has which was left out, as the OTHER one has only context lines and lines of its own. A half of
-- none is written as "N" by diff -C0, like one of a single line: COUNT, but 0 then
local function omitted(count,other)
  if count ~= 1 then return count end
  for _,line in ipairs(other) do
    if line:sub(1,1) == " " then return count end
  end
  return #other > 0 and 0 or count
end

local function context(lines,i,out)
  local a,n = range(lines[i+1] or "","^%*%*%* (%d+),?(%d*) %*%*%*%*")
  if not a then return nil,i+1 end
  i = i+2
  local left,right = {},{}
  local header = "^%-%-%- (%d+),?(%d*) %-%-%-%-"
  if not (lines[i] or ""):match(header) then
    left,i = half(lines,i,n,"^([ !%-]) (.*\n)$","-",true)
    if not left then return nil,i end
  end
  if lines[i] == "\n" and (lines[i+1] or ""):match(header) then i = i+1 end
  local b,m = range(lines[i] or "",header)
  if not b then return nil,i end
  i = i+1
  if m > 0 and (lines[i] or ""):match("^[ !+] ") then
    right,i = half(lines,i,m,"^([ !+]) (.*\n)$","+",true)
    if not right then return nil,i end
  end
  if #left == 0 then n = omitted(n,right) end
  if #right == 0 then m = omitted(m,left) end
  if merge(out,a,n,b,m,left,right) then return i end
  return nil,i-1
end

-- (with --binary the lines keep the CR before the newline; those of the hunks' own syntax may have one)
local command = "^(%d+,?%d*)([acd])(%d+,?%d*)\r?\n$"
local function normal(lines,i,out)
  local l,op,r = lines[i]:match(command)
  local a,n = range(l,"^(%d+),?(%d*)$")
  local b,m = range(r,"^(%d+),?(%d*)$")
  if not a or not b then return nil,i end
  if op == "a" then n = 0 end
  if op == "d" then m = 0 end
  local left,right
  left,i = half(lines,i+1,n,"^(<) (.*\n)$","-")
  if not left then return nil,i end
  if op == "c" then
    if not (lines[i] or ""):match("^%-%-%-\r?\n$") then return nil,i end
    i = i+1
  end
  right,i = half(lines,i,m,"^(>) (.*\n)$","+")
  if right and merge(out,a,n,b,m,left,right) then return i end
  return nil,i
end

-- the hunks of LINES from I on as unified ones: what follows the last hunk is no part of it
-- -> lines, the number of the line after them | nil, the number of the line that is wrong
local function convert(lines,i)
  local out,bad = {},nil
  while lines[i] do
    if lines[i]:match("^%*%*%*%*%*%*%*%*") then i,bad = context(lines,i,out)
    elseif lines[i]:match(command) then i,bad = normal(lines,i,out)
    else break end
    if not i then return nil,bad end
  end
  return out,i
end
return {convert=convert,command=command}
