-- SPDX-License-Identifier: MIT
return {init=function(P,G)
  local unittest=P.import_module("unittest",0)
  G.BaseTestSuite=P.attr(unittest,"BaseTestSuite")
  G.TestSuite=P.attr(unittest,"TestSuite")
end}
