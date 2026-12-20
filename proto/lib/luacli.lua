-- SPDX-License-Identifier: MIT
-- run an unmodified Lua CLI (io.*, os.exit, require, arg) inside a strand. MIT
local ROOT=(DSH_LIB or ".").."/clitools/"
local function file(fd) local b="" local F={dsh_fd=fd}
  function F:write(...)
    for i=1,select("#",...) do
      b=b..tostring((select(i,...)))
    end
    if #b>8192 or fd==2 then
      if not vp.write(fd,b) then
        R.throw("exit",141)
      end b=""
    end
    return self
  end
  function F:flush() if b~="" then local d=b b="" if not vp.write(fd,d) then F.failed=true end end return self end
  function F:read(f)
    f=f or "l"
    if math.type(f)=="integer" then
      local d,m,e=vp.read(fd,f)
      if d==nil then
        return nil,m,e
      end
      if d=="" then
        return nil
      end
      return d
    end f=tostring(f):gsub("^%*","")
    if f=="a" then
      local t={}
      while true do
        local d=vp.read(fd)
        if not d or d=="" then
          break
        end t[#t+1]=d
      end
      return table.concat(t)
    end
    local l,ok=vp.readline(fd)
    if not ok and l=="" then
      return nil
    end
    return f=="L" and ok and l.."\n" or l
  end
  function F:lines()
    return function()
      return self:read("l")
    end
  end function F:close()
    return true
  end function F:setvbuf()
    return true
  end function F:seek(w,n)
    return vp.seek(fd,n or 0,w or "cur")
  end
  return F
end
local bc={}
local function loadm(n,E)
  local b=bc[n]
  if not b then
    local f=vp.libload(ROOT..n..".lua")
    if not f then
      return nil
    end b=string.dump(f) bc[n]=b
  end
  return load(b,"="..n,"b",E)
end
return function(script) return function(S,a)
  local i,o,e=file(0),file(1),file(2) local loaded={} local E
  local xio=setmetatable({stdin=i,stdout=o,stderr=e,write=function(...)
    return o:write(...)
  end,read=function(...)
    return i:read(...)
  end,lines=function(p,...)
    if p then
      return io.lines(p,...)
    end return i:lines()
  end,popen=function()
    error("io.popen: use sh.run",2)
  end},{__index=io})
  local xos=setmetatable({exit=function(c)
    if c==nil or c==true then
      c=0
    elseif c==false then
      c=1
    end R.throw("exit",c)
  end,getenv=function(k)
    return R.get(S,k)
  end,execute=function(c)
    return R.luacmd.sh(S,{"sh","-c",c})==0
  end},{__index=os})
  E=setmetatable({vp=vp,io=xio,os=xos,arg=table.move(a,2,#a,1,{[0]=a[1]})},{__index=_G}) E._G=E E.package=setmetatable({loaded=loaded},{__index=package})
  E.print=function(...) local t=table.pack(...) for k=1,t.n do t[k]=tostring(t[k]) end o:write(table.concat(t,"\t"),"\n") end
  E.require=function(n)
    if loaded[n]==nil then
      local f=loadm(n,E)
      if not f then
        error("module '"..n.."' not found",2)
      end loaded[n]=f(n) or true
    end
    return loaded[n]
  end
  local f=assert(loadm(script,E))
  local ok,er=pcall(f,table.unpack(a,2)) o:flush()
  if ok then
    if math.type(er)=="integer" and er~=0 then
      return er
    end
    return o.failed and 1 or 0
  end
  if type(er)=="table" and er.k=="exit" then
    return er.n==0 and o.failed and 1 or er.n
  end
  if type(er)=="table" then error(er,0) end vp.write(2,tostring(er).."\n") return 1 end end
