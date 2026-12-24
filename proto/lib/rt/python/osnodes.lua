-- SPDX-License-Identifier: MIT
-- Install hard links, FIFOs, device nodes, device numbers and ownership changes for os.
local dfs = R.dfs()
local function install(P,G,H)
  local define,check,N = H.define,H.check,P.none
  local function follow(value) return value == nil or P.truth(value) end
  define("link",2,2,function(a)
    H.dirfd(a[3])
    H.dirfd(a[4])
    local src,_,x = H.path(a[1],false,"link: src")
    local dst,_,y = H.path(a[2],false,"link: dst")
    -- Like CPython on Linux: a symlink src is linked itself, whatever follow_symlinks says.
    if a[5] ~= nil then P.truth(a[5]) end
    check(x,y,dfs.link(src,dst))
    return N
  end,{src=1,dst=2,src_dir_fd=3,dst_dir_fd=4,follow_symlinks=5})
  local function node(a,mode,dev)
    H.dirfd(a[4])
    local path,_,obj = H.path(a[1])
    check(obj,nil,dfs.mknod(path,mode,dev))
    return N
  end
  define("mkfifo",1,2,function(a)
    local mode = a[2] == nil and 438 or P.index(a[2])
    return node(a,(mode & 4095) | 4096,0)
  end,{path=1,mode=2,dir_fd=4})
  define("mknod",1,3,function(a)
    local mode = a[2] == nil and 384 or P.index(a[2])
    return node(a,mode,a[3] == nil and 0 or P.index(a[3]))
  end,{path=1,mode=2,device=3,dir_fd=4})
  -- glibc's packing: 12 low and 20 high bits of the major, 8 low and 24 high bits of the minor.
  define("makedev",2,2,function(a)
    local major,minor = P.index(a[1]),P.index(a[2])
    if major < 0 or minor < 0 or major > 0xffffffff or minor > 0xffffffff then
      P.fail("OverflowError", "Python int too large to convert to C unsigned int")
    end
    return ((major & 0xfffff000) << 32) | ((major & 0xfff) << 8) | ((minor & 0xffffff00) << 12) | (minor & 0xff)
  end)
  define("major",1,1,function(a)
    local dev = P.index(a[1])
    return ((dev >> 32) & 0xfffff000) | ((dev >> 8) & 0xfff)
  end)
  define("minor",1,1,function(a)
    local dev = P.index(a[1])
    return ((dev >> 12) & 0xffffff00) | (dev & 0xff)
  end)
  local function owner(a,nofollow)
    H.dirfd(a[4])
    local path,_,obj = H.path(a[1])
    local uid,gid = P.index(a[2]),P.index(a[3])
    if uid < -1 or gid < -1 or uid > 0xffffffff or gid > 0xffffffff then
      P.fail("OverflowError",
        (uid < -1 and "uid" or gid < -1 and "gid" or uid > 0xffffffff and "uid" or "gid").." is "..((uid < -1 or gid < -1) and "less than minimum" or "greater than maximum"))
    end
    check(obj,nil,dfs.chown(path,uid & 0xffffffff,gid & 0xffffffff,nofollow))
    return N
  end
  define("chown",3,3,function(a) return owner(a,not follow(a[5])) end,
    {path=1,uid=2,gid=3,dir_fd=4,follow_symlinks=5})
  define("lchown",3,3,function(a) return owner(a,true) end,{path=1,uid=2,gid=3})
end
return {install=install}
