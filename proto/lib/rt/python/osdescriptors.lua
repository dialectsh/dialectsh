-- SPDX-License-Identifier: MIT
-- Install file descriptor operations for os.
local dfs = require("dfs")
local disk = R.need("python/disk")
return function(P,G,H)
  local define,check = H.define,H.check
  local function own(fd)
    local h = disk.track(P)
    h.fd = fd
    P.tempfds = P.tempfds or {}
    P.tempfds[fd] = h
    return fd
  end
  function H.descriptor(x,standard)
    local fd=P.index(x)
    if standard and fd>=0 and fd<=2 then return fd end
    if P.tempfds and P.tempfds[fd] then return fd,P.tempfds[fd] end
    for handle in pairs(P.files or {}) do
      if handle.python_file and handle.fd==fd then return fd,handle end
    end
    check(nil,nil,nil,vp.strerror(9),9)
  end
  define("get_inheritable",1,1,function(a)
    local fd=H.descriptor(a[1],true)
    local info <close> = check(nil,nil,io.open("/proc/thread-self/fdinfo/"..fd,"r"))
    local flags=tonumber(info:read("*a"):match("flags:%s*(%d+)"),8)
    return flags & 0x80000==0
  end)
  define("set_inheritable",2,2,function(a)
    local fd=H.descriptor(a[1])
    local inherit=P.truth(a[2])
    if inherit then check(nil,nil,vp.adopt(fd))
    else check(nil,nil,vp.hide(fd)) end
    return P.none
  end)
  define("lseek",3,3,function(a)
    local fd=H.descriptor(a[1],true)
    local offset,origin=P.index(a[2]),P.index(a[3])
    local how=({[0]="set","cur","end"})[origin]
    if not how then check(nil,nil,nil,vp.strerror(22),22) end
    return check(nil,nil,vp.seek(fd,offset,how))
  end)
  define("dup",1,1,function(a)
    local fd=H.descriptor(a[1],true)
    return own(check(nil,nil,vp.save(fd)))
  end)
  define("closerange",2,2,function(a)
    local low,high=P.index(a[1]),P.index(a[2])
    for h in pairs(P.files or {}) do
      local fd=h.fd
      if fd and fd>=low and fd<high and (h.python_file or P.tempfds and P.tempfds[fd]==h) then
        if P.tempfds then P.tempfds[fd]=nil end
        h.fd=nil
        vp.close(fd)
      end
    end
    return P.none
  end)
  define("fsencode",1,1,function(a)
    local s,b,obj = H.path(a[1],true)
    if b then return obj end
    return P.bytes(P.codec.encode(s,"utf-8","surrogateescape"))
  end,{filename=1})
  define("fsdecode",1,1,function(a)
    local s,b,obj = H.path(a[1],true)
    if not b then return obj end
    return P.codec.decode(s,"utf-8","surrogateescape")
  end,{filename=1})
  define("pipe",0,0,function()
    local r,w,n = vp.pipe()
    check(nil,nil,r,w,n)
    return P.tuple({own(r),own(w)})
  end)
  G.O_RDONLY,G.O_WRONLY,G.O_RDWR = 0,1,2
  G.O_CREAT,G.O_EXCL,G.O_TRUNC,G.O_APPEND = 64,128,512,1024
  G.O_NOFOLLOW = 0x20000
  -- the mode a policy is told for these flags. O_RDONLY with O_CREAT or O_TRUNC reads and changes the file (it makes or
  -- empties it), so it is told as "<>": a rule on writes must see it, and "<" alone means that nothing changes.
  -- ">>" promises that what is there stays, so with O_TRUNC an append is ">"
  local function opmode(flags)
    local access = flags & 3
    if access == 0 and flags & (G.O_CREAT | G.O_TRUNC) == 0 then return "<" end
    if access ~= 1 then return "<>" end
    return flags & (G.O_APPEND | G.O_TRUNC) == G.O_APPEND and ">>" or ">"
  end
  define("open",2,3,function(a)
    H.dirfd(a[4])
    local path,_,obj = H.path(a[1])
    local flags = P.index(a[2])
    local mode = a[3]~=nil and P.index(a[3]) or 511
    if flags & ~(1731 | 0x20000) ~= 0 or flags & 3 == 3 then P.fail("ValueError","unsupported open flags") end
    local access = flags & 3
    local how = ({"r","w","rw"})[access+1]
    local exclusive = flags & 192 == 192
    if flags & 64 ~= 0 then how = how..(exclusive and "x" or "c") end
    if flags & 512 ~= 0 then how = how.."t" end
    if flags & 1024 ~= 0 and access~=0 then how = how.."a" end
    local nofollow = flags & 0x20000 ~= 0
    if nofollow then how = how.."N" end
    local h <close> = check(obj,nil,dfs.hold(path,not exclusive and not nofollow,R.eventmode("open")=="allow"))
    local denied = R.fileask(R.cur,{kind="open",path=path,real=h:info(),mode=opmode(flags),excl=exclusive})
    if denied then check(obj,nil,nil,denied,13) end
    return own(check(obj,nil,h:open(how,mode & 4095)))
  end,{path=1,flags=2,mode=3,dir_fd=4})
end
