-- SPDX-License-Identifier: MIT
-- Python imports _compat_pickle for legacy pickle module and object name mappings.
local M = {}
function M.init(P, G)
  G.IMPORT_MAPPING,G.REVERSE_IMPORT_MAPPING = P.dict(),P.dict()
  G.NAME_MAPPING,G.REVERSE_NAME_MAPPING = P.dict(),P.dict()
  for old,new in pairs({__builtin__="builtins",copy_reg="copyreg",Queue="queue",ConfigParser="configparser",
                       repr="reprlib",Cookie="http.cookies",cPickle="pickle",urlparse="urllib.parse"}) do
    P.set(G.IMPORT_MAPPING,old,new)
    P.set(G.REVERSE_IMPORT_MAPPING,new,old)
  end
  local function rename(oldmodule,old,module,new)
    local x,y = P.tuple({oldmodule,old}),P.tuple({module,new})
    P.set(G.NAME_MAPPING,x,y)
    P.set(G.REVERSE_NAME_MAPPING,y,x)
  end
  for old,new in pairs({xrange="range",unicode="str",long="int"}) do
    rename("__builtin__",old,"builtins",new)
  end
  local modern={
    BlockingIOError=true,BaseExceptionGroup=true,ExceptionGroup=true,ResourceWarning=true,EncodingWarning=true,
    RecursionError=true,PythonFinalizationError=true,StopAsyncIteration=true,
  }
  local B=P.builtins
  for name,cls in pairs(B) do
    if P.kind(cls)=="class" and P.issubclass(cls,B.BaseException) and not modern[name] and name:sub(1,1)~="_" then
      local base
      if cls~=B.OSError and P.issubclass(cls,B.OSError) then base="OSError"
      elseif cls~=B.ImportError and P.issubclass(cls,B.ImportError) then base="ImportError" end
      if base then
        P.set(G.REVERSE_NAME_MAPPING,P.tuple({"builtins",name}),P.tuple({"exceptions",base}))
      else
        rename("exceptions",name,"builtins",name)
      end
    end
  end
  rename("__builtin__","reduce","functools","reduce")
  rename("itertools","imap","builtins","map")
  rename("whichdb","whichdb","dbm","whichdb")
  rename("UserDict","UserDict","collections","UserDict")
  P.set(G.NAME_MAPPING,P.tuple({"exceptions","StandardError"}),P.tuple({"builtins","Exception"}))
  rename("UserDict","IterableUserDict","collections","UserDict")
  rename("UserList","UserList","collections","UserList")
  rename("UserString","UserString","collections","UserString")
end

function M.translate(P,module,name,reverse)
  local maps=P.import_module("_compat_pickle",0)
  local prefix=reverse and "REVERSE_" or ""
  local pair=P.lookup(P.attr(maps,prefix.."NAME_MAPPING"),P.tuple({module,name}))
  if pair then return P.get(pair,0),P.get(pair,1) end
  return P.lookup(P.attr(maps,prefix.."IMPORT_MAPPING"),module) or module,name
end
return M
