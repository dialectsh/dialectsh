-- SPDX-License-Identifier: MIT
-- unittest installs FunctionTestCase and its methods here.
local M = {}
function M.install(P, G, H, bindOptions, methods)
  local nativeMethod,N=P.native_method,P.none
  local ns={__module__="unittest.case"}
  G.FunctionTestCase=P.class("FunctionTestCase",{G.TestCase},ns)
  ns.__init__=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self testFunc setUp tearDown description",2)
    H.call(methods.__init__,a[1])
    a[1].functions=o
    return N
  end)
  for key,field in pairs({setUp="setUp",tearDown="tearDown",runTest="testFunc"}) do
    ns[key]=nativeMethod(function(a)
      local fn=a[1].functions[field]
      if fn~=nil and fn~=N then H.call(fn) end
      return N
    end)
  end
  ns.id=nativeMethod(function(a) return P.attr(a[1].functions.testFunc,"__name__") end)
  ns.__str__=nativeMethod(function(a) return "unittest.case.FunctionTestCase ("..H.method(a[1],"id")..")" end)
  ns.shortDescription=nativeMethod(function(a)
    local o=a[1].functions
    if o.description~=nil and o.description~=N then return o.description end
    local doc=H.get(o.testFunc,"__doc__")
    if type(doc)=="string" then return H.method(doc:match("^[^\n]*"),"strip") end
    return N
  end)
end
return M
