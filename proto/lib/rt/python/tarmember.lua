-- SPDX-License-Identifier: MIT
-- Supply archive member operations to tarfile.
return function(P,G,H,ns,os)
  local path=P.attr(os,"path")
  local function streamerror(message) P.raise(H.call(G.StreamError,message)) end
  local function resolve(t,obj)
    local seen={}
    while H.method(obj,"issym") or H.method(obj,"islnk") do
      if t.pipe then streamerror("cannot extract a link as a stream") end
      if seen[obj] then P.fail("KeyError","cyclic link") end
      seen[obj]=true
      local target=obj.attrs.linkname
      local sym=H.method(obj,"issym")
      if sym then target=H.method(path,"join",H.method(path,"dirname",obj.attrs.name),target) end
      target=H.method(path,"normpath",target)
      local found
      for _,other in ipairs(t.members) do
        if not sym and other.attrs.offset>=obj.attrs.offset then break end
        if H.method(path,"normpath",other.attrs.name)==target then found=other end
      end
      if not found then P.fail("KeyError",target) end
      obj=found
    end
    return obj
  end
  local function unavailable() P.fail("AttributeError", "the archive has no such operation") end
  local methods={
    readable=P.native_method(function() return true end),
    writable=P.native_method(function() return false end),
    fileno=P.native_method(unavailable),
    seekable=P.native_method(function(a)
      if a[1].stream.pipe then unavailable() end
      return true
    end)
  }
  G.ExFileObject=P.class("ExFileObject",{P.Binary},methods)
  ns.extractfile=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","member"})
    local t,obj=v.self,v.member
    if t.attrs.closed then P.fail("OSError","archive is closed") end
    if t.attrs.mode~="r" then P.fail("OSError", "bad operation for mode "..P.repr(t.attrs.mode)) end
    if type(obj)=="string" then obj=H.method(t,"getmember",obj) end
    if not H.call(P.builtins.isinstance,obj,G.TarInfo) then
      P.fail("TypeError", P.must_be("member","a name or a TarInfo",obj))
    end
    obj=resolve(t,obj)
    if not H.method(obj,"isfile") then return P.none end
    local raw,pos=obj.data,0
    if not raw then P.fail("ValueError","missing member data") end
    local s={name=obj.attrs.name,mode="rb",binary=true,readable=true,pipe=t.pipe}
    function s.tell() return pos-#s.buf+s.at-1 end
    function s.seek(n,where)
      if t.pipe then unavailable() end
      if where=="end" then n=n+#raw end
      pos=math.max(0,math.min(#raw,n))
      s.buf,s.at="",1
      return pos
    end
    function s.pull()
      if pos>=#raw and obj.truncated then P.raise(H.call(G.ReadError,"unexpected end of data")) end
      if pos>=#raw then return "" end
      if t.pipe and obj.attrs.offset_data+pos<(t.position or 0) then streamerror("seeking backwards is not allowed") end
      local start=pos+1
      pos=math.min(#raw,pos+65536)
      if t.pipe then t.position=math.min(obj.next_offset,obj.attrs.offset_data+pos) end
      return raw:sub(start,pos)
    end
    return P.stream(s,G.ExFileObject)
  end)
end
