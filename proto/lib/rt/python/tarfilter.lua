-- SPDX-License-Identifier: MIT
-- Check extraction paths and members for tarfile.
return function(P,G,H,ns,os,A)
  local N=P.none
  local path=P.attr(os,"path")
  local function real(s) return H.method(path,"realpath",s) end
  local function join(a,b) return H.method(path,"join",a,b) end
  for _,key in ipairs({"OutsideDestinationError","SpecialFileError","AbsoluteLinkError","LinkOutsideDestinationError"}) do
    G[key]=P.class(key,{G.FilterError},{})
  end
  local function reject(cls,member,message)
    local e=H.call(cls,P.repr(member.attrs.name)..message)
    e.attrs.tarinfo=member
    P.raise(e)
  end
  local function check(root,name,member,link)
    local dest=real(join(root,name))
    if root~="/" and dest~=root and dest:sub(1,#root+1)~=root.."/" then
      local cls=link and G.LinkOutsideDestinationError or G.OutsideDestinationError
      reject(cls,member," would be extracted to "..P.repr(dest)..", which is outside the destination")
    end
  end
  local function filtered(member,dest,data)
    local o=member.attrs
    local root=real(dest)
    local name=o.name:gsub("^/+","")
    check(root,name,member,false)
    local mode=o.mode
    if mode~=N then mode=mode & 493 end
    local changes={{"deep",false}}
    local function change(key,value)
      if value~=o[key] then changes[#changes+1]={key,value} end
    end
    change("name",name)
    if data then
      local sym=H.method(member,"issym")
      local hard=H.method(member,"islnk")
      if sym or hard then
        local link=o.linkname
        if link:sub(1,1)=="/" then reject(G.AbsoluteLinkError,member," has an absolute link target") end
        if sym then link=join(H.method(path,"dirname",name),link) end
        check(root,link,member,true)
      end
      if hard or H.method(member,"isfile") then
        if mode~=N then
          if mode & 64==0 then mode=mode & ~73 end
          mode=mode | 384
        end
      elseif sym or H.method(member,"isdir") then mode=N
      else reject(G.SpecialFileError,member," is a special file") end
      for _,key in ipairs({"uid","gid","uname","gname"}) do change(key,N) end
    end
    change("mode",mode)
    if #changes==1 then return member end
    return P.call(P.attr(member,"replace"),{},changes)
  end
  local filters={}
  for _,name in ipairs({"fully_trusted","tar","data"}) do
    local fn=P.native(function(a,k)
      local v=H.bind(a,k,{"member","dest_path"})
      if v.member==nil or v.dest_path==nil then P.fail("TypeError") end
      if name=="fully_trusted" then return v.member end
      return filtered(v.member,v.dest_path,name=="data")
    end)
    filters[name]=fn
    G[name.."_filter"]=fn
  end
  ns.extraction_filter=N
  local function selectfilter(t,f)
    if f==nil or f==N then
      f=P.attr(t,"extraction_filter")
      if f==N then
        H.method(P.import_module("warnings",0),"warn",
          "Python 3.14 will, by default, filter extracted tar archives. Use the filter argument to control this behavior.",
          P.builtins.DeprecationWarning)
        return filters.fully_trusted
      end
    elseif type(f)=="string" then
      if not filters[f] then P.fail("ValueError","filter "..P.repr(f).." not found") end
      return filters[f]
    end
    if not H.call(P.builtins.callable,f) then P.fail("TypeError") end
    return f
  end
  local function contents(member)
    local data,map=member.data,member.extents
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
  local function extract(v,members)
    if v.self.attrs.closed then P.fail("OSError","archive is closed") end
    local root=H.optional(v.path,"")
    local filter=selectfilter(v.self,v.filter)
    if v.numeric_owner~=nil then P.truth(v.numeric_owner) end
    local attrs=H.enabled(v.set_attrs)
    local base=H.method(os,"fspath",root)
    if type(base)~="string" then P.fail("TypeError") end
    if base:find("%z") then P.fail("ValueError","invalid destination") end
    if base=="" then base="." end
    local entries,metadata={},{}
    for _,member in ipairs(members) do
      if type(member)=="string" then member=H.method(v.self,"getmember",member) end
      if not H.call(P.builtins.isinstance,member,G.TarInfo) then P.fail("TypeError") end
      local item=H.call(filter,member,root)
      if item~=N then
        if not H.call(P.builtins.isinstance,item,G.TarInfo) then P.fail("TypeError") end
        local dir=H.method(item,"isdir")
        local o=item.attrs
        if type(o.name)~="string" then P.fail("TypeError") end
        if not dir and member.data==nil then P.fail("ValueError","missing member data") end
        entries[#entries+1]={name=o.name,dir=dir,special=not dir and not H.method(item,"isfile"),data=contents(member)}
        if attrs then
          local dest=join(base,o.name)
          if o.mode~=N and math.type(o.mode)~="integer" then P.fail("TypeError") end
          if o.mtime~=N then
            if type(o.mtime)~="number" then P.fail("TypeError") end
            if not math.tointeger(math.floor(o.mtime)) then P.fail("OverflowError") end
          end
          if not dir or not H.method(path,"lexists",dest) then
            metadata[#metadata+1]={dest=dest,mode=o.mode,mtime=o.mtime}
          end
        end
      end
    end
    if #entries==0 then return N end
    A.extract(entries,base)
    table.sort(metadata,function(a,b) return #a.dest>#b.dest end)
    for _,o in ipairs(metadata) do
      if o.mtime~=N then H.method(os,"utime",o.dest,P.tuple({o.mtime,o.mtime})) end
      if o.mode~=N then H.method(os,"chmod",o.dest,o.mode & 4095) end
    end
    return N
  end
  return extract
end
