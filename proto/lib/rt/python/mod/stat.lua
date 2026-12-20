-- SPDX-License-Identifier: MIT
-- Python imports stat for file type tests and permission masks.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local function unary(fn)
    return P.native(function(a,k)
      checkPositional(P, a, k, 1)
      return fn(P.index(a[1]))
    end)
  end
  local types = {FIFO=1,CHR=2,DIR=4,BLK=6,REG=8,LNK=10,SOCK=12,DOOR=0,PORT=0,WHT=0}
  for name,n in pairs(types) do
    G["S_IF"..name] = n << 12
    G["S_IS"..name] = unary(function(m) return n ~= 0 and m & 0xf000 == n << 12 end)
  end
  G.S_IFMT = unary(function(m) return m & 0xf000 end)
  G.S_IMODE = unary(function(m) return m & 4095 end)
  G.S_ISUID, G.S_ISGID, G.S_ISVTX = 2048,1024,512
  for i,name in ipairs({"OTH","GRP","USR"}) do
    local bit = 1 << (3*(i-1))
    G["S_IR"..name], G["S_IW"..name], G["S_IX"..name] = bit*4,bit*2,bit
    G["S_IRWX"..name:sub(1,1)] = bit*7
  end
  G.S_IREAD, G.S_IWRITE, G.S_IEXEC = 256,128,64
  for i,name in ipairs({"MODE","INO","DEV","NLINK","UID","GID","SIZE","ATIME","MTIME","CTIME"}) do
    G["ST_"..name] = i-1
  end
  local symbols = {[1]="p",[2]="c",[4]="d",[6]="b",[8]="-",[10]="l",[12]="s"}
  G.filemode = unary(function(m)
    local s = symbols[(m >> 12) & 15] or "?"
    for i=8,0,-1 do
      local on = m & (1 << i) ~= 0
      local c = ("xwr"):sub(i%3+1,i%3+1)
      if i%3 == 0 and m & (512 << (i//3)) ~= 0 then
        c = i == 0 and "t" or "s"
        s = s .. (on and c or c:upper())
      else
        s = s .. (on and c or "-")
      end
    end
    return s
  end)
end
return M
