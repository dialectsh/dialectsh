-- SPDX-License-Identifier: MIT
-- Linux exposes the UTS fields in procfs. Use the running executable's
-- ELF machine on native builds where the kernel has no arch sysctl.
local function install(P,G,H)
  local function read(path,count)
    local fd=H.check(path,nil,vp.open(path,"r"))
    local data,msg,num=vp.read(fd,count)
    vp.close(fd)
    return H.check(path,nil,data,msg,num)
  end
  local function kernel(field)
    return (read("/proc/sys/kernel/"..field,4096):gsub("\n$",""))
  end
  local function machine()
    local elf=read("/proc/self/exe",20)
    local order=elf:byte(6)==1 and "<" or ">"
    local id=string.unpack(order.."I2",elf,19)
    local names={[3]="i686",[62]="x86_64",[183]="aarch64",[22]="s390x",
                 [243]="riscv64",[21]=order=="<" and "ppc64le" or "ppc64"}
    if not names[id] then P.fail("OSError","unknown machine architecture") end
    return names[id]
  end
  local fields={"sysname","nodename","release","version","machine"}
  local result
  G.uname_result,result=R.need("python/structseq")(P,"posix","uname_result",fields)
  H.define("uname",0,0,function()
    return result({kernel("ostype"),kernel("hostname"),kernel("osrelease"),kernel("version"),machine()})
  end)
end
return install
