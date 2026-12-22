-- SPDX-License-Identifier: MIT
-- Python imports unittest.case for test APIs from unittest and the outcome state used during a run.
local M = {}
function M.init(P, G)
  G.DIFF_OMITTED="\nDiff is %s characters long. Set self.maxDiff to None to see it."
  local bindOptions = R.need("python/testargs")(P)
  local H = R.need("python/stdlib")(P)
  local U = P.import_module("unittest",0)
  for _,name in ipairs({"TestCase","FunctionTestCase","SkipTest","skip","skipIf","skipUnless","expectedFailure"}) do
    G[name] = P.attr(U,name)
  end
  for _,name in ipairs({"addModuleCleanup","doModuleCleanups","enterModuleContext","_module_cleanups"}) do
    G[name]=P.attr(U,name)
  end
  local ns = {}
  G._Outcome = H.class("_Outcome",ns)
  ns.__init__ = P.native_method(function(a,k)
    local opts = bindOptions(a,k,"self result",1)
    local state = a[1].attrs
    state.result = H.optional(opts.result,P.none)
    P.write_attribute(a[1],"success",true)
    state.expectingFailure,state.expectedFailure = false,P.none
    state.result_supports_subtests = H.call(P.builtins.hasattr,state.result,"addSubTest")
    return P.none
  end)
end
return M
