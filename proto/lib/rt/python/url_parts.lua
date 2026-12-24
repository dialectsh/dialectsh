-- SPDX-License-Identifier: MIT
-- Parse and assemble URLs for urllib.parse.
return function(P,G,H)
  local function percent_decode(s)
    if type(s)~="string" then P.fail("TypeError",P.repr(s)) end
    return (s:gsub("%%(%x%x)",function(h) return string.char(tonumber(h,16)) end))
  end
  local fn=R.need("python/nativeargs")(P)
  local function unquote_text(s,encoding,errors)
    if encoding==nil or encoding==P.none then encoding="utf-8" end
    if errors==nil or errors==P.none then errors="replace" end
    local function convert(part)
      return H.method(P.bytes(percent_decode(part)),"decode",encoding,errors)
    end
    if type(s)~="string" then return convert(P.buffer(s)) end
    if not s:find("%",1,true) then return s end
    return (s:gsub("[%z\1-\127]+",convert))
  end
  G.unquote_to_bytes=fn({"string"},1,function(s)
    if type(s)~="string" then s=P.buffer(s) end
    return P.bytes(percent_decode(s))
  end)
  G.unquote=fn({"string","encoding","errors"},1,unquote_text)
  G.unquote_plus=fn({"string","encoding","errors"},1,function(s,encoding,errors)
    if type(s)~="string" then
      P.fail("TypeError", "argument of type '"..P.type_name(s).."' is not iterable")
    end
    return unquote_text((s:gsub("%+"," ")),encoding,errors)
  end)
  R.need("python/url_query")(P,G,H,percent_decode,unquote_text)
  -- Public lists of schemes: programs append their own to them.
  for key,names in pairs({
    uses_relative=[[ftp http gopher nntp imap wais file https shttp mms prospero rtsp rtsps rtspu sftp svn svn+ssh ws wss]],
    uses_netloc=[[ftp http gopher nntp telnet imap wais file mms https shttp snews prospero rtsp rtsps rtspu rsync
      svn svn+ssh sftp nfs git git+ssh ws wss itms-services]],
    uses_params=[[ftp hdl prospero http imap https shttp rtsp rtsps rtspu sip sips mms sftp tel]],
  }) do
    local list=P.list({""})
    for name in names:gmatch("%S+") do P.push(list,name) end
    G[key]=list
  end
  local function check_bracketed(host)
    if host:sub(1,1)=="v" then
      if not host:match("^v%x+%..+$") then P.fail("ValueError","IPvFuture address is invalid") end
      return
    end
    local ip=P.import_module("ipaddress",0)
    if P.isinstance(H.method(ip,"ip_address",host),P.attr(ip,"IPv4Address")) then
      P.fail("ValueError","An IPv4 address cannot be in brackets")
    end
  end
  local function check_netloc(netloc)
    local opened,closed=netloc:find("[",1,true),netloc:find("]",1,true)
    if not opened and not closed then return end
    if not opened or not closed then P.fail("ValueError","Invalid IPv6 URL") end
    local host=netloc:match("^.*@(.*)$") or netloc
    local before,literal,rest=host:match("^([^%[]*)%[([^%]]*)%]?(.*)$")
    if not literal then before,literal,rest="",host:match("^[^:]*"),"" end
    if before~="" or rest~="" and rest:sub(1,1)~=":" then P.fail("ValueError","Invalid IPv6 URL") end
    check_bracketed(literal)
  end
  local function split(path,default_scheme,allow_fragments)
    if type(path)~="string" then
      P.fail("AttributeError", "'"..P.type_name(path).."' object has no attribute 'decode'")
    end
    path=path:gsub("^[%z\1-\32]+",""):gsub("[\t\r\n]","")
    local prefix=path:match("^([%a][%w+.-]*):")
    if prefix then path=path:sub(#prefix+2) end
    local fragment,query,netloc="","",""
    if H.enabled(allow_fragments) and path:find("#") then path,fragment=path:match("^([^#]*)#(.*)") end
    if path:find("?") then path,query=path:match("^([^?]*)%?(.*)") end
    if path:sub(1,2)=="//" then netloc,path=path:match("^//([^/?#]*)(.*)") end
    check_netloc(netloc)
    if netloc:find("[\128-\255]") then
      local text=netloc:gsub("[@:#%?]","")
      local normalized=R.need("python/mod/unicodedata").normalize(text,true,true,false)
      if normalized:find("[/:#%?@]") then
        P.fail("ValueError","netloc '"..netloc.."' contains invalid characters under NFKC normalization")
      end
    end
    local scheme=prefix or default_scheme or ""
    if type(scheme)~="string" then P.fail("TypeError", "Cannot mix str and non-str arguments") end
    scheme=scheme:gsub("^[%z\1-\32]+",""):gsub("[%z\1-\32]+$",""):gsub("[\t\r\n]","")
    return scheme:lower(),netloc,path,query,fragment
  end
  local function join(scheme,netloc,path,query,fragment)
    if fragment==P.none then fragment="" end
    if query==P.none then query="" end
    local authority=scheme~="" and P.contains(G.uses_netloc,scheme)
    if netloc~="" or path:sub(1,2)=="//" or authority and (path=="" or path:sub(1,1)=="/") then
      if path~="" and path:sub(1,1)~="/" then path="/"..path end
      path="//"..netloc..path
    end
    return (scheme~="" and scheme..":" or "")..path..(query~="" and "?"..query or "")..(fragment~="" and "#"..fragment or "")
  end
  -- The text after the last "@": a host in brackets or up to the first colon, and what follows the next colon.
  local function host_port(net)
    local host=net:match("^.*@(.*)$") or net
    local name,rest=host:match("^[^%[]*%[([^%]]*)%]?(.*)$")
    if not name then name,rest=host:match("^([^:]*)(.*)$") end
    return name,rest:match("^[^:]*:(.*)$") or ""
  end
  local function port_number(obj)
    local net=P.get(obj,1)
    local binary=P.kind(net)=="bytes"
    local _,port=host_port(binary and net.raw or net)
    if port=="" then return P.none end
    if not port:match("^%d+$") then
      P.fail("ValueError","Port could not be cast to integer value as "..P.repr(binary and P.bytes(port) or port))
    end
    local digits=port:gsub("^0+","")
    if #digits>5 or (tonumber(digits) or 0)>65535 then P.fail("ValueError","Port out of range 0-65535") end
    return tonumber(digits) or 0
  end
  local function lower(name) return H.method(name,"lower") end
  local function result(name,fields,ns)
    for _,binary in ipairs({false,true}) do
      local cls=name..(binary and "Bytes" or "")
      local base=H.method(P.import_module("collections",0),"namedtuple",cls,fields)
      local methods={}
      G[cls]=P.class(cls,{base},methods)
      methods[binary and "decode" or "encode"]=P.native_method(function(a,k)
        local o=H.bind(a,k,{"self","encoding","errors"})
        local values=H.array(a[1])
        for i,v in ipairs(values) do
          values[i]=H.method(v,binary and "decode" or "encode",o.encoding or "ascii",o.errors or "strict")
        end
        return H.call(G[binary and name or name.."Bytes"],table.unpack(values))
      end)
      if binary then
        G[name].namespace._encoded_counterpart=G[cls]
        methods._decoded_counterpart=G[name]
        local function convert(obj,key)
          -- Not decoded: the port's error shows the bytes.
          if key=="port" then return port_number(obj) end
          local v=P.attr(H.method(obj,"decode"),key)
          return type(v)=="string" and P.bytes(v) or v
        end
        methods.geturl=P.native_method(function(a) return P.bytes(H.method(H.method(a[1],"decode"),"geturl")) end)
        if name~="DefragResult" then
          for _,key in ipairs({"username","password","hostname","port"}) do
            methods[key]=H.call(P.builtins.property,P.native(function(a) return convert(a[1],key) end))
          end
        end
      else
        for key,v in pairs(ns) do methods[key]=v end
      end
    end
  end
  local function ascii(v)
    if P.kind(v)=="bytes" then return H.method(v,"decode","ascii") end
    return v
  end
  -- Parameters belong to the last segment, for the schemes that have them.
  local function split_params(scheme,path)
    if not P.contains(G.uses_params,scheme) then return path,"" end
    local folder,last=path:match("^(.*/)(.*)$")
    local at=(last or path):find(";",1,true)
    if not at then return path,"" end
    at=at+(folder and #folder or 0)
    return path:sub(1,at-1),path:sub(at+1)
  end
  -- The same, with the ";" ("" when the parameters are empty)
  local function parameters(scheme,path)
    local rest,params=split_params(scheme,path)
    return rest,params=="" and "" or ";"..params
  end
  for _,parse in ipairs({true,false}) do
    local name=parse and "ParseResult" or "SplitResult"
    local fields="scheme netloc path "..(parse and "params " or "").."query fragment"
    local ns={}
    local function unsplit(t)
      local a=H.array(t)
      local binary=P.kind(a[1])=="bytes"
      for i,x in ipairs(a) do
        if x~=P.none and (P.kind(x)=="bytes")~=binary then P.fail("TypeError","Cannot mix str and non-str arguments") end
        a[i]=ascii(x)
      end
      if parse then
        local params=table.remove(a,4)
        if params~="" then a[3]=a[3]..";"..params end
      end
      local url=join(table.unpack(a))
      return binary and P.bytes(url) or url
    end
    ns.geturl=P.native_method(function(a) return unsplit(a[1]) end)
    for _,field in ipairs({"username","password","hostname","port"}) do
      ns[field]=H.call(P.builtins.property,P.native(function(a)
        if field=="port" then return port_number(a[1]) end
        local net=P.get(a[1],1)
        if field=="hostname" then
          local name=host_port(net)
          if name=="" then return P.none end
          return (name:gsub("^[^%%]+",lower))
        end
        local info=net:match("^(.*)@")
        if not info then return P.none end
        if field=="username" then return info:match("^[^:]*") end
        return info:match("^[^:]*:(.*)") or P.none
      end))
    end
    result(name,fields,ns)
    G[parse and "urlunparse" or "urlunsplit"]=P.native(function(a) return unsplit(a[1]) end)
    G[parse and "urlparse" or "urlsplit"]=P.native(function(a,k)
      local o=H.bind(a,k,{"url","scheme","allow_fragments"})
      local binary=P.kind(o.url)=="bytes"
      if o.scheme and P.truth(o.scheme) and (P.kind(o.scheme)=="bytes")~=binary then P.fail("TypeError","Cannot mix str and non-str arguments") end
      local scheme,netloc,path,query,fragment=split(ascii(o.url),ascii(o.scheme),o.allow_fragments)
      local function make(...)
        local obj=H.call(G[name],...)
        return binary and H.method(obj,"encode") or obj
      end
      if parse then
        local params
        path,params=split_params(scheme,path)
        return make(scheme,netloc,path,params,query,fragment)
      end
      return make(scheme,netloc,path,query,fragment)
    end)
  end
  result("DefragResult","url fragment",{geturl=P.native_method(function(a)
    local fragment=P.get(a[1],1)
    return P.get(a[1],0)..(fragment=="" and "" or "#"..fragment)
  end)})
  G.urldefrag=P.native(function(a)
    local source=ascii(a[1])
    if type(source)~="string" then
      P.fail("AttributeError", "'"..P.type_name(source).."' object has no attribute 'decode'")
    end
    local url,fragment=source,""
    if source:find("#",1,true) then
      local scheme,netloc,path,query
      scheme,netloc,path,query,fragment=split(source)
      local params
      path,params=parameters(scheme,path)
      url=join(scheme,netloc,path..params,query,"")
    end
    local obj=H.call(G.DefragResult,url,fragment)
    return type(a[1])=="string" and obj or H.method(obj,"encode")
  end)
  local function resolve(base,url,allow_fragments)
    if base=="" then return url end
    if url=="" then return base end
    local base_scheme,base_netloc,base_path,base_query=split(base,nil,allow_fragments)
    local scheme,netloc,path,query,fragment=split(url,base_scheme,allow_fragments)
    if scheme~=base_scheme or not P.contains(G.uses_relative,scheme) then return url end
    local params,base_params
    path,params=parameters(scheme,path)
    base_path,base_params=parameters(base_scheme,base_path)
    if P.contains(G.uses_netloc,scheme) then
      if netloc~="" then return join(scheme,netloc,path..params,query,fragment) end
      netloc=base_netloc
    end
    if path=="" and params=="" then
      return join(scheme,netloc,base_path..base_params,query=="" and base_query or query,fragment)
    end
    -- the base without its last segment, then the segments of the path; empty ones stay only at the two ends, or
    -- everywhere in a path that starts at the root
    local segments={}
    local function add(text)
      for part in (text.."/"):gmatch("(.-)/") do segments[#segments+1]=part end
    end
    local rooted=path:sub(1,1)=="/"
    if not rooted then
      add(base_path)
      if segments[#segments]~="" then table.remove(segments) end
    end
    add(path)
    local parts,last={},segments[#segments]
    for i,part in ipairs(segments) do
      if part==".." then table.remove(parts)
      elseif part~="." and (part~="" or rooted or i==1 or i==#segments) then parts[#parts+1]=part end
    end
    if last=="." or last==".." then parts[#parts+1]="" end
    path=table.concat(parts,"/")
    if path=="" then path="/" end
    return join(scheme,netloc,path..params,query,fragment)
  end
  G.urljoin=P.native(function(a,k)
    local o=H.bind(a,k,{"base","url","allow_fragments"})
    local binary=P.kind(o.base)=="bytes"
    if binary~=(P.kind(o.url)=="bytes") then P.fail("TypeError","Cannot mix str and non-str arguments") end
    local url=resolve(ascii(o.base),ascii(o.url),o.allow_fragments)
    return binary and P.bytes(url) or url
  end)
end
