-- SPDX-License-Identifier: MIT
-- Python imports shutil for file copying, directory operations and archive helpers.
local dfs=R.dfs()
local paths=R.need("python/pathglob")
local raiseDirect = R.need("python/mod/native-helpers").raiseDirect
local M = {}
function M.init(P, G)
  local H=R.need("python/oshost").new(P,G)
  local N,define,check=P.none,H.define,H.check
  R.need("python/shutilarchive")(P,G,check)
  local os=P.import_name("os",nil,0)
  local posix=P.attr(os,"path")
  local stdlib = R.need("python/stdlib")(P)
  G.Error=P.class("Error",{P.builtins.OSError},{})
  G.SameFileError=P.class("SameFileError",{G.Error},{})
  G.SpecialFileError=P.class("SpecialFileError",{P.builtins.OSError},{})
  define("copyfileobj",2,3,function(a)
    local n=P.index(a[3] or 0)
    if n==0 then n=65536 end
    while true do
      local data=stdlib.method(a[1],"read",n)
      if not P.truth(data) then break end
      stdlib.method(a[2],"write",data)
    end
    return N
  end,{fsrc=1,fdst=2,length=3})
  local function metadata(src,dst,st,times)
    local mode=st.fullmode & 4095
    if times then
      local t=check(src,nil,dfs.stat(src))
      local h <close> = check(dst,nil,dfs.hold(dst,true,true))
      check(dst,nil,h:utime(t.mtime_s,t.mtime_n,t.atime_s,t.atime_n))
      -- (before the mode, which may take our right to write. A source that a policy keeps from being read gives its
      -- times and mode only, as one whose attributes CPython may not read)
      local from <close> = check(src,nil,dfs.hold(src,true,true))
      local ok,lost,no=h:copyxattr(from,mode)
      check(dst,nil,ok,lost,no)
      -- without its ACL the mode's group bits, the ACL's mask, would let the group in
      if lost then mode=mode & ~56 end
    end
    stdlib.method(os,"chmod",dst,mode)
  end
  for _,key in ipairs({"copymode","copystat"}) do
    define(key,2,2,function(a)
      local src,dst=H.path(a[1]),H.path(a[2])
      local follow=a[3]==nil or P.truth(a[3])
      local links=not follow and stdlib.method(posix,"islink",src) and stdlib.method(posix,"islink",dst)
      if not links then
        local st=check(src,nil,dfs.stat(src))
        metadata(src,dst,st,key=="copystat")
      end
      return N
    end,{src=1,dst=2,follow_symlinks=3})
  end
  local function inside(src,dst)
    local real=stdlib.method(posix,"realpath",src)
    local dest=stdlib.method(posix,"realpath",dst)
    return real=="/" or dest==real or dest:sub(1,#real+1)==real.."/"
  end
  define("_destinsrc",2,2,function(a)
    return inside(H.path(a[1]),H.path(a[2]))
  end,{src=1,dst=2})
  local function copy(src,dst,kind,follow)
    local st=dfs.stat(src,not follow)
    local target=dfs.stat(dst)
    if st and target and target.ino==st.ino and target.dev==st.dev then
      raiseDirect(P,G.SameFileError,P.repr(H.wrap(src)).." and "..P.repr(H.wrap(dst)).." are the same file")
    end
    if st and st.type=="l" then
      return stdlib.method(os,"symlink",stdlib.method(os,"readlink",src),dst)
    end
    if st and st.type=="d" then check(src,nil,nil,vp.strerror(21),21) end
    -- CPython names FIFOs ("`path` is a named pipe"); other special files fail the same way.
    for _,pair in ipairs({{src,st},{dst,target}}) do
      local info=pair[2]
      if info and info.type~="f" and (pair[1]==src or info.type~="d") then
        local fifo=P.truth(stdlib.method(P.import_module("stat",0),"S_ISFIFO",info.fullmode or 0))
        raiseDirect(P, G.SpecialFileError,fifo and "`"..P.show(pair[1]).."` is a named pipe" or "special file")
      end
    end
    local open=G.open or P.builtins.open
    P.with({},stdlib.call(open,src,"rb"),function(input)
      if not target and dst:sub(-1)=="/" then check(dst,nil,nil,vp.strerror(2),2) end
      P.with({},stdlib.call(open,dst,"wb"),function(output)
        if open==P.builtins.open and input.stream.fd and output.stream.fd then
          check(src,dst,dfs.copy(input.stream.fd,output.stream.fd))
        else
          stdlib.call(G.copyfileobj,input,output)
        end
      end)
    end)
    if kind~="copyfile" then metadata(src,dst,st or check(src,nil,dfs.stat(src)),kind=="copy2") end
  end
  for _,key in ipairs({"copyfile","copy","copy2"}) do
    define(key,2,2,function(a)
      local src=H.path(a[1])
      local dst,b=H.path(a[2])
      local result=a[2]
      if key~="copyfile" and stdlib.method(posix,"isdir",dst) then
        dst=paths.join(dst,stdlib.method(posix,"basename",src))
        result=H.wrap(dst,b)
      end
      copy(src,dst,key,a[3]==nil or P.truth(a[3]))
      return result
    end,{src=1,dst=2,follow_symlinks=3})
  end
  local remove=R.need("python/shutil_remove")(P,G,H,os,posix)
  local tree
  local function level(src,dst,a,seen,real)
    local names=stdlib.method(os,"listdir",src)
    local ignore
    if a[4] and a[4]~=N then ignore=P.call(a[4],{src,names},{}) end
    stdlib.method(os,"makedirs",dst,511,a[7] or false)
    local dest=check(dst,nil,vp.realpath(dst))
    if dest==real then raiseDirect(P,G.Error,"destination is source") end
    if dest:sub(1,#real+1)==real.."/" then
      -- A newly created subtree is absent from the source snapshot.
      local branch=dest:sub(#real+2):match("^[^/]+")
      if P.contains(names,branch) then raiseDirect(P,G.Error,"destination inside existing source subtree") end
    end
    -- As CPython: what cannot be copied stops nothing else. The failures of the whole tree are raised together at the end
    local errors={}
    local function attempt(from,to,action,...)
      local ok,err=pcall(action,...)
      if ok then return end
      if not P.is_exception(err) or not P.matches(err,P.builtins.OSError) then error(err,0) end
      local list=P.matches(err,G.Error) and P.get(P.attr(err,"args"),0)
      if list and P.kind(list)=="list" then
        for item in P.iter(list) do errors[#errors+1]=item end
      else
        errors[#errors+1]=P.tuple({from,to,P.call(P.builtins.str,{err},{})})
      end
    end
    local function entry(from,to)
      local link=stdlib.method(posix,"islink",from)
      if link and P.truth(a[3] or false) then
        stdlib.method(os,"symlink",stdlib.method(os,"readlink",from),to)
      elseif stdlib.method(posix,"isdir",from) then
        tree(from,to,a,seen)
      elseif not (link and P.truth(a[6] or false) and not dfs.stat(from)) then
        P.call(a[5] or G.copy2,{from,to},{})
      end
    end
    for name in P.iter(names) do
      if not ignore or not P.contains(ignore,name) then
        local from,to=paths.join(src,name),paths.join(dst,name)
        attempt(from,to,entry,from,to)
      end
    end
    attempt(src,dst,stdlib.call,G.copystat,src,dst)
    if errors[1] then raiseDirect(P,G.Error,P.list(errors)) end
  end
  function tree(src,dst,a,seen)
    local real=check(src,nil,vp.realpath(src))
    if seen[real] then P.fail("OSError","recursive directory copy") end
    seen[real]=true
    local ok,err=pcall(level,src,dst,a,seen,real)
    seen[real]=nil
    if not ok then error(err,0) end
  end
  define("ignore_patterns",0,math.huge,function(a)
    local patterns={table.unpack(a)}
    return P.native(function(b)
      local filter=P.attr(P.import_name("fnmatch",nil,0),"filter")
      local ignored={}
      for _,pat in ipairs(patterns) do
        for name in P.iter(P.call(filter,{b[2],pat},{})) do ignored[#ignored+1]=name end
      end
      return P.call(P.builtins.set,{P.list(ignored)},{})
    end)
  end)
  define("copytree",2,7,function(a)
    tree(H.path(a[1]),H.path(a[2]),a,{})
    return a[2]
  end,{src=1,dst=2,symlinks=3,ignore=4,copy_function=5,ignore_dangling_symlinks=6,dirs_exist_ok=7})
  define("move",2,3,function(a)
    local src,dst=H.path(a[1]),H.path(a[2])
    local result=a[2]
    if stdlib.method(posix,"isdir",dst) then
      dst=paths.join(dst,stdlib.method(posix,"basename",(src:gsub("/+$",""))))
      if dfs.stat(dst,true) then raiseDirect(P, G.Error,"destination already exists") end
      result=dst
    end
    if stdlib.method(posix,"isdir",src) and not stdlib.method(posix,"islink",src) and inside(src,dst) then
      raiseDirect(P, G.Error,"Cannot move a directory into itself")
    end
    local ok,err=pcall(stdlib.method,os,"rename",src,dst)
    if not ok then
      if not P.is_exception(err) or not P.matches(err,P.builtins.OSError) then error(err,0) end
      if stdlib.method(posix,"islink",src) then
        copy(src,dst,"copyfile",false)
        stdlib.method(os,"unlink",src)
      elseif stdlib.method(posix,"isdir",src) then
        tree(src,dst,{[3]=true,[5]=a[3]}, {})
        remove(src)
      else
        P.call(a[3] or G.copy2,{src,dst},{})
        stdlib.method(os,"unlink",src)
      end
    end
    return result
  end,{src=1,dst=2,copy_function=3})
  define("which",1,3,function(a)
    local cmd,b=H.path(a[1])
    local function test(s)
      return stdlib.method(os,"access",s,stdlib.optional(a[2],1)) and not stdlib.method(posix,"isdir",s)
    end
    if cmd:find("/") then return test(cmd) and a[1] or N end
    local path=a[3]
    if path==nil or path==N then path=stdlib.method(os,"getenv","PATH") end
    if path==N then
      local confstr=stdlib.get(os,"confstr")
      if confstr~=N then
        local ok,value=pcall(stdlib.call,confstr,"CS_PATH")
        if ok then path=value
        elseif not P.matches(value,P.builtins.ValueError) then error(value,0) end
      end
      if path==N then path=P.attr(os,"defpath") end
    end
    path=H.path(path)
    if path=="" then return N end
    for dir in (path..":"):gmatch("(.-):") do
      local file=paths.join(dir,cmd)
      if test(file) then return H.wrap(file,b) end
    end
    return N
  end,{cmd=1,mode=2,path=3})
  local function record(cls,names,values)
    local obj=P.instance(cls)
    obj.storage=P.tuple(values)
    for i,name in ipairs(names) do P.write_attribute(obj,name,values[i]) end
    return obj
  end
  define("get_terminal_size",0,1,function(a)
    local ok,term=pcall(stdlib.method,os,"get_terminal_size",1)
    local fallback=a[1] or P.tuple({80,24})
    local values={}
    for i,key in ipairs({"COLUMNS","LINES"}) do
      local n=math.tointeger(tonumber(stdlib.method(os,"getenv",key,"")) or 0)
      values[i]=n and n>0 and n or P.get(ok and term or fallback,i-1)
    end
    return record(P.attr(os,"terminal_size"),{"columns","lines"},values)
  end,{fallback=1})
  local usage
  define("disk_usage",1,1,function(a)
    local path=H.path(a[1])
    check(path,nil,dfs.stat(path))
    local sh=R.need("sh").P
    local cmd=sh.cmd("/usr/bin/df","-B1","--output=size,used,avail","--",path)
    local ok,out=pcall(cmd.text,cmd)
    local total,used,free
    if ok then
      total,used,free=out:match("(%d+)%s+(%d+)%s+(-?%d+)%s*$")
    else
      -- no GNU df there (Alpine has BusyBox df in /bin): any df, POSIX columns in KiB
      cmd=sh.cmd("df","-P","-k","--",path)
      ok,out=pcall(cmd.text,cmd)
      if not ok then P.fail("OSError","df unavailable") end
      total,used,free=out:match("\n%S+%s+(%d+)%s+(%d+)%s+(-?%d+)%s+%d+%%")
      if total then total,used,free=total*1024,used*1024,free*1024 end
    end
    if not total then P.fail("OSError","invalid df output") end
    if not usage then
      usage=stdlib.method(P.import_name("collections",nil,0),"namedtuple","usage","total used free")
    end
    return P.call(usage,{tonumber(total),tonumber(used),tonumber(free)},{})
  end,{path=1})
end
return M
