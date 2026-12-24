-- SPDX-License-Identifier: MIT
-- Supply XML parsing operations to ElementTree.
return function(P,G,H)
  local N=P.none
  local ns={version="Expat 2.5.0 (Lua subset)"}
  G.XMLParser=H.class("XMLParser",ns)
  ns.__init__=P.native_method(function(a,k)
    if #a~=1 then P.bad_call(a, nil, 1, 1) end
    local opts=H.bind({},k,{"target","encoding"})
    local obj=a[1]
    local expat=P.import_module("pyexpat",0)
    local parser=H.method(expat,"ParserCreate",opts.encoding or N)
    obj.parser=parser
    local target=opts.target
    if target==nil or target==N then target=H.call(G.TreeBuilder) end
    obj.attrs.target=target
    obj.attrs.entity=P.dict()
    parser.state.custom=obj.attrs.entity
    parser.sep=true
    local methods={StartElement="start",EndElement="end",CharacterData="data",Comment="comment",
                   ProcessingInstruction="pi"}
    for key,method in pairs(methods) do
      parser.attrs[key.."Handler"]=H.get(target,method)
    end
    local start_ns, end_ns=H.get(target,"start_ns"),H.get(target,"end_ns")
    local doctype=H.get(target,"doctype")
    parser.emit=function(key,v)
      if key=="start-ns" and start_ns~=N then H.call(start_ns,table.unpack(v.data))
      elseif key=="end-ns" and end_ns~=N then H.call(end_ns,v)
      elseif key=="doctype" then
        if doctype~=N then H.call(doctype,table.unpack(v.data))
        elseif H.get(obj,"doctype")~=N then
          H.method(P.import_module("warnings",0),"warn","The doctype() method of XMLParser is ignored.",
                   P.builtins.RuntimeWarning)
        end
      end
      if obj.notify then obj.notify(key,v) end
    end
    return N
  end)
  local function feed(obj,data,final)
    local ok,err=pcall(H.method,obj.parser,"Parse",data,final)
    if not ok then
      if P.is_exception(err) and P.matches(err,P.attr(P.import_module("pyexpat",0),"error")) then
        local message,dtd=P.show(err),obj.parser.state.dtd
        if err.attrs.code==11 and dtd and dtd.undefined then
          message=message:gsub("undefined entity","%0 &"..dtd.undefined..";",1)
        end
        R.need("python/xml_errors").raise(P,G,H,message,err.attrs.code,err.attrs.lineno,err.attrs.offset)
      end
      error(err,0)
    end
    return N
  end
  ns.feed=P.native_method(function(a) return feed(a[1],a[2],false) end)
  ns.close=P.native_method(function(a)
    local obj=a[1]
    feed(obj,"",true)
    local close=H.get(obj.attrs.target,"close")
    if close~=N then return H.call(close) end
    return N
  end)
end
