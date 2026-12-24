-- SPDX-License-Identifier: MIT
-- Parse the complete unified change before allowing any writes.
local C = R.need("compare")

-- whether the patch ends before LINE: there is none, or it is the last one, begins like "\ No newline at end of file"
-- and has no newline itself (lib/cmd/patch.lua leaves no other line without one). A hunk whose lines are complete takes
-- that as the mark; in any other it is a line that was cut
local function ended(line)
  return not line or line:sub(1,1) == "\\" and line:sub(-1) ~= "\n"
end

-- line INDEX of a hunk's body as it was before mail stripped its blanks: LEFT context lines, no more than 3, may be
-- missing at the end of the patch. -> line | nil: no line of a hunk
local function bodyline(lines,index,left)
  local line = lines[index]
  if ended(line) then return left and left <= 3 and " \n" or nil end
  if line == "\n" or line:sub(1,1) == "\t" then return " "..line end
  return line:match("^[ +%-]") and line
end

-- the hunk at LINES[INDEX] -> hunk, the number of the line after it | nil, the number of the line that is wrong, why
local function one(lines,index)
  local header = lines[index]
  local start,n,new,m = header:match("^@@ %-(%d+)%f[%D],?(%d*) %+(%d+)%f[%D],?(%d*) @@")
  if not start then return nil,index,"missing line number" end
  start,new = math.tointeger(tonumber(start)),math.tointeger(tonumber(new))
  n,m = math.tointeger(tonumber(n) or 1),math.tointeger(tonumber(m) or 1)
  if not (start and new and n and m) then return nil,index,"line number is too large" end
  local h = {start=start,new=new,old={},body={},head=0,tail=0}
  local first = index
  index = index+1
  local count,lost = 0,0
  while #h.old < n or count < m do
    local missing = n-#h.old
    local line = bodyline(lines,index,missing == m-count and missing)
    if not line then return nil,index,"malformed patch" end
    local cut = ended(lines[index])
    if cut then lost = lost+1 else index = index+1 end
    local op = line:sub(1,1)
    -- (the mark for a line without a newline stands after the last line of a side)
    local last = op ~= "+" and missing == 1 or op ~= "-" and count+1 == m
    if last and not cut and lines[index] and lines[index]:match("^\\") then
      line = line:sub(1,-2)
      index = index+1
    end
    if op == " " then
      if h.head == #h.body then h.head = h.head+1 end
      h.tail = h.tail+1
    else h.tail = 0 end
    h.body[#h.body+1] = line
    if op ~= "+" then h.old[#h.old+1] = line:sub(2) end
    if op ~= "-" then count = count+1 end
  end
  if count ~= m or #h.old ~= n or #h.body == h.head then return nil,index-1,"malformed patch" end
  h.raw = header:gsub(",1 "," "):gsub("\r\n$","\n")..table.concat(lines,"",first+1,index-1)
  if h.raw:sub(-1) ~= "\n" then h.raw = h.raw.."\n" end
  h.raw = h.raw..(" \n"):rep(lost)
  if m == 0 then h.new = h.new+1 end
  if n == 0 then h.start = h.start+1 end
  return h,index
end

-- the hunks from LINES[INDEX] on; what follows the last one is no part of the patch
-- -> hunks, the number of the line after them | nil, the number of the line that is wrong, why
local function parse(lines,index)
  local hunks = {}
  while lines[index] and lines[index]:match("^@@ %-") do
    local h,at,why = one(lines,index)
    if not h then return nil,at,why end
    hunks[#hunks+1] = h
    index = at
  end
  return hunks,index
end

local function equal(a,b,loose)
  if a == b then return true end
  if not loose then return false end
  -- (a missing final newline is a difference in white space too)
  local function fold(line)
    return (line:gsub("[ \t]+"," "):gsub(" ?\n?$",""))
  end
  return fold(a) == fold(b)
end

-- Where the hunk H fits in the lines T from LOW on -> the line, the fuzz | nil. A context line that the fuzz passes
-- over may also lie after the end.
local function locate(h,t,want,low,maxfuzz,loose)
  local context = math.max(h.head,h.tail)
  for fuzz=0,math.min(context,maxfuzz) do
    local left,right = h.head-context+fuzz,h.tail-context+fuzz
    local high = #t-#h.old+1+math.max(0,right)
    local function matches(pos)
      if pos < low or pos > high then return false end
      if left < 0 and h.start == 1 and pos ~= 1 then return false end
      if right < 0 and pos ~= high then return false end
      for i=1+math.max(0,left),#h.old-math.max(0,right) do
        if not equal(h.old[i],t[pos+i-1],loose) then return false end
      end
      return true
    end
    -- the match nearest to WANT, the later one of two that are equally near
    for distance=math.max(0,low-want,want-high),math.max(high-want,want-low) do
      if matches(want+distance) then return want+distance,fuzz end
      if matches(want-distance) then return want-distance,fuzz end
    end
  end
end

-- The lines as one text. A line without a newline, the last one of the file or of the patch's side, gets one when
-- another line now follows it.
local function text(lines)
  for i=1,#lines-1 do
    if lines[i]:sub(-1) ~= "\n" then lines[i] = lines[i].."\n" end
  end
  return table.concat(lines)
end

local function reverse(hunks)
  local out = {}
  for i,h in ipairs(hunks) do
    local r = {start=h.new,new=h.start,head=h.head,tail=h.tail,old={},body={}}
    local additions = {}
    local function flush()
      table.move(additions,1,#additions,#r.body+1,r.body)
      additions = {}
    end
    for _,line in ipairs(h.body) do
      local op = line:sub(1,1)
      if op ~= "-" then r.old[#r.old+1] = line:sub(2) end
      if op == "-" then
        additions[#additions+1] = "+"..line:sub(2)
      elseif op == "+" then
        r.body[#r.body+1] = "-"..line:sub(2)
      else
        flush()
        r.body[#r.body+1] = line
      end
    end
    flush()
    local header = h.raw:match("^[^\n]+")
    header = header:gsub("^@@ %-([%d,]+) %+([%d,]+)", "@@ -%2 +%1")
    local raw = {header.."\n"}
    for _,line in ipairs(r.body) do
      raw[#raw+1] = line
      if line:sub(-1) ~= "\n" then raw[#raw+1] = "\n\\ No newline at end of file\n" end
    end
    r.raw = table.concat(raw)
    out[i] = r
  end
  return out
end

local function decision(o,reason)
  C.out(reason.."  ")
  if o.N then
    C.out("Skipping patch.\n")
  elseif o.f then
    C.out("Applying it anyway.\n")
    return "force"
  elseif o.t then
    C.out(o.R and "Ignoring -R.\n" or "Assuming -R.\n")
    return "reverse"
  else
    C.out((o.R and "Ignore -R?" or "Assume -R?").." [n] \nApply anyway? [n] \n")
    if not o.s then C.out("Skipping patch.\n") end
  end
  return "skip"
end

-- HUNKS on the text INPUT as the options O and the CHOICE of decision() say; DELETING: they are to remove the file, so
-- the other way round they make it, which they do not do where there is one
-- -> the text, the rejected hunks, whether a backup is due, whether all are ignored, whether they were reversed
local function apply(hunks,input,o,choice,deleting)
  local t,result,rejects = C.lines(input),{},{}
  -- grown: by how many lines the hunks applied so far have made the result longer
  local cursor,offset,grown,backup = 1,0,0,false
  local first = hunks[1]
  local pos,fuzz,turned
  if first then pos,fuzz = locate(first,t,first.start,1,o.fuzz,o.l) end
  -- Try both directions at each fuzz level, preferring the requested one on ties.
  if first and not choice and not o.f and fuzz ~= 0 then
    local other = reverse(hunks)
    local r = other[1]
    local limit = fuzz and fuzz-1 or o.fuzz
    local at,level = locate(r,t,r.start,1,limit,o.l)
    if at then
      local why = o.R and "Unreversed patch detected!" or "Reversed (or previously applied) patch detected!"
      choice = decision(o,why)
      if choice == "skip" then
        for i,h in ipairs(hunks) do rejects[i] = h.raw end
        return input,rejects,false,true
      end
      hunks,backup,turned = other,true,true
      pos,fuzz = not deleting and at or nil,level
    end
  end
  for i,h in ipairs(hunks) do
    if i > 1 then pos,fuzz = locate(h,t,h.start+offset,cursor,o.fuzz,o.l) end
    if choice == "force" and i == 1 then pos = nil end
    local prefix = "Hunk #"..i
    if not pos then
      if not o.s then C.out(prefix.." FAILED at "..(h.start+grown)..".\n") end
      rejects[#rejects+1] = h.raw
      backup = true
    else
      offset = pos-h.start
      if offset ~= 0 or fuzz ~= 0 then
        backup = true
        local detail = fuzz > 0 and " with fuzz "..fuzz or ""
        if offset ~= 0 then
          detail = detail.." (offset "..offset..(offset == 1 and " line)" or " lines)")
        end
        if not o.s then C.out(prefix.." succeeded at "..(pos+grown)..detail..".\n") end
      elseif o.verbose then C.out(prefix.." succeeded at "..(pos+grown)..".\n") end
      table.move(t,cursor,pos-1,#result+1,result)
      cursor = pos
      -- (the context after its last change is left for the next hunk, which may begin in it)
      for j=1,#h.body-h.tail do
        local line = h.body[j]
        local op = line:sub(1,1)
        if op == "+" then result[#result+1] = line:sub(2)
        elseif op == " " then result[#result+1] = t[cursor] end
        if op ~= "+" then cursor = cursor+1 end
        grown = grown+(op == "+" and 1 or op == "-" and -1 or 0)
      end
    end
  end
  table.move(t,cursor,#t,#result+1,result)
  return text(result),rejects,backup,false,turned
end
return {ended=ended,parse=parse,apply=apply,reverse=reverse,decision=decision}
