-- SPDX-License-Identifier: MIT
-- Text runner classes and the stream adapter used by unittest.
local M={}
function M.init(P,G)
  local H=R.need("python/stdlib")(P)
  local bind=R.need("python/testargs")(P)
  local unittest=P.import_module("unittest",0)
  G.registerResult=P.attr(unittest,"registerResult")
  G.TextTestRunner=P.attr(unittest,"TextTestRunner")
  G.TextTestResult=P.attr(unittest,"TextTestResult")
  local ns={__module__="unittest.runner"}
  ns.__dict__=H.call(P.builtins.property,P.native(function(a) return P.attribute_dict(a[1]) end))
  G._WritelnDecorator=H.class("_WritelnDecorator",ns)
  ns.__init__=P.native_method(function(a,k)
    local v=bind(a,k,"self stream",2)
    P.write_attribute(v.self,"stream",v.stream)
    return P.none
  end)
  ns.__getattr__=P.native_method(function(a)
    if a[2]=="stream" or a[2]=="__getstate__" then P.fail("AttributeError",a[2]) end
    return P.attr(P.attr(a[1],"stream"),a[2])
  end)
  ns.writeln=P.native_method(function(a,k)
    local v=bind(a,k,"self arg",1)
    local stream=P.attr(v.self,"stream")
    if v.arg~=nil and P.truth(v.arg) then H.method(stream,"write",v.arg) end
    H.method(stream,"write","\n")
    return P.none
  end)
end
return M
