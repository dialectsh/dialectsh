-- SPDX-License-Identifier: MIT
-- Directory removal retains the host's mount and symlink checks.
local dfs=R.dfs()
local paths=R.need("python/pathglob")
return function(P,G,H,os,posix)
  local function propagate(_,_,err) error(err,0) end
  local N,B=P.none,P.builtins
  local function protected(path,bytes,report)
    local function operation(fn,name,action)
      local value
      P.protect(function()
        value=action()
      end,{{function() return B.OSError end,function(err)
        if name~=path and P.matches(err,B.FileNotFoundError) then return end
        report(fn,H.wrap(name,bytes),err)
      end}})
      return value
    end
    local function check(name,...)
      return H.check(H.wrap(name,bytes),nil,...)
    end
    local function visit(h,name,directory)
      local result,msg,n,where,refused=h:rmtree()
      if result then return end
      if refused and report==propagate then
        -- a policy keeps a name of the tree: nothing was removed, and that name is the one told
        local kept=paths.join(name,where:match("/(.*)$") or "")
        operation(P.attr(os,"unlink"),kept,function() check(kept,nil,msg,n) end)
      end
      if directory and n==13 and where and where:find("/",1,true) then
        -- A child failed. Continue through the remaining held entries so
        -- the caller can repair permissions or handle each error separately.
        local rows=operation(P.attr(os,"scandir"),name,function() return check(name,h:list()) end)
        for _,row in ipairs(rows or {}) do
          local child=paths.join(name,row[1])
          local entry <close> = operation(P.attr(os,"lstat"),child,function()
            return check(child,dfs.hold(row[1],false,false,h))
          end)
          if entry then visit(entry,child,row[2]=="d") end
        end
        operation(P.attr(os,"rmdir"),name,function() return check(name,h:unlink(true)) end)
      else
        local fn=P.attr(os,directory and "rmdir" or "unlink")
        operation(fn,name,function() check(name,nil,msg,n) end)
      end
    end
    local h <close> = operation(P.attr(os,"lstat"),path,function() return check(path,dfs.hold(path,false)) end)
    if not h then return end
    local st=operation(P.attr(os,"lstat"),path,function() return check(path,h:stat(true)) end)
    if not st then return end
    if st.type=="l" then
      operation(P.attr(posix,"islink"),path,function() P.fail("OSError","Cannot call rmtree on a symbolic link") end)
      return
    end
    if st.type~="d" then
      operation(P.attr(os,"scandir"),path,function() return check(path,h:list()) end)
      operation(P.attr(os,"rmdir"),path,function() return check(path,h:unlink(true)) end)
      return
    end
    local real=operation(P.attr(os,"lstat"),path,function() return check(path,vp.realpath(path)) end)
    if not real then return end
    local cwd=H.cwd()
    if real=="/" or real==cwd or cwd:sub(1,#real+1)==real.."/" or path:find("/%.%.?/*$") then
      P.fail("OSError","unsafe directory")
    end
    visit(h,path,true)
  end
  H.define("rmtree",1,3,function(a)
    local path,bytes=H.path(a[1])
    local ignore=P.truth(a[2] or false)
    local report=propagate
    if ignore then report=function() end
    elseif a[4]~=nil and a[4]~=N then
      report=function(fn,name,err) P.call(a[4],{fn,name,err},{}) end
    elseif a[3]~=nil and a[3]~=N then
      report=function(fn,name,err)
        P.call(a[3],{fn,name,P.tuple({err.cls,err,P.attr(err,"__traceback__")})},{})
      end
    end
    if a[5]~=nil and a[5]~=N then
      local fd=P.index(a[5])
      if not P.tempfds or not P.tempfds[fd] then H.check(nil,nil,nil,vp.strerror(9),9) end
      if path~="" and path:sub(1,1)~="/" then path="/proc/thread-self/fd/"..fd.."/"..path end
    end
    protected(path,bytes,report)
    return N
  end,{path=1,ignore_errors=2,onerror=3,onexc=4,dir_fd=5})
  local remove_tree=G.rmtree
  local callable=P.class("rmtree",{}, {avoids_symlink_attacks=true,
    __call__=P.native_method(function(a,k)
      table.remove(a,1)
      return P.call(remove_tree,a,k)
    end)})
  G.rmtree=P.instance(callable)
  return function(path) protected(path,false,propagate) end
end
