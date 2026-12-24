-- SPDX-License-Identifier: MIT
-- Convert the two halves of a context or normal hunk to unified lines. A function that finds its hunk damaged
-- returns nil and the number of the offending line.
local H = R.need("hunks")
-- (in all these patterns %f[%D] ends the first number at its last digit: ",?" may be nothing, and a long line of digits
-- was tried with every way to cut it into two)
local function range(line,pattern)
  local first,last = line:match(pattern)
  if not first then return end
  first,last = math.tointeger(tonumber(first)),math.tointeger(tonumber(last) or tonumber(first))
  if not first or not last or last < first then return end
  return first,first == 0 and 0 or last-first+1
end

local MARK = "\\ No newline at end of file\n"

-- BLANK: an empty line is a context line whose blanks were stripped on the way
-- CUT: up to 3 context lines may be missing where the patch ends, as in GNU: they are blank ones
-- "\ No newline at end of file" stands after the last line of the half, nowhere else
-- -> the lines, the number of the line after them, which one is the last marked "!" (nil: none), how many are not missing
local function half(lines,i,count,pattern,op,blank,cut)
  local out,changed = {},nil
  for j=1,count do
    if cut and H.ended(lines[i]) and count-j < 3 then
      for k=j,count do out[k] = " \n" end
      return out,i,changed,j-1
    end
    local line = lines[i] or ""
    local tag,text = line:match(pattern)
    if blank and line == "\n" then tag,text = " ",line end
    if not tag then return nil,i end
    i = i+1
    if j == count and (lines[i] or ""):match("^\\") then
      text = text..MARK
      i = i+1
    end
    if tag == "!" then changed = j end
    out[j] = (tag == " " and " " or op)..text
  end
  return out,i,changed,count
end

-- whether the context lines X and Y are the same; the mark may be lost on one side (the left half's line counts, GNU)
local function same(x,y)
  local function bare(line) return line:sub(-#MARK) == MARK and line:sub(1,-#MARK-1) or line end
  return x == y or bare(x) == bare(y)
end

-- THERE: how many lines of the right half are not missing; those missing are the left half's
local function merge(out,a,n,b,m,left,right,there)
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
      if #left ~= 0 and #right ~= 0 and not (x and (j > there or y and same(x,y))) then return end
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

-- whether the half LINES has N context lines after CHANGED, its last one marked "!"
local function trailing(lines,changed,n)
  for i=(changed or 0)+1,#lines do
    if lines[i]:sub(1,1) == " " then n = n-1 end
  end
  return n <= 0
end

-- whether the right half starts at the empty line LINES[I], a context line whose blanks were stripped: it has a line of
-- its own then, else it is left out. LEFT: whether the left half has one marked "!"
local function stripped(lines,i,count,left)
  if lines[i] ~= "\n" then return false end
  for j=i,i+count-1 do
    local line = lines[j]
    if H.ended(line) then break end
    if line:match("^[!+] ") then return true end
    if line ~= "\n" and not line:match("^  ") then return false end
  end
  return left
end

local function context(lines,i,out)
  local a,n = range(lines[i+1] or "","^%*%*%* (%d+)%f[%D],?(%d*) %*%*%*%*")
  if not a then return nil,i+1 end
  i = i+2
  local left,right,changed,also,there = {},{},nil,nil,0
  local header = "^%-%-%- (%d+)%f[%D],?(%d*) %-%-%-%-"
  if not (lines[i] or ""):match(header) then
    left,i,changed = half(lines,i,n,"^([ !%-]) (.*\n)$","-",true)
    if not left then return nil,i end
  end
  if lines[i] == "\n" and (lines[i+1] or ""):match(header) then i = i+1 end
  local b,m = range(lines[i] or "",header)
  if not b then return nil,i end
  i = i+1
  if m > 0 and ((lines[i] or ""):match("^[ !+] ") or stripped(lines,i,m,changed)) then
    right,i,also,there = half(lines,i,m,"^([ !+]) (.*\n)$","+",true,true)
    if not right then return nil,i end
  end
  -- (a changed line, "!", is one of both halves. A half is left out only when it has no line of its own)
  if (changed == nil) ~= (also == nil) then return nil,i end
  -- (lines missing at the end are the last context lines of the left half, with no changed one after them)
  if #left > 0 and #right > 0 and not trailing(left,changed,m-there) then return nil,i end
  if #left == 0 then n = omitted(n,right) end
  if #right == 0 then m = omitted(m,left) end
  if merge(out,a,n,b,m,left,right,there) then return i end
  return nil,i-1
end

-- (with --binary the lines keep the CR before the newline; those of the hunks' own syntax may have one)
local command = "^(%d+%f[%D],?%d*)([acd])(%d+%f[%D],?%d*)\r?\n$"
local function normal(lines,i,out)
  local l,op,r = lines[i]:match(command)
  local a,n = range(l,"^(%d+)%f[%D],?(%d*)$")
  local b,m = range(r,"^(%d+)%f[%D],?(%d*)$")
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
  if right and merge(out,a,n,b,m,left,right,m) then return i end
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
