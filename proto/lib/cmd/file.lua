-- SPDX-License-Identifier: MIT
-- file: type detection for common formats (lib/clitools/filetype.lua, no libmagic database).
-- Exact for text, JSON, XML/HTML, images, archives; ELF/executables and other wording that
-- differs across file(1) versions go to the real file when there is one.
local R,NAME=...
local L=R.luacli or vp.libload((DSH_LIB or ".").."/luacli.lua",_ENV)() R.luacli=L
local scan=vp.libload((DSH_LIB or ".").."/cmd/_scan.lua",_ENV)()
local SP={s0="biLhNsv",s1="fFe",l0={brief=1,mime=1,["mime-type"]=1,["mime-encoding"]=1,dereference=1,["no-dereference"]=1,["no-pad"]=1,["no-buffer"]=1}}
-- filetype.lua, loaded once for all operands (false: it would not load)
local ftm
local function filetype() if ftm==nil then local ok,m=pcall(function() return vp.libload((DSH_LIB or ".").."/clitools/filetype.lua",_ENV)() end) ftm=ok and m or false end return ftm end
return {run=function(S,a) return L("cmd.file")(S,a) end,
  accepts=function(a)
    if not scan(a,SP) then return false end
    local dfs=require "dfs"
    local skip=false
    for i=2,#a do local x=a[i]
      if skip then skip=false
      elseif x=="-F" or x=="-f" or x=="-e" or x=="--separator" or x=="--exclude" then skip=true
      elseif x:sub(1,1)~="-" or x=="-" then
        if x~="-" then local st=dfs.stat(x,true) if not st then return false end
          if st.type~="f" then goto next_operand end
          -- a file that cannot be opened (the policy denied it) is not a case for another program: the built-in
          -- file runs and reports it
          local fd=vp.open(x,"r") if not fd then return true end
          local h=vp.read(fd,5)
          vp.close(fd)
          if h and h:match("^\127ELF[\1\2]") then return false end
          if st.mode&0xE00~=0 then return false end
          local ft=filetype()
          if ft then local d=ft.describe(x,{follow=false}) if d=="data" or not d then return false end end
        end end
      ::next_operand::
    end
    return true end}
