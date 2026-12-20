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
  define("open",2,3,function(a)
    local path,_,obj = H.path(a[1])
    local flags = P.index(a[2])
    local mode = a[3]~=nil and P.index(a[3]) or 511
    if flags & ~1731 ~= 0 or flags & 3 == 3 then P.fail("ValueError","unsupported open flags") end
    local access = flags & 3
    local how = ({"r","w","rw"})[access+1]
    local exclusive = flags & 192 == 192
    if flags & 64 ~= 0 then how = how..(exclusive and "x" or "c") end
    if flags & 512 ~= 0 then how = how.."t" end
    if flags & 1024 ~= 0 and access~=0 then how = how.."a" end
    local h <close> = check(obj,nil,dfs.hold(path,not exclusive,R.eventmode("open")=="allow"))
    local denied = R.fileask(R.cur,{kind="open",path=path,real=h:info(),mode="<>",excl=exclusive})
    if denied then check(obj,nil,nil,denied,13) end
    return own(check(obj,nil,h:open(how,mode & 4095)))
  end,{path=1,flags=2,mode=3})
end
