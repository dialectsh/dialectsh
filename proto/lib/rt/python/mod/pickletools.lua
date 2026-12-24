-- SPDX-License-Identifier: MIT
-- Python imports pickletools for iterating over pickle opcodes.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local codes=R.need("python/pickle_codes")
  local widths={K=1,M=2,J=4,h=1,j=4,q=1,r=4,[128]=1,[130]=1,[131]=2,[132]=4,[149]=8}
  local sizes={X=4,T=4,U=1,B=4,C=1,[138]=1,[139]=4,[140]=1,[141]=8,[142]=8,[150]=8}
  local cls=H.class("OpcodeInfo",{__module__="pickletools"})
  G.OpcodeInfo=cls
  G.genops=P.native(function(a,k)
    checkPositional(P, a, k, 1)
    local source=a[1]
    if P.byte_kind(P.kind(source)) then source=H.call(P.attr(P.import_module("io",0),"BytesIO"),source) end
    local done=false
    local function read(n)
      if n<0 then P.fail("ValueError", "expected a length, got a negative number") end
      local s=P.buffer(H.method(source,"read",n))
      if #s~=n then P.fail("ValueError","pickle exhausted before seeing STOP") end
      return s
    end
    local function line()
      local s=P.buffer(H.method(source,"readline"))
      if s:sub(-1)~="\n" then P.fail("ValueError", "no newline found when trying to read a line") end
      return s:sub(1,-2)
    end
    return P.iterator(function()
      if done then return end
      local pos=H.method(source,"tell")
      local c=read(1)
      if not codes[c] then P.fail("ValueError","unknown opcode") end
      local op=P.instance(cls)
      op.attrs.name,op.attrs.code=codes[c],utf8.char(c:byte())
      local arg=P.none
      local width,size=widths[c] or widths[c:byte()],sizes[c] or sizes[c:byte()]
      if width then arg=string.unpack((c=="J" and "<i" or "<I")..width,read(width))
      elseif size then
        local raw=read(string.unpack("<I"..size,read(size)))
        if c=="\138" or c=="\139" then
          arg=P.call(P.attr(P.builtins.int,"from_bytes"),{P.bytes(raw),"little"},{{"signed",true}})
        elseif c=="\150" then arg=P.bytearray(raw)
        elseif c=="B" or c=="C" or c=="\142" then arg=P.bytes(raw)
        else arg=raw end
      elseif c=="G" then arg=string.unpack(">d",read(8))
      elseif c=="c" or c=="i" then arg=line().." "..line()
      elseif c:find("[ILpg]") then arg=H.call(P.builtins.int,(line():gsub("L$","")))
      elseif c=="F" then arg=H.call(P.builtins.float,line())
      elseif c:find("[PSV]") then arg=line() end
      done=c=="."
      return P.tuple({op,arg,pos})
    end)
  end)
end
return M
