-- SPDX-License-Identifier: MIT
local R = ...
local dfs = require "dfs"
local C = R.need("compare")
local formats = R.need("patchformats")
local H = R.need("hunks")
local P = R.need("patchopts")

-- Replay a single section for legacy unified syntax and directory-link resolution.
local function native(S,a,input)
  local tmp,saved
  if input then
    tmp = assert(R.opentmp(S,R.get(S,"TMPDIR") or "/tmp",true))
    saved = vp.save(0)
    if not saved or not vp.write(tmp,input) or not vp.seek(tmp,0) or not vp.dup2(tmp,0) then
      vp.close(tmp)
      if saved then vp.close(saved) end
      return 2
    end
    vp.close(tmp)
  end
  local pid,e = vp.spawn("/proc/self/exe",{"dsh","--applet-c",table.unpack(a)},R.utilenv(S,"patch"),nil,nil,true)
  if saved then
    vp.dup2(saved,0)
    vp.close(saved)
  end
  if not pid then error(e,0) end
  return R.waitfor(S,pid)
end

local function strip(name,n)
  if not name or name:find("%z") or name:sub(1,1) == '"' then return end
  if not n then return name:match("[^/]+$") end
  for i=1,n do
    name = name:match("^[^/]*/+(.+)$")
    if not name then return end
  end
  return name
end

-- a name relative to the -d directory; an absolute one as it is
local function join(dir,name)
  return name:sub(1,1) == "/" and name or dir.."/"..name
end

-- A name from the patch must stay below the directory; one given on the command line (trusted) may be absolute, climb
-- with ".." or lead through a linked directory, as GNU's patch takes it.
local function entry(dir,name,create,trusted)
  if not name then return end
  local outside = name:match("^/") or ("/"..name.."/"):find("/../",1,true)
  if trusted and name:find("/",1,true) then
    local file,why,no = dfs.hold(join(dir,name),false)
    -- (missing directories below DIR are made, below)
    if file or outside or no ~= 2 or not create then return file,why end
  end
  if outside then return end
  local top <close>,e = dfs.hold(dir,true)
  if not top then return nil,e end
  local parent
  parent,e = top:dir()
  if not parent then return nil,e end
  for part in name:gmatch("([^/]+)/") do
    if part ~= "." then
      local sub,why = parent:sub(part)
      if not sub and create then
        local child <close> = dfs.hold(part,false,false,parent)
        local made,no
        if child then made,e,no = child:mkdir(511) end
        -- (something is there, no directory or a link: that is the reason)
        if no == 17 then e = why end
        if made then sub = parent:sub(part) end
      end
      parent:close()
      if not sub then return nil,e end
      parent = sub
    end
  end
  local base = name:match("[^/]+$")
  local file = base and dfs.hold(base,false,false,parent)
  parent:close()
  return file
end

-- GNU's words for what cannot be opened, made or removed (WHAT: "open", "create", "remove"): status 2
local function cannot(what,name,e)
  vp.write(2,"patch: **** Can't "..what.." file "..name.." : "..tostring(e or "No such file or directory").."\n")
  return 2
end

local function install(dst,data,mode,exclusive)
  local fd,file,dir = dst:temp(mode)
  if not fd then return false,file end
  local ok,e = vp.write(fd,data)
  if ok then ok,e = dfs.fchmod(fd,mode) end
  local closed,why = dfs.closefd(fd)
  if ok and not closed then ok,e = closed,why end
  if ok then ok,e = dfs.renameh(file,dst,exclusive) end
  if not ok then file:unlink() end
  dir:unlink(true)
  file:close()
  dir:close()
  return ok,e
end

-- DATA as the file NAME, held as DST (nil: E says why): true, or false once the reason is told. DST is asked about
-- first when a policy is set, and nothing is made beside it when that is refused
local function store(name,dst,e,data,mode,exclusive)
  local ok = false
  if dst then ok,e = install(dst,data,mode,exclusive) end
  if not ok then cannot("create",name,e) end
  return ok
end

-- an ed script (-e, or found as one): applied to ORIGFILE, without a message, as GNU's patch has ed do it
local function edscript(o,f,dir,data)
  if not f[1] then
    vp.write(2,"patch: **** ed scripts need a file name to patch\n")
    return 2
  end
  local file <close> = entry(dir,f[1],false,true)
  local st = file and file:stat(true)
  if not st then
    vp.write(2,"patch: **** Can't open file "..f[1].." : No such file or directory\n")
    return 2
  end
  local fd,e = file:open("rN")
  if not fd then return cannot("open",f[1],e) end
  local input = dfs.readall(fd,math.maxinteger)
  dfs.closefd(fd)
  local result = P.ed(data,input or "")
  if not result then
    vp.write(2,"patch: **** malformed ed script\n")
    return 2
  end
  if o.D then return 0 end
  if o.out == "-" then
    vp.write(1,result)
    return 0
  end
  local dst <close>,why = entry(dir,o.out or f[1],true,true)
  return store(o.out or f[1],dst,why,result,st.mode & 511) and 0 or 2
end

local function identity(st)
  if st and st.dev then return st.dev..":"..st.ino end
end

-- GNU's report of a file it cannot find (no terminal to ask on: it skips the patch). LEAD: the lines before the
-- first hunk, AT: that hunk's line in the whole patch
local function notfound(o,lead,at,count)
  C.out("can't find file to patch at input line "..at.."\n")
  C.out(o.p and "Perhaps you used the wrong -p or --strip option?\n"
    or "Perhaps you should have used the -p or --strip option?\n")
  if #lead > 0 then
    C.out("The text leading up to this was:\n--------------------------\n")
    for _,line in ipairs(lead) do C.out("|"..line) end
    C.out("--------------------------\n")
  end
  C.out("File to patch: \nSkip this patch? [y] \nSkipping patch.\n")
  C.out(count.." out of "..count..(count == 1 and " hunk" or " hunks").." ignored\n")
  return 1
end

-- --verbose: what GNU says it found before the first hunk
local KIND = {u = "a unified diff", c = "a new-style context diff", n = "a normal diff"}
local function verbose(lead,format)
  C.out("Hmm...  Looks like "..(KIND[format] or "a diff").." to me...\n")
  if #lead == 0 then return end
  C.out("The text leading up to this was:\n--------------------------\n")
  for _,line in ipairs(lead) do C.out("|"..line) end
  C.out("--------------------------\n")
end

-- the directories of the removed file NAME that are empty now go too, as with GNU's patch
local function prune(dir,name)
  local parent = name:match("^(.+)/[^/]*$")
  while parent do
    local left = dfs.readdir(join(dir,parent))
    if not left or #left > 0 then return end
    local h <close> = entry(dir,parent)
    if not h or not h:unlink(true) then return end
    parent = parent:match("^(.+)/[^/]*$")
  end
end

-- whether a header's time is the epoch, in whatever zone the patch was made: diff -N writes it for a missing file
local function epoch(stamp)
  local day,h,m,s,sign,zh,zm = stamp:match("^(%d+%-%d+%-%d+) (%d%d):(%d%d):(%d%d)%.?0* ([-+])(%d%d)(%d%d)$")
  local days = day == "1970-01-01" and 0 or day == "1969-12-31" and -1
  if not days then return false end
  local offset = (zh*60+zm)*60
  return days*86400+(h*60+m)*60+s == (sign == "-" and -offset or offset)
end

local function section(S,o,f,dir,data,base)
  local function fallback(src)
    local args = {"patch","-d",dir}
    if o.p then args[#args+1] = "-p"..o.p end
    if o.F then args[#args+1] = "-F"..o.F end
    for _,flag in ipairs({"f","s","R","l","u"}) do
      if o[flag] then args[#args+1] = "-"..flag end
    end
    if o.D then args[#args+1] = "--dry-run" end
    if f[1] then
      args[#args+1] = "--"
      args[#args+1] = f[1]
    end
    local path = src and join(dir,src)
    if o.V or path and o.seen[identity(vp.stat(path))] then
      table.insert(args,2,"--no-backup-if-mismatch")
    end
    local status = native(S,args,data)
    if path and status == 0 then
      local key = identity(vp.stat(path))
      if key then o.seen[key] = true end
    end
    return status
  end
  local lines = C.lines(data)
  local function filename(line)
    if epoch(line:match("\t([^\n]+)") or "") then return "/dev/null" end
    return line:match("^... ([^\t\n]+)\t") or line:match("^... (%S+)")
  end
  local old,new,first,action,from,to,gitold,gitnew,format
  for i,line in ipairs(lines) do
    if line:match("^diff %-%-git ") then
      if from or old then return fallback() end
      from,to = line:match("^diff %-%-git (%S+) (%S+)\n$")
    elseif line:match("^rename from ") or line:match("^copy from ") then
      local verb
      verb,gitold = line:match("^(%a+) from (.+)\n$")
      if not verb then return fallback() end
      gitnew = (lines[i+1] or ""):match("^"..verb.." to (.+)\n$")
      if not gitnew then return fallback() end
      action = verb == "rename" and "renamed" or "copied"
    elseif line:match("^%*%*%* ") and (lines[i+1] or ""):match("^%-%-%- ") then
      old,new = filename(line),filename(lines[i+1])
      first,format = i+2,"c"
      break
    elseif f[1] and line:match("^%*%*%*%*%*%*%*%*") then
      old,new,first,format = f[1],f[1],i,"c"
      break
    elseif line:match(formats.command) then
      if not f[1] then return fallback() end
      old,new,first,format = f[1],f[1],i,"n"
      break
    elseif f[1] and line:match("^@@ %-") then
      old,new,first,format = f[1],f[1],i,"u"
      break
    elseif line:match("^%d+,?%d*[acd]\n$") then
      return edscript(o,f,dir,data)
    elseif line:match("^%-%-%- ") and (lines[i+1] or ""):match("^%+%+%+ ") then
      old,new = filename(line),filename(lines[i+1])
      first,format = i+2,"u"
      break
    end
  end
  local lead = first and table.move(lines,1,first-1,1,{}) or {}
  local at = (base or 0)+(first or 1)
  if o.verbose and first then verbose(lead,format) end
  if first then
    if (o.c or o.u or o.n) and not o[format] then
      vp.write(2,"patch: **** Only garbage was found in the patch input.\n")
      return 2
    end
    if format ~= "u" then
      lines = formats.convert(lines,first)
      if not lines then
        vp.write(2,"patch: **** malformed patch\n")
        return 2
      end
      lines = C.lines(table.concat(lines))
      first = 1
    end
  end
  if not first and from and not action then
    if data:match("\nnew file mode %d+") then old,new="/dev/null",to
    elseif data:match("\ndeleted file mode %d+") then old,new=from,"/dev/null" end
  end
  local n = o.p and C.number(o.p)
  if action then
    if not from or not to or f[1] then return fallback() end
    if strip(from,1) ~= gitold or strip(to,1) ~= gitnew then return 1 end
    old,new = from,to
    n = n or 1
  elseif not first and not old then
    if from and data:match("\nnew mode %d+") then old,new=from,to
    else return fallback() end
  end
  local newmode=data:match("\nnew mode ([0-7]+)\n")
  newmode=newmode and tonumber(newmode,8)
  local creating,deleting=old=="/dev/null",new=="/dev/null"
  if creating then old=new end
  if deleting then new=old end
  local hunks = first and H.parse(lines,first)
  if first and not hunks then
    if format == "u" then return fallback() end
    vp.write(2,"patch: **** malformed patch\n")
    return 2
  end
  if old:sub(1,1) == '"' or new:sub(1,1) == '"' then return fallback() end
  if not f[1] then old,new = strip(old,n),strip(new,n) end
  if not old or not new then return notfound(o,lead,at,#(hunks or {})) end
  if not action and not f[1] and old ~= new then
    local a <close> = entry(dir,old)
    local b <close> = entry(dir,new)
    local function rank(name)
      local _,depth = name:gsub("/","")
      return ("%09d%09d%09d"):format(depth,#name:match("[^/]+$"),#name)
    end
    if b and b:stat(true) and (not a or not a:stat(true) or rank(new)<rank(old)) then old=new end
  end
  local src = f[1] or old
  local dest = action and new or src
  hunks = hunks or {}
  if o.R then
    creating,deleting = deleting,creating
    hunks = H.reverse(hunks)
  end
  local named = f[1] ~= nil
  local source <close> = entry(dir,src,false,named)
  local st = source and source:stat(true)
  if st and st.type ~= "f" then return 1 end
  local choice
  if creating and st and st.size ~= 0 then
    choice = H.decision(o,"The next patch would create the file "..src..",\nwhich already exists!")
  elseif deleting and not st then
    choice = H.decision(o,"The next patch would delete the file "..src..",\nwhich does not exist!")
  elseif not creating and not st then
    local add = #hunks > 0
    for _,h in ipairs(hunks) do add = add and h.start == 1 and #h.old == 0 end
    -- (hunks that only add, at line 0, make the file; a named ORIGFILE is patched as empty and fails)
    if add then creating = true
    elseif vp.stat(join(dir,src),true) then return fallback(src)
    elseif not f[1] then return notfound(o,lead,at,#hunks) end
  end
  if choice == "skip" then
    C.out(#hunks.." out of "..#hunks..(#hunks == 1 and " hunk" or " hunks").." ignored\n")
    return 1
  elseif choice == "reverse" then
    creating,deleting = deleting,creating
    hunks = H.reverse(hunks)
  end
  local mode=data:match("new file mode (%d+)")
  local exists = st ~= nil
  st=st or {type="f",mode=mode and tonumber(mode,8) or 420}
  local target <close>,refused = entry(dir,dest,(creating or action) and not o.D,named)
  if not target and refused then return cannot("create",dest,refused) end
  if not target and not (creating and o.D) or action and target:stat(true) then return 1 end
  local input,e=""
  if exists then
    local fd,why = source:open("rN")
    if not fd then return cannot("open",src,why) end
    input,e = dfs.readall(fd,math.maxinteger)
    dfs.closefd(fd)
  end
  if not input then error(e,0) end
  local note = action and " ("..action.." from "..src..")" or ""
  if o.out then note,dest = " (read from "..src..")",o.out end
  if not o.s then C.out((o.D and "checking" or "patching").." file "..dest..note.."\n") end
  local result,rejects,backup,ignored = H.apply(hunks,input,o,choice)
  -- the reject file is held and asked about before anything changes, so a refusal costs nothing
  local rejname = #rejects > 0 and not o.D and o.r ~= "-" and (o.r or dest..".rej")
  local function rejectfile()
    if rejname then return entry(dir,rejname,false,named or o.r ~= nil) end
  end
  local rej <close>,rejwhy = rejectfile()
  if rejname then
    local ok
    if rej then ok,rejwhy = rej:claim() end
    if not ok then return cannot("create",rejname,rejwhy) end
  end
  if o.out and not o.D then
    -- -o: every result goes to OUT, one after the other ("-": standard output); the input stays as it is
    if o.out == "-" then vp.write(1,result)
    else
      o.outdata = (o.outdata or "")..result
      local file <close>,why = entry(dir,o.out,true,true)
      if not store(o.out,file,why,o.outdata,st.mode & 511) then return 2 end
    end
  elseif not o.D then
    local removing = (deleting or o.E and exists) and #rejects==0 and result==""
    local writing = not removing
      and (creating and not exists and #rejects == 0 or action or result ~= input or newmode)
    -- the files this section changes are asked about before the first of them is (lib/rt/cmdguard.lua); the backup is
    -- asked about as it is made, which is first. Missing directories of a new file are made, each asked about, above
    if removing or action == "renamed" then
      local ok,why = source:claim()
      if not ok then return cannot("remove",src,why) end
    end
    if writing then
      local ok,why = target:claim()
      if not ok then return cannot("create",dest,why) end
    end
    if not ignored and not o.seen[identity(st)] and (o.b or backup and not o.V) then
      if not exists then
        if not o.s then C.out("Cannot stat file "..src..", skipping backup\n") end
      else
        local name = P.backupname(o,dir,src)
        local orig <close>,why = entry(dir,name,true,named)
        if not store(name,orig,why,input,st.mode & 511) then return 2 end
      end
    end
    if writing and not store(dest,target,nil,result,(newmode or st.mode) & 511,action ~= nil) then return 2 end
    if removing or action == "renamed" then
      local ok,why = source:unlink()
      if not ok then return cannot("remove",src,why) end
      prune(dir,src)
    end
    if not ignored and target then
      local key = identity(vp.stat(join(dir,dest)))
      if key then o.seen[key] = true end
    end
  end
  if deleting and result ~= "" and not ignored then
    if not o.s then C.out("Not deleting file "..src.." as content differs from patch\n") end
    if #rejects == 0 then return 1 end
  end
  if #rejects == 0 then return 0 end
  local message = #rejects.." out of "..#hunks..(#hunks == 1 and " hunk" or " hunks")..(ignored and " ignored" or " FAILED")
  if rejname then
    local umask = vp.umask(0)
    vp.umask(umask)
    local body = "--- "..old.."\n+++ "..new.."\n"..table.concat(rejects)
    if not store(rejname,rej,nil,body,438&~umask) then return 2 end
    message = message.." -- saving rejects to file "..rejname
  end
  C.out(message.."\n")
  return 1
end

local function run(S,a)
  local o,f = P.parse(S,a)
  if not o then return f end
  local dir = o.d or "."
  local dst = vp.stat(dir)
  if not dst or dst.type ~= "d" then
    vp.write(2,"patch: **** Can't change to directory "..dir.." : "..(dst and "Not a directory"
      or "No such file or directory").."\n")
    return 2
  end
  o.seen = {}
  o.fuzz = math.tointeger(tonumber(o.F or "2"))
  local name = f[2] or o.i or "-"
  local path = name
  if path ~= "-" and path:sub(1,1) ~= "/" then path = dir.."/"..path end
  local ok,data = pcall(C.read,path,vp.open)
  if not ok then
    vp.write(2,"patch: **** Can't open patch file "..name.." : "..tostring(data):gsub("^.-: ","").."\n")
    return 2
  end
  if o.e then return edscript(o,f,dir,data) end
  -- with -o -, what patch says goes to stderr: the patched text has stdout
  local out = C.out
  local restore <close> = setmetatable({},{__close = function() C.out = out end})
  if o.out == "-" then C.out = function(text) vp.write(2,text) end end
  local lines = C.lines(data)
  local start,status,header = 1,0,false
  local function finish(last)
    local result = section(S,o,f,dir,table.concat(lines,"",start,last),start-1)
    status = math.max(status,result)
    start = last+1
  end
  for i,line in ipairs(lines) do
    local nextline,body = lines[i+1] or "",lines[i+2] or ""
    if line:match("^Only in ") then
      if header then finish(i-1) end
      start,header = i+1,false
    elseif line:match("^diff ") then
      if header then finish(i-1) end
      header = line:match("^diff %-%-git ") and "git"
    elseif line:match("^%-%-%- ") and nextline:match("^%+%+%+ ") and body:match("^@@ ")
        or line:match("^%*%*%* ") and nextline:match("^%-%-%- ") and body:match("^%*%*%*%*") then
      if header == "file" then finish(i-1) end
      header = "file"
    elseif line:match(formats.command) then
      header = "file"
    end
  end
  if start <= #lines or start == 1 then finish(#lines) end
  if o.verbose then C.out("done\n") end
  return status
end
return {run=run,accepts=function() return true end}
