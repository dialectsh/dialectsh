-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
local keys={i="_STDBUF_I",o="_STDBUF_O",e="_STDBUF_E"}
local function bad(msg) H.fail("stdbuf: "..msg,125) end
return {wraps=true,run=function(S,a)
  if a[2]=="--version" then vp.write(1,"stdbuf (dialectsh) "..R.VERSION.."\n") return 0 end
  local i,env=2,{}
  while a[i] and a[i]:match("^%-.") do
    local x=a[i]
    i=i+1
    if x=="--" then break end
    x=x:gsub("^%-%-input=?","-i"):gsub("^%-%-output=?","-o"):gsub("^%-%-error=?","-e")
    local k,v=x:match("^%-([ioe])(.*)")
    if not k then bad("invalid option "..x) end
    if v=="" then v=a[i] i=i+1 end
    local given=v
    if v then
      -- a size as coreutils reads it: +N, and K M G ... with B or D for powers of 1000, iB for powers of 1024
      local n,letter,unit=v:match("^%+?(%d*)([kKMGTPEZYRQ])(.*)$")
      if n and (unit=="" or unit=="B" or unit=="D" or unit=="iB") then
        local power=("KMGTPEZYRQ"):find(letter:upper(),1,true)
        if n=="" then n="1" end
        v=tostring(tonumber(n)*((unit=="B" or unit=="D") and 1000 or 1024)^power):gsub("%.0$","")
      elseif v:match("^%+%d+$") then v=v:sub(2) end
    end
    if v=="L" and k=="i" then
      vp.write(2,"stdbuf: line buffering stdin is meaningless\nTry 'stdbuf --help' for more information.\n")
      error({k="exit",n=125},0)
    end
    if not v then bad("option requires an argument -- '"..k.."'\nTry 'stdbuf --help' for more information.") end
    if not (v=="L" or v:match("^%d+$")) then bad("invalid mode '"..given.."'") end
    local digits=v:gsub("^0+", "")
    if v~="L" and (#digits>20 or #digits==20 and digits>"18446744073709551615") then
      bad("invalid mode: Value too large for defined data type")
    end
    env[#env+1]={keys[k],v}
  end
  if #env==0 then bad("you must specify a buffering mode option") end
  if not a[i] then bad("missing operand") end
  -- Dynamic children can use the host's stdio adapter when installed.
  for _,dir in ipairs{"/usr/libexec/coreutils","/usr/lib/coreutils","/usr/lib64/coreutils",
      "/usr/lib/x86_64-linux-gnu/coreutils","/usr/lib/aarch64-linux-gnu/coreutils"} do
    local lib=dir.."/libstdbuf.so"
    if vp.stat(lib) then
      local old=R.get(S,"LD_PRELOAD")
      env[#env+1]={"LD_PRELOAD",old and old~="" and old..":"..lib or lib}
      break
    end
  end
  local argv=R.subargv(a,i)
  -- (a process that is this stdbuf becomes the command, as the system's stdbuf execs it)
  if R.isown(a) then S.execreal=true end
  -- (a path that cannot run, in coreutils' words and statuses)
  if argv[1]:find("/",1,true) then
    local st=vp.stat(argv[1])
    if not st then H.fail("stdbuf: failed to run command "..R.lquote(S,argv[1])..": No such file or directory",127) end
    if st.type=="d" or not vp.access(argv[1],"x") then
      H.fail("stdbuf: failed to run command "..R.lquote(S,argv[1])..": Permission denied",126)
    end
  end
  local missingInterpreter=false
  -- (under a policy or untrusted a bundled utility runs, as for every other command: the hooks do not see what the
  -- host's opens, and the restricted mode does not reach it. A shell is ours without them too, as behind env; the C
  -- utilities it starts honour the settings, vp_stdbuf in core/vp_stdio.c)
  local shell=(argv[1]=="bash" or argv[1]=="sh") and R.resolve(S,argv[1],"util")=="lua"
  if not argv[1]:find("/",1,true) and #R.hooks==0 and not vp.untrusted() and not shell then
    for dir in ((R.get(S,"PATH") or "/usr/bin:/bin")..":"):gmatch("([^:]*):") do
      local path=(dir=="" and "." or dir).."/"..argv[1]
      local fd,_,kind,x,head=vp.execrec(path)
      if fd then vp.close(fd) end
      local interpreter=head and head:match("^#!%s*(%S+)")
      if fd and x and interpreter and not vp.access(interpreter,"x") then missingInterpreter=true end
      if fd and kind=="f" and x and (not interpreter or vp.access(interpreter,"x")) then
        return R.exec(S,argv,env,"util",{"external",path})
      end
    end
  end
  if missingInterpreter then H.fail("stdbuf: failed to run command: No such file or directory",127) end
  return R.exec(S,argv,env,"util")
end}
