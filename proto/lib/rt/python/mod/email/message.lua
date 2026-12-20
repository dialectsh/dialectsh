-- SPDX-License-Identifier: MIT
-- Python imports email.message for message headers and payload access.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local nativeMethod,N=P.native_method,P.none
  local policy=P.import_module("email.policy",0)
  local ns={__module__="email.message"}
  G.Message=P.class("Message",{},ns,{})
  G.MIMEPart=P.class("MIMEPart",{G.Message},{__module__="email.message"},{})
  G.EmailMessage=P.class("EmailMessage",{G.MIMEPart},{__module__="email.message"},{})
  ns.__init__=nativeMethod(function(a,k)
    local x=a[1]
    P.setattr(x,"_headers",P.list({}))
    P.setattr(x,"_payload",N)
    P.setattr(x,"defects",P.list({}))
    P.setattr(x,"policy",a[2] or H.options(k).policy or P.attr(policy,P.isinstance(x,G.MIMEPart) and "default" or "compat32"))
    return N
  end)
  local function value(x,v)
    if type(v)=="string" and P.isinstance(P.attr(x,"policy"),P.attr(policy,"EmailPolicy")) then
      return (v:gsub("\r?\n",""))
    end
    return v
  end
  local function matches(x,name)
    local out={}
    for _,pair in ipairs(P.attr(x,"_headers").data) do
      if pair.data[1]:lower()==name:lower() then out[#out+1]=value(x,pair.data[2]) end
    end
    return out
  end
  ns.get=nativeMethod(function(a,k)
    return H.optional(matches(a[1],a[2])[1],H.optional(a[3],H.optional(H.options(k).failobj,N)))
  end)
  ns.__getitem__=ns.get
  ns.get_all=nativeMethod(function(a,k)
    local all=matches(a[1],a[2])
    if #all==0 then return H.optional(a[3],H.optional(H.options(k).failobj,N)) end
    return P.list(all)
  end)
  ns.__contains__=nativeMethod(function(a) return #matches(a[1],a[2])>0 end)
  ns.__len__=nativeMethod(function(a) return #P.attr(a[1],"_headers").data end)
  ns.__setitem__=nativeMethod(function(a)
    if type(a[2])~="string" then P.fail("TypeError") end
    if P.isinstance(P.attr(a[1],"policy"),P.attr(policy,"EmailPolicy")) and P.show(a[3]):find("[\r\n]") then
      P.fail("ValueError","Header values may not contain linefeed or carriage return characters")
    end
    local limit=H.method(P.attr(a[1],"policy"),"header_max_count",a[2])
    if limit~=N and #matches(a[1],a[2])>=limit then
      P.fail("ValueError","There may be at most "..limit.." "..a[2].." headers in a message")
    end
    H.method(P.attr(a[1],"_headers"),"append",P.tuple({a[2],a[3]}))
    return N
  end)
  ns.__delitem__=nativeMethod(function(a)
    local fields=P.attr(a[1],"_headers").data
    for i=#fields,1,-1 do
      if fields[i].data[1]:lower()==a[2]:lower() then H.method(P.attr(a[1],"_headers"),"pop",i-1) end
    end
    return N
  end)
  ns.replace_header=nativeMethod(function(a)
    for i,pair in ipairs(P.attr(a[1],"_headers").data) do
      if pair.data[1]:lower()==a[2]:lower() then
        P.attr(a[1],"_headers").data[i]=P.tuple({pair.data[1],a[3]})
        return N
      end
    end
    P.fail("KeyError",a[2])
  end)
  for _,key in ipairs({"keys","values","items"}) do
    ns[key]=nativeMethod(function(a)
      local out={}
      for i,pair in ipairs(P.attr(a[1],"_headers").data) do
        if key=="items" then out[i]=P.tuple({pair.data[1],value(a[1],pair.data[2])})
        elseif key=="keys" then out[i]=pair.data[1]
        else out[i]=value(a[1],pair.data[2]) end
      end
      return P.list(out)
    end)
  end
  ns.__iter__=nativeMethod(function(a) return H.call(P.builtins.iter,H.method(a[1],"keys")) end)
  ns.get_content_type=nativeMethod(function(a)
    local s=H.method(a[1],"get","content-type","text/plain")
    return (s:match("^%s*([^%s;/]+/[^%s;]+)") or "text/plain"):lower()
  end)
  ns.get_param=nativeMethod(function(a,k)
    local o=H.options(k)
    local s=H.method(a[1],"get",a[4] or o.header or "content-type","")
    local i=s:find(";")
    while i do
      local name,pos=s:match("^;%s*([^=;%s]+)%s*=%s*()",i)
      if name then
        local val=s:match('^%b""',pos) or s:match("^[^;]*",pos)
        if name:lower()==a[2]:lower() then
          val=val:gsub("%s+$","")
          if H.enabled(H.optional(a[5],o.unquote)) then val=val:gsub('^"(.*)"$','%1') end
          return val
        end
        i=s:find(";",pos+#val)
      else i=s:find(";",i+1) end
    end
    return H.optional(a[3],H.optional(o.failobj,N))
  end)
  ns.get_content_charset=nativeMethod(function(a)
    local val=H.method(a[1],"get_param","charset")
    if val==N then return H.optional(a[2],N) end
    return val:lower()
  end)
  ns.get_boundary=nativeMethod(function(a) return H.method(a[1],"get_param","boundary",H.optional(a[2],N)) end)
  ns.set_payload=nativeMethod(function(a)
    P.setattr(a[1],"_payload",a[2])
    return N
  end)
  ns.is_multipart=nativeMethod(function(a) return P.kind(P.attr(a[1],"_payload"))=="list" end)
  ns.attach=nativeMethod(function(a)
    local x=a[1]
    if P.attr(x,"_payload")==N then P.setattr(x,"_payload",P.list({})) end
    if P.kind(P.attr(x,"_payload"))~="list" then P.fail("TypeError") end
    H.method(P.attr(x,"_payload"),"append",a[2])
    return N
  end)
  ns.get_payload=nativeMethod(function(a,k)
    local x,o=a[1],H.options(k)
    local i,decode=a[2] or o.i or N,P.truth(H.optional(a[3],o.decode or false))
    if P.kind(P.attr(x,"_payload"))=="list" then
      if decode then return N end
      if i~=N then return P.get(P.attr(x,"_payload"),i) end
    elseif i~=N then P.fail("TypeError")
    elseif decode and type(P.attr(x,"_payload"))=="string" then
      local enc=H.method(x,"get","Content-Transfer-Encoding",""):lower()
      if enc=="base64" then
        local data=P.attr(x,"_payload"):gsub("[\r\n]","")
        local result=H.method(P.import_module("email._encoded_words",0),"decode_b",P.bytes(data))
        for err in P.iter(P.get(result,1)) do H.method(P.attr(x,"policy"),"handle_defect",x,err) end
        return P.get(result,0)
      end
      if enc=="quoted-printable" then
        return P.bytes(P.attr(x,"_payload"):gsub("=\r?\n",""):gsub("=(%x%x)",function(h) return string.char(tonumber(h,16)) end))
      end
      return H.method(P.attr(x,"_payload"),"encode","utf-8","surrogateescape")
    end
    if type(P.attr(x,"_payload"))=="string" and H.method(x,"get","Content-Transfer-Encoding",""):lower()=="8bit" then
      local charset=H.method(x,"get_content_charset","ascii")
      return H.method(H.method(x,"get_payload",N,true),"decode",charset,"replace")
    end
    return P.attr(x,"_payload")
  end)
  ns.set_content=nativeMethod(function(a,k)
    local x,s=a[1],a[2]
    local charset=H.options(k).charset or "utf-8"
    if type(s)~="string" then P.fail("TypeError") end
    s=s:gsub("\r\n","\n"):gsub("\r","\n")
    if s:sub(-1)~="\n" then s=s.."\n" end
    s=P.codec.encode(s,charset,"strict")
    for _,name in ipairs({"Content-Type","Content-Transfer-Encoding"}) do H.method(x,"__delitem__",name) end
    P.set(x,"Content-Type",'text/'..(H.options(k).subtype or "plain")..'; charset="'..charset..'"')
    P.set(x,"Content-Transfer-Encoding",s:find("[\128-\255]") and "8bit" or "7bit")
    if not (P.isinstance(x,G.MIMEPart) and not P.isinstance(x,G.EmailMessage)) and #matches(x,"mime-version")==0 then P.set(x,"MIME-Version","1.0") end
    P.setattr(x,"_payload",P.codec.decode(s,"utf-8","surrogateescape"))
    return N
  end)
  ns.set_unixfrom=nativeMethod(function(a)
    if #a~=2 then P.fail("TypeError") end
    P.setattr(a[1],"_unixfrom",a[2])
    return N
  end)
  ns.get_unixfrom=nativeMethod(function(a) return H.get(a[1],"_unixfrom") end)
  ns.as_string=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","unixfrom","maxheaderlen"},{policy=true})
    local pol=o.policy
    if pol==nil or pol==N then pol=P.attr(a[1],"policy") end
    local limit=o.maxheaderlen
    if limit==nil or limit==N then
      limit=P.isinstance(a[1],G.MIMEPart) and P.attr(pol,"max_line_length") or 0
    end
    if limit==N then limit=0 else limit=P.index(limit) end
    local x,out=a[1],{}
    if P.truth(H.optional(o.unixfrom,false)) then
      local from=H.method(x,"get_unixfrom")
      if from==N then from="From nobody "..H.method(P.import_module("time",0),"ctime") end
      out[1]=from.."\n"
    end
    local body=P.attr(x,"_payload")
    if P.kind(body)=="list" then
      local parts={}
      for part in P.iter(body) do parts[#parts+1]=H.method(part,"as_string") end
      local b=H.method(x,"get_boundary")
      if b==N then
        local generator=P.attr(P.import_module("email.generator",0),"Generator")
        b=H.method(generator,"_make_boundary",table.concat(parts,"\n"))
        H.method(x,"replace_header","Content-Type",H.method(x,"get","Content-Type")..'; boundary="'..b..'"')
      end
      for i,text in ipairs(parts) do parts[i]="--"..b.."\n"..text.."\n" end
      body=table.concat(parts).."--"..b.."--\n"
    end
    for _,p in ipairs(P.attr(x,"_headers").data) do
      local line=p.data[1]..":"
      local raw=" "..P.show(p.data[2])
      if not P.truth(P.attr(pol,"utf8")) and raw:find("[\128-\255]") then
        local words=P.import_module("email._encoded_words",0)
        raw=" "..H.method(words,"encode",(raw:sub(2):gsub("\r?\n","")))
      end
      local mode=P.attr(pol,"refold_source")
      local refold=mode=="all"
      if mode=="long" and limit>0 then
        for segment in (line..raw):gmatch("[^\n]+") do
          if #segment>limit then
            refold=true
            break
          end
        end
      end
      if not refold then line=line..raw
      else
        raw=raw:gsub("\r?\n","")
        for space,word in raw:gmatch("(%s*)(%S+)") do
          if limit>0 and #line+#space+#word>limit and #space+#word<=limit then
            out[#out+1]=line.."\n"
            line=""
          end
          line=line..space..word
        end
        line=line..raw:match("%s*$")
      end
      out[#out+1]=line.."\n"
    end
    local s=table.concat(out).."\n"..(body==N and "" or P.show(body))
    return (s:gsub("\r?\n",P.attr(pol,"linesep")))
  end)
  ns.as_bytes=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","unixfrom"},{policy=true})
    local s=P.call(P.attr(a[1],"as_string"),{H.optional(o.unixfrom,false)},{{"policy",o.policy or N}})
    return H.method(s,"encode","utf-8","surrogateescape")
  end)
  ns.__bytes__=ns.as_bytes
  ns.__str__=ns.as_string
  R.need("python/email_parts")(P,H,ns,G.MIMEPart.namespace,G)
end
return M
