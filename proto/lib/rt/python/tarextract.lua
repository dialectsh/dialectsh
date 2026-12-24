-- SPDX-License-Identifier: MIT
-- tarfile extraction, one member after another as CPython does it: the make* methods, link fallbacks,
-- errorlevel handling and the directory attributes set at the end of extractall.
return function(P,G,H,ns,os,A)
  local N,B=P.none,P.builtins
  local path=P.attr(os,"path")
  local stat=P.import_module("stat",0)
  local replace=R.need("python/tarreplace")(P)
  local names=R.need("python/fsname").encode
  local selectfilter=R.need("python/tarfilter")(P,G,H,ns,os)
  local function call(name,...) return H.method(path,name,...) end
  local function is(member,kind) return P.truth(H.method(member,kind)) end
  local function matches(err,cls) return P.is_exception(err) and P.matches(err,cls) end
  ns.errorlevel,ns.debug,ns.dereference=1,0,false
  local function dbg(t,level,text)
    if level<=P.index(P.attr(t,"debug")) then
      P.call(B.print,{text},{{"file",P.attr(P.import_module("sys",0),"stderr")}})
    end
  end
  -- Run fn; fatal errors (OSError, UnicodeEncodeError and, with filters, FilterError) are raised from
  -- errorlevel 1, ExtractError from errorlevel 2, others always.
  local function guarded(t,fn,filters)
    local ok,err=pcall(fn)
    if ok then return true end
    local level=P.index(P.attr(t,"errorlevel"))
    if matches(err,B.OSError) or matches(err,B.UnicodeEncodeError) or filters and matches(err,G.FilterError) then
      if level>0 then error(err,0) end
      dbg(t,1,"tarfile: "..P.show(err))
    elseif matches(err,G.ExtractError) then
      if level>1 then error(err,0) end
      dbg(t,1,"tarfile: "..P.show(err))
    else
      error(err,0)
    end
    return false
  end
  local function extracterror(text) P.raise(H.call(G.ExtractError,text)) end
  local function contents(member)
    if member.truncated then P.raise(H.call(G.ReadError,"unexpected end of data")) end
    local data,map=member.data or "",member.extents
    if not map then return data end
    return function(file)
      for i=1,#map,2 do
        local first,len=map[i],map[i+1]
        if len>0 then
          H.method(file,"seek",first)
          H.method(file,"write",P.bytes(data:sub(first+1,first+len)))
        end
      end
      H.method(file,"truncate",#data)
    end
  end
  ns.makefile=P.native_method(function(a) A.write(a[3],contents(a[2]),"wb") return N end)
  ns.makeunknown=P.native_method(function(a)
    H.method(a[1],"makefile",a[2],a[3])
    dbg(a[1],1,"tarfile: Unknown file type "..P.repr(a[2].attrs.type)..", extracted as regular file.")
    return N
  end)
  ns.makedir=P.native_method(function(a)
    local mode=a[2].attrs.mode
    local ok,err=pcall(H.method,os,"mkdir",a[3],mode==N and 511 or 448)
    if not ok and not (matches(err,B.FileExistsError) and call("isdir",a[3])) then error(err,0) end
    return N
  end)
  ns.makefifo=P.native_method(function(a) H.method(os,"mkfifo",a[3]) return N end)
  ns.makedev=P.native_method(function(a)
    local o=a[2].attrs
    local mode=o.mode==N and 384 or P.index(o.mode)
    mode=mode | P.index(P.attr(stat,is(a[2],"isblk") and "S_IFBLK" or "S_IFCHR"))
    H.method(os,"mknod",a[3],mode,H.method(os,"makedev",o.devmajor,o.devminor))
    return N
  end)
  local function normpath(s) return call("normpath",s) end
  -- The member a link refers to: a symlink's anywhere in the archive, a hard link's before the link.
  local function linktarget(t,member)
    local o,limit=member.attrs
    local name=o.linkname
    if is(member,"issym") then
      local dir=call("dirname",o.name)
      if dir~="" and name~="" then name=dir.."/"..name elseif dir~="" then name=dir end
    else
      limit=member
    end
    local members=H.array(H.method(t,"getmembers"))
    local last,skipping=#members,false
    if limit then
      skipping=true
      for i,m in ipairs(members) do
        if m==limit then last,skipping=i-1,false break end
      end
    end
    name=normpath(name)
    for i=last,1,-1 do
      local m=members[i]
      if skipping then
        if m.attrs.offset==limit.attrs.offset then skipping=false end
      elseif normpath(m.attrs.name)==name then
        return m
      end
    end
    P.fail("KeyError","linkname "..P.repr(name).." not found")
  end
  local extractmember
  -- What is at target stays until the link, or the copy made instead, can take its place.
  local function makelink(t,member,target,filter,root)
    local fallback=false
    local ok,err=pcall(function()
      if is(member,"issym") then
        local link=member.attrs.linkname
        if call("lexists",target) then replace.symlink(names(P,link),names(P,target))
        else H.method(os,"symlink",link,target) end
        return true
      end
      if member.link_target==nil then P.fail("AttributeError","_link_target") end
      if call("exists",member.link_target) then
        -- A policy refuses every hard link, so a taken name is only asked about for the copy.
        local taken=call("lexists",target)
        if taken and #R.hooks>0 then P.fail("PermissionError","hard links are refused under a policy") end
        -- Link the file itself, not a symlink that could point elsewhere from the new place.
        local source=call("realpath",member.link_target)
        if taken then replace.link(names(P,source),names(P,target))
        else H.method(os,"link",source,target) end
        return true
      end
    end)
    if ok and err then return end
    if not ok then
      if not (matches(err,B.OSError) or matches(err,B.AttributeError) or matches(err,B.NotImplementedError)) then
        error(err,0)
      end
      fallback=true
    end
    -- (what a policy refused is told at errorlevel 1 already, as a refused file is)
    local refused=not ok and #R.hooks>0 and matches(err,B.PermissionError) and err
    local found
    ok,err=pcall(linktarget,t,member)
    if not ok then
      if refused and matches(err,B.KeyError) then error(refused,0) end
      if fallback and matches(err,B.KeyError) then extracterror("unable to resolve link inside archive") end
      error(err,0)
    end
    found=err
    local result=found
    if filter then
      if not root then
        extracterror("makelink_with_filter: if filter_function is not None, extraction_root must also not be None")
      end
      local fine,value=pcall(function()
        local copy=P.call(P.attr(found,"replace"),{},{{"name",member.attrs.name},{"deep",false}})
        if H.call(filter,copy,root)==N then return N end
        return H.call(filter,found,root)
      end)
      if not fine then
        if matches(value,G.FilterError) or matches(value,B.OSError) or matches(value,G.ExtractError) then
          local e=H.call(G.LinkFallbackError,member,found.attrs.name)
          P.raise(e,value)
        end
        error(value,0)
      end
      result=value
    end
    if result~=N then extractmember(t,result,target,true,false,filter,root,true) end
  end
  ns.makelink=P.native_method(function(a) makelink(a[1],a[2],a[3]) return N end)
  ns.makelink_with_filter=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","tarinfo","targetpath","filter_function","extraction_root"})
    makelink(v.self,v.tarinfo,v.targetpath,H.optional(v.filter_function,N)~=N and v.filter_function,
      H.optional(v.extraction_root,N)~=N and v.extraction_root)
    return N
  end)
  local function wrapped(fn,text)
    local ok,err=pcall(fn)
    if not ok then
      if matches(err,B.OSError) or matches(err,B.OverflowError) then P.raise(H.call(G.ExtractError,text),err) end
      error(err,0)
    end
  end
  ns.chown=P.native_method(function(a)
    local t,member,target,numeric=a[1],a[2],a[3],P.truth(H.optional(a[4],false))
    if P.index(H.method(os,"geteuid"))~=0 then return N end
    local o=member.attrs
    local g,u=o.gid,o.uid
    if not numeric then
      local fine,grp=pcall(P.import_module,"grp",0)
      if fine and o.gname~=N and P.truth(o.gname) then
        local ok,entry=pcall(H.method,grp,"getgrnam",o.gname)
        if ok then g=P.get(entry,2) end
      end
      local found,pwd=pcall(P.import_module,"pwd",0)
      if found and o.uname~=N and P.truth(o.uname) then
        local ok,entry=pcall(H.method,pwd,"getpwnam",o.uname)
        if ok then u=P.get(entry,2) end
      end
    end
    if g==N then g=-1 end
    if u==N then u=-1 end
    wrapped(function() H.method(os,is(member,"issym") and "lchown" or "chown",target,u,g) end,"could not change owner")
    return N
  end)
  ns.chmod=P.native_method(function(a)
    local mode=a[2].attrs.mode
    if mode==N then return N end
    wrapped(function() H.method(os,"chmod",a[3],mode) end,"could not change mode")
    return N
  end)
  ns.utime=P.native_method(function(a)
    local mtime=a[2].attrs.mtime
    if mtime==N then return N end
    wrapped(function() H.method(os,"utime",a[3],P.tuple({mtime,mtime})) end,"could not change modification time")
    return N
  end)
  -- copy: member stands in for a link, and must not write into a file that is at target.
  function extractmember(t,member,target,set_attrs,numeric,filter,root,copy)
    target=target:match("^(.*[^/])") or ""
    local upper=call("dirname",target)
    if upper~="" and not call("exists",upper) then P.call(P.attr(os,"makedirs"),{upper},{{"exist_ok",true}}) end
    if is(member,"islnk") or is(member,"issym") then
      dbg(t,1,member.attrs.name.." -> "..member.attrs.linkname)
    else
      dbg(t,1,member.attrs.name)
    end
    local kind=P.buffer(member.attrs.type)
    if is(member,"isreg") then
      if copy and call("lexists",target) then
        contents(member)
        replace.file(member.data or "",names(P,target))
      else
        H.method(t,"makefile",member,target)
      end
    elseif is(member,"isdir") then H.method(t,"makedir",member,target)
    elseif is(member,"isfifo") then H.method(t,"makefifo",member,target)
    elseif is(member,"ischr") or is(member,"isblk") then H.method(t,"makedev",member,target)
    elseif is(member,"islnk") or is(member,"issym") then makelink(t,member,target,filter,root)
    elseif not kind:find("^[0-7]$") and kind~="\0" then H.method(t,"makeunknown",member,target)
    else H.method(t,"makefile",member,target) end
    if set_attrs then
      H.method(t,"chown",member,target,numeric)
      if not is(member,"issym") then
        H.method(t,"chmod",member,target)
        H.method(t,"utime",member,target)
      end
    end
  end
  local function check(t)
    if t.attrs.closed then P.fail("OSError","TarFile is closed") end
    if t.attrs.mode~="r" then P.fail("OSError","bad operation for mode "..P.repr(t.attrs.mode)) end
  end
  -- The filtered member (with its hard link target prepared) and the member as given, or nil.
  local function prepare(t,member,filter,root)
    if type(P.payload(member))=="string" then member=H.method(t,"getmember",member) end
    local result=N
    guarded(t,function() result=H.call(filter,member,root) end,true)
    if result==N then
      dbg(t,2,"tarfile: Excluded "..P.repr(member.attrs.name))
      return nil
    end
    if is(result,"islnk") then
      local copy=P.call(P.attr(result,"replace"),{},{{"deep",false}})
      copy.link_target=call("join",root,result.attrs.linkname)
      result=copy
    end
    return result,member
  end
  local function one(t,member,root,set_attrs,numeric,filter)
    check(t)
    guarded(t,function()
      extractmember(t,member,call("join",root,member.attrs.name),set_attrs,numeric,filter,root)
    end)
  end
  ns.extract=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","member","path","set_attrs"},{numeric_owner=true,filter=true})
    if v.member==nil then P.missing_arguments(v, {"member"}, 1) end
    local filter=selectfilter(v.self,v.filter)
    local root=H.optional(v.path,"")
    local member=prepare(v.self,v.member,filter,root)
    if member then
      one(v.self,member,root,P.truth(H.optional(v.set_attrs,true)),P.truth(H.optional(v.numeric_owner,false)),filter)
    end
    return N
  end)
  ns.extractall=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","path","members"},{numeric_owner=true,filter=true})
    local t=v.self
    local filter=selectfilter(t,v.filter)
    local root=H.optional(v.path,".")
    local numeric=P.truth(H.optional(v.numeric_owner,false))
    local members=H.optional(v.members,N)
    if members==N then members=t end
    local directories={}
    for item in P.iter(members) do
      local member,unfiltered=prepare(t,item,filter,root)
      if member then
        local dir=is(member,"isdir")
        if dir then directories[#directories+1]=unfiltered end
        one(t,member,root,not dir,numeric,filter)
      end
    end
    table.sort(directories,function(x,y) return x.attrs.name>y.attrs.name end)
    for _,unfiltered in ipairs(directories) do
      local ok,err=pcall(function()
        -- Filter again: the file system may have changed since the directory was made.
        local fine,member=pcall(H.call,filter,unfiltered,root)
        if not fine then
          if matches(member,G.FilterError) or matches(member,B.OSError) or matches(member,G.ExtractError) then return end
          error(member,0)
        end
        if member==N then return end
        local dirpath=call("join",root,member.attrs.name)
        local found,st=pcall(H.method,os,"lstat",dirpath)
        if not found then
          if matches(st,B.FileNotFoundError) then return end
          error(st,0)
        end
        if not P.truth(H.method(stat,"S_ISDIR",P.attr(st,"st_mode"))) then return end
        H.method(t,"chown",member,dirpath,numeric)
        H.method(t,"utime",member,dirpath)
        H.method(t,"chmod",member,dirpath)
      end)
      if not ok then
        if not matches(err,G.ExtractError) or P.index(P.attr(t,"errorlevel"))>1 then error(err,0) end
        dbg(t,1,"tarfile: "..P.show(err))
      end
    end
    return N
  end)
  ns._find_link_target=P.native_method(function(a) return linktarget(a[1],a[2]) end)
end
