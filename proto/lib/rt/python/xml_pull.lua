-- SPDX-License-Identifier: MIT
-- Implement incremental parsing for ElementTree.
local split=R.need("python/xml_split")
return function(P,G,H,parse,fail)
  local N,m=P.none,P.native_method
  local ns={}
  G.XMLPullParser=H.class("XMLPullParser",ns)
  local valid={start=true,["end"]=true,["start-ns"]=true,["end-ns"]=true,comment=true,pi=true}
  local XML,XMLNS="http://www.w3.org/XML/1998/namespace","http://www.w3.org/2000/xmlns/"
  -- What may not be declared.
  local function check(prefix,uri,sep)
    if prefix=="xmlns" then fail("reserved prefix (xmlns) must not be declared or undeclared") end
    if prefix=="xml" and uri~=XML then
      fail("reserved prefix (xml) must not be undeclared or bound to another namespace name")
    end
    if uri==XMLNS or uri==XML and prefix~="xml" then
      fail("prefix must not be bound to one of the reserved namespace names")
    end
    if prefix~="" and uri=="" then fail("must not undeclare prefix") end
    -- The separator must not stand in a namespace name, except one that names may hold.
    if sep~="" and not sep:find("^[%w%%._~:/?#%[%]@!$&'()*+,;=-]") and uri:find(sep,1,true) then fail("syntax error") end
  end
  local function events(send,sep)
    local scopes={}
    local function start(e)
      local scope={}
      scopes[#scopes+1]=scope
      local attrs=P.attr(e,"attrib")
      for key in P.iter(attrs) do
        local prefix=key=="xmlns" and "" or key:match("^xmlns:(.+)$")
        if prefix then
          local uri=P.get(attrs,key)
          check(prefix,uri,type(sep)=="string" and sep or "}")
          scope[prefix]=uri
          scope[#scope+1]=prefix
          send("start-ns",P.tuple({prefix,uri}))
        end
      end
      local function expand(key,isattr)
        local prefix,name=key:match("^([^:]+):(.+)$")
        if not prefix then
          if isattr then return key end
          prefix,name="",key
        end
        local function qualify(uri)
          if uri=="" then return name end
          if type(sep)=="string" then return uri..sep..name end
          return "{"..uri.."}"..name
        end
        if prefix=="xml" then return qualify(XML) end
        for i=#scopes,1,-1 do
          local uri=scopes[i][prefix]
          if uri then return qualify(uri) end
        end
        if prefix~="" then fail("unbound prefix") end
        return name
      end
      e.source_name=P.attr(e,"tag")
      P.setattr(e,"tag",expand(e.source_name,false))
      local d=P.dict()
      for key in P.iter(attrs) do
        if key~="xmlns" and not key:match("^xmlns:") then
          local name=expand(key,true)
          if P.lookup(d,name)~=nil then fail("duplicate attribute") end
          P.set(d,name,P.get(attrs,key))
        end
      end
      P.setattr(e,"attrib",d)
      send("start",e)
    end
    return function(key,v)
      if key=="start" then start(v)
      elseif key=="end" then
        send(key,v)
        local scope=table.remove(scopes)
        for i=#scope,1,-1 do send("end-ns",sep and scope[i] or N) end
      elseif key=="external" then
        -- The context names the prefixes in scope, then the entities.
        local seen,parts={},{}
        for i=#scopes,1,-1 do
          for _,prefix in ipairs(scopes[i]) do
            local uri=scopes[i][prefix]
            if not seen[prefix] and uri~="" then table.insert(parts,1,prefix.."="..uri) end
            seen[prefix]=true
          end
        end
        v.context="xml="..XML.."\f"..table.concat(parts,"\f")..(parts[1] and "\f" or "")..v.context
        send(key,v)
      elseif sep then send(key,v)
      elseif key=="comment" then send(key,H.call(G.Comment,v))
      elseif key=="pi" then
        local name,text=v:match("^(%S+)%s*(.*)$")
        if name~="xml" then send(key,H.call(G.PI,name,text)) end
      end
    end
  end
  ns.__init__=m(function(a,k)
    local o=H.bind(a,k,{"self","events"})
    local wanted={}
    if o.events==nil or o.events==N then wanted["end"]=true
    else
      for key in P.iter(o.events) do
        if not valid[key] then P.fail("ValueError","unknown event "..P.repr(key)) end
        wanted[key]=true
      end
    end
    local x=a[1]
    x.state,x.pending,x.events,x.head,x.closed={stack={}},split.new(),{},1,false
    local function send(key,e)
      if wanted[key] then x.events[#x.events+1]=P.tuple({key,e}) end
    end
    x.emit=events(send)
    return N
  end)
  ns.feed=m(function(a,k)
    local o=H.bind(a,k,{"self","data"})
    local x=a[1]
    if o.data==nil then P.missing_arguments(o, {"data"}, 1) end
    if x.closed then P.fail("ValueError","feed() called after end of stream") end
    local s=type(o.data)=="string" and o.data or P.buffer(o.data)
    -- Text waits for the next tag, for split references and UTF-8.
    if not x.pending.open and not x.pending.short and not s:find("<",1,true) then
      x.pending:hold(s)
      return N
    end
    local text,stop=x.pending:add(s)
    if text and stop>0 then
      x.pending:keep(text:sub(stop+1))
      local data=text:sub(1,stop)
      local ok,err=pcall(parse,data,x.emit,x.state,false)
      if not ok then
        if not P.is_exception(err) or not P.matches(err,G.ParseError) then error(err,0) end
        x.events[#x.events+1]=err
      end
    end
    return N
  end)
  ns.read_events=m(function(a,k)
    H.bind(a,k,{"self"})
    local x=a[1]
    return P.iterator(function()
      local event=x.events[x.head]
      if not event then return end
      x.events[x.head]=false
      x.head=x.head+1
      if x.head>#x.events then x.events,x.head={},1 end
      if P.is_exception(event) then P.raise(event) end
      return event
    end)
  end)
  ns.flush=m(function(a,k)
    H.bind(a,k,{"self"})
    if a[1].closed then P.fail("ValueError","flush() called after end of stream") end
    return N
  end)
  ns.close=m(function(a,k)
    H.bind(a,k,{"self"})
    local x=a[1]
    if x.closed then P.fail("ValueError","close() called after end of stream") end
    parse(x.pending:text(),x.emit,x.state,true)
    x.closed=true
    return N
  end)
  return events
end
