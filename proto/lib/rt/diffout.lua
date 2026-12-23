-- SPDX-License-Identifier: MIT
-- diff's normal, context (-c), unified (-u) and side-by-side (-y) outputs, with GNU's colours (--color,
-- --palette), -t, -T, --suppress-blank-empty and the function lines of -p and -F; the other outputs are in
-- lib/rt/difffmt.lua. MIT
local C = R.need("compare")
local out = C.out

local function range(i,u)
  if u == i then return tostring(i-1) end
  if u == i+1 then return tostring(i) end
  return i..","..(u-1)
end

local function unified(i,u)
  if u == i+1 then return tostring(i) end
  return (u == i and i-1 or i)..","..(u-i)
end

-- GNU's palette: rs reset, hd header, ad added, de deleted, ln line numbers (--palette=KEY=SGR:...); nil after
-- one it cannot read (GNU then colours nothing)
local function palette(o)
  local p = {rs="0",hd="1",ad="32",de="31",ln="36"}
  if o.palette then
    for item in o.palette:gmatch("[^:]+") do
      local k,v = item:match("^(%a%a)=([%d;]*)$")
      if k and p[k] then p[k] = v
      else
        C.tell("diff: unparsable value for --palette\n")
        return nil
      end
    end
  end
  return p
end

-- -> paint(key, text): text in the palette's colour (none without --color)
local function painter(o)
  local tty = o.color == "auto" and vp.isatty(1) and (os.getenv("TERM") or "dumb") ~= "dumb"
  if o.color ~= "always" and not tty then return function(_,s) return s end end
  local p = palette(o)
  if not p then return function(_,s) return s end end
  return function(k,s) return "\27["..p[k].."m"..s.."\27["..p.rs.."m" end
end

local expand = R.need("diffopts").expand

local function writer(o)
  local paint = painter(o)
  -- the lines i..u-1 of t, each after MARK; KEY: their colour
  local function lines(t,i,u,mark,key)
    for k=i,u-1 do
      local s = t[k]
      if o.t then s = expand(s,o.tab) end
      local text = s:gsub("\n$","")
      local m = mark
      if o.suppressblank and text == "" and mark:match("^%s+$") then m = "" end
      out((key and paint(key,m..text) or m..text).."\n")
      if s:sub(-1) ~= "\n" then out("\\ No newline at end of file\n") end
    end
  end
  return paint,lines
end

-- the last line before old line i that a -F (or -p) expression matches, as GNU shows it: at most 40 bytes, no
-- trailing blanks
local function funcline(o,a,i,state)
  if #o.F == 0 then return "" end
  for k=i-1,state.from or 1,-1 do
    local text = a[k]:gsub("\n$","")
    for _,re in ipairs(o.Fere) do
      if vp.regex(re,text) then
        state.found = text:sub(1,40):gsub("%s+$","")
        state.from = i
        return " "..state.found
      end
    end
  end
  state.from = i
  return state.found and " "..state.found or ""
end

local function context(lines,paint,t,group,i,u,old)
  local key = old and "de" or "ad"
  out(paint("ln",old and "*** "..range(i,u).." ****" or "--- "..range(i,u).." ----").."\n")
  local needed
  for _,e in ipairs(group) do
    if old and e.i<e.u or not old and e.j<e.v then needed = true end
  end
  if not needed then return end
  for _,e in ipairs(group) do
    local start,stop = old and e.i or e.j,old and e.u or e.v
    lines(t,i,start,"  ",key)
    lines(t,start,stop,e.i == e.u and "+ " or e.j == e.v and "- " or "! ",key)
    i = stop
  end
  lines(t,i,u,"  ",key)
end

local function hunks(o,a,b,edits)
  local paint,lines = writer(o)
  local n,index = o.context,1
  local sep = o.T and "\t" or ""
  local state = {}
  while index <= #edits do
    local first = edits[index]
    local group,shown = {first},not first.skip
    index = index+1
    -- changes whose context meets share a hunk; an ignored one (-B, -I: skip) belongs to it when it is in the context
    while edits[index] do
      local e,prev = edits[index],group[#group]
      if e.i-prev.u >= (e.skip and n or 2*n+1) then break end
      group[#group+1] = e
      shown = shown or not e.skip
      index = index+1
    end
    local last = group[#group]
    local i,j = math.max(1,first.i-n),math.max(1,first.j-n)
    local u,v = math.min(#a+1,last.u+n),math.min(#b+1,last.v+n)
    local fn = shown and funcline(o,a,i,state)
    if not shown then -- nothing but ignored changes: no hunk
    elseif o.c then
      out("***************"..fn.."\n")
      context(lines,paint,a,group,i,u,true)
      context(lines,paint,b,group,j,v,false)
    else
      out(paint("ln","@@ -"..unified(i,u).." +"..unified(j,v).." @@"..fn).."\n")
      for _,e in ipairs(group) do
        lines(a,i,e.i," "..sep)
        lines(a,e.i,e.u,"-"..sep,"de")
        lines(b,e.j,e.v,"+"..sep,"ad")
        i = e.u
      end
      lines(a,i,u," "..sep)
    end
  end
end

local function columns(o,a,b,edits)
  local tab = o.tab
  local step = o.t and 1 or tab
  local right = (o.width+3+step)//(2*step)*step
  local half = math.max(0,math.min(right-3,o.width-right))
  local mark = (right+half-1)//2
  local function pad(x,y)
    local tabs = o.t and 0 or math.max(0,y//tab-x//tab)
    if tabs > 0 then x = (x//tab+tabs)*tab end
    return ("\t"):rep(tabs)..(" "):rep(y-x)
  end
  local function clip(line)
    local t,col = {},0
    for ch in line:gmatch("[^\n\128-\191][\128-\191]*") do
      local nextcol = ch == "\t" and (col//tab+1)*tab or col+1
      if nextcol > half then break end
      t[#t+1] = ch == "\t" and o.t and pad(col,nextcol) or ch
      col = nextcol
    end
    return table.concat(t),col
  end
  local function row(x,y,m)
    local left,col = clip(x or "")
    local tail = clip(y or "")
    if m then
      left = left..pad(col,mark)..m
      col = mark+1
    end
    if tail ~= "" then left = left..pad(col,right)..tail end
    local newline = (x or ""):find("\n") or (y or ""):find("\n")
    out(left..(newline and "\n" or ""))
  end
  local pos,posb = 1,1
  -- the common lines up to old line STOP: each side its own text (-i, -w: they may differ)
  local function common(stop)
    if o.suppress then return end
    for i=pos,stop-1 do
      if o.left then row(a[i],nil,"(") else row(a[i],b[posb+i-pos]) end
    end
  end
  for _,e in ipairs(edits) do
    if o.M and e.i>pos then out("i"..(e.i-pos)..","..(e.i-pos).."\n") end
    common(e.i)
    if o.M then out("c"..(e.u-e.i)..","..(e.v-e.j).."\n") end
    for k=0,math.max(e.u-e.i,e.v-e.j)-1 do
      local x = e.i+k<e.u and a[e.i+k]
      local y = e.j+k<e.v and b[e.j+k]
      local m = not x and ">" or not y and "<" or "|"
      if x and y and x:sub(-1) ~= "\n" and y:sub(-1) == "\n" then m = "\\"
      elseif x and y and y:sub(-1) ~= "\n" and x:sub(-1) == "\n" then m = "/" end
      row(x,y,m)
    end
    pos,posb = e.u,e.v
  end
  if o.M and #a+1>pos then out("i"..(#a+1-pos)..","..(#a+1-pos).."\n") end
  common(#a+1)
end

return function(o,a,b,edits,label)
  if o.y then return columns(o,a,b,edits) end
  local F = R.need("difffmt")
  if o.ifdef then return F.ifdef(o,a,b,edits) end
  if #edits == 0 then return end
  if o.e then return F.ed(a,b,edits) end
  if o.f then return F.forward(a,b,edits) end
  if o.n then return F.rcs(a,b,edits) end
  local paint,lines = writer(o)
  if o.c or o.u then
    out(paint("hd",(o.c and "*** " or "--- ")..label(1)).."\n"..paint("hd",(o.c and "--- " or "+++ ")..label(2)).."\n")
    return hunks(o,a,b,edits)
  end
  for _,e in ipairs(edits) do
    local op = e.i == e.u and "a" or e.j == e.v and "d" or "c"
    out(paint("ln",range(e.i,e.u)..op..range(e.j,e.v)).."\n")
    lines(a,e.i,e.u,o.T and "<\t" or "< ","de")
    if op == "c" then out("---\n") end
    lines(b,e.j,e.v,o.T and ">\t" or "> ","ad")
  end
end
