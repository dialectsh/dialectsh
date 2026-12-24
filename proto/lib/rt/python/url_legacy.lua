-- SPDX-License-Identifier: MIT
-- Supply legacy URL splitting helpers to urllib.parse.
return function(P,G,H)
  local N=P.none
  local fn=R.need("python/nativeargs")(P)
  local function pair(a,b) return P.tuple({a,b}) end
  local function expose(name,arg,body)
    local names={arg}
    if name=="splitnport" then names[2]="defport" end
    local raw=body
    body=function(s,...)
      if type(s)~="string" and name~="to_bytes" then
        P.fail("TypeError", "expected string or bytes-like object, got '"..P.type_name(s).."'")
      end
      return raw(s,...)
    end
    G["_"..name]=fn(names,1,body)
    local msg="urllib.parse."..name.."() is deprecated as of 3.8"
    if name~="to_bytes" then
      local replacement=name=="splitvalue" and "parse_qsl" or "urlparse"
      msg=msg..", use urllib.parse."..replacement.."() instead"
    end
    G[name]=fn(names,1,function(...)
      H.method(P.import_module("warnings",0),"warn",msg,P.builtins.DeprecationWarning)
      return body(...)
    end)
  end
  G.unwrap=fn({"url"},1,function(url)
    local s=H.method(P.show(url),"strip")
    if s:sub(1,1)=="<" and s:sub(-1)==">" then s=H.method(s:sub(2,-2),"strip") end
    return H.method((s:gsub("^URL:","")),"strip")
  end)
  expose("to_bytes","url",function(s)
    if type(s)=="string" and s:find("[\128-\255]") then
      P.fail("UnicodeError", "URL "..P.repr(s).." contains non-ASCII characters")
    end
    return s
  end)
  expose("splittype","url",function(s)
    local prefix,path=s:match("^([^/:]+):(.*)$")
    return pair(prefix and prefix:lower() or N,path or s)
  end)
  expose("splithost","url",function(s)
    local host,path=s:match("^//([^/?#]*)(.*)$")
    if path and path:match("^[?#]") then path="/"..path end
    return pair(host or N,path or s)
  end)
  expose("splituser","host",function(s)
    local user,host=s:match("^(.*)@(.*)$")
    return pair(user or N,host or s)
  end)
  expose("splitport","host",function(s)
    local host,port=s:match("^(.*):(%d*)$")
    return pair(host or s,port and port~="" and port or N)
  end)
  expose("splitnport","host",function(s,default)
    local host,port=s:match("^(.*):([^:]*)$")
    if not port or port=="" then return pair(host or s,H.optional(default,-1)) end
    return pair(host,port:match("^%d+$") and H.call(P.builtins.int,port) or N)
  end)
  local function split(name,arg,pattern)
    expose(name,arg,function(s)
      local first,last=s:match(pattern)
      return pair(first or s,last or N)
    end)
  end
  split("splitquery","url","^(.*)%?(.*)$")
  split("splittag","url","^(.*)#(.*)$")
  split("splitpasswd","user","^([^:]*):(.*)$")
  split("splitvalue","attr","^([^=]*)=(.*)$")
  expose("splitattr","url",function(s)
    local parts=H.method(s,"split",";")
    return pair(H.method(parts,"pop",0),parts)
  end)
end
