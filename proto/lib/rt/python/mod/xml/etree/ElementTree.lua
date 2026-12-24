-- SPDX-License-Identifier: MIT
-- Python imports xml.etree.ElementTree for XML elements, parser events and serialization.
local MAX_TREE_DEPTH=300
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local _,bindArgs = R.need("python/nativeargs")(P)
  local H = R.need("python/stdlib")(P)
  local N,B,nativeMethod = P.none,P.builtins,P.native_method
  local ns,tree={__module__="xml.etree.ElementTree"},{__module__="xml.etree.ElementTree"}
  G.Element=H.class("Element",ns)
  G._Element_Py=G.Element
  G.ElementTree=H.class("ElementTree",tree)
  G.ParseError=P.class("ParseError",{B.SyntaxError},{__module__="xml.etree.ElementTree"})
  local qname={__module__="xml.etree.ElementTree"}
  G.QName=H.class("QName",qname)
  local function expanded(value)
    if P.isinstance(value,G.QName) then return P.attr(value,"text") end
    return value
  end
  qname.__init__=nativeMethod(function(a,k)
    bindArgs(a,k,{false,"text_or_uri","tag"},2)
    local text=a[2]
    if a[3]~=nil and a[3]~=N then text="{"..P.show(text).."}"..P.show(a[3]) end
    P.setattr(a[1],"text",text)
    return N
  end)
  qname.__str__=nativeMethod(function(a) return expanded(a[1]) end)
  qname.__repr__=nativeMethod(function(a) return "<QName "..P.repr(expanded(a[1]))..">" end)
  qname.__hash__=nativeMethod(function(a) return H.call(B.hash,expanded(a[1])) end)
  for key,op in pairs({eq="Eq",lt="Lt",le="LtE",gt="Gt",ge="GtE"}) do
    qname["__"..key.."__"]=nativeMethod(function(a)
      return P.compare(op,expanded(a[1]),expanded(a[2]))
    end)
  end
  local function raiseParseError(msg) raiseConstructed(P,H,G.ParseError,msg) end
  local function element(tag,d,k)
    local obj=P.instance(G.Element)
    obj.children=P.list({})
    local attrs=P.dict()
    local function attributes(value)
      if P.kind(P.payload(value))~="dict" then
        P.fail("TypeError","attrib must be dict, not "..P.typeof(value).name)
      end
      P.update(attrs,value)
    end
    if d~=nil then attributes(d) end
    for _,pair in ipairs(k or {}) do
      if pair[1]=="attrib" then
        if d~=nil then P.fail("TypeError", "got multiple values for argument 'attrib'") end
        attributes(pair[2])
      end
    end
    for _,pair in ipairs(k or {}) do
      if pair[1]~="attrib" then P.set(attrs,pair[1],pair[2]) end
    end
    P.setattr(obj,"tag",tag)
    P.setattr(obj,"attrib",attrs)
    P.setattr(obj,"text",N)
    P.setattr(obj,"tail",N)
    return obj
  end
  ns.__init__=nativeMethod(function(a,k)
    local obj=element(a[2],a[3],k)
    a[1].children,a[1].attributes=obj.children,obj.attributes
    return N
  end)
  G.SubElement=P.native(function(a,k)
    local obj=element(a[2],a[3],k)
    H.method(a[1].children,"append",obj)
    return obj
  end)
  R.need("python/xml_element")(P,G,H,ns)
  local paths=P.import_module("xml.etree.ElementPath",0)
  local find=R.need("python/xml_path").search(P,H,paths)
  for _,key in ipairs({"findall","iterfind","find"}) do
    ns[key]=nativeMethod(function(a,k)
      bindArgs(a,k,{false,"path","namespaces"},2)
      local items=find(a[1],a[2],a[3])
      if key=="find" then return items[1] or N end
      if key=="iterfind" then return H.call(B.iter,P.list(items)) end
      return P.list(items)
    end)
  end
  ns.findtext=nativeMethod(function(a,k)
    bindArgs(a,k,{false,"path","default","namespaces"},2)
    local e=find(a[1],a[2],a[4])[1]
    if not e then return H.optional(a[3],N) end
    local text=P.attr(e,"text")
    return text==N and "" or text
  end)
  local entities={amp="&",lt="<",gt=">",apos="'",quot='"'}
  local function decode(s,dtd,position)
    return (s:gsub("()&([^;]+);",function(index,key)
      if entities[key] then return entities[key] end
      local text=dtd and dtd.entities[key]
      if not text and dtd and dtd.external and dtd.custom then text=P.lookup(dtd.custom,key) end
      if text~=nil then
        if type(text)~="string" then P.fail("TypeError","entity replacement must be text") end
        dtd.remaining=dtd.remaining-#text
        if dtd.remaining<0 then raiseParseError("entity expansion limit exceeded") end
        return text
      end
      local n=key:match("^#%d+$") and tonumber(key:sub(2)) or key:match("^#x%x+$") and tonumber(key:sub(3),16)
      if not n or n<=0 or n>0x10ffff then
        if position then position(index) end
        if dtd and dtd.external then dtd.undefined=key end
        raiseParseError("undefined entity")
      end
      return utf8.char(n)
    end))
  end
  local function doctype(s,i,emit,dtd)
    local name,pos=s:match("^<!DOCTYPE%s+([^%s%[>]+)%s*()",i)
    if not name then raiseParseError("invalid doctype") end
    local function literal()
      local q,value,stop=s:match("^%s*(['\"])(.-)%1%s*()",pos)
      if not q then raiseParseError("expected quoted identifier") end
      pos=stop
      return value
    end
    local pub,system=N,N
    if s:match("^PUBLIC%s",pos) then
      pos=pos+6
      pub=literal()
      system=literal()
    elseif s:match("^SYSTEM%s",pos) then
      pos=pos+6
      system=literal()
    end
    dtd.external=system~=N
    if s:sub(pos,pos)=="[" then
      pos=pos+1
      while pos<=#s and s:sub(pos,pos)~="]" do
        local c=s:sub(pos,pos)
        if c=="'" or c=='"' then literal()
        elseif s:sub(pos,pos+3)=="<!--" then
          local stop=s:find("-->",pos+4,true)
          if not stop then raiseParseError("unclosed comment") end
          pos=stop+3
        elseif dtd and s:sub(pos,pos+8)=="<!ATTLIST" then
          local tag,key,kind,start=s:match("^<!ATTLIST%s+([^%s]+)%s+([^%s]+)%s+([^%s>]+)%s*()",pos)
          if kind and kind~="CDATA" then dtd.tokens[tag.." "..key]=true end
          if start then
            start=s:match("^#FIXED%s+()",start) or start
            local _,value=s:match([[^(['"])(.-)%1]],start)
            if value then
              local defaults=dtd.defaults[tag] or {}
              dtd.defaults[tag]=defaults
              defaults[#defaults+1]={key,value}
            end
          end
          pos=pos+9
        elseif dtd and s:sub(pos,pos+7)=="<!ENTITY" then
          local key,_,text=s:match([[^<!ENTITY%s+([%w_.:-]+)%s+(['"])(.-)%2]],pos)
          if text and not text:find("[<%%]") and not text:find("&[^#]") then
            dtd.entities[key]=dtd.entities[key] or decode(text)
          elseif not text and s:match("^<!ENTITY[^>]-SYSTEM%s",pos) then dtd.external=true end
          pos=pos+8
        else pos=pos+1 end
      end
      pos=s:match("^%]%s*()",pos)
    end
    if not pos or s:sub(pos,pos)~=">" then raiseParseError("invalid doctype") end
    if emit then emit("doctype",P.tuple({name,pub,system})) end
    return pos+1
  end
  local function decodeSource(s)
    if P.kind(s)=="bytes" then
      local enc=s.raw:match("^<%?xml[^>]-encoding%s*=%s*['\"]([^'\"]+)") or "utf-8"
      if s.raw:match("^\255\254\0\0") or s.raw:match("^\0\0\254\255") then enc="utf-32"
      elseif s.raw:match("^\255\254") or s.raw:match("^\254\255") then enc="utf-16" end
      s=H.method(P.import_module("codecs",0),"decode",s,enc)
    end
    if type(s)~="string" then
      P.fail("TypeError", "a bytes-like object is required, not '"..P.type_name(s).."'")
    end
    s=s:gsub("^\239\187\191",""):gsub("\r\n?","\n")
    return s
  end

  local function readAttributes(source,element,position,dtd)
    local attributes=P.attr(element,"attrib")
    local tag=P.attr(element,"tag")
    local function assign(key,value)
      value=decode((value:gsub("[\t\n]"," ")),dtd)
      if dtd and dtd.tokens[tag.." "..key] then
        value=value:gsub(" +"," "):gsub("^ ",""):gsub(" $","")
      end
      P.set(attributes,key,value)
    end
    while not source:match("^/?>",position) do
      local key,_,value,nextpos=source:match("^([^%s=/>]+)%s*=%s*(['\"])(.-)%2%s*()",position)
      if not key then raiseParseError("invalid attribute") end
      if P.lookup(attributes,key) then raiseParseError("duplicate attribute") end
      assign(key,value)
      position=nextpos
    end
    if dtd and dtd.defaults[tag] then
      for _,pair in ipairs(dtd.defaults[tag]) do
        if not P.has(attributes,pair[1]) then
          dtd.remaining=dtd.remaining-#pair[1]-#pair[2]
          if dtd.remaining<0 then raiseParseError("attribute expansion limit exceeded") end
          assign(pair[1],pair[2])
        end
      end
    end
    return position
  end

  local function parse(s,emit,state,final)
    local dtd=state and state.dtd
    s=decodeSource(s)
    local declared=state and state.declared
    local stack,root,last,i=state and state.stack or {},state and state.root,state and state.last,1
    local function mark(pos)
      if state and state.position then state.position(pos) end
    end
    local function text(t)
      if not stack[1] then
        local start=t:find("%S")
        if start then
          mark(i+start-1)
          if root then raiseParseError("junk after document element") end
          if s:sub(i+#t,i+#t)=="<" then
            mark(i+#t)
            raiseParseError("invalid token")
          end
          raiseParseError("syntax error")
        end
        return
      end
      if emit then emit("data",t) end
      -- Text after a child closes belongs to its tail until the next element.
      local e,key=last or stack[#stack],last and "tail" or "text"
      local old=P.attr(e,key)
      P.setattr(e,key,(old==N and "" or old)..t)
    end
    local function close(name)
      local e=table.remove(stack)
      if not e or (e.source_name or P.attr(e,"tag"))~=name then raiseParseError("mismatched tag") end
      last=e
      if emit then emit("end",e) end
    end
    local function openElement(tagStart)
      local name,stop=s:match("^<([%w_:%-%.\128-\255]+)%s*()",tagStart)
      if not stop then
        mark(tagStart+1)
        raiseParseError("invalid token")
      end
      local e=element(name)
      local i=readAttributes(s,e,stop,dtd)
      if #stack>0 then H.method(stack[#stack].children,"append",e)
      elseif root then raiseParseError("junk after document element")
      else root=e end
      stack[#stack+1],last=e,nil
      if #stack>MAX_TREE_DEPTH then P.fail("RecursionError", "maximum recursion depth exceeded") end
      if emit then emit("start",e) end
      if s:sub(i,i)=="/" then
        mark(i+2)
        close(name)
        i=i+1
      end
      return i+1
    end
    while i<=#s do
      local j=s:find("<",i,true) or #s+1
      mark(i)
      if j>i then text(decode(s:sub(i,j-1),dtd,function(index) mark(i+index-1) end)) end
      if j>#s then break end
      mark(j)
      local comment=s:sub(j,j+3)=="<!--"
      local cdata=s:sub(j,j+8)=="<![CDATA["
      local pi=s:sub(j,j+1)=="<?"
      if s:sub(j,j+8)=="<!DOCTYPE" then
        if root or declared then raiseParseError("misplaced doctype") end
        declared=true
        dtd={defaults={},tokens={},entities={},remaining=8388608,custom=state and state.custom}
        if state then state.dtd=dtd end
        i=doctype(s,j,emit,dtd)
      elseif comment or cdata or pi then
        local first,stop=s:find(comment and "-->" or cdata and "]]>" or "?>",j,true)
        if not stop then raiseParseError("unclosed token") end
        if emit and comment then emit("comment",s:sub(j+4,first-1)) end
        if emit and pi then emit("pi",s:sub(j+2,first-1)) end
        if cdata then
          if emit and state and state.cdata then emit("start-cdata",N) end
          mark(j+9)
          text(s:sub(j+9,first-1))
          mark(first)
          if emit and state and state.cdata then emit("end-cdata",N) end
        end
        i=stop+1
      elseif s:sub(j,j+1)=="</" then
        local name,stop=s:match("^</([^%s>]+)%s*>()",j)
        if not stop then raiseParseError("invalid token") end
        local current=stack[#stack]
        if current and (current.source_name or P.attr(current,"tag"))~=name then mark(j+2) end
        close(name)
        i=stop
      else
        i=openElement(j)
      end
    end
    if state then
      mark(#s+1)
      state.root,state.last,state.declared=root,last,declared
      if not final then return end
    end
    if not root or #stack>0 then raiseParseError("no element found") end
    return root
  end
  G._parse_events=P.native(function(a)
    return parse(a[1],function(key,value) H.call(a[2],key,value) end)
  end)
  R.need("python/xml_builder")(P,G,H)
  local namespaceEvents,boundary=R.need("python/xml_pull")(P,G,H,parse,raiseParseError)
  P.xml_events,P.xml_boundary,P.xml_parse=namespaceEvents,boundary,parse
  R.need("python/xml_parser")(P,G,H)
  local function document(data)
    return R.need("python/xml_errors").document(P,G,H,parse,namespaceEvents(function() end),decodeSource(data))
  end
  G.fromstring=P.native(function(a,k)
    bindArgs(a,k,{"text","parser"},1)
    if a[2]==nil or a[2]==N then return document(a[1]) end
    H.method(a[2],"feed",a[1])
    return H.method(a[2],"close")
  end)
  G.fromstringlist=P.native(function(a,k)
    bindArgs(a,k,{"sequence","parser"},1)
    local parser=a[2]
    if parser==nil or parser==N then parser=H.call(G.XMLParser) end
    for part in P.iter(a[1]) do H.method(parser,"feed",part) end
    return H.method(parser,"close")
  end)
  G.XMLID=P.native(function(a,k)
    local root=P.call(G.fromstring,a,k)
    local ids=P.dict()
    for node in P.iter(H.method(root,"iter")) do
      local id=H.method(node,"get","id")
      if id~=N then P.set(ids,id,node) end
    end
    return P.tuple({root,ids})
  end)
  G.XML=G.fromstring
  G.VERSION="1.3.0"
  G.__all__=P.list({"Comment","dump","Element","ElementTree","fromstring","fromstringlist",
    "indent","iselement","iterparse","parse","ParseError","PI","ProcessingInstruction","QName",
    "SubElement","tostring","tostringlist","TreeBuilder","VERSION","XML","XMLID","XMLParser",
    "XMLPullParser","register_namespace","canonicalize"})
  G.indent=P.native(function(a,k)
    local opts=H.bind(a,k,{"tree","space","level"})
    local root=opts.tree
    if root==nil then P.missing_arguments(opts,{"tree"},1) end
    local level=P.index(H.optional(opts.level,0))
    if level<0 then P.fail("ValueError","Initial indentation level must be >= 0, got "..level) end
    local space=P.payload(H.optional(opts.space,"  "))
    if type(space)~="string" then P.fail("TypeError", P.must_be("space","str",space)) end
    if H.call(B.isinstance,root,G.ElementTree) then root=H.method(root,"getroot") end
    local function fill(el,key,pad)
      local value=P.attr(el,key)
      if value==N or H.method(value,"strip"," \t\r\n")=="" then P.setattr(el,key,pad) end
    end
    local function visit(el,pad,depth)
      if depth>MAX_TREE_DEPTH then P.fail("RecursionError", "maximum recursion depth exceeded") end
      local count=P.length(el)
      if count==0 then return end
      local inner=pad..space
      fill(el,"text",inner)
      local i=0
      for child in P.iter(el) do
        i=i+1
        visit(child,inner,depth+1)
        fill(child,"tail",i==count and pad or inner)
      end
    end
    if P.length(root)>0 then visit(root,"\n"..string.rep(space,level),1) end
    return N
  end)
  local function readData(source)
    if H.get(source,"read")~=N then return H.method(source,"read") end
    local f=H.call(B.open,source,"rb")
    local data=H.method(f,"read")
    H.method(f,"close")
    return data
  end
  R.need("python/xml_canonical")(P,G,H,parse,readData,raiseParseError)
  local read=R.need("python/xml_stream")(P,G,H)
  tree.__init__=nativeMethod(function(a,k)
    bindArgs(a,k,{false,"element","file"},1)
    local root=H.optional(a[2],N)
    if root~=N and not P.isinstance(root,G.Element) then P.fail("TypeError","expected an Element") end
    a[1].root=root
    local source=a[3]
    if source and source~=N then a[1].root=read(source) end
    return N
  end)
  tree._setroot=nativeMethod(function(a,k)
    bindArgs(a,k,{false,"element"},2)
    if not P.isinstance(a[2],G.Element) then P.fail("TypeError","expected an Element") end
    a[1].root=a[2]
    return N
  end)
  G.iselement=P.native(function(a,k)
    bindArgs(a,k,{"element"},1)
    return H.call(B.hasattr,a[1],"tag")
  end)
  G.dump=P.native(function(a,k)
    bindArgs(a,k,{"elem"},1)
    local root=a[1]
    if P.isinstance(root,G.ElementTree) then root=H.method(root,"getroot") end
    local text=H.call(G.tostring,root,"unicode")
    local stream=P.attr(P.import_module("sys",0),"stdout")
    H.method(stream,"write",text)
    if text:sub(-1)~="\n" then H.method(stream,"write","\n") end
    return N
  end)
  tree.getroot=nativeMethod(function(a) return a[1].root end)
  tree.parse=nativeMethod(function(a,k)
    bindArgs(a,k,{false,"source","parser"},2)
    a[1].root=read(a[2],a[3])
    return a[1].root
  end)
  for _,key in ipairs({"find","findall","findtext","iter","iterfind"}) do
    tree[key]=nativeMethod(function(a,k)
      if key~="iter" and type(a[2])=="string" and a[2]:sub(1,1)=="/" then
        a[2]="."..a[2]
        local message="This search is broken in 1.3 and earlier, and will be fixed in a future version.  "
          .."If you rely on the current behaviour, change it to '"..a[2].."'"
        H.method(P.import_module("warnings",0),"warn",message,B.FutureWarning)
      end
      return P.call(P.attr(a[1].root,key),{table.unpack(a,2)},k)
    end)
  end
  G.parse=P.native(function(a,k)
    bindArgs(a,k,{"source","parser"},1)
    local tree=H.call(G.ElementTree)
    tree.root=read(a[1],a[2])
    return tree
  end)
  local namespaces=P.dict()
  P.set(namespaces,"http://www.w3.org/XML/1998/namespace","xml")
  P.set(namespaces,"http://www.w3.org/1999/xhtml","html")
  P.set(namespaces,"http://www.w3.org/1999/02/22-rdf-syntax-ns#","rdf")
  P.set(namespaces,"http://schemas.xmlsoap.org/wsdl/","wsdl")
  P.set(namespaces,"http://www.w3.org/2001/XMLSchema","xs")
  P.set(namespaces,"http://www.w3.org/2001/XMLSchema-instance","xsi")
  P.set(namespaces,"http://purl.org/dc/elements/1.1/","dc")
  G._namespace_map=namespaces
  G.register_namespace=P.instance(H.class("_RegisterNamespace",{
    _namespace_map=namespaces,
    __call__=nativeMethod(function(a,k)
      local o=H.bind(a,k,{"self","prefix","uri"})
      if type(o.prefix)~="string" or type(o.uri)~="string" then
        P.fail("TypeError",
          "expected string or bytes-like object, got '"..P.type_name(type(o.prefix)~="string" and o.prefix or o.uri).."'")
      end
      if o.prefix:match("^ns%d+$") then P.fail("ValueError","Prefix format reserved for internal use") end
      for _,uri in ipairs(H.array(namespaces)) do
        if P.get(namespaces,uri)==o.prefix then H.method(namespaces,"pop",uri) end
      end
      P.set(namespaces,o.uri,o.prefix)
      return N
    end)
  }))
  local function check_text(t)
    if type(t)~="string" then
      P.fail("TypeError","cannot serialize "..P.repr(t).." (type "..P.typeof(t).name..")")
    end
  end
  local function escape(t)
    check_text(t)
    return (t:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"))
  end
  local void,raw={},{}
  for tag in ("area base basefont br col embed frame hr img input isindex link meta param source track wbr plaintext"):gmatch("%S+") do
    void[tag]=true
  end
  for tag in ("script style xmp iframe noembed noframes plaintext"):gmatch("%S+") do raw[tag]=true end
  local function serialize(e,encoding,decl,short,method,default,chunks)
    local html=method=="html"
    if method~=nil and method~=N and method~="xml" and method~="text" and not html then
      P.fail("ValueError","unknown method "..P.repr(method))
    end
    if not encoding or encoding==N then encoding="us-ascii" end
    local out={}
    local function put(t) out[#out+1]=t end
    local prefixes,uris={},{}
    local function register(uri,prefix)
      prefixes[uri]=prefix
      uris[#uris+1]=uri
    end
    if default~=nil and default~=N and P.truth(default) then
      if type(default)~="string" then P.fail("TypeError", P.must_be("default_namespace","str",default)) end
      register(default,"")
    else default=nil end
    local function qualify(key)
      key=expanded(key)
      check_text(key)
      local uri,name=key:match("^{(.*)}(.+)$")
      if not uri then
        if default then P.fail("ValueError","cannot use non-qualified names with default_namespace option") end
        return key
      end
      if uri=="http://www.w3.org/XML/1998/namespace" then return "xml:"..name end
      if not prefixes[uri] then register(uri,P.lookup(namespaces,uri) or "ns"..#uris) end
      local prefix=prefixes[uri]
      return prefix=="" and name or prefix..":"..name
    end
    local declaration
    local function render(el,depth)
      if depth>MAX_TREE_DEPTH then P.fail("RecursionError", "maximum recursion depth exceeded") end
      local tag,d,t=P.attr(el,"tag"),P.attr(el,"attrib"),P.attr(el,"text")
      if tag==N then
        if t~=N then put(escape(t)) end
        for child in P.iter(el.children) do render(child,depth+1) end
        local tail=P.attr(el,"tail")
        if tail~=N then put(escape(tail)) end
        return
      end
      if tag==G.Comment or tag==G.PI then
        put(tag==G.Comment and "<!--" or "<?")
        put(P.show(t))
        put(tag==G.Comment and "-->" or "?>")
        local tail=P.attr(el,"tail")
        if tail~=N then put(escape(tail)) end
        return
      end
      tag=qualify(tag)
      put("<"..tag)
      if depth==1 then
        put("")
        declaration=#out
      end
      for key in P.iter(d) do
        local name=qualify(key)
        local value=P.get(d,key)
        if P.isinstance(value,G.QName) then value=qualify(value) end
        local v=escape(value):gsub('"',"&quot;"):gsub("\n","&#10;"):gsub("\r","&#13;"):gsub("\t","&#09;")
        put(" "..name..'="'..v..'"')
      end
      if not html and short and not P.truth(t) and P.length(el.children)==0 then put(" />")
      else
        put(">")
        if t~=N then put(html and raw[tag:lower()] and t or escape(t)) end
        for child in P.iter(el.children) do render(child,depth+1) end
        if not html or not void[tag:lower()] then put("</"..tag..">") end
      end
      local tail=P.attr(el,"tail")
      if tail~=N then put(escape(tail)) end
    end
    local enc=encoding:lower()
    if decl==nil or decl==N then decl=enc~="utf-8" and enc~="us-ascii" and enc~="unicode" end
    if not html and method~="text" and P.truth(decl) then put("<?xml version='1.0' encoding='"..(enc=="unicode" and "utf-8" or encoding).."'?>\n") end
    if method=="text" then
      for part in P.iter(H.method(e,"itertext")) do put(part) end
      local tail=P.attr(e,"tail")
      if tail~=N then put(tail) end
    else render(e,1) end
    if declaration then
      table.sort(uris,function(a,b) return prefixes[a]<prefixes[b] end)
      local fields={}
      for i,uri in ipairs(uris) do
        local prefix=prefixes[uri]
        local suffix=prefix=="" and "" or ":"..prefix
        fields[i]=" xmlns"..suffix..'="'..escape(uri):gsub('"',"&quot;")..'"'
      end
      out[declaration]=table.concat(fields)
      if #fields==0 then table.remove(out,declaration) end
    end
    if chunks and enc=="unicode" then return P.list(out) end
    local text=table.concat(out)
    if enc=="unicode" then return text end
    if enc=="us-ascii" or enc=="ascii" then
      text=text:gsub(utf8.charpattern,function(ch)
        if #ch>1 then return "&#"..utf8.codepoint(ch)..";" end
      end)
    end
    return H.method(P.import_module("codecs",0),"encode",text,encoding,"xmlcharrefreplace")
  end
  for _,name in ipairs({"tostring","tostringlist"}) do
    G[name]=P.native(function(a,k)
      bindArgs(a,k,{"element","encoding","method","xml_declaration","default_namespace","short_empty_elements"},1,3)
      local chunks=name=="tostringlist"
      local result=serialize(a[1],a[2],a[4],H.enabled(a[6]),a[3],a[5],chunks)
      if chunks and P.kind(result)=="bytes" then return P.list({result}) end
      return result
    end)
  end
  tree.write=nativeMethod(function(a,k)
    local names={false,"file","encoding","xml_declaration","default_namespace","method","short_empty_elements"}
    bindArgs(a,k,names,0,6)
    if a[3]~=nil and a[3]~=N and type(a[3])~="string" then
      P.fail("TypeError", P.must_be("encoding","str or None",a[3]))
    end
    local data=serialize(a[1].root,a[3],a[4],H.enabled(a[7]),a[6],a[5])
    if H.get(a[2],"write")~=N then H.method(a[2],"write",data)
    else
      local f=H.call(B.open,a[2],type(data)=="string" and "w" or "wb")
      H.method(f,"write",data)
      H.method(f,"close")
    end
    return N
  end)
end
return M
