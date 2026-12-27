-- SPDX-License-Identifier: MIT
-- Install file metadata and path operations for os.
local dfs = R.dfs()
local function install(P,G,H)
  local define,check,N = H.define,H.check,P.none
  local pathkey = {path=1}
  local resize = R.need("python/disk").resize
  define("ftruncate",2,2,function(a)
    local fd = H.descriptor(a[1],true)
    resize(P,fd,P.index(a[2]))
    return N
  end)
  define("truncate",2,2,function(a)
    if P.ints.isint(P.payload(a[1])) then return P.call(G.ftruncate,{a[1],a[2]},{}) end
    local path,_,obj = H.path(a[1])
    local n = P.index(a[2])
    if n < 0 then check(obj,nil,nil,vp.strerror(22),22) end
    local h <close> = check(obj,nil,dfs.hold(path,true,true))
    local fd,msg,num = h:open("wn")
    -- (a FIFO that nobody reads, a socket: truncate(2) looks at the kind of the file only)
    if num == 6 then msg,num = vp.strerror(22),22 end
    local guard <close> = setmetatable({fd=check(obj,nil,fd,msg,num)},{__close=function(x) vp.close(x.fd) end})
    check(obj,nil,R.need("python/restart")(P).call(vp.ftruncate,guard.fd,n))
    return N
  end,{path=1,length=2})
  local function held(path,obj)
    return check(obj,nil,dfs.hold(path,false,true))
  end
  local U=R.need("python/stdlib")(P)
  local extra={"atime","mtime","ctime","atime_ns","mtime_ns","ctime_ns","blksize","blocks","rdev"}
  local stat={__module__="os"}
  stat.__reduce__=P.native_method(function(a)
    local obj=a[1]
    local attrs=P.dict()
    for _,key in ipairs(extra) do
      local field="st_"..key
      P.set(attrs,field,U.get(obj,field))
    end
    return P.tuple({G.stat_result,P.tuple({obj.storage,attrs})})
  end)
  stat.__reduce_ex__=stat.__reduce__
  G.stat_result=P.class("stat_result",{P.builtins.tuple},stat)
  G.stat_result.constructor=P.native(function(a,k)
    local v=U.bind(a,k,{"sequence","dict"})
    if v.sequence==nil or v.dict~=nil and P.kind(v.dict)~="dict" then
      P.fail("TypeError",
        v.sequence==nil and "stat_result() missing required argument 'iterable' (pos 1)" or "os.stat_result() takes a dict as second arg, if any")
    end
    local values=U.array(v.sequence)
    if #values<10 or #values>19 then
      P.fail("TypeError",
        "os.stat_result() takes an at "..(#values<10 and "least 10" or "most 19").."-sequence ("..#values.."-sequence given)")
    end
    local obj=P.instance(G.stat_result)
    obj.storage=P.tuple({table.unpack(values,1,10)})
    for i,key in ipairs({"mode","ino","dev","nlink","uid","gid","size"}) do
      P.write_attribute(obj,"st_"..key,values[i])
    end
    for i,key in ipairs(extra) do
      local field="st_"..key
      local value=values[10+i]
      if value==nil and v.dict then value=P.lookup(v.dict,field) end
      if i<=3 and (value==nil or value==N) then value=values[7+i] end
      P.write_attribute(obj,field,U.optional(value,N))
    end
    return obj
  end)
  function H.stat(x,nofollow)
    local path,_,obj = H.path(x)
    local s = check(obj,nil,dfs.stat(path,nofollow))
    local t = check(obj,nil,vp.stat(path,nofollow))
    local result = P.instance(G.stat_result)
    local values = {s.fullmode,s.ino,s.dev,s.nlink,s.uid,s.gid,s.size}
    s.mode,s.blocks = s.fullmode,t.blocks
    s.st_rdev = (s.rdev_major << 8) | (s.rdev_minor & 255) | ((s.rdev_minor & ~255) << 12)
    P.write_attribute(result,"st_rdev",s.st_rdev)
    for _,key in ipairs({"mode","ino","dev","nlink","uid","gid","size","blocks"}) do
      P.write_attribute(result,"st_"..key,s[key])
    end
    for _,key in ipairs({"atime","mtime","ctime"}) do
      values[#values+1] = s[key.."_s"]
      P.write_attribute(result,"st_"..key,t[key])
      P.write_attribute(result,"st_"..key.."_ns",P.ints.add(P.ints.mul(s[key.."_s"],1000000000),s[key.."_n"]))
    end
    result.storage = P.tuple(values)
    return result
  end
  local function fstat(x)
    local fd=H.descriptor(x,true)
    check(nil,nil,dfs.fstat(fd))
    return H.stat("/proc/thread-self/fd/"..fd)
  end
  define("fstat",1,1,function(a) return fstat(a[1]) end,{fd=1})
  define("stat",1,1,function(a)
    H.dirfd(a[3])
    local nofollow=a[2]~=nil and not P.truth(a[2])
    if P.ints.isint(P.payload(a[1])) or type(a[1])=="boolean" or P.special_raw(a[1],"__index__") then
      if nofollow then P.fail("ValueError","stat: cannot use fd and follow_symlinks together") end
      return fstat(a[1])
    end
    return H.stat(a[1],nofollow)
  end,{path=1,follow_symlinks=2,dir_fd=3})
  define("lstat",1,1,function(a) return H.stat(a[1],true) end,pathkey)
  G.F_OK,G.X_OK,G.W_OK,G.R_OK = 0,1,2,4
  define("access",2,2,function(a)
    local path = H.path(a[1])
    local mode = P.index(a[2])
    if mode & ~7 ~= 0 then return false end
    if mode == 0 then return vp.access(path,"f") end
    for bit,c in pairs({[1]="x",[2]="w",[4]="r"}) do
      if mode & bit ~= 0 and not vp.access(path,c) then return false end
    end
    return true
  end,{path=1,mode=2})
  define("chmod",2,2,function(a)
    local path,_,obj = H.path(a[1])
    local mode=P.index(a[2])
    if a[3]~=nil and not P.truth(a[3]) then P.fail("NotImplementedError","chmod without following symlinks") end
    check(obj,nil,dfs.chmod(path,mode))
    return N
  end,{path=1,mode=2,follow_symlinks=3})
  -- the time T as whole seconds and nanoseconds
  local function split(t)
    if t ~= t then P.fail("ValueError","Invalid value NaN (not a number)") end
    local sec = math.tointeger(math.floor(t))
    if not sec then P.fail("OverflowError","timestamp out of range for platform time_t") end
    return sec,math.floor((t-sec)*1e9)
  end
  define("utime",1,2,function(a)
    H.dirfd(a[5])
    local path,_,obj = H.path(a[1])
    local nf = a[4] ~= nil and not P.truth(a[4])
    if a[3] ~= nil and a[2] ~= nil and a[2] ~= N then
      P.fail("ValueError", "utime: you may specify either 'times' or 'ns' but not both")
    end
    local times = a[3] or a[2]
    local first,rest,sec,ns = true -- (now)
    if times ~= nil and times ~= N then
      local pair = P.payload(times)
      if P.kind(pair) ~= "tuple" or pair.n ~= 2 then
        P.fail("TypeError",
          a[3] and "utime: 'ns' must be a tuple of two ints" or "utime: 'times' must be either a tuple of two ints or None")
      end
      first,sec = P.payload(pair.data[1]),P.payload(pair.data[2])
      if a[3] then
        local m,n = P.index(first),P.index(sec)
        first,rest,sec,ns = m//1000000000,m%1000000000,n//1000000000,n%1000000000
      else
        if type(first) ~= "number" or type(sec) ~= "number" then
          P.fail("TypeError", "utime: 'times' must be either a tuple of two ints or None")
        end
        first,rest = split(first)
        sec,ns = split(sec)
      end
    end
    -- (with a policy the hold follows the link, else the call does)
    local h <close> = check(obj,nil,dfs.hold(path,not nf,true))
    check(obj,nil,h:utime(sec,ns,first,rest,nf))
    return N
  end,{path=1,times=2,ns=3,follow_symlinks=4,dir_fd=5})
  for name,fn in pairs({rename=dfs.rename,replace=dfs.rename,symlink=dfs.symlink}) do
    define(name,2,name == "symlink" and 3 or 2,function(a)
      H.dirfd(a[4])
      local src,_,x = H.path(a[1],false,name..": src")
      local dst,_,y = H.path(a[2],false,name..": dst")
      if a[3]~=nil then P.truth(a[3]) end
      check(x,y,fn(src,dst))
      return N
    end,{src=1,dst=2,target_is_directory=name=="symlink" and 3 or nil,dir_fd=name=="symlink" and 4 or nil})
  end
  define("readlink",1,1,function(a)
    local path,b,obj = H.path(a[1])
    return H.host(check(obj,nil,dfs.readlink(path)),b)
  end,pathkey)
  local function mkdir(a,parents)
    local path,b,obj = H.path(a[1])
    local mode = a[2] == nil and 511 or P.index(a[2])
    local ok_existing=parents and P.truth(a[3] or false)
    if parents then
      local prefix = ""
      for part,slashes in path:gmatch("([^/]*)(/*)") do
        prefix = prefix .. part .. slashes
        if prefix ~= "" and #prefix < #path and not dfs.stat(prefix) then
          local dir = prefix:gsub("/+$","")
          local ok,msg,n = dfs.mkdir(dir,511)
          if not ok and n ~= 17 then check(H.wrap(dir,b),nil,ok,msg,n) end
          if ok and path:sub(#prefix+1):match("^%./*$") then return N end
        end
      end
    end
    local ok,msg,n = dfs.mkdir(path,mode)
    if not ok and ok_existing and (dfs.stat(path) or {}).type == "d" then return N end
    check(obj,nil,ok,msg,n)
    return N
  end
  define("mkdir",1,2,mkdir,{path=1,mode=2})
  define("makedirs",1,3,function(a) return mkdir(a,true) end,{name=1,mode=2,exist_ok=3})
  for _,name in ipairs({"unlink","remove","rmdir","removedirs"}) do
    define(name,1,1,function(a)
      local path,_,obj = H.path(a[1])
      local h <close> = held(path,obj)
      check(obj,nil,h:unlink(name == "rmdir" or name == "removedirs"))
      if name == "removedirs" then
        path = path:gsub("/+$","")
        while true do
          path = (path:match("^(.*)/") or ""):gsub("/+$","")
          if path == "" then break end
          local parent <close> = held(path,obj)
          if not parent:unlink(true) then break end
        end
      end
      return N
    end,pathkey)
  end
end
return {install=install}
