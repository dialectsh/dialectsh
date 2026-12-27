-- SPDX-License-Identifier: MIT
-- The threaded applet cannot fork itself for pass-through mode. In the
-- utility process, pipe its newc writer into its extractor in the destination.
local R=...
local writer=R.worker[[
  local S=...
  S.st=R.exec(S,S.cpio.write,nil,"util",{"applet"})
]]
local reader=R.worker[[
  local S=...
  local ok,e=vp.chdir(S.cpio.dir)
  if ok then
    S.st=R.exec(S,S.cpio.read,nil,"util",{"applet"})
  else
    vp.write(2,"cpio: "..S.cpio.dir..": "..tostring(e).."\n")
    S.st=1
  end
]]

local function pass(S,a)
  local flags=""
  for i=2,#a-1 do
    local x=a[i]
    if x=="--make-directories" then flags=flags.."d"
    elseif x=="--verbose" then flags=flags.."v"
    elseif x:match("^%-[pduLmv]+$") then flags=flags..x:sub(2)
    elseif x~="--quiet" and not (x=="--" and i==#a-1) then return end
  end
  if not flags:find("p") or a[#a]:match("^%-") then return end
  local dir=a[#a]
  if flags:find("d") and not vp.stat(dir) then
    -- (the directories above it too, each with the mode of a new directory)
    local dfs,stop=require("dfs"),0
    while stop<#dir do
      stop=dir:find("/",stop+2,true) or #dir+1
      local part=dir:sub(1,stop-1)
      local ok,e=true
      if not vp.stat(part) then ok,e=dfs.mkdir(part,511) end
      if not ok then
        vp.write(2,"cpio: "..part..": "..tostring(e).."\n")
        return 1
      end
    end
  end
  S.cpio={
    dir=dir,
    write={"cpio","-o"..flags:gsub("[^L]","")},
    read={"cpio","-i"..flags:gsub("[pL]","")}
  }
  S.opts.pipefail=true
  return R.pipeline(S,{writer,reader},false,nil,true)
end

local function run(S,a)
  if R.utilname=="cpio" then
    local status=pass(S,a)
    if status then return status end
  end
  return R.exec(S,a,nil,"util",{"applet"})
end
return {run=run,accepts=R.accepts.cpio,wraps=true}
