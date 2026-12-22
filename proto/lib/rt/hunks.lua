-- SPDX-License-Identifier: MIT
-- Parse the complete unified change before allowing any writes.
local C = R.need("compare")
local function parse(lines,index)
  local hunks = {}
  while lines[index] do
    local header = lines[index]
    local start,n,new,m = header:match("^@@ %-(%d+),?(%d*) %+(%d+),?(%d*) @@")
    if not start then return end
    n,m = tonumber(n) or 1,tonumber(m) or 1
    local h = {start=tonumber(start),new=tonumber(new),old={},body={},head=0,tail=0}
    local first = index
    index = index+1
    local count = 0
    while #h.old < n or count < m do
      local line = lines[index]
      if not line or line:sub(-1) ~= "\n" or not line:match("^[ +%-]") then return end
      index = index+1
      if lines[index] and lines[index]:match("^\\ ") then
        line = line:sub(1,-2)
        index = index+1
      end
      local op = line:sub(1,1)
      if op == " " then
        if h.head == #h.body then h.head = h.head+1 end
        h.tail = h.tail+1
      else h.tail = 0 end
      h.body[#h.body+1] = line
      if op ~= "+" then h.old[#h.old+1] = line:sub(2) end
      if op ~= "-" then count = count+1 end
    end
    if count ~= m or #h.old ~= n or #h.body == h.head then return end
    h.raw = header:gsub(",1 "," ")..table.concat(lines,"",first+1,index-1)
    if m == 0 then h.new = h.new+1 end
    if n == 0 then h.start = h.start+1 end
    hunks[#hunks+1] = h
  end
  if #hunks > 0 then return hunks end
end

local function equal(a,b,loose)
  if a == b then return true end
  if not loose then return false end
  local function fold(line)
    return line:gsub("[ \t]+"," "):gsub(" \n$","\n")
  end
  return fold(a) == fold(b)
end

local function locate(h,t,want,low,maxfuzz,loose)
  local context = math.max(h.head,h.tail)
  local high = #t-#h.old+1
  for fuzz=0,math.min(context,maxfuzz) do
    local left,right = h.head-context+fuzz,h.tail-context+fuzz
    local function matches(pos)
      if pos < low or pos > high then return false end
      if left < 0 and h.start == 1 and pos ~= 1 then return false end
      if right < 0 and pos ~= high then return false end
      for i=1+math.max(0,left),#h.old-math.max(0,right) do
        if not equal(h.old[i],t[pos+i-1],loose) then return false end
      end
      return true
    end
    local best
    for pos=low,high do
      if matches(pos) and (not best or math.abs(pos-want) <= math.abs(best-want)) then best = pos end
      if best and pos >= want then break end
    end
    if best then return best,fuzz end
  end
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
  if o.f then
    C.out("Applying it anyway.\n")
    return "force"
  elseif o.N then
    C.out("Skipping patch.\n")
  elseif o.t then
    C.out(o.R and "Ignoring -R.\n" or "Assuming -R.\n")
    return "reverse"
  else
    C.out((o.R and "Ignore -R?" or "Assume -R?").." [n] \nApply anyway? [n] \n")
    if not o.s then C.out("Skipping patch.\n") end
  end
  return "skip"
end

local function apply(hunks,input,o,choice)
  local t,result,rejects = C.lines(input),{},{}
  local cursor,offset,backup = 1,0,false
  local first = hunks[1]
  local pos,fuzz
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
      hunks,backup,pos,fuzz = other,true,at,level
    end
  end
  for i,h in ipairs(hunks) do
    if i > 1 then pos,fuzz = locate(h,t,h.start+offset,cursor,o.fuzz,o.l) end
    if choice == "force" and i == 1 then pos = nil end
    local prefix = "Hunk #"..i
    if not pos then
      if not o.s then C.out(prefix.." FAILED at "..(h.new+offset)..".\n") end
      rejects[#rejects+1] = h.raw
      backup = true
    else
      offset = pos-h.start
      if offset ~= 0 or fuzz ~= 0 then
        backup = true
        local detail = fuzz > 0 and " with fuzz "..fuzz or ""
        if offset ~= 0 then
          detail = detail.." (offset "..offset..(math.abs(offset) == 1 and " line)" or " lines)")
        end
        if not o.s then C.out(prefix.." succeeded at "..(h.new+offset)..detail..".\n") end
      elseif o.verbose then C.out(prefix.." succeeded at "..h.new..".\n") end
      table.move(t,cursor,pos-1,#result+1,result)
      cursor = pos
      for _,line in ipairs(h.body) do
        local op = line:sub(1,1)
        if op == " " then result[#result+1] = t[cursor]
        elseif op == "+" then result[#result+1] = line:sub(2) end
        if op ~= "+" then cursor = cursor+1 end
      end
    end
  end
  table.move(t,cursor,#t,#result+1,result)
  return table.concat(result),rejects,backup
end
return {parse=parse,apply=apply,reverse=reverse,decision=decision}
