-- SPDX-License-Identifier: MIT
-- Expat callbacks over ElementTree's incremental XML reader.
local split = R.need("python/xml_split")
-- What cannot be in a reference before its ";".
local NO_REFERENCE = "[^#%w_:%.%-\128-\255]"
local M = {}
function M.init(P,G)
  local H=R.need("python/stdlib")(P)
  local N,B=P.none,P.builtins
  G.version_info=P.tuple({2,5,0})
  G.ExpatError=P.class("ExpatError",{B.Exception},{})
  G.error=G.ExpatError
  G.XML_PARAM_ENTITY_PARSING_NEVER=0
  G.XML_PARAM_ENTITY_PARSING_UNLESS_STANDALONE=1
  G.XML_PARAM_ENTITY_PARSING_ALWAYS=2
  local errors=H.class("errors",{codes=P.dict(),messages=P.dict()})
  G.errors=errors
  local codes={}
  local function code(id,key,msg)
    codes[msg]=id
    errors.namespace["XML_ERROR_"..key]=msg
    P.set(errors.namespace.codes,msg,id)
    P.set(errors.namespace.messages,id,msg)
  end
  code(2,"SYNTAX","syntax error")
  code(3,"NO_ELEMENTS","no element found")
  code(4,"INVALID_TOKEN","not well-formed (invalid token)")
  code(5,"UNCLOSED_TOKEN","unclosed token")
  code(7,"TAG_MISMATCH","mismatched tag")
  code(8,"DUPLICATE_ATTRIBUTE","duplicate attribute")
  code(9,"JUNK_AFTER_DOC_ELEMENT","junk after document element")
  code(10,"PARAM_ENTITY_REF","illegal parameter entity reference")
  code(11,"UNDEFINED_ENTITY","undefined entity")
  code(12,"RECURSIVE_ENTITY_REF","recursive entity reference")
  code(14,"BAD_CHAR_REF","reference to invalid character number")
  code(15,"BINARY_ENTITY_REF","reference to binary entity")
  code(16,"ATTRIBUTE_EXTERNAL_ENTITY_REF","reference to external entity in attribute")
  code(17,"MISPLACED_XML_PI","XML or text declaration not at start of entity")
  code(18,"UNKNOWN_ENCODING","unknown encoding")
  code(20,"UNCLOSED_CDATA_SECTION","unclosed CDATA section")
  code(21,"EXTERNAL_ENTITY_HANDLING","error in processing external entity reference")
  code(27,"UNBOUND_PREFIX","unbound prefix")
  code(28,"UNDECLARING_PREFIX","must not undeclare prefix")
  code(30,"XML_DECL","XML declaration not well-formed")
  code(32,"PUBLICID","illegal character(s) in public id")
  code(36,"FINISHED","parsing finished")
  code(38,"RESERVED_PREFIX_XML","reserved prefix (xml) must not be undeclared or bound to another namespace name")
  code(39,"RESERVED_PREFIX_XMLNS","reserved prefix (xmlns) must not be declared or undeclared")
  code(40,"RESERVED_NAMESPACE_URI","prefix must not be bound to one of the reserved namespace names")
  code(43,"AMPLIFICATION_LIMIT_BREACH","limit on input amplification factor (from DTD and entities) breached")
  local function fail(x,id)
    x.code=id
    local msg=P.get(errors.namespace.messages,id)..": line "..x.LineNumber..", column "..x.ColumnNumber
    local exc=H.call(G.error,msg)
    exc.attrs.code,exc.attrs.lineno,exc.attrs.offset=id,x.LineNumber,x.ColumnNumber
    P.raise(exc)
  end
  local ns={}
  G.XMLParserType=P.class("xmlparser",{},ns)
  local handlers={"StartElement","EndElement","CharacterData","StartNamespaceDecl","EndNamespaceDecl",
                  "ProcessingInstruction","Comment","XmlDecl","ExternalEntityRef","StartCdataSection","EndCdataSection"}
  local function create(enc,sep)
    local x=P.instance(G.XMLParserType)
    x.state,x.pending,x.buffer={stack={},cdata=true,skip=true},split.new(),""
    x.LineNumber,x.ColumnNumber,x.ByteIndex=1,0,-1
    x.encoding,x.sep=enc,sep
    x.size,x.buffering,x.ordered=8192,false,false
    x.base=N
    for _,key in ipairs(handlers) do x.attrs[key.."Handler"]=N end
    return x
  end
  G.ParserCreate=P.native(function(a,k)
    local o=H.bind(a,k,{"encoding","namespace_separator","intern"})
    local sep,enc=o.namespace_separator,o.encoding
    if sep==N then sep=nil end
    if enc==N then enc=nil end
    if sep~=nil and (type(sep)~="string" or #sep>1) then
      P.fail("TypeError",
        type(sep)~="string" and P.must_be("ParserCreate() argument 'namespace_separator'","str or None",sep) or "namespace_separator must be at most one character, omitted, or None")
    end
    if enc~=nil and type(enc)~="string" then
      P.fail("TypeError", P.must_be("ParserCreate() argument 'encoding'","str or None",enc))
    end
    return create(enc,sep)
  end)
  local function invoke(x,key,...)
    local f=x.attrs[key.."Handler"]
    if f==N then return end
    local ok,result=pcall(H.call,f,...)
    if not ok then
      x.buffer,x.finished="",true
      for _,name in ipairs(handlers) do x.attrs[name.."Handler"]=N end
      error(result,0)
    end
    return result
  end
  local function flush(x)
    if x.buffer~="" then
      local text=x.buffer
      x.buffer=""
      invoke(x,"CharacterData",text)
    end
  end
  -- An external entity: its handler says with 0 that it could not be read.
  local function external(x,...)
    flush(x)
    if x.attrs.ExternalEntityRefHandler~=N and P.index(invoke(x,"ExternalEntityRef",...))==0 then fail(x,21) end
  end
  local function property(key,get,set)
    local getter=P.native(function(a) return get(a[1]) end)
    local setter=set and P.native(function(a) set(a[1],a[2]); return N end) or N
    ns[key]=H.call(B.property,getter,setter)
  end
  for _,key in ipairs({"LineNumber","ColumnNumber","ByteIndex"}) do
    property("Current"..key,function(x) return x[key] end)
    ns["Error"..key]=ns["Current"..key]
  end
  property("ErrorCode",function(x) return x.code or 0 end)
  property("ordered_attributes",function(x) return x.ordered end,function(x,v) x.ordered=P.truth(v) end)
  property("buffer_used",function(x) return #x.buffer end)
  property("buffer_size",function(x) return x.size end,function(x,v)
    if not H.call(B.isinstance,v,B.int) then P.fail("TypeError","buffer_size must be an integer") end
    v=P.index(v)
    if math.type(v)~="integer" or v<=0 or v>2147483647 then
      P.fail("ValueError",
        v>2147483647 and "buffer_size must not be greater than 2147483647" or "buffer_size must be greater than zero")
    end
    if v~=x.size then flush(x); x.size,x.buffering=v,true end
  end)
  property("buffer_text",function(x) return x.buffering end,function(x,v)
    if not P.truth(v) then flush(x) end
    x.buffering=P.truth(v)
  end)
  for _,name in ipairs(handlers) do
    local key=name.."Handler"
    property(key,function(x) return x.attrs[key] end,function(x,v)
      if name=="CharacterData" then flush(x) end
      x.attrs[key]=v
    end)
  end
  ns.__delattr__=P.native_method(function() P.fail("RuntimeError","Cannot delete attribute") end)
  ns.ExternalEntityParserCreate=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","context","encoding"})
    local x=o.self
    if o.context==nil then P.missing_arguments(o, {"context"}, 1) end
    local child=create(o.encoding or x.encoding,x.sep)
    child.size,child.buffering,child.ordered=x.size,x.buffering,x.ordered
    child.base,child.param=x.base,x.param
    for _,name in ipairs(handlers) do child.attrs[name.."Handler"]=x.attrs[name.."Handler"] end
    return child
  end)
  ns.SetParamEntityParsing=P.native_method(function(a)
    local mode=P.index(a[2])
    if math.type(mode)~="integer" or mode< -2147483648 or mode>2147483647 then
      P.fail("OverflowError", "Python int too large to convert to C int")
    end
    if a[1].started then return 0 end
    a[1].param=mode
    return 1
  end)
  ns.GetBase=P.native_method(function(a) return a[1].base end)
  ns.SetBase=P.native_method(function(a)
    if type(a[2])~="string" then P.fail("TypeError", P.must_be("SetBase() argument","str",a[2])) end
    a[1].base=a[2]
    return N
  end)
  local function declaration(x,s)
    local _,version=s:match([[%sversion%s*=%s*(['"])([^'"]*)]])
    local _,enc=s:match([[%sencoding%s*=%s*(['"])([^'"]*)]])
    local _,stand=s:match([[%sstandalone%s*=%s*(['"])([^'"]*)]])
    invoke(x,"XmlDecl",version,enc or N,stand=="yes" and 1 or stand=="no" and 0 or -1)
  end
  local function event(x,key,v)
    local function send(name,...)
      if x.attrs[name.."Handler"]~=N then
        flush(x)
        return invoke(x,name,...)
      end
    end
    if key=="start" then
      local attrs=P.attr(v,"attrib")
      if x.ordered then
        local items={}
        for name in P.iter(attrs) do
          items[#items+1]=name
          items[#items+1]=P.get(attrs,name)
        end
        attrs=P.list(items)
      end
      send("StartElement",P.attr(v,"tag"),attrs)
    elseif key=="end" then send("EndElement",P.attr(v,"tag"))
    elseif key=="start-ns" then
      local prefix,uri=table.unpack(v.data)
      send("StartNamespaceDecl",prefix=="" and N or prefix,uri=="" and N or uri)
    elseif key=="end-ns" then send("EndNamespaceDecl",v=="" and N or v)
    elseif key=="data" then
      if #x.buffer+#v>x.size then flush(x) end
      if x.attrs.CharacterDataHandler~=N then
        if x.buffering and #v<=x.size then x.buffer=x.buffer..v
        else invoke(x,"CharacterData",v) end
      end
    elseif key=="start-cdata" then send("StartCdataSection")
    elseif key=="end-cdata" then send("EndCdataSection")
    elseif key=="comment" then send("Comment",v)
    elseif key=="pi" then
      local name,data=v:match("^(%S+)%s*(.*)$")
      if name=="xml" then
        if x.attrs.XmlDeclHandler~=N then declaration(x,v) end
      else send("ProcessingInstruction",name,data) end
    elseif key=="external" then
      external(x,v.context,x.base,v.system,v.public)
    elseif key=="doctype" and x.param and x.param~=0 and v.data[3]~=N then
      local result=send("ExternalEntityRef",N,x.base,v.data[3],v.data[2])
      if result~=nil then
        local ok,value=pcall(P.index,result)
        if not ok then x.conversion_error=value
        elseif value==0 then fail(x,21) end
      end
    end
    if x.emit then x.emit(key,v) end
  end
  local function decode(x,raw,final)
    if not x.decoder then
      local enc=x.encoding
      raw=(x.prolog or "")..raw
      if not enc then
        if not final and (#raw<2 or ("<?xml"):sub(1,#raw)==raw or
            (raw:match("^<%?xml%s") and not raw:find("?>",1,true))) then
          x.prolog=raw
          return ""
        end
        if raw:match("^\255\254") or raw:match("^\254\255") then enc="utf-16"
        elseif raw:match("^<%z") then enc="utf-16-le"
        elseif raw:match("^%z<") then enc="utf-16-be"
        else enc=raw:match([[^<%?xml%s[^>]-encoding%s*=%s*['"]([^'"]+)]]) or "utf-8" end
      end
      x.prolog=nil
      local codecs=P.import_module("codecs",0)
      local info=H.method(codecs,"lookup",enc)
      local decoder=H.get(info,"incrementaldecoder")
      if decoder==N then
        -- Expat can represent a custom single-byte encoding with a byte-to-scalar table.
        local alphabet={}
        for i=0,255 do alphabet[i+1]=string.char(i) end
        local probe=H.call(P.get(info,1),P.bytes(table.concat(alphabet)),"replace")
        local chars=P.get(probe,0)
        if type(chars)~="string" or utf8.len(chars)~=256 then
          P.fail("ValueError","multi-byte encodings are not supported")
        end
        x.mapping={}
        local i=0
        for _,cp in utf8.codes(chars) do
          if cp~=0xfffd then x.mapping[string.char(i)]=utf8.char(cp) end
          i=i+1
        end
        x.decoder=true
      else x.decoder=H.call(decoder) end
    end
    if x.mapping then
      return (raw:gsub(".",function(c) return x.mapping[c] or fail(x,4) end))
    end
    return H.method(x.decoder,"decode",P.bytes(raw),final)
  end
  local function feed(x,raw,final)
    local et=P.import_module("xml.etree.ElementTree",0)
    if not x.callback then
      local send=function(key,v) event(x,key,v) end
      x.callback=x.sep and P.xml_events(send,x.sep) or send
    end
    local ok,s=pcall(decode,x,raw,final)
    if not ok then
      x.code=18
      if P.is_exception(s) and P.matches(s,B.UnicodeDecodeError) then fail(x,4) end
      error(s,0)
    end
    local pending,stop=x.pending,nil
    if final then
      pending:hold(s)
      s=pending:text()
      stop=#s
    elseif x.reference and not s:find(NO_REFERENCE) then
      pending:hold(s)
      return 1
    else
      s,stop=pending:add(s)
      if not s then return 1 end
      -- A decoder has already held back incomplete code units. Deliver complete
      -- text now, leaving a split reference or CRLF for the following feed.
      local markup=s:find("<",stop+1,true)
      local tail=s:sub(stop+1,markup and markup-1)
      local reference=tail:match("^.*()&")
      if reference and tail:find("^&[^;]*;",reference) then reference=nil end
      local whole=reference and tail:find(NO_REFERENCE,reference+1)
      local partial=reference and not whole and tail:sub(reference) or ""
      if not reference and not markup then partial=tail:match("\r$") or tail:sub(-2):match("%]%]?$") or "" end
      stop=stop+#tail-#partial
      x.reference=reference and not whole and not markup
      pending:keep(s:sub(stop+1))
    end
    s=s:sub(1,stop):gsub("^\239\187\191",""):gsub("\r\n?","\n")
    local cursor=1
    x.state.position=function(pos)
      if x.ByteIndex<0 then x.ByteIndex=0 end
      local text=s:sub(cursor,pos-1)
      x.ByteIndex=x.ByteIndex+#text
      for line in text:gmatch("()\n") do
        x.LineNumber,x.ColumnNumber=x.LineNumber+1,0
        cursor=line+(pos-#text)
      end
      x.ColumnNumber=x.ColumnNumber+utf8.len(s,cursor,pos-1)
      cursor=pos
    end
    x.state.plain=not x.sep
    local success,result=pcall(P.xml_parse,s,x.callback,x.state,final)
    x.state.position=nil
    if not success then
      if not x.finished and P.is_exception(result) and P.matches(result,P.attr(et,"ParseError")) then
        fail(x,codes[P.show(result)] or 4)
      end
      error(result,0)
    end
    x.root=result
    x.finished=final
    flush(x)
    if x.conversion_error then
      local err=x.conversion_error
      x.conversion_error=nil
      error(err,0)
    end
    return 1
  end
  ns.Parse=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","data","isfinal"})
    local x=o.self
    if x.code then fail(x,x.code) end
    if x.finished then fail(x,36) end
    local text=type(P.payload(o.data))=="string"
    local raw=text and P.payload(o.data) or P.buffer(o.data)
    local final=P.truth(o.isfinal or false)
    if not x.started and text then x.encoding="utf-8" end
    x.started=true
    local view
    if not text and P.kind(P.payload(o.data))~="bytes" then view=H.call(B.memoryview,o.data) end
    local guard <close> = setmetatable({},{__close=function() if view then H.method(view,"release") end end})
    return feed(x,raw,final)
  end)
  ns.ParseFile=P.native_method(function(a)
    return H.method(a[1],"Parse",H.method(a[2],"read"),true)
  end)
end
return M
