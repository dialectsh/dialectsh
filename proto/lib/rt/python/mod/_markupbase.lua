-- SPDX-License-Identifier: MIT
-- Python imports _markupbase for the parser base used by html.parser.
local M = {}
function M.init(P, G)
  local nativeMethod=P.native_method
  G.ParserBase=P.class("ParserBase",{},{
    __init__=nativeMethod(function(a)
      if P.typeof(a[1])==G.ParserBase then
        P.fail("RuntimeError", "_markupbase.ParserBase must be subclassed")
      end
      return P.none
    end),
    reset=nativeMethod(function(a)
      a[1].line,a[1].col=1,0
      return P.none
    end),
    getpos=nativeMethod(function(a) return P.tuple({a[1].line,a[1].col}) end)
  },{"__init__","reset","getpos"})
end
return M
