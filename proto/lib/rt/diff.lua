-- SPDX-License-Identifier: MIT
local C = R.need("compare")
local edits = R.need("edits")
local render = R.need("diffout")
local dfs = require "dfs"
local D = R.need("diffopts")

local function keys(o,t)
  local result = {}
  for i,s in ipairs(t) do
    if o.i then s = s:lower() end
    if o.E then s = D.expand(s,o.tab) end
    if o.w then s = s:gsub("%s","")
    elseif o.b or o.Z then
      s = (s:match("^.*[^ \t\n]") or "")..(s:sub(-1) == "\n" and "\n" or "")
      if o.b then s = s:gsub("[ \t]+"," ") end
    end
    result[i] = s
  end
  return result
end

-- the time in a header: GNU's -c shows it as ctime does, -u with nanoseconds and the zone; both show the bare number of
-- seconds when its year does not fit the C library's (os.date raises an error then). path: the file, "-" standard input
local function stamp(st,path,o)
  local exact = st and dfs.stat(path == "-" and "/dev/fd/0" or path,o.noderef)
  local sec,ns = exact and exact.mtime_s or 0,(".%09d"):format(exact and exact.mtime_n or 0)
  local known,zone = pcall(os.date,"%z",sec)
  if not known then return sec..ns end
  if o.c then return os.date("%a %b %e %H:%M:%S %Y",sec) end
  return os.date("%Y-%m-%d %H:%M:%S",sec)..ns.." "..zone
end

-- -B and -I ignore a change whose lines (old and new) are all blank or all match. -> the changes left, and those to
-- print: -c and -u get every one (e.skip marks the ignored), as one inside a hunk is shown (lib/rt/diffout.lua)
local function ignorable(o,a,b,changes)
  if not o.B and #o.Iere == 0 then return changes,changes end
  local function skip(line)
    local text = line:gsub("\n$","")
    if o.B and text:match("^%s*$") then return true end
    for _,re in ipairs(o.Iere) do
      if vp.regex(re,text) then return true end
    end
    return false
  end
  local kept = {}
  for _,e in ipairs(changes) do
    local all = true
    for i=e.i,e.u-1 do all = all and skip(a[i]) end
    for j=e.j,e.v-1 do all = all and skip(b[j]) end
    if all then e.skip = true else kept[#kept+1] = e end
  end
  return kept,(o.c or o.u) and #kept > 0 and changes or kept
end

local function compare(o,path,stat,header)
  local function label(i)
    return o.L[i] or path[i].."\t"..stamp(stat[i],path[i],o)
  end
  local function read(i)
    if not stat[i] and path[i] ~= "-" then return "" end
    local s = C.read(path[i],vp.open)
    if o.R then s = s:gsub("\r\n","\n") end
    return s
  end
  local x = read(1)
  local y = path[1] == path[2] and x or read(2)
  local binary = not o.a and (x:sub(1,8192):find("%z") or y:sub(1,8192):find("%z"))
  local a,b,changes
  local different = x ~= y
  if not binary and (different or o.y or o.ifdef) then
    a,b = C.lines(x),C.lines(y)
    local kept
    kept,changes = ignorable(o,a,b,edits(keys(o,a),keys(o,b),o.H))
    different = #kept > 0
  end
  local pair = (o.L[1] or path[1]).." and "..(o.L[2] or path[2])
  if different and (binary or o.q) then
    C.out((o.q and "Files " or "Binary files ")..pair.." differ\n")
  elseif different or (o.y or o.ifdef) and not binary and not o.q then
    if header then C.out(header.." "..(o.L[1] or path[1]).." "..(o.L[2] or path[2]).."\n") end
    o.names = {o.L[1] or path[1], o.L[2] or path[2]}
    if o.o then return R.need("sdiff_merge")(o,a,b,changes) end
    render(o,a,b,changes,label)
  end
  if not different and o.o then return R.need("sdiff_merge")(o,C.lines(x),C.lines(y),{}) end
  if not different and o.s then C.out("Files "..pair.." are identical\n") end
  return different and 1 or 0
end

local function children(dir,st,names)
  local own = {}
  if not st then return own end
  local list,e = dfs.readdir(dir)
  if not list then error(dir..": "..e,0) end
  for _,entry in ipairs(list) do names[entry[1]],own[entry[1]] = true,true end
  return own
end

local TYPE = {d = "directory", l = "symbolic link", p = "fifo", s = "socket", c = "character special file",
  b = "block special file"}
local function kind(st)
  return TYPE[st.type] or st.size == 0 and "regular empty file" or "regular file"
end
-- two files that are not compared by what is in them (names: the labels, of the operands only): 1
local function unlike(names,stat)
  C.out(("File %s is a %s while file %s is a %s\n"):format(names[1],kind(stat[1]),names[2],kind(stat[2])))
  return 1
end
-- an error in a comparison that goes on: 2
local function trouble(path,e)
  C.tell("diff: "..path..": "..tostring(e).."\n")
  return 2
end
-- a comparison inside a directory: a file or directory that cannot be read is told, and the others are still compared
local function attempt(f,...)
  local ok,r = pcall(f,...)
  if ok then return r end
  if type(r) ~= "string" or r:find("^standard output: ") then error(r,0) end
  C.tell("diff: "..r.."\n")
  return 2
end
-- --no-dereference, one of the two a symbolic link: alike when both are, with the same target
local function links(o,path,stat,names)
  for i=1,2 do
    -- (-N: a link has no empty counterpart, GNU says so)
    if not stat[i] then return trouble(path[i],vp.strerror(2)) end
  end
  if stat[1].type ~= stat[2].type then return unlike(names,stat) end
  local target = {}
  for i=1,2 do
    local t,e = dfs.readlink(path[i])
    if not t then return trouble(path[i],e) end
    target[i] = t
  end
  if target[1] ~= target[2] then
    C.out("Symbolic links "..path[1].." and "..path[2].." differ\n")
    return 1
  end
  if o.s then C.out("Files "..names[1].." and "..names[2].." are identical\n") end
  return 0
end

local function excluded(patterns,name)
  for _,p in ipairs(patterns) do
    if vp.fnmatch(p,name) then return true end
  end
end

local function walk(o,path,stat,header,parents)
  local set,order,active,own = {},{},{},{{},{}}
  for i=1,2 do
    if stat[i] then
      local key = stat[i].dev..":"..stat[i].ino
      if parents[key] then error("recursive directory loop: "..path[i],0) end
      active[key] = true
      own[i] = children(path[i],stat[i],set)
    end
  end
  for key in pairs(active) do parents[key] = true end
  for name in pairs(set) do
    if not excluded(o.x or {},name) then order[#order+1] = name end
  end
  table.sort(order)
  local status = 0
  for _,name in ipairs(order) do
    local p,s,d,result = {},{},{},nil
    local one = not own[1][name] and 2 or not own[2][name] and 1
    local plain = true
    for i=1,2 do
      local e
      p[i] = path[i]:gsub("/$","").."/"..name
      s[i],e = vp.stat(p[i],o.noderef)
      d[i] = s[i] and s[i].type == "d"
      plain = plain and (not s[i] or s[i].type == "f" or s[i].type == "l")
      -- (there, but not to be looked at: a dangling link; not when it is only told as the one that is there)
      if own[i][name] and not s[i] and not (one and not (o.N or o.P and one == 2)) then result = trouble(p[i],e) end
    end
    -- (a FIFO, a socket or a device is never opened here, nor compared with a missing file, GNU)
    if result then -- told
    elseif one and (not (o.N or o.P and one == 2) or not plain and not d[one]) then
      C.out("Only in "..path[one]..": "..name.."\n")
      result = 1
    elseif not plain and s[1] and s[2] and not (d[1] and d[2]) then result = unlike(p,s)
    elseif d[1] or d[2] then
      if o.r then result = attempt(walk,o,p,s,header,parents)
      else C.out("Common subdirectories: "..p[1].." and "..p[2].."\n") end
    elseif s[1] and s[1].type == "l" or s[2] and s[2].type == "l" then result = links(o,p,s,p)
    else result = attempt(compare,o,p,s,header) end
    status = math.max(status,result or 0)
  end
  for key in pairs(active) do parents[key] = nil end
  return status
end

-- one comparison of the operands p (two paths): -> status
local function pair(o,p)
  local stat = {}
  local function lookup(i)
    if p[i] == "-" then return end
    local st,e,no = vp.stat(p[i],o.noderef)
    if not st and not ((o.N or o.P and i == 1) and no == 2) then
      -- (sdiff: GNU's runs diff, which names the file)
      if o.side then
        C.tell("diff: "..p[i]..": "..tostring(e).."\n")
        error({k = "exit", n = 2},0)
      end
      error(p[i]..": "..e,0)
    end
    stat[i] = st
    return st and st.type == "d"
  end
  -- (two missing files are an error even with -N or -P)
  if (o.N or o.P) and p[1] ~= "-" and p[2] ~= "-" and not vp.stat(p[1],o.noderef)
      and not vp.stat(p[2],o.noderef) then
    for i=1,2 do
      local _,e = vp.stat(p[i],o.noderef)
      C.tell("diff: "..p[i]..": "..tostring(e).."\n")
    end
    return 2
  end
  local x,y = lookup(1),lookup(2)
  if o.J and (x or y) then error(p[x and 1 or 2]..": Is a directory",0) end
  if x and y then
    return walk(o,p,stat,("diff "..table.concat(o.opts," ")):gsub(" $",""),{})
  elseif x or y then
    local i = x and 1 or 2
    p[i] = p[i].."/"..p[3-i]:match("[^/]+$")
    lookup(i)
  end
  if stat[1] and stat[1].type == "l" or stat[2] and stat[2].type == "l" then
    for i=1,2 do
      if p[i] == "-" then stat[i] = vp.stat("/dev/fd/0") end
    end
    return links(o,p,stat,{o.L[1] or p[1],o.L[2] or p[2]})
  end
  return compare(o,p,stat)
end

return function(S,a)
  local side = a[1] == "sdiff"
  local o,p = D.parse(S,a)
  if not o then return p end
  local style = o.style
  o.c,o.u,o.y,o.e,o.n,o.f = style == "context",style == "unified",style == "side",style == "ed",style == "rcs",
    style == "forward"
  o.ifdef = style == "ifdef"
  if side then
    o.y,o.side,o.o = true,true,o.output
    -- --diff-program: the program must be there; the comparison is still ours (the same normal diff GNU sdiff reads)
    local prog = o["diff-program"]
    if prog and not (prog:find("/",1,true) and vp.stat(prog) or not prog:find("/",1,true) and R.which(S,prog)) then
      vp.write(2,"sdiff: "..prog..": No such file or directory\n")
      return 2
    end
  end
  if o.M then o.y = true end
  o.suppress,o.left = o.S,o.l
  o.context = o.context or 3
  o.H = o["horizon-lines"]
  o.width,o.tab = o.width or 130,o.tabsize or 8
  o.Iere,o.Fere = {},{}
  for _,re in ipairs(o.I) do o.Iere[#o.Iere+1] = D.ere(re) end
  for _,re in ipairs(o.F) do o.Fere[#o.Fere+1] = D.ere(re) end
  local from,to = o["from-file"],o["to-file"]
  if from or to then
    local status = 0
    return C.gathered(function()
      for _,name in ipairs(p) do
        status = math.max(status,pair(o,from and {from,name} or {name,to}))
      end
      return status
    end)
  end
  -- (sdiff -o asks: what it shows is there before it reads the answer)
  if o.o then return pair(o,p) end
  return C.gathered(pair,o,p)
end
