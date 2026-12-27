-- SPDX-License-Identifier: MIT
-- Python imports os for operating system interfaces and path selection.
local dfs = require("dfs")
local M = {}
function M.init(P, G)
  local H = R.need("python/oshost").new(P,G)
  local define,check = H.define,H.check
  R.need("python/osdescriptors")(P,G,H)
  G.supports_dir_fd,G.supports_fd=P.setof({}),P.setof({})
  local function temporary_fd(x)
    local fd=P.index(x)
    if not P.tempfds or not P.tempfds[fd] then check(nil,nil,nil,vp.strerror(9),9) end
    return fd
  end
  G.fdopen = P.native(function(a,k)
    if type(a[1])=="boolean" then
      local warn=P.attr(P.import_module("warnings",0),"warn")
      P.call(warn,{"bool is used as a file descriptor",P.builtins.RuntimeWarning},{})
    end
    local fd = temporary_fd(a[1])
    local args = {"/proc/thread-self/fd/"..fd,a[2]}
    for i=3,#a do args[i] = a[i] end
    return R.need("python/mod/io").open(P,args,k,function()
      return fd,fd,nil,P.tempfds[fd]
    end)
  end)
  define("close",1,1,function(a)
    local fd=temporary_fd(a[1])
    P.tempfds[fd].fd=nil
    P.tempfds[fd]=nil
    vp.close(fd)
    return P.none
  end)
  define("write",2,2,function(a)
    local fd=H.descriptor(a[1],true)
    local data=P.buffer(a[2])
    if not data then P.fail("TypeError", "a bytes-like object is required, not '"..P.type_name(a[2]).."'") end
    local restart=R.need("python/restart")(P)
    if restart.threads() then
      check(nil,nil,restart.write(fd,data))
      return #data
    end
    local count
    repeat
      count=check(nil,nil,vp.writesome(fd,data))
    until count>0 or data=="" or not restart.interrupted()
    return count
  end)
  define("read",2,2,function(a)
    local n=P.index(a[2])
    if n<0 or n>67108864 then P.fail("OSError", 22,"Invalid argument") end
    return P.bytes(check(nil,nil,R.need("python/restart")(P).read(H.descriptor(a[1],true),n)))
  end)
  G.name,G.sep,G.linesep,G.pathsep,G.devnull = "posix","/","\n",":","/dev/null"
  G.defpath="/bin:/usr/bin"
  define("umask",1,1,function(a)
    local mask = P.index(a[1])
    if mask < -2147483648 or mask > 2147483647 then
      P.fail("OverflowError", "Python int too "..(mask<0 and "small" or "large").." to convert to C int")
    end
    return vp.umask(mask)
  end)
  define("getcwdb",0,0,function() return P.bytes(H.cwd()) end)
  define("get_exec_path",0,1,function(a)
    local env=a[1]
    if env==nil or env==P.none then env=G.environ end
    local get=P.attr(env,"get")
    local path=P.call(get,{"PATH"},{})
    if env~=G.environ then
      local raw=P.call(get,{P.bytes("PATH")},{})
      if raw~=P.none then
        if path~=P.none then P.fail("ValueError","env cannot contain str and bytes PATH keys") end
        path=raw
      end
    end
    if path==P.none then path=G.defpath end
    if type(path)~="string" then path=P.buffer(path) end
    local out={}
    for item in (path..":"):gmatch("(.-):") do out[#out+1]=item end
    return P.list(out)
  end,{env=1})
  G.curdir,G.pardir,G.extsep,G.altsep = ".","..",".",P.none
  local abc=P.import_module("abc",0)
  G.PathLike = P.class("PathLike",{}, {__module__="os"},nil,P.attr(abc,"ABCMeta"))
  G.PathLike.protocol=function(candidate)
    for _,base in ipairs(candidate.mro) do
      local method=base.namespace.__fspath__
      if method~=nil then return method~=P.none end
    end
    return false
  end
  G.PathLike.generic = true
  define("fspath",1,1,function(a) return H.fspath(a[1]) end)
  define("getcwd",0,0,function() return H.host(H.cwd()) end)
  define("chdir",1,1,function(a)
    local path,_,obj = H.path(a[1])
    check(obj,nil,vp.chdir(path))
    return P.none
  end,{path=1})
  local fields={"user","system","children_user","children_system","elapsed"}
  local times_result
  G.times_result,times_result=R.need("python/structseq")(P,"posix","times_result",fields)
  define("times",0,0,function()
    local user,system,child_user,child_system=dfs.times()
    return times_result({user,system,child_user,child_system,vp.now()})
  end)
  define("getpid",0,0,function() return (select(2,vp.self())) end)
  define("getppid",0,0,function() return (select(5,vp.self())) end)
  define("getuid",0,0,function()
    local st = check(nil,nil,dfs.stat("/proc/self"))
    return st.uid
  end)
  local function credentials(field)
    local file <close> = check(nil,nil,io.open("/proc/self/status","r"))
    local status = check(nil,nil,file:read("a"))
    local values = {}
    for id in status:match("\n"..field..":([^\n]*)"):gmatch("%d+") do
      values[#values+1] = tonumber(id)
    end
    return values
  end
  -- Uid and Gid list real, effective, saved and filesystem IDs in order.
  define("geteuid",0,0,function() return credentials("Uid")[2] end)
  define("getegid",0,0,function() return credentials("Gid")[2] end)
  define("getgroups",0,0,function() return P.list(credentials("Groups")) end)
  define("cpu_count",0,0,function()
    local fd = vp.open("/proc/cpuinfo","r")
    if not fd then return P.none end
    local count,tail = 0,"\n"
    while true do
      local s = vp.read(fd,65536)
      if not s or s == "" then break end
      s = tail .. s
      local _,n = s:gsub("\nprocessor%s*:","")
      count = count+n
      tail = s:sub(-64):match("[^:]*$")
    end
    vp.close(fd)
    return count > 0 and count or P.none
  end)
  G.process_cpu_count=G.cpu_count
  define("strerror",1,1,function(a) return vp.strerror(P.index(a[1])) end)
  define("urandom",1,1,function(a)
    local left = P.index(a[1])
    if left < 0 then P.fail("ValueError", "negative argument not allowed") end
    local fd = check(nil,nil,vp.open("/dev/urandom","r"))
    local chunks = {}
    while left > 0 do
      local s,msg,num = vp.read(fd,math.min(left,65536))
      if not s or s == "" then
        vp.close(fd)
        check(nil,nil,nil,msg or vp.strerror(5),num or 5)
      end
      chunks[#chunks+1] = s
      left = left-#s
    end
    vp.close(fd)
    return P.bytes(table.concat(chunks))
  end)
  local function terminal_repr(a)
    local values=a[1].storage.data
    return "os.terminal_size(columns="..P.repr(values[1])..", lines="..P.repr(values[2])..")"
  end
  G.terminal_size = P.class("terminal_size",{P.builtins.tuple},{__repr__=P.native_method(terminal_repr)})
  define("get_terminal_size",0,1,function(a)
    local fd = a[1] == nil and 1 or P.index(a[1])
    if not vp.isatty(fd) then
      local n = dfs.fstat(fd) and 25 or 9
      check(nil,nil,nil,vp.strerror(n),n)
    end
    local cols,lines = require("dtty").size(fd)
    local obj = P.instance(G.terminal_size)
    obj.storage = P.tuple({cols,lines})
    P.write_attribute(obj,"columns",cols)
    P.write_attribute(obj,"lines",lines)
    return obj
  end)
  R.need("python/osenviron").install(P,G,H)
  R.need("python/osfiles").install(P,G,H)
  R.need("python/osnodes").install(P,G,H)
  R.need("python/osuname")(P,G,H)
  R.need("python/osdirs").install(P,G,H)
  R.need("python/osprocess").install(P,G,H)
  G.supports_bytes_environ = false
  define("isatty",1,1,function(a)
    local fd = P.index(a[1])
    return (fd>=0 and fd<=2 or P.tempfds and P.tempfds[fd]) and vp.isatty(fd) or false
  end)
  define("device_encoding",1,1,function(a)
    local fd=P.index(a[1])
    if not vp.isatty(fd) then return P.none end
    return "UTF-8"
  end,{fd=1})
  G.SEEK_SET,G.SEEK_CUR,G.SEEK_END = 0,1,2
  G.supports_follow_symlinks = P.call(P.builtins.set,{P.list({G.stat,G.utime})},{})
  G.supports_fd,G.supports_dir_fd = P.setof({G.stat,G.truncate}),P.call(P.builtins.set,{},{})
  G.path = P.import_name("posixpath",nil,0)
  P.set(P.modules,"os.path",G.path)
  local public={}
  for key in P.iter(P.attr(P.lookup(P.modules,"os"),"__dict__")) do
    if key:sub(1,1)~="_" then public[#public+1]=key end
  end
  table.sort(public)
  G.__all__=P.list(public)
end
return M
