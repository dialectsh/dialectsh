-- SPDX-License-Identifier: MIT
-- Supply XML parsing operations to ElementTree.
return function(P,G,H)
  local N=P.none
  local ns={version="Expat 2.5.0 (Lua subset)"}
  G.XMLParser=H.class("XMLParser",ns)
  ns.__init__=P.native_method(function(a,k)
    if #a~=1 then P.fail("TypeError") end
    local opts=H.bind({},k,{"target","encoding"})
    local obj=a[1]
    local expat=P.import_module("pyexpat",0)
    local parser=H.method(expat,"ParserCreate",opts.encoding or N)
    obj.parser=parser
    obj.attrs.target=opts.target or N
    obj.attrs.entity=P.dict()
    if obj.attrs.target~=N then
      local doctype=H.get(obj.attrs.target,"doctype")
      if doctype~=N then
        parser.emit=function(key,v)
          if key=="doctype" then H.call(doctype,table.unpack(v.data)) end
        end
      end
      for key,method in pairs({StartElement="start",EndElement="end",CharacterData="data",Comment="comment",ProcessingInstruction="pi"}) do
        parser.attrs[key.."Handler"]=H.get(obj.attrs.target,method)
      end
    end
    return N
  end)
  ns.feed=P.native_method(function(a)
    H.method(a[1].parser,"Parse",a[2],false)
    return N
  end)
  ns.close=P.native_method(function(a)
    local obj=a[1]
    local ok,err=pcall(H.method,obj.parser,"Parse","",true)
    if not ok then
      if P.is_exception(err) and P.matches(err,P.attr(P.import_module("pyexpat",0),"error")) then
        P.raise(H.call(G.ParseError,P.show(err)))
      end
      error(err,0)
    end
    if obj.attrs.target==N then return obj.parser.root end
    local close=H.get(obj.attrs.target,"close")
    if close~=N then return H.call(close) end
    return N
  end)
end
