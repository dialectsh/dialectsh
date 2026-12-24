-- SPDX-License-Identifier: MIT
-- tarfile's extraction filters (fully_trusted, tar, data), their errors and the filter argument.
return function(P,G,H,ns,os)
  local N=P.none
  local path=P.attr(os,"path")
  local function call(name,...) return H.method(path,name,...) end
  local function real(s) return P.call(P.attr(path,"realpath"),{s},{{"strict",P.attr(path,"ALLOW_MISSING")}}) end
  local function message(...)
    local parts={...}
    return function(member,where)
      local out={}
      for i,part in ipairs(parts) do
        if part=="NAME" then part=P.repr(member.attrs.name) elseif part=="PATH" then part=P.repr(where) end
        out[i]=part
      end
      return table.concat(out)
    end
  end
  local errors={
    AbsolutePathError=message("member ","NAME"," has an absolute path"),
    OutsideDestinationError=message("NAME"," would be extracted to ","PATH",", which is outside the destination"),
    SpecialFileError=message("NAME"," is a special file"),
    AbsoluteLinkError=message("NAME"," is a link to an absolute path"),
    LinkOutsideDestinationError=message("NAME"," would link to ","PATH",", which is outside the destination"),
    LinkFallbackError=message("link ","NAME"," would be extracted as a copy of ","PATH",", which was rejected"),
  }
  for _,key in ipairs({"AbsolutePathError","OutsideDestinationError","SpecialFileError","AbsoluteLinkError",
      "LinkOutsideDestinationError","LinkFallbackError"}) do
    local text=errors[key]
    local cls=P.class(key,{G.FilterError},{__module__="tarfile"},{})
    cls.namespace.__init__=P.native_method(function(a)
      local e,member,where=a[1],a[2],a[3]
      if member==nil then P.missing_arguments({e}, {"self", "tarinfo"}, 2) end
      P.setattr(e,"tarinfo",member)
      if where~=nil then P.setattr(e,"_path",where) end
      P.call(P.attr(P.builtins.Exception,"__init__"),{e,text(member,where)},{})
      return N
    end)
    G[key]=cls
  end
  local function reject(cls,member,where) P.raise(H.call(cls,member,where)) end
  local function outside(dest,target) return call("commonpath",P.list({target,dest}))~=dest end
  -- The attributes the tar and data filters change, as replace() keywords.
  local function filtered(member,dest,data)
    local o=member.attrs
    local changes,keys={},{}
    local function change(key,value,always)
      if not always and value==o[key] then return end
      if changes[key]==nil then keys[#keys+1]=key end
      changes[key]=value
    end
    dest=real(dest)
    local name=o.name
    if name:sub(1,1)=="/" then
      name=name:gsub("^/+","")
      change("name",name,true)
    end
    if call("isabs",name) then reject(G.AbsolutePathError,member) end
    for part in (name.."/"):gmatch("([^/]*)/") do
      if part==".." then
        local normal=call("normpath",name)
        if normal~=name then
          name=normal
          change("name",name,true)
        end
        break
      end
    end
    local target=real(call("join",dest,name))
    if outside(dest,target) then reject(G.OutsideDestinationError,member,target) end
    local sym,hard=P.truth(H.method(member,"issym")),P.truth(H.method(member,"islnk"))
    -- A link named as the destination itself would redirect every later member.
    if (sym or hard) and call("normpath",name)=="." then reject(G.OutsideDestinationError,member,target) end
    local mode=o.mode
    if mode~=N then
      mode=P.index(mode) & 493
      if data then
        if H.method(member,"isreg") or H.method(member,"islnk") then
          if mode & 64==0 then mode=mode & ~73 end
          mode=mode | 384
        elseif H.method(member,"isdir") or H.method(member,"issym") then mode=N
        else reject(G.SpecialFileError,member) end
      end
      change("mode",mode)
    end
    if data then
      for _,key in ipairs({"uid","gid","uname","gname"}) do
        if o[key]~=N then change(key,N,true) end
      end
      if sym or hard then
        if call("isabs",o.linkname) then reject(G.AbsoluteLinkError,member) end
        if target==dest then reject(G.OutsideDestinationError,member,target) end
        local normal=call("normpath",o.linkname)
        change("linkname",normal)
        if sym then
          local dir=call("dirname",(name:gsub("/+$","")))
          target=call("join",call("join",dest,dir),normal)
        else
          target=call("join",dest,normal)
        end
        target=real(target)
        if outside(dest,target) then reject(G.LinkOutsideDestinationError,member,target) end
      end
    end
    if #keys==0 then return member end
    local kw={{"deep",false}}
    for _,key in ipairs(keys) do kw[#kw+1]={key,changes[key]} end
    return P.call(P.attr(member,"replace"),{},kw)
  end
  local filters={}
  for _,name in ipairs({"fully_trusted","tar","data"}) do
    local fn=P.native(function(a,k)
      local v=H.bind(a,k,{"member","dest_path"})
      if v.member==nil or v.dest_path==nil then P.missing_arguments(v, {"member", "dest_path"}, 2) end
      if name=="fully_trusted" then return v.member end
      return filtered(v.member,v.dest_path,name=="data")
    end)
    fn.function_name=name.."_filter"
    filters[name]=fn
    G[name.."_filter"]=fn
  end
  ns.extraction_filter=N
  return function(t,f)
    if f==nil or f==N then
      f=P.attr(t,"extraction_filter")
      -- The default is Python 3.14's, not the 3.13 one of trusting the archive (with a DeprecationWarning).
      if f==N then return filters.data end
      if type(P.payload(f))=="string" then
        P.fail("TypeError","String names are not supported for TarFile.extraction_filter. "
          .."Use a function such as tarfile.data_filter directly.")
      end
      return f
    end
    if H.call(P.builtins.callable,f) then return f end
    local named=type(P.payload(f))=="string" and filters[P.payload(f)]
    if not named then P.fail("ValueError","filter "..P.repr(f).." not found") end
    return named
  end
end
