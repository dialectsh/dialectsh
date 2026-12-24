-- SPDX-License-Identifier: MIT
-- Implement archive creation and extraction for shutil.
return function(P,G,check)
  local bind_slots = P.bind_slots
  local H=R.need("python/stdlib")(P)
  local os=P.import_module("os",0)
  local path=P.attr(os,"path")
  local join=R.need("python/pathglob").join
  local A=R.need("python/archive")(P)
  local N=P.none
  G._use_fd_functions=true
  for _,key in ipairs({"RegistryError","ReadError","_GiveupOnFastCopy"}) do
    G[key]=P.class(key,{P.builtins.Exception},{})
  end
  local function value(x,default)
    if x==nil or x==N then return default end
    return x
  end
  local function filename(x)
    local s=H.method(os,"fspath",x)
    if type(s)~="string" then
      P.fail("TypeError", "expected str, bytes or os.PathLike object, not "..P.type_name(x))
    end
    return s
  end
  local function registry(read)
    local formats={
      tar={ext={".tar"},mode="w",text="uncompressed tar file"},
      gztar={ext={".tar.gz",".tgz"},mode="w:gz",text="gzip'ed tar-file"},
      bztar={ext={".tar.bz2",".tbz2"},mode="w:bz2",text="bzip2'ed tar-file"},
      xztar={ext={".tar.xz",".txz"},mode="w:xz",text="xz'ed tar-file"},
      zip={ext={".zip"},text="ZIP file"}
    }
    local prefix=read and "unpack" or "archive"
    G["get_"..prefix.."_formats"]=P.native(function(a,k)
      if #a+#k~=0 then P.bad_call(a, k, 0, 0) end
      local keys,out={},{}
      for name in pairs(formats) do keys[#keys+1]=name end
      table.sort(keys)
      for _,name in ipairs(keys) do
        local f=formats[name]
        out[#out+1]=read and P.tuple({name,P.list({table.unpack(f.ext)}),f.text}) or P.tuple({name,f.text})
      end
      return P.list(out)
    end)
    G["unregister_" .. prefix .. "_format"] = P.native(function(args, kw)
      local name = bind_slots(args, kw, 1, {name = 1})[1]
      if not formats[name] then P.fail("KeyError",name) end
      formats[name]=nil
      return N
    end)
    G["register_"..prefix.."_format"]=P.native(function(a,k)
      local names={"name","function","extra_args","description"}
      if read then table.insert(names,2,"extensions") end
      local v=H.bind(a,k,names)
      local fn=v["function"]
      if type(v.name)~="string" or not H.call(P.builtins.callable,fn) then
        P.fail("TypeError",
          type(v.name)~="string" and P.must_be("the name of a format","str",v.name) or "The "..P.repr(fn).." object is not callable")
      end
      local extra,ext={},{}
      for pair in P.iter(value(v.extra_args,P.list({}))) do
        local args=H.array(pair)
        if #args~=2 then P.bad_call(args, nil, 2, 2) end
        extra[#extra+1]=args
      end
      if read then
        for suffix in P.iter(v.extensions) do
          if type(suffix)~="string" then P.fail("TypeError", "The registered function must be a callable") end
          for _,f in pairs(formats) do
            for _,x in ipairs(f.ext) do
              if x==suffix then P.raise(H.call(G.RegistryError,"extension already registered")) end
            end
          end
          ext[#ext+1]=suffix
        end
      end
      formats[v.name]={fn=fn,extra=extra,ext=ext,text=v.description or ""}
      return N
    end)
    return formats
  end
  local writers,readers=registry(false),registry(true)
  local function tree(z,source,arc,exclude)
    if H.method(path,"abspath",source)==exclude then return end
    local mode=P.attr(H.method(os,"lstat",source),"st_mode")&61440
    if mode~=16384 and mode~=32768 then P.fail("NotImplementedError","special ZIP member") end
    if arc~="." then H.method(z,"write",source,arc) end
    if mode==16384 then
      for _,name in ipairs(A.children(source)) do tree(z,join(source,name),join(arc,name),exclude) end
    end
  end
  G.make_archive=P.native(function(a,k)
    local v=H.bind(a,k,{"base_name","format","root_dir","base_dir","verbose","dry_run","owner","group","logger"})
    local f=writers[v.format]
    if not f then P.fail("ValueError","unknown archive format") end
    local base=filename(v.base_name)
    local root=filename(value(v.root_dir,"."))
    local arc=filename(value(v.base_dir,"."))
    local dry=P.truth(value(v.dry_run,false))
    H.method(os,"stat",root)
    if not H.method(path,"isdir",root) then
      check(root,nil,nil,H.method(os,"strerror",20),20)
    end
    if f.fn then
      local opts={{"dry_run",dry},{"logger",value(v.logger,N)}}
      local uses_root=P.truth(H.get(f.fn,"supports_root_dir"))
      if uses_root then opts[#opts+1]={"root_dir",value(v.root_dir,N)} end
      for _,pair in ipairs(f.extra) do opts[#opts+1]=pair end
      if uses_root or root=="." then return P.call(f.fn,{base,arc},opts) end
      base=H.method(path,"abspath",base)
      local cwd=H.method(os,"getcwd")
      if not dry then H.method(os,"chdir",root) end
      local ok,result=pcall(P.call,f.fn,{base,arc},opts)
      if not dry then H.method(os,"chdir",cwd) end
      if not ok then error(result,0) end
      return result
    end
    local dest=base..f.ext[1]
    if v.root_dir~=nil and v.root_dir~=N then dest=H.method(path,"abspath",dest) end
    if dry then return dest end
    local source=H.method(path,"join",root,arc)
    H.method(os,"stat",source)
    if H.method(path,"abspath",dest)==H.method(path,"abspath",source) then P.fail("ValueError","archive would overwrite source") end
    local parent=H.method(path,"dirname",dest)
    if parent~="" then H.method(os,"makedirs",parent,511,true) end
    if v.format=="zip" then
      local z=H.method(P.import_module("zipfile",0),"ZipFile",dest,"w",8)
      local ok,err=pcall(tree,z,source,arc,H.method(path,"abspath",dest))
      H.method(z,"close")
      if not ok then error(err,0) end
    else
      local t=H.method(P.import_module("tarfile",0),"open",dest,f.mode)
      local ok,err=pcall(H.method,t,"add",source,arc)
      H.method(t,"close")
      if not ok then error(err,0) end
    end
    return dest
  end)
  G.unpack_archive=P.native(function(a,k)
    local v=H.bind(a,k,{"filename","extract_dir","format"},{filter=true})
    local file,dir=filename(v.filename),filename(value(v.extract_dir,"."))
    local format=value(v.format,nil)
    if not format then
      for key,f in pairs(readers) do
        for _,ext in ipairs(f.ext) do
          if file:sub(-#ext)==ext then format=key end
        end
      end
      if not format then P.raise(H.call(G.ReadError,"unknown archive type")) end
    end
    local f=readers[format]
    if not f then P.fail("ValueError","unknown unpack format") end
    local opts={}
    if v.filter~=nil then opts[1]={"filter",v.filter} end
    if f.fn then
      for _,pair in ipairs(f.extra) do opts[#opts+1]=pair end
      P.call(f.fn,{file,dir},opts)
      return N
    end
    local zip=format=="zip"
    if zip and v.filter~=nil then P.fail("TypeError", "filter is only supported for tar archives") end
    local mod=P.import_module(zip and "zipfile" or "tarfile",0)
    local ok,t=pcall(H.method,mod,zip and "ZipFile" or "open",file)
    if not ok then
      if P.is_exception(t) and P.matches(t,P.attr(mod,zip and "BadZipFile" or "TarError")) then P.raise(H.call(G.ReadError,file)) end
      error(t,0)
    end
    local extract=P.attr(t,"extractall")
    return P.call(extract,{dir},opts)
  end)
end
