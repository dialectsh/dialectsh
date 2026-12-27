-- SPDX-License-Identifier: MIT
-- Python imports dbm.dumb for file-backed dictionary storage.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local dfs = R.dfs()
local ENOENT,EINTR,EISDIR,EINVAL,ETIMEDOUT = 2,4,21,22,110
local RDWR_CREAT = 66
-- EPERM, EACCES, EBUSY (a mount point) and EROFS: the directory takes no new file, or not in place of this one
local unwritable = {[1]=true,[13]=true,[16]=true,[30]=true}
local LOCK_SECONDS = 30
local BUSY_TRIES = 20
-- insist(f, ...): the results of f(...), called again when a signal interrupted it (file systems such as FUSE and NFS can
-- do that with every call). The signal's handler runs later, so nothing it raises comes in the middle of a save. Only
-- for calls that can be repeated as they are, and that do not fail just because a signal waits for its handler
local function insist(f,...)
  local value,msg,num
  for _=1,1000 do
    value,msg,num=f(...)
    if value or num~=EINTR then break end
  end
  return value,msg,num
end
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local osmod=P.import_module("os",0)
  local files,restart=R.need("python/oshost").new(P),R.need("python/restart")(P)
  local ns={__module__="dbm.dumb"}
  local cls=P.class("_Database",{},ns)
  G.error=B.OSError
  local function bytes(x)
    if type(x)=="string" then return P.bytes(x) end
    if P.kind(x)=="bytes" then return x end
    P.fail("TypeError","keys and values must be bytes or strings")
  end
  local function data(x,write)
    if not x.items then P.fail("OSError","DBM object has already been closed") end
    if write and x.readonly then P.fail("OSError","The database is opened for reading only") end
    return x.items
  end
  local function timeout(x)
    files.check(x.path..".dat",nil,nil,vp.strerror(ETIMEDOUT),ETIMEDOUT)
  end
  -- Lets other programs and threads go on for a moment
  local function pause(seconds)
    local threads=restart.threads()
    if threads then threads.sleep(seconds) else vp.sleep(seconds) end
    restart.interrupted()
  end
  -- One writer at a time: a lock on the open .dat, let go when what this returns is closed. A file system without
  -- such locks goes without; a holder that does not end (stopped, say) makes it an error after LOCK_SECONDS
  local function locked(x)
    local fd,deadline=H.method(x.data,"fileno"),vp.now()+LOCK_SECONDS
    local taken=vp.outputlock(fd,true)
    while taken==false do
      if vp.now()>deadline then timeout(x) end
      pause(0.01)
      taken=vp.outputlock(fd,true)
    end
    return setmetatable({},{__close=function()
      -- (false: interrupted)
      for _=1,taken and 1000 or 0 do
        if vp.outputlock(fd,false)~=false then break end
      end
    end})
  end
  -- Whether two results of dfs.fstat2 are the same file with nothing written in between
  local function unchanged(a,b)
    for _,fact in ipairs({"dev","ino","size","mtime","mtime_ns"}) do
      if a[fact]~=b[fact] then return false end
    end
    return true
  end
  -- Writes text at the position fd is at. (not through the stream: no other thread runs in between. An interrupted
  -- write says how much it wrote)
  local function put(check,fd,text)
    local at=0
    while at<#text do at=at+check(insist(vp.writesome,fd,text,at)) end
  end
  -- All that fd has from its position on. (dfs.readall gives up when a signal waits for its handler; an interrupted
  -- vp.read has read nothing)
  local function rest(check,fd)
    local parts={}
    repeat
      parts[#parts+1]=check(restart.call(vp.read,fd,1<<20))
    until parts[#parts]==""
    return table.concat(parts)
  end
  -- What a line of an index says: the key as it is written there, the position and the length of its value; nil: that is
  -- no such line, or it names bytes behind the end of .dat
  local function entry(line,size)
    local key,pos,len=line:match("^(.+), %((%d+), (%d+)%)$")
    pos,len=math.tointeger(tonumber(pos)),math.tointeger(tonumber(len))
    if key and pos and len and pos<=size and len<=size-pos then return key,pos,len end
  end
  -- The blocks of 512 bytes that an index names; nil: it cannot be read
  local function named(text,size)
    local used={}
    for line in (text or "?"):gmatch("[^\r\n]+") do
      local key,pos,len=entry(line,size)
      if not key then return nil end
      for block=pos//512,(pos+len-1)//512 do used[block]=true end
    end
    return used
  end
  -- What the handle holds now: a list of {name =, value =, text = the key as the index has it}
  local function contents(x)
    local list={}
    for key in P.iter(x.items) do
      list[#list+1]={name=P.buffer(key),value=P.buffer(P.get(x.items,key)),text=P.repr(key):sub(2)}
    end
    return list
  end
  -- Writes values, each from a block on that the index on disk (text) does not name: what it names stays readable until
  -- there is a new one. When it cannot be read, they go behind the end of .dat, which has size bytes. ours: this handle
  -- wrote or read what is on disk, so values that did not change stay where they are.
  -- x.places: {[key] = {value, position}}, what the index says that this handle last read or wrote.
  -- -> the places for the new index
  local function store(x,fd,list,ours,text,size)
    local function check(...) return files.check(x.path..".dat",nil,...) end
    local used,free,places=named(text,size),0,{}
    if not used then used,free={},(size+511)//512 end
    -- the first of n free blocks
    local function room(n)
      local first=free
      while free<first+n do
        if used[free] then first=free+1 end
        free=free+1
      end
      return first*512
    end
    for _,item in ipairs(list) do
      local v=item.value
      local place=ours and x.places[item.name]
      if not place or place[1]~=v then
        place={v,v=="" and 0 or room((#v+511)//512)}
        if v~="" then
          check(insist(vp.seek,fd,place[2],"set"))
          put(check,fd,v)
        end
      end
      places[item.name]=place
    end
    check(insist(dfs.fdatasync,fd))
    return places
  end
  local function indextext(list,places)
    local lines={}
    for _,item in ipairs(list) do
      lines[#lines+1]=string.format("%s, (%d, %d)\n",item.text,places[item.name][2],#item.value)
    end
    return table.concat(lines)
  end
  -- The index that is there now, which may be another one than was read: a table to close with name (a hold of it),
  -- st (its facts, nil: there is none), fd and text (nil: it cannot be read)
  local function current(x,check)
    local _,name=x.dir:info()
    local now=setmetatable({name=check(insist(x.dir.sibling,x.dir,name))},{__close=function(now)
      if now.fd then dfs.closefd(now.fd) end
      now.name:close()
    end})
    local ok,err=pcall(function()
      local st,msg,num=insist(now.name.stat,now.name,true)
      if not st and num~=ENOENT then check(nil,msg,num) end
      if st and st.type~="f" then
        num=st.type=="d" and EISDIR or EINVAL
        check(nil,vp.strerror(num),num)
      end
      now.st,now.fd=st,st and insist(now.name.open,now.name,"rn")
      if now.fd then now.text=rest(check,now.fd)
      elseif st then now.fd=insist(now.name.open,now.name,"wn") end
    end)
    if ok then return now end
    getmetatable(now).__close(now)
    error(err,0)
  end
  -- A directory that takes no new file, or not this one: the index is written over the old one, which comes back when
  -- that fails. Not when the program is killed meanwhile.
  local function overwrite(check,now,text,msg,num)
    local fd=now.st and insist(now.name.open,now.name,"w")
    if not fd then check(nil,msg,num) end
    local guard <close> = setmetatable({},{__close=function() dfs.closefd(fd) end})
    local function write(all)
      check(insist(vp.seek,fd,0,"set"))
      put(check,fd,all)
      check(insist(vp.ftruncate,fd,#all))
      check(insist(dfs.fdatasync,fd))
    end
    local ok,err=pcall(write,text)
    if ok then return end
    if now.text then pcall(write,now.text) end
    error(err,0)
  end
  -- Renames file, which fd is open on, over dir. An interrupted rename may have been done all the same
  local function rename(file,fd,dir)
    local mine=insist(dfs.fstat2,fd)
    local done,msg,num
    for _=1,1000 do
      done,msg,num=dfs.renameh(file,dir)
      if done then break end
      local st=insist(dir.stat,dir,true)
      if st and mine and st.ino==mine.ino and st.dev==mine.dev then return true end
      if num~=EINTR then break end
    end
    return done,msg,num
  end
  -- The new index is written beside the old one and renamed over it, so the name always leads to a whole index, also
  -- when the program ends in between. x.dir holds the directory: the program may have changed its own since.
  local function index(x,check,now,text)
    local dir,st,old=now.name,now.st,now.fd
    -- (a policy's refusal is an error; a directory's is not, below)
    check(dir:claim())
    local fd,file,private=insist(dir.temp,dir,st and 384 or x.mode)
    if not fd then
      if not unwritable[private] then check(nil,file,private) end
      return overwrite(check,now,text,file,private)
    end
    local kept
    local guard <close> = setmetatable({},{__close=function()
      dfs.closefd(fd)
      insist(file.unlink,file)
      file:close()
      if kept then
        insist(kept.unlink,kept)
        kept:close()
      end
      insist(private.unlink,private,true)
      private:close()
    end})
    put(check,fd,text)
    if st and not (old and insist(dfs.keepid,fd,old)) then
      -- another user's file: the new one is ours, as CPython's is, with the group and mode it had
      local mode=st.mode&511
      if not insist(file.chown,file,-1,st.gid) then mode=mode&~56|(mode&7)<<3 end
      check(insist(dfs.fchmod,fd,mode))
    end
    check(insist(dfs.fdatasync,fd))
    -- CPython's .bak: a second name for the old index. (not under a policy, which would be asked about one more file)
    local _,name=dir:info()
    if st and #R.hooks==0 and name==files.path(x.path..".dir"):match("[^/]*$") then
      kept=insist(file.sibling,file,"bak")
      if kept then insist(dfs.linkh,dir,kept) end
    end
    local done,msg,num=rename(file,fd,dir)
    if not done then
      if not unwritable[num] then check(nil,msg,num) end
      return overwrite(check,now,text,msg,num)
    end
    if kept then
      local bak <close> = insist(dir.sibling,dir,name:sub(1,-4).."bak")
      if bak then insist(dfs.renameh,kept,bak) end
    end
  end
  local function save(x)
    local function check(...) return files.check(x.path..".dir",nil,...) end
    local fd=H.method(x.data,"fileno")
    local lock <close> = locked(x)
    x.began=true
    local list,changes=contents(x),x.changes
    local now <close> = current(x,check)
    -- Another file has the name of the .dat that is open, or none has: the values go to the open one, wherever it is now,
    -- and the index to the .dir that belongs to it. When that is another one too, this is not the database any more.
    local same,msg,num=insist(x.dat.same,x.dat)
    if not same and not (now.st and now.st.ino==x.entry.ino and now.st.dev==x.entry.dev) then
      files.check(x.path..".dat",nil,nil,msg,num)
    end
    local st=files.check(x.path..".dat",nil,insist(dfs.fstat2,fd))
    local ours=now.text==x.text and unchanged(st,x.seen)
    local places
    do
      local seen <close> = setmetatable({},{__close=function()
        if ours then x.seen=insist(dfs.fstat2,fd) or x.seen end
      end})
      places=store(x,fd,list,ours,now.text,st.size)
    end
    local text=indextext(list,places)
    index(x,check,now,text)
    x.places,x.text,x.seen=places,text,insist(dfs.fstat2,fd) or st
    x.entry=insist(now.name.stat,now.name,true) or x.entry
    x.written=changes
  end
  -- One save at a time of this handle: the others wait until the thread that runs it is done
  local function turn(x)
    local S=P.scheduler
    local me=S and S.current or P
    while x.saving do
      if x.saving==me then P.fail("RuntimeError","reentrant call: this database is being written") end
      if not S.wait(function() return not x.saving end,LOCK_SECONDS) then timeout(x) end
    end
    return me
  end
  local function sync(x)
    data(x)
    local me=turn(x)
    data(x)
    if x.changes==x.written then return N end
    x.saving=me
    local done <close> = setmetatable({},{__close=function() x.saving=nil end})
    save(x)
    return N
  end
  local function letgo(x)
    if x.dir then x.dir:close() end
    if x.dat then x.dat:close() end
    x.dir,x.dat=nil,nil
  end
  local function release(x)
    letgo(x)
    if x.data then H.method(x.data,"close") end
    x.data=nil
  end
  local function close(x)
    if not x.items then return N end
    x.began=false
    local ok,err=pcall(sync,x)
    if not x.items then return N end
    -- (it could not even begin: the changes stay in the handle, and close() can be called again)
    if not ok and not x.began then error(err,0) end
    x.items=nil
    release(x)
    if not ok then error(err,0) end
    return N
  end
  for key,fn in pairs({sync=sync,close=close}) do
    ns[key]=nativeMethod(function(a,k)
      checkPositional(P, a, k, 1)
      return fn(a[1])
    end)
  end
  ns.__exit__=nativeMethod(function(a) return close(a[1]) end)
  ns.__enter__=nativeMethod(function(a)
    data(a[1])
    return a[1]
  end)
  ns.__len__=nativeMethod(function(a) return P.length(data(a[1])) end)
  ns.__iter__=nativeMethod(function(a) return H.call(B.iter,data(a[1])) end)
  ns.keys=nativeMethod(function(a) return H.call(B.list,data(a[1])) end)
  ns.__contains__=nativeMethod(function(a) return P.has(data(a[1]),bytes(a[2])) end)
  ns.__getitem__=nativeMethod(function(a) return P.get(data(a[1]),bytes(a[2])) end)
  ns.get=nativeMethod(function(a) return H.method(data(a[1]),"get",bytes(a[2]),H.optional(a[3],N)) end)
  ns.__setitem__=nativeMethod(function(a)
    P.set(data(a[1],true),bytes(a[2]),bytes(a[3]))
    a[1].changes=a[1].changes+1
    return N
  end)
  ns.__delitem__=nativeMethod(function(a)
    P.delete(data(a[1],true),bytes(a[2]))
    a[1].changes=a[1].changes+1
    return N
  end)
  local function readkey(s)
    local out,i={},2
    while i<#s do
      local c=s:sub(i,i)
      if c=="\\" then
        i=i+1
        c=s:sub(i,i)
        if c=="x" then
          local n=tonumber(s:sub(i+1,i+2),16)
          if not n then P.fail("ValueError","invalid key") end
          c=string.char(n)
          i=i+2
        else c=({t="\t",r="\r",n="\n"})[c] or c end
      end
      out[#out+1]=c
      i=i+1
    end
    return P.bytes(table.concat(out))
  end
  -- The items and places that an index and the bytes of .dat give; nil: the index is not valid
  local function parse(text,raw)
    local items,places=P.dict(),{}
    for line in text:gmatch("[^\r\n]+") do
      local key,pos,len=entry(line,#raw)
      if not key then return nil end
      local name,v=readkey(key),raw:sub(pos+1,pos+len)
      P.set(items,name,P.bytes(v))
      places[P.buffer(name)]={v,pos}
    end
    return items,places
  end
  -- f(...), called again after an InterruptedError
  local function again(f,...)
    while true do
      local result=table.pack(pcall(f,...))
      if result[1] then return table.unpack(result,2,result.n) end
      local err=result[2]
      if not P.is_exception(err) or not P.matches(err,B.InterruptedError) then error(err,0) end
      restart.interrupted()
    end
  end
  local function facts(h) return files.check(nil,nil,insist(dfs.fstat2,H.method(h,"fileno"))) end
  local function hold(name) return files.check(name,nil,insist(dfs.hold,files.path(name),true)) end
  local function exists(name)
    local h <close> = hold(name)
    return insist(h.stat,h)~=nil
  end
  local function openfile(name,mode)
    local h=again(H.call,B.open,name,mode)
    return h,setmetatable({},{__close=function() H.method(h,"close") end})
  end
  -- Two empty files. (the index first: without it no value is missed)
  local function empty(x,mode)
    local function limit(name)
      local permissions=P.attr(again(H.method,osmod,"stat",name),"st_mode")
      again(H.method,osmod,"chmod",name,permissions&mode&511)
    end
    limit(x.path..".dat")
    local dir,closing=openfile(x.path..".dir","w+b")
    local guard <close> = closing
    limit(x.path..".dir")
    files.check(x.path..".dat",nil,insist(vp.ftruncate,H.method(x.data,"fileno"),0))
    x.items,x.places,x.text=P.dict(),{},""
    x.dir=hold(x.path..".dir")
  end
  -- Opens and reads both files once. A writer holds the lock on .dat meanwhile; the index is opened only then, as the
  -- one before may be replaced while it waits.
  -- -> "whole"; "busy": .dat was written meanwhile, but not .dir; or nil: they do not belong together
  local function load(x,flag,mode)
    local dat,index=x.path..".dat",x.path..".dir"
    local created=flag=="c" and not exists(dat)
    if flag=="c" or flag=="n" then
      x.data=H.method(osmod,"fdopen",again(H.method,osmod,"open",dat,RDWR_CREAT,mode&438),"r+b")
    else x.data=again(H.call,B.open,dat,x.readonly and "rb" or "r+b") end
    local lock <close> = not x.readonly and locked(x) or nil
    x.seen,x.dat=facts(x.data),hold(dat)
    local named_now=insist(x.dat.stat,x.dat,true)
    if not named_now or named_now.ino~=x.seen.ino or named_now.dev~=x.seen.dev then return nil end
    if flag=="n" or flag=="c" and x.seen.size==0 and not exists(index) then empty(x,mode)
    else
      local dir,closing=openfile(index,x.readonly and "rb" or "r+b")
      local guard <close> = closing
      local was=facts(dir)
      x.text=P.buffer(H.method(dir,"read"))
      x.items,x.places=parse(x.text,P.buffer(H.method(x.data,"read")))
      -- (while dir is open, no other file gets its inode)
      x.dir=hold(index)
      local now=insist(x.dir.stat,x.dir,true)
      if not now or not unchanged(was,now) then return nil end
      if not unchanged(x.seen,facts(x.data)) then return "busy" end
      if not x.items then
        if not created then P.fail("ValueError","invalid database index") end
        -- (left over from a .dat that is gone)
        x.dir:close()
        empty(x,mode)
      end
    end
    x.seen,x.entry=facts(x.data),files.check(index,nil,insist(x.dir.stat,x.dir,true))
    return "whole"
  end
  G.open=P.native(function(a,k)
    local opts=H.bind(a,k,{"file","flag","mode"})
    if opts.file==nil then P.missing_arguments(opts, {"file"}, 1) end
    local flag=H.optional(opts.flag,"c")
    if flag~="c" and flag~="r" and flag~="n" and flag~="w" then P.fail("ValueError","invalid flag") end
    local mode=P.index(H.optional(opts.mode,438))
    local x=P.instance(cls)
    x.path,x.readonly,x.mode=H.method(osmod,"fsdecode",opts.file),flag=="r",mode&511
    x.changes,x.written=0,0
    local guard <close> = setmetatable({},{__close=function(_,err)
      if err then release(x) end
    end})
    local deadline,tries=vp.now()+LOCK_SECONDS,0
    while true do
      local state=load(x,flag,mode)
      tries=tries+1
      -- (a program that is not kept out may write values for long before it writes its index)
      if state=="whole" or state=="busy" and x.items and tries>=BUSY_TRIES then
        if x.readonly then letgo(x) end
        return x
      end
      release(x)
      if vp.now()>deadline then timeout(x) end
      pause(0.001*math.min(tries,10))
    end
  end)
end
return M
