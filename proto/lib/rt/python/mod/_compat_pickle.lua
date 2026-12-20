-- SPDX-License-Identifier: MIT
-- Python imports _compat_pickle for legacy pickle module and object name mappings.
local M = {}
function M.init(P, G)
  G.IMPORT_MAPPING,G.REVERSE_IMPORT_MAPPING = P.dict(),P.dict()
  G.NAME_MAPPING,G.REVERSE_NAME_MAPPING = P.dict(),P.dict()
  for old,new in pairs({__builtin__="builtins",copy_reg="copyreg",Queue="queue",ConfigParser="configparser",
                       repr="reprlib",cPickle="pickle",urlparse="urllib.parse"}) do
    P.set(G.IMPORT_MAPPING,old,new)
    P.set(G.REVERSE_IMPORT_MAPPING,new,old)
  end
  for old,new in pairs({xrange="range",unicode="str",long="int"}) do
    local x,y = P.tuple({"__builtin__",old}),P.tuple({"builtins",new})
    P.set(G.NAME_MAPPING,x,y)
    P.set(G.REVERSE_NAME_MAPPING,y,x)
  end
end
return M
