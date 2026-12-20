-- SPDX-License-Identifier: MIT
-- Serialize the parser's lexical events with scoped, visibly used namespace declarations.
return function(P,G,H,parse,read,invalid)
  local N=P.none
  local options={out=true,from_file=true,strip_text=true,with_comments=true,rewrite_prefixes=true,
    exclude_tags=true,exclude_attrs=true,qname_aware_tags=true,qname_aware_attrs=true}
  local function attr(s)
    return (s:gsub("&","&amp;"):gsub("<","&lt;"):gsub('"',"&quot;"):gsub("\r","&#xD;"):gsub("\n","&#xA;"):gsub("\t","&#x9;"))
  end
  local function extend(parent)
    return setmetatable({},{__index=parent})
  end
  local function names(seq)
    local result={}
    if seq~=nil and seq~=N then
      for name in P.iter(seq) do result[name]=true end
    end
    return result
  end
  G.canonicalize=P.native(function(a,k)
    local o=H.bind(a,k,{"xml_data"},options)
    local strip=P.truth(H.optional(o.strip_text,false))
    local comments=P.truth(H.optional(o.with_comments,false))
    local rewrite=P.truth(H.optional(o.rewrite_prefixes,false))
    local tags,attrs=names(o.exclude_tags),names(o.exclude_attrs)
    local qt,qa=names(o.qname_aware_tags),names(o.qname_aware_attrs)
    local write
    if o.out~=nil and o.out~=N then write=P.attr(o.out,"write") end
    local source=o.xml_data
    if source==nil or source==N then
      if o.from_file==nil or o.from_file==N then P.fail("ValueError","Either 'xml_data' or 'from_file' must be provided as input") end
      source=read(o.from_file)
    end
    local result,prefixes,count={}, {},0
    local initial={xml="http://www.w3.org/XML/1998/namespace",[""]=""}
    local frame={scope=initial,visible=initial}
    local finished=false
    local function emit(s) result[#result+1]=s end
    local function resolve(name,attribute)
      local prefix,part=name:match("^([^:]+):(.+)$")
      if not prefix then prefix,part="",name end
      local uri=attribute and prefix=="" and "" or frame.scope[prefix]
      if not uri then invalid("unbound prefix") end
      return {uri=uri,part=part,prefix=prefix,key=uri=="" and part or "{"..uri.."}"..part}
    end
    local function qualify(n)
      local prefix,uri=n.prefix,n.uri
      if rewrite and prefix~="xml" then
        if not prefixes[uri] then
          prefixes[uri]="n"..count
          count=count+1
        end
        prefix=prefixes[uri]
      end
      if frame.visible[prefix]~=uri then frame.visible[prefix]=uri end
      return prefix=="" and n.part or prefix..":"..n.part
    end
    local function value(s,aware)
      if aware and s:match("^[%w_.-]+:[%w_.-]+$") then return qualify(resolve(s)) end
      return s
    end
    local function flush()
      if not frame.parent or frame.skip then return end
      local s=table.concat(frame.data)
      frame.data={}
      if strip and not frame.preserve then s=s:gsub("^[ \t\r\n]+",""):gsub("[ \t\r\n]+$","") end
      if frame.pending then
        s=value(s,qt[frame.tag.key])
        emit("<"..frame.name)
        local decl={}
        for prefix,uri in pairs(frame.visible) do
          local label=prefix=="" and "xmlns" or "xmlns:"..prefix
          decl[#decl+1]=" "..label..'="'..attr(uri)..'"'
        end
        table.sort(decl,function(x,y) return x:match("^[^=]+")<y:match("^[^=]+") end)
        emit(table.concat(decl))
        emit(table.concat(frame.pending)..">")
        frame.pending=nil
      end
      emit((s:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub("\r","&#xD;")))
    end
    local function start(e)
      local d=P.attr(e,"attrib")
      frame={parent=frame,scope=extend(frame.scope),visible=extend(frame.visible),preserve=frame.preserve,
        skip=frame.skip,data={},pending={}}
      for key in P.iter(d) do
        local prefix=key=="xmlns" and "" or key:match("^xmlns:(.+)$")
        if prefix then frame.scope[prefix]=P.get(d,key) end
      end
      frame.tag=resolve(P.attr(e,"tag"))
      frame.skip=frame.skip or tags[frame.tag.key]
      if frame.skip then return end
      local ordered={}
      for key in P.iter(d) do
        if key~="xmlns" and not key:match("^xmlns:") then
          local n=resolve(key,true)
          if not attrs[n.key] then
            n.value=P.get(d,key)
            ordered[#ordered+1]=n
            if key=="xml:space" then frame.preserve=n.value=="preserve" end
          end
        end
      end
      table.sort(ordered,function(x,y)
        if x.uri==y.uri then return x.part<y.part end
        return x.uri<y.uri
      end)
      if rewrite then
        local used={[frame.tag.uri]=true}
        for _,n in ipairs(ordered) do
          if n.uri~="" then used[n.uri]=true end
          if qa[n.key] and n.value:match("^[%w_.-]+:[%w_.-]+$") then used[resolve(n.value).uri]=true end
        end
        local uris={}
        for uri in pairs(used) do
          if uri~=initial.xml then uris[#uris+1]=uri end
        end
        table.sort(uris)
        for _,uri in ipairs(uris) do qualify({uri=uri,prefix="",part=""}) end
      end
      frame.name=qualify(frame.tag)
      for _,n in ipairs(ordered) do
        local name=n.uri=="" and n.part or qualify(n)
        local v=value(n.value,qa[n.key])
        frame.pending[#frame.pending+1]=" "..name..'="'..attr(v)..'"'
      end
    end
    parse(source,function(event,v)
      if event=="data" then frame.data[#frame.data+1]=v
      elseif event=="start" then
        flush()
        start(v)
      elseif event=="end" then
        flush()
        if not frame.skip then emit("</"..frame.name..">") end
        frame=frame.parent
        finished=not frame.parent
      elseif not frame.skip and (event=="comment" and comments or event=="pi" and not v:match("^xml%s")) then
        flush()
        if finished then emit("\n") end
        if event=="comment" then emit("<!--"..v.."-->")
        else
          local target,data=v:match("^(%S+)%s*(.*)$")
          if not target then invalid("invalid processing instruction") end
          emit("<?"..target..(data=="" and "" or " "..data).."?>")
        end
        if not frame.parent and not finished then emit("\n") end
      end
    end)
    local text=table.concat(result)
    if write then
      H.call(write,text)
      return N
    end
    return text
  end)
end
