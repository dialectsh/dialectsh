-- SPDX-License-Identifier: MIT
-- Read response headers and bodies for http.client.
local trim = R.need("trim")
return function(P,G,H,res,fail)
  local N,m=P.none,P.native_method
  local reader={}
  local stream=H.class("SocketReader",reader)
  for _,name in ipairs({"read","readline"}) do
    reader[name]=m(function(a)
      local f,n=a[1],a[2] or -1
      local out={}
      while n~=0 do
        if f.buf=="" then f.buf=H.method(f.socket,"recv",8192).raw end
        if f.buf=="" then break end
        local nl=name=="readline" and f.buf:find("\n")
        local size=math.min(n<0 and #f.buf or n,nl or #f.buf)
        out[#out+1]=f.buf:sub(1,size)
        f.buf=f.buf:sub(size+1)
        n=n-size
        if nl and size==nl then break end
      end
      return P.bytes(table.concat(out))
    end)
  end
  reader.close=m(function() return N end)
  res.__init__=m(function(a,k)
    local x,sock=a[1],a[2]
    local fp
    if H.get(sock,"makefile")~=N then fp=H.method(sock,"makefile","rb")
    else
      fp=H.call(stream)
      fp.socket,fp.buf=sock,""
    end
    x.attrs.fp,x.attrs.closed=fp,false
    x.attrs._method=a[4] or H.options(k).method or N
    return N
  end)
  local function line(fp)
    local s=H.method(fp,"readline",65537).raw
    if #s>65536 then fail(G.LineTooLong,"header line") end
    return s
  end
  local function headers(fp)
    local msg=H.call(G.HTTPMessage)
    P.setattr(msg,"_payload","")
    local fields=P.attr(msg,"_headers").data
    for i=1,101 do
      local s=line(fp):gsub("\r?\n$","")
      if s=="" then return msg end
      local key,val=s:match("^([^:%s]+):%s*(.*)")
      if key then P.set(msg,key,P.codec.decode(val,"latin-1"))
      elseif s:match("^%s") and #fields>0 then
        local last=fields[#fields]
        fields[#fields]=P.tuple({last.data[1],last.data[2].."\r\n"..P.codec.decode(s,"latin-1")})
      end
    end
    fail(G.HTTPException,"too many headers")
  end
  G.parse_headers=P.native(function(a) return headers(a[1]) end)
  res.begin=m(function(a)
    local t=a[1].attrs
    if t.status then return N end
    repeat
      local s=line(t.fp)
      if s=="" then fail(G.RemoteDisconnected,"Remote end closed connection without response") end
      local ver,code,reason=s:match("^HTTP/(%d%.%d)%s+(%d%d%d)%s*(.*)$")
      if not ver then fail(G.BadStatusLine,s) end
      if ver:sub(1,2)~="1." then fail(G.UnknownProtocol,ver) end
      t.status,t.reason,t.version=tonumber(code),trim.right(reason),ver=="1.0" and 10 or 11
      t.msg=headers(t.fp)
    until t.status~=100
    t.code,t.headers=t.status,t.msg
    local conn=H.method(t.msg,"get","connection",""):lower()
    t.chunked=H.method(t.msg,"get","transfer-encoding",""):lower()=="chunked"
    t.length=not t.chunked and tonumber(H.method(t.msg,"get","content-length","")) or N
    if t.length~=N and (t.length<0 or math.type(t.length)~="integer") then t.length=N end
    if t._method=="HEAD" or t.status==204 or t.status==304 or t.status<200 then t.length,t.chunked=0,false end
    t.will_close=conn=="close" or t.version==10 and conn~="keep-alive" or t.length==N and not t.chunked
    return N
  end)
  local function finish(x)
    if x.attrs.fp~=N then H.method(x.attrs.fp,"close") x.attrs.fp=N end
    if x.owned then H.method(x.owned,"close") x.owned=nil end
  end
  res.close=m(function(a) finish(a[1]) a[1].attrs.closed=true return N end)
  res.isclosed=m(function(a) return a[1].attrs.fp==N end)
  res.__enter__=m(function(a) return a[1] end)
  res.__exit__=res.close
  res.info=m(function(a) return a[1].attrs.headers end)
  res.getcode=m(function(a) return a[1].attrs.status end)
  res.geturl=m(function(a) return a[1].attrs.url or N end)
  res.getheaders=m(function(a) return H.method(a[1].attrs.headers,"items") end)
  res.getheader=m(function(a,k)
    local all=H.method(a[1].attrs.headers,"get_all",a[2])
    if all==N then return H.optional(a[3],H.optional(H.options(k).default,N)) end
    return table.concat(H.array(all),", ")
  end)
  local function incomplete(x,s,n)
    finish(x)
    local err=H.call(G.IncompleteRead,P.bytes(s))
    err.attrs.partial,err.attrs.expected=P.bytes(s),n or N
    P.raise(err)
  end
  res._safe_read=m(function(a)
    local s=H.method(a[1].attrs.fp,"read",a[2])
    if #s.raw<a[2] then incomplete(a[1],s.raw,a[2]-#s.raw) end
    return s
  end)
  local function read(x,n,one)
    local t=x.attrs
    local out={}
    if n==N or n<0 then n=nil end
    while t.fp~=N and n~=0 do
      if t.chunked and not x.left then
        local size=line(t.fp):match("^(%x+)")
        if not size then incomplete(x,table.concat(out)) end
        x.left=tonumber(size,16)
        if x.left==0 then
          headers(t.fp)
          finish(x)
          break
        end
      end
      local left=x.left or t.length
      local count=n or -1
      if left~=N then count=math.min(n or left,left) end
      local s=H.method(t.fp,one and "readline" or "read",count).raw
      if t.chunked and not one and #s<count then incomplete(x,table.concat(out)) end
      out[#out+1]=s
      if s=="" or not one and count<0 then
        if not n and left~=N and left>0 then incomplete(x,table.concat(out),left) end
        finish(x)
        break
      end
      if n then n=n-#s end
      if t.chunked then
        x.left=x.left-#s
        if x.left==0 then H.method(x,"_safe_read",2) x.left=nil end
      elseif left~=N then
        t.length=left-#s
        if t.length==0 then finish(x) end
      end
      if one and s:sub(-1)=="\n" then break end
    end
    return P.bytes(table.concat(out))
  end
  res.read=m(function(a,k) return read(a[1],a[2] or H.options(k).amt or -1,false) end)
  res.read1=res.read
  res.readline=m(function(a) return read(a[1],a[2] or -1,true) end)
  res.__iter__=m(function(a) return a[1] end)
  res.__next__=m(function(a)
    local s=read(a[1],-1,true)
    if s.raw=="" then P.fail("StopIteration") end
    return s
  end)
end
