-- SPDX-License-Identifier: MIT
-- Python imports tempfile for temporary file and directory creation and cleanup.
local dfs=require("dfs")
local paths=R.need("python/pathglob")
local disk=R.need("python/disk")
local M = {}
function M.init(P, G)
  local H=R.need("python/oshost").new(P,G)
  local N,define,check=P.none,H.define,H.check
  local os=P.import_name("os",nil,0)
  local io=P.import_name("io",nil,0)
  local stdlib = R.need("python/stdlib")(P)
  local function absolute(path)
    return stdlib.method(P.attr(os,"path"),"abspath",path)
  end
  G.tempdir=N
  G._text_openflags= P.attr(os,"O_RDWR") | P.attr(os,"O_CREAT") | P.attr(os,"O_EXCL")
  G._bin_openflags=G._text_openflags
  G._infer_return_type=P.native(function(a,k)
    if #k>0 then P.fail("TypeError") end
    local kind
    for _,v in ipairs(a) do
      if v~=N then
        local _,b=H.path(v)
        if kind~=nil and kind~=b then P.fail("TypeError","mixed path types") end
        kind=b
      end
    end
    if kind==nil and G.tempdir~=N then kind=select(2,H.path(G.tempdir)) end
    return kind and P.builtins.bytes or P.builtins.str
  end)
  define("_candidate_tempdir_list",0,0,function()
    local dirs={}
    for _,k in ipairs({"TMPDIR","TEMP","TMP"}) do
      local v=stdlib.method(os,"getenv",k)
      if v~=N and v~="" then dirs[#dirs+1]=v end
    end
    for _,d in ipairs({"/tmp","/var/tmp","/usr/tmp",H.cwd()}) do dirs[#dirs+1]=d end
    return P.list(dirs)
  end)
  local function candidate(seq)
    local name=P.call(P.builtins.next,{seq},{})
    if type(name)~="string" or name:find("[/%z]") then P.fail("ValueError","invalid temporary name") end
    return name
  end
  define("_get_default_tempdir",0,0,function()
    local seq=P.call(G._RandomNameSequence,{},{})
    for dir in P.iter(P.call(G._candidate_tempdir_list,{},{})) do
      local root=absolute(dir)
      for _=1,100 do
        local path=paths.join(root,candidate(seq))
        local ok,fd=pcall(stdlib.method,os,"open",path,G._bin_openflags,384)
        if ok then
          local wrote,err=pcall(stdlib.method,os,"write",fd,P.bytes("test"))
          stdlib.method(os,"close",fd)
          stdlib.method(os,"unlink",path)
          if wrote then return root end
          if not P.is_exception(err) or not P.matches(err,P.builtins.OSError) then error(err,0) end
          break
        end
        if not P.is_exception(fd) or not P.matches(fd,P.builtins.OSError) then error(fd,0) end
        if not P.matches(fd,P.builtins.FileExistsError) then break end
      end
    end
    P.fail("FileNotFoundError","No usable temporary directory found")
  end)
  local function tempdir()
    if G.tempdir==N then G.tempdir=P.call(G._get_default_tempdir,{},{}) end
    return H.path(G.tempdir)
  end
  define("gettempdir",0,0,function() return (tempdir()) end)
  define("gettempdirb",0,0,function() return P.bytes((tempdir())) end)
  G.template,G.TMP_MAX="tmp",238328
  define("gettempprefix",0,0,function() return G.template end)
  define("gettempprefixb",0,0,function() return P.bytes(G.template) end)
  local chars="abcdefghijklmnopqrstuvwxyz0123456789_"
  local seq={characters=chars,__iter__=P.native_method(function(a) return a[1] end)}
  seq.__next__=P.native_method(function()
    local s=""
    while #s<8 do
      local raw=P.buffer(stdlib.method(os,"urandom",8))
      for i=1,8 do
        local n=raw:byte(i)
        if n<222 and #s<8 then s=s..chars:sub(n%37+1,n%37+1) end
      end
    end
    return s
  end)
  G._RandomNameSequence=P.class("_RandomNameSequence",{},seq)
  local names=P.instance(G._RandomNameSequence)
  define("_get_candidate_names",0,0,function() return names end)
  define("mktemp",0,3,function(a)
    local pre,post=stdlib.optional(a[2],"tmp"),stdlib.optional(a[1],"")
    if type(pre)~="string" or type(post)~="string" then P.fail("TypeError") end
    local dir=a[3]
    if dir==nil or dir==N then dir=tempdir() end
    local root,b=H.path(dir)
    if b then P.fail("TypeError") end
    local seq=P.call(G._get_candidate_names,{},{})
    for _=1,G.TMP_MAX do
      local path=paths.join(root,pre..candidate(seq)..post)
      if not stdlib.method(P.attr(os,"path"),"lexists",path) then return path end
    end
    P.fail("FileExistsError")
  end,{suffix=1,prefix=2,dir=3})
  local function create(suffix,prefix,dir,directory)
    local bytes
    local function arg(x,fallback)
      if x==nil or x==N then return fallback end
      local s,b=H.path(x)
      if bytes~=nil and bytes~=b then P.fail("TypeError") end
      bytes=b
      return s
    end
    local pre,post=arg(prefix,"tmp"),arg(suffix,"")
    local default,default_bytes
    if dir==nil or dir==N then default,default_bytes=tempdir() end
    local root=absolute(arg(dir,default))
    if bytes==nil then bytes=default_bytes end
    local seq=P.call(G._get_candidate_names,{},{})
    for _=1,G.TMP_MAX do
      local id=candidate(seq)
      local path=paths.join(root,pre..id..post)
      local h=check(path,nil,dfs.hold(path,false))
      local value,msg,n
      if directory then value,msg,n=h:mkdir(448,true)
      else value,msg,n=h:open("rwx",384) end
      if value then
        if not directory then h:close() end
        return H.wrap(path,bytes),directory and h or value,path
      end
      h:close()
      if n~=17 then check(path,nil,value,msg,n) end
    end
    P.fail("FileExistsError")
  end
  define("mkstemp",0,4,function(a)
    local path,fd=create(a[1],a[2],a[3])
    P.tempfds=P.tempfds or {}
    local h=disk.track(P)
    h.fd=fd
    P.tempfds[fd]=h
    return P.tuple({fd,path})
  end,{suffix=1,prefix=2,dir=3,text=4})
  define("_mkstemp_inner",5,5,function(a)
    if P.index(a[4])~=G._bin_openflags then P.fail("ValueError","unsupported flags") end
    local kind=P.call(G._infer_return_type,{a[1],a[2],a[3]},{})
    if kind~=a[5] then P.fail("TypeError") end
    return P.call(G.mkstemp,{a[3],a[2],a[1]},{})
  end)
  define("mkdtemp",0,3,function(a)
    local path,h=create(a[1],a[2],a[3],true)
    h:close()
    return path
  end,{suffix=1,prefix=2,dir=3})
  local function remove_tree(h)
    local previous
    while true do
      local ok,msg,n,where=h:rmtree()
      if ok or n~=13 or not where or where==previous then return ok,msg,n end
      previous=where
      -- Hold each entry by name so chmod works even without search access.
      -- dir(true) verifies that the held entry itself is a directory.
      local dir=h
      for name in where:gmatch("/([^/]+)") do
        if not dir:access(3) then dir:chmod(448) end
        local child=dfs.hold(name,false,false,dir)
        if not child then break end
        local verified <close> = child:dir(true)
        if not verified then
          child:close()
          break
        end
        if dir~=h then dir:close() end
        dir=child
      end
      dir:chmod(448)
      if dir~=h then dir:close() end
    end
  end
  local directory={}
  local cls=P.class("TemporaryDirectory",{},directory)
  define("TemporaryDirectory",0,4,function(a)
    local obj=P.instance(cls)
    obj.delete=a[5]==nil or P.truth(a[5])
    obj.ignore=P.truth(a[4] or false)
    local path,h,raw=create(a[1],a[2],a[3],true)
    obj.attrs.name=path
    obj.path,obj.identity=raw,h:stat(true)
    obj.dir=h
    if obj.delete then obj.guard=disk.track(P,function() remove_tree(h) end) end
    return obj
  end,{suffix=1,prefix=2,dir=3,ignore_cleanup_errors=4,delete=5})
  cls.constructor=G.TemporaryDirectory
  G.TemporaryDirectory=cls
  local function cleanup(x)
    if not x.dir and x.identity then
      local h,msg,n=dfs.hold(x.path,false)
      if not h then
        if n~=2 and not x.ignore then check(x.attrs.name,nil,h,msg,n) end
        return N
      end
      local st=h:stat(true)
      if not st or st.type~="d" or st.dev~=x.identity.dev or st.ino~=x.identity.ino then
        h:close()
        return N
      end
      x.dir=h
    end
    if x.dir then
      local ok,msg,n=remove_tree(x.dir)
      if not ok and n~=2 and not x.ignore then check(x.attrs.name,nil,ok,msg,n) end
      if x.guard then x.guard.cleanup=nil end
      x.dir:close()
      x.dir,x.identity=nil,nil
    end
    return N
  end
  directory.cleanup=P.native_method(function(a) return cleanup(a[1]) end)
  directory.__enter__=P.native_method(function(a) return a[1].attrs.name end)
  directory.__exit__=P.native_method(function(a)
    local obj=a[1]
    if obj.delete then cleanup(obj)
    elseif obj.dir then
      obj.dir:close()
      obj.dir=nil
    end
    return N
  end)
  local function file(a,named)
    local mode=stdlib.optional(a[1],"w+b")
    local args={"",mode,stdlib.optional(a[2],-1),stdlib.optional(a[3],N),stdlib.optional(a[9],N),stdlib.optional(a[4],N)}
    local delete=a[8]==nil or P.truth(a[8])
    local on_close=a[10]==nil or P.truth(a[10])
    local delayed
    local obj=R.need("python/mod/io").open(P,args,{},function()
      local name,fd,path=create(a[5],a[6],a[7])
      local function unlink()
        local h <close> = dfs.hold(path,false,true)
        if h then h:unlink(false) end
      end
      if not named then
        unlink()
        return fd,fd
      end
      if delete then
        if on_close then return fd,name,unlink end
        delayed=disk.track(P,unlink)
      end
      return fd,name
    end)
    if obj.attrs.mode=="wb+" then obj.attrs.mode="rb+" end
    obj.attrs.fileno=P.native(function()
      if obj.stream.closed then P.fail("ValueError") end
      return obj.stream.fd
    end)
    if named then obj.attrs.delete=delete end
    if delayed then
      local ns={}
      ns.__exit__=P.native_method(function()
        stdlib.method(obj,"close")
        if delayed.cleanup then delayed.cleanup() end
        delayed.cleanup=nil
        return N
      end)
      obj.cls=P.class("_TemporaryFileWrapper",{obj.cls},ns)
      obj.class=obj.cls
    end
    return obj
  end
  define("NamedTemporaryFile",0,9,function(a) return file(a,true) end,
    {mode=1,buffering=2,encoding=3,newline=4,suffix=5,prefix=6,dir=7,delete=8,errors=9,delete_on_close=10})
  define("TemporaryFile",0,8,function(a)
    a[9]=a[8]
    return file(a,false)
  end,{mode=1,buffering=2,encoding=3,newline=4,suffix=5,prefix=6,dir=7,errors=8})
  define("SpooledTemporaryFile",0,9,function(a)
    local limit=P.index(a[1] or 0)
    local mode=a[2] or "w+b"
    local binary=mode:find("b")
    local buffer=stdlib.method(io,"BytesIO")
    local obj=buffer
    if not binary then
      obj=stdlib.method(io,"TextIOWrapper",buffer,stdlib.optional(a[4],N),stdlib.optional(a[9],N),stdlib.optional(a[5],N))
    end
    local s=obj.stream
    obj.attrs.name,obj.attrs.mode,obj.attrs._rolled=N,mode,false
    local function roll()
      if obj.stream.closed then P.fail("ValueError") end
      if obj.attrs._rolled then return N end
      local data,pos=buffer.stream.value(),s.tell()
      local f=file({mode,a[3],a[4],a[5],a[6],a[7],a[8],[9]=a[9]},false)
      f.stream.push(data)
      f.stream.seek(pos,"set")
      if not binary then obj.attrs.buffer=nil end
      obj.stream=f.stream
      obj.stream.obj=obj
      obj.attrs.name,obj.attrs.mode,obj.attrs._rolled=f.attrs.name,f.attrs.mode,true
      return N
    end
    local push=s.push
    s.push=function(raw)
      push(raw)
      if limit~=0 and s.tell()>limit then roll() end
    end
    obj.attrs.rollover=P.native(roll)
    obj.attrs.fileno=P.native(function()
      roll()
      return obj.stream.fd
    end)
    return obj
  end,{max_size=1,mode=2,buffering=3,encoding=4,newline=5,suffix=6,prefix=7,dir=8,errors=9})
end
return M
