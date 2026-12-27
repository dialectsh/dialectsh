-- SPDX-License-Identifier: MIT
local R = ...
local dfs = require "dfs"
local C = R.need("compare")
local H = R.need("hunks")
local P = R.need("patchopts")
local parts = R.need("patchparts")
local quote = R.need("../clitools/clilib.quote")

local NULLDEV = "/dev/null"

-- the last component of NAME | nil: it ends in "/". (Not name:match("[^/]+$"), which reads a long name once for each of
-- its letters)
local function last(name)
  if not name:find("/",1,true) then return name end
  return name:match("^.*/([^/]+)$")
end

-- NAME without its first N directories (nil: the last component alone); nil when nothing is left or it holds a NUL
local function strip(name,n)
  if not name or name == "" or name:find("%z") then return end
  if not n then return last(name) end
  for _=1,n do
    name = name:match("^[^/]*/+(.+)$")
    if not name then return end
  end
  -- (one that ends in "/" names no file)
  return last(name) and name
end

-- a name relative to the -d directory; an absolute one as it is
local function join(dir,name)
  return name:sub(1,1) == "/" and name or dir.."/"..name
end

-- The directory PART of PARENT is a symbolic link: the way below DIR it leads to, without links, or nil when it leads
-- out of DIR. PATH: PARENT's own way below DIR
local function linked(dir,path,part)
  local top,real = vp.realpath(dir),vp.realpath(dir.."/"..path..part)
  if not top or not real then return end
  if top ~= "/" then top = top.."/" end
  return real:sub(1,#top) == top and real:sub(#top+1) or nil
end

-- A name from the patch must stay below the directory, also one that a rename or copy gives beside a named file; one
-- given on the command line (TRUSTED) may be absolute, climb with ".." or lead through a linked directory, as GNU's
-- patch takes it.
local entry
function entry(dir,name,create,trusted)
  if not name then return end
  if #name >= 4096 then return nil,"File name too long",36 end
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
  local path = ""
  for part,rest in name:gmatch("([^/]+)/+()") do
    if part ~= "." then
      local sub,why = parent:sub(part)
      if not sub then
        local st = vp.stat(dir.."/"..path..part,true)
        local real = st and st.type == "l" and linked(dir,path,part)
        if real then
          parent:close()
          return entry(dir,real.."/"..name:sub(rest),create)
        end
      end
      path = path..part.."/"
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

-- a file name as GNU's patch shows it: quoted for the shell when it has a space or another special character
-- (a control character stays as it is)
local function shown(name)
  if name:find("%c") and not name:find("'",1,true) then return "'"..name.."'" end
  return quote.quotef(name,true)
end

-- GNU's words for what cannot be opened, made or removed (WHAT: "open", "create", "remove"): status 2
local function cannot(what,name,e)
  vp.write(2,"patch: **** Can't "..what.." file "..shown(name).." : "..tostring(e or "No such file or directory").."\n")
  return 2
end

-- DATA into the new FILE, open as FD; LINK: a symbolic link to DATA takes its place
local function fill(fd,file,data,mode,link)
  local ok,e = true,nil
  if not link then
    ok,e = vp.write(fd,data)
    if ok then ok,e = dfs.fchmod(fd,mode) end
  end
  local closed,why = dfs.closefd(fd)
  if ok and not closed then ok,e = closed,why end
  if not ok or not link then return ok,e end
  if data:find("%z") then return nil,"Invalid argument" end
  ok,e = file:unlink()
  if ok then ok,e = file:symlink(data) end
  return ok,e
end

local function install(dst,data,mode,exclusive,link)
  local fd,file,dir = dst:temp(mode)
  if not fd then return false,file end
  local ok,e = fill(fd,file,data,mode,link)
  if ok then ok,e = dfs.renameh(file,dst,exclusive) end
  if not ok then file:unlink() end
  dir:unlink(true)
  file:close()
  dir:close()
  return ok,e
end

-- DATA as the file NAME, held as DST (nil: E says why): true, or false once the reason is told. DST is asked about
-- first when a policy is set, and nothing is made beside it when that is refused. LINK: a symbolic link to DATA
local function store(name,dst,e,data,mode,exclusive,link)
  local ok = false
  if dst then ok,e = install(dst,data,mode,exclusive,link) end
  if not ok then cannot("create",name,e) end
  return ok
end

-- the identity of a file, for the ones already patched in this run
local function identity(st)
  if st and st.dev then return st.dev..":"..st.ino end
end

local function counted(n) return n.." out of "..n..(n == 1 and " hunk" or " hunks") end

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
  if count > 0 then C.out(counted(count).." ignored\n") end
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

-- which of the names OLD and NEW a patch to one file means: the one that exists, else the shorter one
local function choose(dir,old,new)
  local a <close> = entry(dir,old)
  local b <close> = entry(dir,new)
  local function rank(name)
    local _,depth = name:gsub("/","")
    return ("%09d%09d%09d"):format(depth,#last(name),#name)
  end
  local first,second = a and a:stat(true),b and b:stat(true)
  if not first == not second then return rank(new) < rank(old) and new or old end
  return second and new or old
end

-- NAME, or nil when it leads out of the directory
local function harmless(name)
  if not name or not name:match("^/") and not ("/"..name.."/"):find("/../",1,true) then return name end
  C.out("Ignoring potentially dangerous file name "..shown(name).."\n")
end

-- the patch P the other way round
local function turn(p)
  p.creating,p.deleting = p.deleting,p.creating
  p.mode,p.oldmode = p.oldmode,p.mode
  p.old,p.new = p.new,p.old
  p.hunks = H.reverse(p.hunks)
end

-- the type of a file that git's MODE names, "l" or "f" (a submodule is patched as a text file, as GNU does it)
local function kind(mode)
  return mode and (mode & 61440 == 40960 and "l" or "f")
end
-- the permissions in MODE | nil: it has none
local function permissions(mode)
  return mode and mode & 61440 == 32768 and mode & 511 or nil
end

-- the names of a patch that renames or copies, into P -> true | nil: it has no two that may be used
local function pair(o,p,head,safe,named)
  local from,to = p.old,p.new
  if o.R then from,to = to,from end
  from,to = named or safe(from),safe(to)
  if not from or not to then return end
  p.src,p.dest = from,to
  p.old,p.new = (o.R and to or from),(o.R and from or to)
  if from == to and p.action == "renamed" then
    -- (the file given, or without -p the last part of both names, is the new name)
    p.note = " (already renamed from "..shown(strip(o.R and head.new or head.old,o.p and C.number(o.p)) or named)..")"
    p.action = nil
  end
  return true
end

-- What the patch with HEAD and HUNKS is to do, as asked with the options O (-p, -R) and the operand NAMED
-- -> {src, dest = the file it reads and the one it writes, given = src is the operand, old, new = the names for a reject
--     file, hunks, creating, deleting, action = "renamed" or "copied", mode = the mode it sets,
--     type = "l" for a symbolic link, "f" for a file or nil: any, retype = the modes of a change of type}
-- | nil, "names" when a rename or copy lacks one: no name is left
local function planned(o,named,dir,head,hunks)
  local old,new = head.old,head.new
  local p = {hunks = hunks, action = head.action, creating = head.creating, deleting = head.deleting, old = old,
    new = new, mode = head.newmode or head.created, oldmode = head.oldmode or head.deleted,
    given = named ~= nil, format = head.format, git = head.git, type = kind(head.created or head.deleted or head.oldmode or head.mode)}
  if head.oldmode and head.newmode and kind(head.newmode) ~= kind(head.oldmode) then p.retype = {head.oldmode,head.newmode} end
  local n = o.p and C.number(o.p)
  local function safe(name) return harmless(strip(name,n)) end
  if p.action then
    if not pair(o,p,head,safe,named) then return nil,"names" end
  else
    local before,after = old == NULLDEV and old,new == NULLDEV and new
    if before then old = new end
    if after then new = old end
    local a,b
    if named then a,b = strip(old,n) or named,strip(new,n) or named
    else
      a = safe(old)
      if new == old then b = a else b = safe(new) end
      a,b = a or b,b or a
      if not a then return end
    end
    p.src = named or a ~= b and choose(dir,a,b) or a
    p.dest = p.src
    p.old,p.new = before or a,after or b
  end
  if o.R then turn(p) end
  return p
end

-- the text of the held file SOURCE, where a LINK leads | nil, why
local function content(source,link)
  if link then return source:readlink() end
  local fd,why = source:open("rN")
  if not fd then return nil,why end
  local data,e = dfs.readall(fd,math.maxinteger)
  dfs.closefd(fd)
  return data,e
end

-- whether the first of HUNKS says that nothing is left of the file ("+0,0"; a normal diff does not, GNU)
local function emptying(p)
  return p.hunks[1] and p.format ~= "n" and parts.empty(p.hunks[1],"new")
end

-- Whether the patch P is to be applied, by whether its file is there (ST: its stat)
-- -> "skip", "reverse" (P is reversed then), "force" or nil: as it is; or "missing"
local function decided(o,p,st)
  local choice
  local function ask(what,state)
    local would = o.R and "The next patch, when reversed, would " or "The next patch would "
    choice = H.decision(o,would..what.." the file "..shown(p.src)..",\nwhich "..state.."!")
  end
  -- (POSIX has no such questions: a file is made only where there is none, and none is removed)
  local empties = p.deleting or emptying(p)
  if o.posix and st and (p.creating and st.size ~= 0 or empties) then return p.creating and "force" or nil end
  if p.creating and st and st.size ~= 0 then ask("create","already exists")
  elseif empties and not st then ask("delete","does not exist")
  elseif empties and st.size == 0 and #p.hunks > 0 then ask("empty out","is already empty")
  elseif not p.creating and not st then
    -- (a first hunk that only adds, at line 0, makes the file; a named ORIGFILE is patched as empty and fails)
    local h = p.hunks[1]
    if h and h.start == 1 and #h.old == 0 then p.creating = true
    elseif not p.given then return "missing" end
  end
  if choice == "reverse" then turn(p) end
  return choice
end

-- the permissions of a new file that no patch names
local function newmode()
  local umask = vp.umask(0)
  vp.umask(umask)
  return 438 & ~umask
end

-- The reject file of P is held and asked about before anything changes, so a refusal costs nothing.
-- -> its name and the held file, false: none is to be written | nil once the reason is told
local function rejectfile(o,p,dir)
  if o.D or o.r == "-" then return false end
  local name = o.r or (o.out or p.dest)..".rej"
  local file,why = entry(dir,name,false,o.r or o.out or p.given and p.dest == p.src)
  local ok
  if file then ok,why = file:claim() end
  if ok then return name,file end
  if file then file:close() end
  cannot("create",name,why)
end

-- the hunks REJECTS of P go to the file held as FILE, after those of the patches before that go to the same NAME, and
-- the message says so. WHAT: "FAILED" or "ignored"
local function rejected(o,p,rejects,what,name,file)
  local message = #rejects.." out of "..counted(#p.hunks):match("%d+ hunks?$").." "..what
  if name then
    local body = (o.rejects[name] or "").."--- "..p.old.."\n+++ "..p.new.."\n"..table.concat(rejects)
    if not store(name,file,nil,body,newmode()) then return 2 end
    o.rejects[name] = body
    message = message.." -- saving rejects to file "..shown(name)
  end
  C.out(message.."\n")
  return 1
end

-- all of the patch P is rejected, for the reason WHY -> status
local function refused(o,p,dir,why)
  C.out("File "..why.."\n")
  if #p.hunks == 0 then return 1 end
  local name,held = rejectfile(o,p,dir)
  if name == nil then return 2 end
  local file <close> = held
  local rejects = {}
  for i,h in ipairs(p.hunks) do rejects[i] = h.raw end
  return rejected(o,p,rejects,"ignored",name,file)
end

-- the result of a patch with -o: every one goes to the same place, one after the other; the input stays as it is
local function output(o,dir,result,mode)
  if o.out == "-" then
    vp.write(1,result)
    return true
  end
  o.outdata = (o.outdata or "")..result
  local file <close>,why = entry(dir,o.out,true,true)
  return store(o.out,file,why,o.outdata,mode)
end

-- git's patches all speak of the files as they were before the first: "copy from A" after a change to A means the old A,
-- and "rename from A" after another file was renamed to A too. O.old keeps the text and mode of every file that such a
-- patch changed, O.made the names that a rename or copy has given to another file. Text between two patches (the next
-- message of a series) starts anew.
local function original(o,p)
  local kept = p.git and o.old[p.src]
  if kept and (p.action == "copied" or p.action and o.made[p.src]) then return kept end
end
local function remember(o,p,s)
  if not p.git then return end
  if s.st and not o.old[p.src] then o.old[p.src] = {type=s.st.type,size=#s.input,mode=s.st.mode,text=s.input} end
  if p.action then o.made[p.dest] = true end
end

-- The backup of the file NAME (TRUSTED: the operand), which held TEXT and had MODE; LINK: a symbolic link to TEXT
-- -> true | nil once the reason is told
local function backup(o,dir,trusted,name,text,mode,link)
  local copy = P.backupname(o,dir,name)
  local file <close>,why = entry(dir,copy,true,trusted)
  return store(copy,file,why,text,mode & 511,false,link) or nil
end
-- The backups that P asks for: of the file it changes and of the name a rename or copy makes. A file that P makes or
-- removes and that is not there has an empty one, like GNU's
local function backups(o,p,dir,s,made)
  if p.action ~= "copied" then
    if s.st or made or p.creating or p.deleting then
      if not backup(o,dir,p.given,p.src,s.input,s.st and s.mode or 420,s.st and s.link) then return end
    elseif not o.s then C.out("Cannot stat file "..shown(p.src)..", skipping backup\n") end
  end
  local there = p.action and o.old[p.dest]
  return not p.action or backup(o,dir,false,p.dest,there and there.text or "",there and there.mode or 420,
    there and there.type == "l")
end

-- The result of an ed script for the file NAME, held as FILE (ST: its stat, nil: it is new), which had the text INPUT
-- -> status
local function edited(o,dir,name,trusted,file,st,input,result)
  if o.b and not o.out and not (st and o.seen[identity(st)]) then
    if not backup(o,dir,trusted,name,input,st and st.mode or 420) then return 2 end
  end
  if result == "" and st and o.E and not o.out then
    local ok,why = file:claim()
    if ok then ok,why = file:unlink() end
    if not ok then return cannot("remove",name,why) end
    prune(dir,name)
    return 0
  end
  -- (the file that was read is the one replaced; a new one does not replace what appeared meanwhile)
  local output = o.out or not st and name
  local made <close>,why = entry(dir,output,true,trusted or o.out ~= nil)
  return store(o.out or name,not output and file or made,why,result,(st and st.mode or newmode()) & 511,
    not st and not o.out) and 0 or 2
end

-- an ed script (-e, or found as one): applied to the file NAME (TRUSTED: given on the command line), without a message,
-- as GNU's patch has ed do it. A file given that is not there is an empty one -> status | nil: it was not given
local function edscript(o,name,dir,data,trusted)
  if not name then
    vp.write(2,"patch: **** ed scripts need a file name to patch\n")
    return 2
  end
  local file <close> = entry(dir,name,false,trusted)
  local st = file and file:stat(true)
  if st and st.type ~= "f" then
    C.out("File "..shown(name).." is not a regular file -- refusing to patch\n")
    return 1
  end
  if not st and not trusted then return end
  local input = ""
  if st then
    local fd,e = file:open("rN")
    if not fd then return cannot("open",name,e) end
    input,e = dfs.readall(fd,math.maxinteger)
    dfs.closefd(fd)
    if not input then return cannot("open",name,e) end
  end
  local result = P.ed(data,input)
  if not result then
    vp.write(2,"patch: **** malformed ed script\n")
    return 2
  end
  if o.D then return 0 end
  if o.out == "-" then
    vp.write(1,result)
    return 0
  end
  return edited(o,dir,name,trusted,file,st,input,result)
end

-- The files of P get the result R of its hunks: {result, rejects = their number, backup = one is due}.
-- S: {source, target = the held files, st = the stat of the first (nil: it is new), input = its text, link = they are
-- symbolic links, mode} -> true | nil once the reason is told
local function change(o,p,dir,s,r)
  local removing = r.result == "" and (o.E or p.deleting and not o.posix)
  local writing = not removing
    and (p.creating and not s.st and r.rejects == 0 or p.action or r.result ~= s.input or p.mode)
  local leaving = s.st and (removing or p.action == "renamed" and not o.made[p.src])
  -- the files this section changes are asked about before the first of them is (lib/rt/cmdguard.lua); the backup is
  -- asked about as it is made, which is first. Missing directories of a new file are made, each asked about, before
  if leaving then
    local ok,why = s.source:claim()
    if not ok then return cannot("remove",p.src,why) and nil end
  end
  if writing then
    local ok,why = s.target:claim()
    if not ok then return cannot("create",p.dest,why) and nil end
  end
  if not o.seen[identity(s.st)] and (o.b or r.backup and not o.V) then
    if not backups(o,p,dir,s,r.result ~= "") then return end
  end
  if writing and not store(p.dest,s.target,nil,r.result,permissions(p.mode) or s.mode & 511,s.fresh,s.link) then return end
  if leaving then
    local ok,why = s.source:unlink()
    if not ok then return cannot("remove",p.src,why) and nil end
    p.left = true
  end
  if s.target then
    local key = identity(vp.stat(join(dir,p.dest),true))
    if key then o.seen[key] = true end
  end
  return true
end

-- a rename that was made before: the file has its new name, and only the hunks are left to apply -> the file | nil
local function renamedbefore(p,dir)
  if p.action ~= "renamed" then return end
  local file = entry(dir,p.dest)
  if file and file:stat(true) then
    p.note = " (already renamed from "..p.src..")"
    p.src,p.action,p.given = p.dest,nil,false
    return file
  end
  if file then file:close() end
end

-- a patch that makes something else of the file than it is: GNU's refusal
local function retyped(p)
  C.out(("File %s: can't change file type from 0%o to 0%o.\n"):format(shown(p.src),(p.retype[1] or 0)&61440,(p.retype[2] or 0)&61440))
  if #p.hunks > 0 then C.out(counted(#p.hunks).." ignored\n") end
  return 1
end

-- Apply the patch P -> status
local function patch(o,p,dir,lead,at)
  local first <close> = entry(dir,p.src,false,p.given)
  local source = first
  local kept = original(o,p)
  local st = kept or source and source:stat(true)
  local moved <close> = not st and renamedbefore(p,dir) or nil
  if moved then source,st = moved,moved:stat(true) end
  if p.retype and st then return retyped(p) end
  if st and st.type ~= (p.type or "f") then return refused(o,p,dir,shown(p.src).." is not a "
    ..(p.type == "l" and "symbolic link" or "regular file").." -- refusing to patch") end
  local choice = decided(o,p,st)
  if choice == "missing" then return notfound(o,lead,at,#p.hunks) end
  if choice == "skip" then
    if #p.hunks > 0 then C.out(counted(#p.hunks).." ignored\n") end
    return 1
  end
  local target <close>,no = entry(dir,p.dest,(p.action or not st) and not o.D and not o.out,
    p.given and p.dest == p.src)
  if not target and not o.out and (no or not o.D) then return cannot("create",p.dest,no) end
  local there = p.action and target and target:stat(true)
  if there then
    if there.type ~= (p.type or "f") or not o.leaving[p.dest] then
      return refused(o,p,dir,shown(p.dest).." already exists -- refusing to replace it by "..shown(p.src))
    end
    if not o.old[p.dest] then o.old[p.dest] = {type=there.type,size=there.size,mode=there.mode,
      text=content(target,there.type == "l")} end
  end
  local input,why = kept and kept.text or "",nil
  if st and not kept then
    input,why = content(source,st.type == "l")
    if not input then return cannot("open",p.src,why) end
  end
  local note = p.note or o.out and " (read from "..p.src..")" or p.action and " ("..p.action.." from "..p.src..")" or ""
  if not o.s then C.out((o.D and "checking" or "patching")..(p.type == "l" and " symbolic link " or " file ")
    ..shown(o.out or p.dest)..note.."\n") end
  local result,rejects,backup,ignored,turned = H.apply(p.hunks,input,o,choice,p.deleting)
  if turned then turn(p) end
  local rejname,held = false,nil
  if #rejects > 0 then
    rejname,held = rejectfile(o,p,dir)
    if rejname == nil then return 2 end
  end
  local rejfile <close> = held
  local mode = st and st.mode or newmode()
  if o.out then
    if not o.D and not output(o,dir,ignored and "" or result,mode & 511) then return 2 end
  elseif not o.D and not ignored then
    local files = {source=source,target=target,st=st,mode=mode,input=input,fresh=p.action and not there,
      link=p.type == "l"}
    local outcome = {result=result,rejects=#rejects,backup=backup}
    if not change(o,p,dir,files,outcome) then return 2 end
    remember(o,p,files)
  end
  if p.deleting and result ~= "" and not ignored and not o.posix then
    if not o.s then C.out("Not deleting file "..shown(p.src).." as content differs from patch\n") end
    if #rejects == 0 then return 1 end
  end
  local status = #rejects == 0 and 0 or rejected(o,p,rejects,ignored and "ignored" or "FAILED",rejname,rejfile)
  if p.left then prune(dir,p.src) end
  return status
end

-- one PART of the input LINES (see lib/rt/patchparts.lua) -> status
local function section(o,named,dir,lines,part)
  local head,hunks = part.head,part.hunks
  if part.lost then
    C.out("The hunk at input line "..part.lost.." belongs to no patch -- ignored\n")
    return 1
  end
  if head.ed then
    local name = named or harmless(strip(head.old,o.p and C.number(o.p)))
    return edscript(o,name,dir,table.concat(lines,"",head.ed),named)
      or notfound(o,table.move(lines,part.from,head.ed-1,1,{}),head.ed,0)
  end
  local lead = table.move(lines,part.from,head.first and head.first-1 or part.at,1,{})
  if o.verbose and head.first then verbose(lead,head.format) end
  if part.why then
    vp.write(2,"patch: **** "..part.why.."\n")
    return 2
  end
  if head.cr and not o.s then C.out("(Stripping trailing CRs from patch; use --binary to disable.)\n") end
  local p,why = planned(o,named,dir,head,hunks)
  if why then
    C.out("Cannot "..(head.action == "renamed" and "rename" or "copy").." file without two valid file names\n")
    if #hunks > 0 then C.out(counted(#hunks).." ignored\n") end
    return 1
  end
  if not p then return notfound(o,lead,part.at,#hunks) end
  if head.binary then
    C.out("File "..shown(p.dest)..": git binary diffs are not supported.\n")
    return 1
  end
  -- (text between two patches of git's: the next message of a series)
  if head.apart then o.old,o.made = {},{} end
  return patch(o,p,dir,lead,part.at)
end

local function middle() C.out("patch unexpectedly ends in middle of line\n") end

-- the lines of the patch file DATA. A last one without a newline is told and is not there, as in GNU (a context line lost
-- that way is a blank one then); but one like "\ No newline at end of file" may count (H.ended): it stays as it is
local function whole(data)
  local lines = C.lines(data)
  local final = lines[#lines]
  if final and final:sub(-1) ~= "\n" and final:sub(1,1) ~= "\\" then
    lines[#lines] = nil
    middle()
  end
  return lines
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
  if o.posix and not o.B then o.V = true end
  local name = f[2] or o.i or "-"
  local path = name
  if path ~= "-" and path:sub(1,1) ~= "/" then path = dir.."/"..path end
  local ok,data = pcall(C.read,path,vp.open)
  if not ok then
    if type(data) == "table" then error(data,0) end -- a signal
    vp.write(2,"patch: **** Can't open patch file "..name.." : "..tostring(data):gsub("^.-: ","").."\n")
    return 2
  end
  -- with -o -, what patch says goes to stderr: the patched text has stdout
  local out = C.out
  local restore <close> = setmetatable({},{__close = function() C.out = out end})
  if o.out == "-" then C.out = function(text) vp.write(2,text) end end
  local lines = whole(data)
  if o.e and #lines > 0 then return edscript(o,f[1],dir,table.concat(lines),true) end
  o.old,o.made,o.rejects = {},{},{}
  local list,after = {},1
  if not o.e then list,after = parts.read(o,lines,f[1] ~= nil) end
  -- (no hunk took it)
  if after == #lines and H.ended(lines[after]) then middle() end
  o.leaving = parts.renamed(list,o.R)
  local status
  for _,part in ipairs(list) do
    status = math.max(status or 0,section(o,f[1],dir,lines,part))
    -- (an error ends the program, as GNU's: what follows is not applied)
    if status == 2 then return 2 end
  end
  if data ~= "" and not status then
    vp.write(2,"patch: **** Only garbage was found in the patch input.\n")
    return 2
  end
  if o.verbose then C.out("done\n") end
  return status or 0
end
return {run=run,accepts=function() return true end}
