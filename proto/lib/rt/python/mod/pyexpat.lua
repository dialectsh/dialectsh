-- SPDX-License-Identifier: MIT
-- Python imports pyexpat for event-based XML parsing.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local N=P.none
  G.version_info=P.tuple({2,5,0})
  G.ExpatError=P.class("ExpatError",{P.builtins.Exception},{})
  G.error=G.ExpatError
  local ns={}
  G.XMLParserType=H.class("xmlparser",ns)
  G.ParserCreate=P.native(function(a,k)
    local o=H.bind(a,k,{"encoding","namespace_separator","intern"})
    local sep=o.namespace_separator
    if sep and sep~=N and (type(sep)~="string" or #sep>1) then P.fail("TypeError") end
    local obj=P.instance(G.XMLParserType)
    obj.parts={}
    obj.attrs.buffer_text=false
    obj.attrs.ordered_attributes=false
    return obj
  end)
  local function event(obj,key,v)
    local function send(name,...)
      local f=H.get(obj,name.."Handler")
      if f~=N then H.call(f,...) end
    end
    if key=="start" then
      local attrs=P.attr(v,"attrib")
      if P.truth(obj.attrs.ordered_attributes) then
        local items={}
        for name in P.iter(attrs) do
          items[#items+1]=name
          items[#items+1]=P.get(attrs,name)
        end
        attrs=P.list(items)
      end
      send("StartElement",P.attr(v,"tag"),attrs)
    elseif key=="end" then send("EndElement",P.attr(v,"tag"))
    elseif key=="data" then send("CharacterData",v)
    elseif key=="comment" then send("Comment",v)
    elseif key=="pi" then
      local name,data=v:match("^(%S+)%s*(.*)$")
      if name~="xml" then send("ProcessingInstruction",name,data) end
    end
  end
  ns.Parse=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","data","isfinal"})
    local obj=o.self
    if obj.finished then raiseConstructed(P,H,G.error,"parsing finished") end
    local raw=type(o.data)=="string" and o.data or P.buffer(o.data)
    local final=P.truth(o.isfinal or false)
    obj.parts[#obj.parts+1]=raw
    if final then
      obj.finished=true
      local et=P.import_module("xml.etree.ElementTree",0)
      local callback=P.native(function(args)
        event(obj,args[1],args[2])
        if obj.emit then obj.emit(args[1],args[2]) end
        return N
      end)
      local ok,result=pcall(H.method,et,"_parse_events",P.bytes(table.concat(obj.parts)),callback)
      if not ok then
        if P.is_exception(result) and P.matches(result,P.attr(et,"ParseError")) then
          raiseConstructed(P,H,G.error,P.show(result))
        end
        error(result,0)
      end
      obj.root=result
    end
    return 1
  end)
  ns.ParseFile=P.native_method(function(a)
    return H.method(a[1],"Parse",H.method(a[2],"read"),true)
  end)
end
return M
