-- SPDX-License-Identifier: MIT
-- Python imports pathlib._abc for the base interfaces of path objects and parsers.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  G.UnsupportedOperation=P.class("UnsupportedOperation",{P.builtins.NotImplementedError},{})
  local nativeMethod=P.native_method
  local function unsupported() raiseConstructed(P, H, G.UnsupportedOperation) end
  local parser={sep=P.call(P.builtins.property,{P.native(unsupported)},{})}
  for _,key in ipairs({"join","split","splitdrive","splitroot","normcase","isabs"}) do
    parser[key]=nativeMethod(unsupported)
  end
  G.ParserBase=P.class("ParserBase",{},parser)
  G.PurePathBase=P.class("PurePathBase",{},{})
  G.PathBase=P.class("PathBase",{G.PurePathBase},{})
  local base=G.PathBase.namespace
  for key in ("stat open iterdir expanduser readlink symlink_to hardlink_to mkdir touch rename replace "..
    "chmod lchmod unlink rmdir owner group as_uri"):gmatch("%S+") do
    base[key]=nativeMethod(unsupported)
  end
  for _,key in ipairs({"cwd","home","from_uri"}) do
    base[key]=H.call(P.builtins.classmethod,P.native(unsupported))
  end
  local function entries(dir,follow,onerror)
    local rows={}
    local ok,err=pcall(function()
      for child in P.iter(H.method(dir,"iterdir")) do
        local d=follow~=nil and P.call(P.attr(child,"is_dir"),{},{{"follow_symlinks",follow}})
        rows[#rows+1]={P.attr(child,"name"),P.truth(d) and "d" or "f"}
      end
    end)
    if ok then return rows end
    if not P.is_exception(err) or not P.matches(err,P.builtins.OSError) then error(err,0) end
    if onerror and onerror~=P.none then H.call(onerror,err) end
  end
  base.walk=nativeMethod(function(a,k)
    local v=H.bind(a,k,{"self","top_down","on_error"},{follow_symlinks=true})
    local down,follow=H.enabled(v.top_down),P.truth(v.follow_symlinks or false)
    local function visit(dir)
      local rows=entries(dir,follow,v.on_error)
      if not rows then return end
      local dirs,files={},{}
      for _,row in ipairs(rows) do
        local target=row[2]=="d" and dirs or files
        target[#target+1]=row[1]
      end
      local names=P.list(dirs)
      local result=P.tuple({dir,names,P.list(files)})
      if down then P.yieldval(result) end
      for name in P.iter(names) do visit(H.method(dir,"joinpath",name)) end
      if not down then P.yieldval(result) end
    end
    return P.generator(function() visit(v.self) return P.none end)
  end)
  for _,key in ipairs({"glob","rglob"}) do
    base[key]=nativeMethod(function(a,k)
      local v=H.bind(a,k,{"self","pattern"},{case_sensitive=true,recurse_symlinks=true})
      if P.typeof(P.attr(v.self,"parser"))==G.ParserBase then unsupported() end
      local pat=v.pattern
      if type(pat)~="string" then
        if not pat or not H.call(P.builtins.isinstance,pat,G.PurePathBase) then
          P.fail("TypeError", P.must_be("pattern","str",pat))
        end
        pat=P.show(pat)
      end
      if pat:sub(1,1)=="/" then P.fail("NotImplementedError", "Non-relative patterns are unsupported") end
      if key=="rglob" then pat="**/"..pat end
      local function wrap(path,result)
        if path=="" and not (result and (pat:sub(-1)=="/" or pat:sub(-2)=="**")) then return v.self end
        return H.method(v.self,"joinpath",path)
      end
      local follow=P.truth(v.recurse_symlinks or false)
      return R.need("python/pathglob").scan(P,"",pat,{
        path=true,preserve_slash=true,hidden=true,recursive=true,sensitive=v.case_sensitive,wrap=wrap,
        isdir=function(path) return P.truth(H.method(wrap(path),"is_dir")) end,
        exists=function(path)
          return P.truth(P.call(P.attr(wrap(path),"exists"),{},{{"follow_symlinks",false}}))
        end,
        entries=function(path,deep)
          if deep then return entries(wrap(path),follow) end
          return entries(wrap(path))
        end,
      })
    end)
  end
  base.absolute=nativeMethod(function(a,k)
    H.bind(a,k,{"self"})
    if H.method(a[1],"is_absolute") then return a[1] end
    unsupported()
  end)
  base._max_symlinks=40
  local parent
  local function targetOf(child)
    local mode=P.attr(H.method(child,"lstat"),"st_mode")
    if mode&61440==40960 then return H.method(child,"readlink") end
  end
  base.resolve=nativeMethod(function(a,k)
    local v=P.bind_slots(a,k,2,{strict=2})
    local x=a[1]
    local strict=P.truth(v[2] or false)
    local parser=P.attr(x,"parser")
    local function make(path) return H.method(x,"with_segments",path) end
    local function normalized(path) return make(H.method(parser,"normpath",path)) end
    if parent and parent.cls==x.cls and P.show(x)==P.show(parent) then return x end
    if H.get(x,"stat")==P.none then unsupported() end
    local limit=P.index(P.attr(x,"_max_symlinks"))
    local function resolve(dir,path)
      local anchor=P.attr(path,"anchor")
      if anchor~="" then dir=make(anchor) end
      for name in P.iter(P.attr(path,"parts")) do
        if name~=anchor and name~="." and name~="" then
          local child=H.method(dir,"joinpath",name)
          if name==".." then
            dir=normalized(P.show(child))
          else
            -- A virtual stat implementation can itself resolve the parent.
            local previous=parent
            parent=dir
            local ok,target=pcall(targetOf,child)
            parent=previous
            if not ok then
              if strict or not P.is_exception(target) or not P.matches(target,P.builtins.OSError) then error(target,0) end
              dir=child
            elseif target==nil then
              dir=child
            elseif limit<=0 then
              if strict then
                raiseConstructed(P,H,P.builtins.OSError,P.attr(P.import_module("errno",0),"ELOOP"),"Too many symbolic links",P.show(child))
              end
              dir=child
            else
              limit=limit-1
              dir=resolve(dir,target)
            end
          end
        end
      end
      return dir
    end
    return resolve(make(""),x)
  end)
  base.lstat=nativeMethod(function(a,k)
    H.bind(a,k,{"self"})
    return P.call(P.attr(a[1],"stat"),{},{{"follow_symlinks",false}})
  end)
  base.samefile=nativeMethod(function(a,k)
    local v=H.bind(a,k,{"self","other_path"})
    local other=v.other_path
    if other==nil then P.missing_arguments(v,{"self","other_path"},2) end
    if H.get(other,"stat")==P.none then other=H.method(v.self,"with_segments",other) end
    local left,right=H.method(v.self,"stat"),H.method(other,"stat")
    return P.eq(P.attr(left,"st_dev"),P.attr(right,"st_dev")) and P.eq(P.attr(left,"st_ino"),P.attr(right,"st_ino"))
  end)
  local function absent(a,k)
    H.bind(a,k,{"self"})
    return false
  end
  base.is_junction=nativeMethod(absent)
  base.is_mount=nativeMethod(function(a,k)
    H.bind(a,k,{"self"})
    local obj=a[1]
    if not H.method(obj,"is_dir") then return false end
    local here=H.method(obj,"stat")
    local ok,other=pcall(H.method,P.attr(obj,"parent"),"stat")
    if not ok then
      if P.is_exception(other) and P.matches(other,P.builtins.OSError) then return false end
      error(other,0)
    end
    return P.attr(here,"st_dev")~=P.attr(other,"st_dev") or P.attr(here,"st_ino")==P.attr(other,"st_ino")
  end)
  local kinds={
    is_dir=16384,is_file=32768,is_symlink=40960,exists=0,
    is_fifo=4096,is_socket=49152,is_block_device=24576,is_char_device=8192
  }
  for key,kind in pairs(kinds) do
    local followable=kind==0 or kind==16384 or kind==32768
    base[key]=nativeMethod(function(a,k)
      local opts=H.bind(a,k,{"self"},followable and {follow_symlinks=true})
      local follow=kind~=40960 and H.enabled(opts.follow_symlinks)
      local stat=P.attr(a[1],"stat")
      local ok,result=pcall(P.call,stat,{},{{"follow_symlinks",follow}})
      if not ok then
        if P.is_exception(result) and (P.matches(result,P.builtins.OSError) or P.matches(result,P.builtins.ValueError)) then return false end
        error(result,0)
      end
      return kind==0 or P.attr(result,"st_mode")&61440==kind
    end)
  end
  for _,key in ipairs({"read_bytes","write_bytes","read_text","write_text"}) do
    local binary=key:find("bytes")
    local write=key:find("write")
    base[key]=nativeMethod(function(a,k)
      local names={"self"}
      if write then names[#names+1]="data" end
      if not binary then
        for _,name in ipairs({"encoding","errors","newline"}) do names[#names+1]=name end
      end
      local v=H.bind(a,k,names)
      if write then
        if binary then P.buffer(v.data)
        elseif type(v.data)~="string" then
          P.fail("TypeError", "data must be str, not "..P.type_name(v.data))
        end
      end
      local mode=(write and "w" or "r")..(binary and "b" or "")
      local file=H.method(a[1],"open",mode,-1,v.encoding or P.none,v.errors or P.none,v.newline or P.none)
      local ok,result=pcall(H.method,file,write and "write" or "read",v.data)
      H.method(file,"close")
      if not ok then error(result,0) end
      return result
    end)
  end
end
return M
