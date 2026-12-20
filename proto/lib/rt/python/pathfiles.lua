-- SPDX-License-Identifier: MIT
-- Implement filesystem operations for pathlib.
local dfs=require("dfs")
local paths=R.need("python/pathglob")
local function install(P,G,H,method,make,derive,ns,os,posix)
  local N=P.none
  local U=R.need("python/stdlib")(P)
  local function call(mod,key,...)
    return P.call(P.attr(mod,key),{...},{})
  end
  local function def(key,min,max,fn,keys)
    method(ns,key,min,max,fn,keys)
  end
  ns.cwd=U.call(P.builtins.classmethod,P.native(function(a,k)
    U.bind(a,k,{"cls"})
    return U.call(a[1],call(os,"getcwd"))
  end))
  ns.from_uri=U.call(P.builtins.classmethod,P.native(function(a,k)
    local uri=U.bind(a,k,{"cls","uri"}).uri
    if type(uri)~="string" then P.fail("TypeError") end
    if uri:sub(1,5)~="file:" then P.fail("ValueError","URI does not start with 'file:'") end
    local s=uri:sub(6)
    if s:sub(1,3)=="///" then s=s:sub(3)
    elseif s:sub(1,12)=="//localhost/" then s=s:sub(12) end
    s=s:gsub("%%(%x%x)",function(pair) return string.char(tonumber(pair,16)) end)
    if s:sub(1,1)~="/" then P.fail("ValueError","URI is not absolute") end
    return U.call(a[1],call(os,"fsdecode",P.bytes(s)))
  end))
  local function expand(x)
    local s=call(posix,"expanduser",x.path)
    if x.path:sub(1,1)=="~" and s==x.path then P.fail("RuntimeError") end
    return derive(x,s)
  end
  ns.home=P.native(function() return expand(make(G.PosixPath,"~")) end)
  def("expanduser",0,0,expand)
  def("absolute",0,0,function(x)
    if x.anchor~="" then return x end
    return derive(x,call(os,"getcwd"),x.path)
  end)
  def("resolve",0,1,function(x,a)
    local path=P.call(P.attr(posix,"realpath"),{x.path},{{"strict",a[1] or false}})
    return derive(x,path)
  end,{strict=2})
  def("stat",0,0,function(x,a)
    return call(os,not U.enabled(a[1]) and "lstat" or "stat",x)
  end,{follow_symlinks=2})
  def("lstat",0,0,function(x) return call(os,"lstat",x) end)
  def("samefile",1,1,function(x,a) return call(posix,"samefile",x,a[1]) end,{other_path=2})
  def("is_mount",0,0,function(x) return call(posix,"ismount",x) end)
  def("is_junction",0,0,function(x) return call(posix,"isjunction",x) end)
  def("chmod",1,1,function(x,a)
    if not U.enabled(a[2]) and call(posix,"islink",x) then P.fail("NotImplementedError") end
    return call(os,"chmod",x,a[1])
  end,{mode=2,follow_symlinks=3})
  def("symlink_to",1,2,function(x,a) return call(os,"symlink",a[1],x) end,{target=2,target_is_directory=3})
  def("readlink",0,0,function(x) return derive(x,call(os,"readlink",x)) end)
  for _,key in ipairs({"rename","replace"}) do
    def(key,1,1,function(x,a)
      call(os,key,x,a[1])
      return derive(x,a[1])
    end,{target=2})
  end
  def("mkdir",0,3,function(x,a)
    if P.truth(a[2] or false) then return call(os,"makedirs",x,a[1] or 511,a[3] or false) end
    local path=H.path(x)
    local ok,msg,n=dfs.mkdir(path,P.index(a[1] or 511))
    if not ok and P.truth(a[3] or false) and call(posix,"isdir",x) then return N end
    H.check(path,nil,ok,msg,n)
    return N
  end,{mode=2,parents=3,exist_ok=4})
  def("rmdir",0,0,function(x) return call(os,"rmdir",x) end)
  def("unlink",0,1,function(x,a)
    local ok,e=pcall(call,os,"unlink",x)
    if not ok and not (P.truth(a[1] or false) and type(e)=="table" and e.attrs and e.attrs.errno==2) then error(e,0) end
    return N
  end,{missing_ok=2})
  def("touch",0,2,function(x,a)
    local path=H.path(x)
    local exist=U.enabled(a[2])
    if exist and dfs.stat(path) then return call(os,"utime",x) end
    local h <close> = H.check(path,nil,dfs.hold(path,true,true))
    local fd=H.check(path,nil,h:open(exist and "wc" or "wx",P.index(a[1] or 438)))
    vp.close(fd)
    return N
  end,{mode=2,exist_ok=3})
  ns.open=P.native_method(function(a,k) return P.call(P.builtins.open,a,k) end)
  for _,key in ipairs({"read_bytes","write_bytes","read_text","write_text"}) do
    local write=key:sub(1,1)=="w"
    local binary=key:sub(-5)=="bytes"
    local i=write and 1 or 0
    local keys={encoding=i+2,errors=i+3,newline=i+4}
    if binary then keys={} end
    if write then keys.data=2 end
    def(key,i,binary and i or i+3,function(x,a)
      if write and binary then a[1]=P.bytes(P.buffer(a[1])) end
      if write and not binary and type(a[1])~="string" then P.fail("TypeError") end
      local mode=(write and "w" or "r")..(binary and "b" or "")
      local file=P.call(P.builtins.open,{x.path,mode,-1,U.optional(a[i+1],N),U.optional(a[i+2],N),U.optional(a[i+3],N)},{})
      local ok,result=pcall(call,file,write and "write" or "read",a[1] and write and a[1] or nil)
      call(file,"close")
      if not ok then error(result,0) end
      return result
    end,keys)
  end
  def("iterdir",0,0,function(x)
    local names=call(os,"listdir",x)
    return P.generator(function()
      for name in P.iter(names) do P.yieldval(derive(x,x,name)) end
      return N
    end)
  end)
  for _,key in ipairs({"glob","rglob"}) do
    def(key,1,1,function(x,a)
      local pat,b=H.path(a[1])
      if b then P.fail("TypeError") end
      if pat:sub(1,1)=="/" then P.fail("NotImplementedError") end
      if key=="rglob" then pat="**/"..pat end
      if pat=="" then P.fail("ValueError") end
      local root=H.path(x)
      return paths.scan(P,root,pat,{
        path=true,hidden=true,recursive=true,sensitive=a[2],follow=P.truth(a[3] or false),
        wrap=function(path) return derive(x,x,path) end,
      })
    end,{pattern=2,case_sensitive=3,recurse_symlinks=4})
  end
  def("walk",0,2,function(x,a)
    local down,follow=U.enabled(a[1]),P.truth(a[3] or false)
    local function visit(dir)
      local rows,msg,n=dfs.readdir(dir.path)
      if not rows then
        if a[2] and a[2]~=N then
          local _,exc=pcall(H.check,dir.path,nil,nil,msg,n)
          P.call(a[2],{exc},{})
        end
        return
      end
      local dirs,files={},{}
      for _,row in ipairs(rows) do
        local d=row[2]=="d" or (follow and row[2]=="l" and call(posix,"isdir",derive(x,dir,row[1])))
        local target=d and dirs or files
        target[#target+1]=row[1]
      end
      local names=P.list(dirs)
      local result=P.tuple({dir,names,P.list(files)})
      if down then P.yieldval(result) end
      for name in P.iter(names) do visit(derive(x,dir,name)) end
      if not down then P.yieldval(result) end
    end
    H.path(x)
    return P.generator(function() visit(x) return N end)
  end,{top_down=2,on_error=3,follow_symlinks=4})
end
return {install=install}
