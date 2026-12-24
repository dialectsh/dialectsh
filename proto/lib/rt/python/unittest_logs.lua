-- SPDX-License-Identifier: MIT
-- Implement log assertions for unittest.TestCase.
return function(P,T)
  local H=R.need("python/stdlib")(P)
  local bind_named=R.need("python/testargs")(P)
  local N,m=P.none,P.native_method
  local context={}
  local manager=H.class("_AssertLogsContext",context)
  local watcher=H.class("_LoggingWatcher",{})
  for _,key in ipairs({"assertLogs","assertNoLogs"}) do
    T[key]=m(function(a,k)
      local o=bind_named(a,k,"self logger level",1)
      local c=P.instance(manager)
      c.case,c.logger,c.level,c.silent=o.self,o.logger,o.level,key=="assertNoLogs"
      return c
    end)
  end
  context.__enter__=m(function(a)
    local c=a[1]
    local log=P.import_module("logging",0)
    local logger=c.logger
    if logger==nil or logger==N or type(logger)=="string" then logger=H.method(log,"getLogger",logger or N) end
    if not P.isinstance(logger,P.attr(log,"Logger")) then
      P.fail("TypeError", P.must_be("logger","a logger or its name",logger))
    end
    local level=c.level
    if level==nil or level==N then level=20 end
    local w=P.instance(watcher)
    w.attrs.records,w.attrs.output=P.list({}),P.list({})
    local handler=R.need("python/mod/native-helpers").defineDictClass(P,"_Capture",{P.attr(log,"Handler")},{
      emit=m(function(args)
        local record=args[2]
        H.method(w.attrs.records,"append",record)
        H.method(w.attrs.output,"append",H.method(args[1],"format",record))
        return N
      end)
    })
    local h=H.call(handler,level)
    H.method(h,"setFormatter",H.method(log,"Formatter",P.attr(log,"BASIC_FORMAT")))
    c.watcher,c.target=w,logger
    c.handlers,c.oldlevel,c.propagate=logger.attrs.handlers,logger.attrs.level,P.attr(logger,"propagate")
    H.method(logger,"setLevel",level)
    logger.attrs.handlers=P.list({h})
    P.setattr(logger,"propagate",false)
    if c.silent then return N end
    return w
  end)
  context.__exit__=m(function(a)
    local c=a[1]
    local logger=c.target
    logger.attrs.handlers,logger.attrs.level=c.handlers,c.oldlevel
    P.setattr(logger,"propagate",c.propagate)
    if a[2]~=N then return false end
    local output=c.watcher.attrs.output
    if c.silent and P.truth(output) then H.method(c.case,"fail","Unexpected logs found: "..P.repr(output)) end
    if not c.silent and not P.truth(output) then H.method(c.case,"fail","no logs captured") end
    return false
  end)
end
