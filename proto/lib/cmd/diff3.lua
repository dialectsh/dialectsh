-- SPDX-License-Identifier: MIT
local R = ...
local C = R.need("compare")
local edits = R.need("edits")
local D = R.need("diffopts")
local opt = R.need("../clitools/clilib.opt")
local help = R.pure("gnuhelp")
local out = C.out
-- GNU diff3's long options, in alphabetical order (as an ambiguous abbreviation lists them)
local SPEC = opt.spec {
  {"diff-program", arg = true}, {"3", "easy-only"}, {"e", "ed"}, {"help"}, {"T", "initial-tab"},
  {"L", "label", arg = true}, {"m", "merge"}, {"x", "overlap-only"}, {"A", "show-all"}, {"E", "show-overlap"},
  {"strip-trailing-cr"}, {"a", "text"}, {"v", "version"}, {"X"}, {"i"},
}
local KEY = {["easy-only"] = "3", ed = "e", ["initial-tab"] = "T", merge = "m", ["overlap-only"] = "x",
  ["show-all"] = "A", ["show-overlap"] = "E", ["strip-trailing-cr"] = "R", text = "a", version = "v", i = "i"}

-- Group touching edits in base coordinates. Track the cumulative change in
-- length on each side so every group can be read directly from all three files.
local function groups(t)
  local changes,result = {},{}
  for _,side in ipairs({1,3}) do
    for _,e in ipairs(edits(t[2],t[side])) do
      e.side = side
      changes[#changes+1] = e
    end
  end
  table.sort(changes,function(a,b) return a.i < b.i end)
  local index,delta = 1,{0,0,0}
  while changes[index] do
    local i = changes[index].i
    local u = i
    local start = {i+delta[1],i,i+delta[3]}
    while changes[index] and changes[index].i <= u do
      local e = changes[index]
      u = math.max(u,e.u)
      delta[e.side] = delta[e.side]+(e.v-e.j)-(e.u-e.i)
      index = index+1
    end
    local stop = {u+delta[1],u,u+delta[3]}
    local text = {}
    for k=1,3 do text[k] = table.concat(t[k],"",start[k],stop[k]-1) end
    local odd = text[1] == text[2] and 3 or text[2] == text[3] and 1 or text[1] == text[3] and 2 or 0
    result[#result+1] = {start=start,stop=stop,text=text,odd=odd}
  end
  return result
end

local function address(g,k)
  local i,u = g.start[k],g.stop[k]
  if u == i then return (i-1).."a" end
  if u == i+1 then return i.."c" end
  return i..","..(u-1).."c"
end

local function report(g,t,o)
  out("===="..(g.odd == 0 and "" or g.odd).."\n")
  for _,k in ipairs(g.odd == 2 and {1,3,2} or {1,2,3}) do
    out(k..":"..address(g,k).."\n")
    if k == 3 or g.odd == 0 or k == g.odd or k == 2 and g.odd == 3 then
      for i=g.start[k],g.stop[k]-1 do
        local line = t[k][i]
        out((o.T and "\t" or "  ")..line)
        if line:sub(-1) ~= "\n" then out("\n\\ No newline at end of file\n") end
      end
    end
  end
end

local function replacement(g,o,label)
  local s = g.text
  if g.odd == 1 then return s[1] end
  if g.odd == 3 then return o.x and s[1] or s[3] end
  if o["3"] then return s[1] end
  if o.e or o.x then return s[3] end
  local first = 1
  if g.odd == 2 then
    if o.E then return s[1] end
    first = 2
  end
  local middle = ""
  if first == 1 and not o.E then middle = "||||||| "..label[2].."\n"..s[2] end
  return "<<<<<<< "..label[first].."\n"..s[first]..middle.."=======\n"..s[3]..">>>>>>> "..label[3].."\n",true
end

-- the options and the three files: -> o, f | nil, status
local function parse(S,a)
  local argv = table.move(a,2,#a,1,{})
  local o,f = {L={}},{}
  for row,v in opt.each(SPEC,argv,{posixly = R.get(S,"POSIXLY_CORRECT") ~= nil},f) do
    if not row then return nil,D.usage("diff3",v) end
    local k = row.key
    if k == "label" then
      if #o.L == 3 then return nil,D.usage("diff3",nil,"too many file label options") end
      o.L[#o.L+1] = v
    elseif k == "X" then o.x,o.E = true,true
    elseif KEY[k] then o[KEY[k]] = true
    else o[k] = v or true end
  end
  if o.v or o.help then
    out(o.v and help.version("diff3","GNU diffutils 3.10") or help.text("diff3"))
    return nil,0
  end
  if #f < 3 then return nil,D.usage("diff3",nil,"missing operand after '"..(f[#f] or "diff3").."'") end
  if #f > 3 then return nil,D.usage("diff3",nil,"extra operand '"..f[4].."'") end
  return o,f
end

local function run(S,a)
  local o,f = parse(S,a)
  if not o then return f end
  local t,label,raw = {},{},{}
  for k,path in ipairs(f) do
    local st,e
    if path ~= "-" then st,e = vp.stat(path) end
    if path ~= "-" and not st then
      -- (GNU's diff3 runs diff, which names the file)
      vp.write(2,"diff: "..path..": "..tostring(e).."\ndiff3: subsidiary program 'diff' failed (exit status 2)\n")
      return 2
    end
    local s = C.read(path,vp.open)
    if o.R then s = s:gsub("\r\n","\n") end
    raw[k] = s
    t[k],label[k] = C.lines(s),o.L[k] or path
  end
  if not o.a then
    for _,k in ipairs {1,3} do
      local x,y = raw[2],raw[k]
      if x ~= y and (x:sub(1,8192):find("%z") or y:sub(1,8192):find("%z")) then
        vp.write(2,"diff3: diff failed: Binary files "..f[2].." and "..f[k].." differ\n")
        return 2
      end
    end
  end
  local script = o.e or o.E or o.A or o["3"] or o.x
  local pos,status,commands = 1,0,{}
  for _,g in ipairs(groups(t)) do
    if not o.m and not script then report(g,t,o)
    else
      local text,conflict = replacement(g,o,label)
      if conflict then status = 1 end
      if o.m then
        out(table.concat(t[1],"",pos,g.start[1]-1)..text)
        pos = g.stop[1]
      elseif conflict and (o.A or o.E) then
        -- (GNU's -A and -E bracket MYFILE's lines where they are: an append after them, one before them)
        local tail = text:match("^<<<<<<< [^\n]*\n.-(\n?[|=]......[^\n]*\n.*)$")
        tail = tail:gsub("^\n","")
        local head = text:match("^<<<<<<< [^\n]*\n")
        if g.start[1] == g.stop[1] then
          commands[#commands+1] = (g.start[1]-1).."a\n"..head..tail..".\n"
        else
          commands[#commands+1] = (g.start[1]-1).."a\n"..head..".\n"
          commands[#commands+1] = (g.stop[1]-1).."a\n"..tail..".\n"
        end
      elseif text ~= g.text[1] then
        local addr = address(g,1)
        if text == "" then commands[#commands+1] = addr:sub(1,-2).."d\n"
        else commands[#commands+1] = addr.."\n"..text..".\n" end
      end
    end
  end
  if o.m then out(table.concat(t[1],"",pos)) end
  for i=#commands,1,-1 do out(commands[i]) end
  if o.i and script then out("w\nq\n") end
  return status
end
return {run=run,accepts=function() return true end}
