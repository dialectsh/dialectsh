-- SPDX-License-Identifier: MIT
-- Read a frame's saved source location and a window from linecache.
return function(P,G,named)
  local H=R.need("python/stdlib")(P)
  local fn=R.need("python/nativeargs")(P)
  local N=P.none
  local fields="filename lineno function code_context index"
  G.Traceback=H.call(named,"Traceback",fields)
  G.FrameInfo=H.call(named,"FrameInfo","frame "..fields)
  for _,cls in ipairs({G.FrameInfo,G.Traceback}) do
    cls.namespace.positions=H.call(P.builtins.property,P.native(function(a)
      return a[1].positions or N
    end))
  end
  local function info(obj,context,outer,files)
    local f=obj
    if P.kind(obj)=="traceback" then f=obj.frame end
    if P.kind(f)~="frame" then P.fail("TypeError","expected a frame or traceback object") end
    local file,line=f.code.filename,obj.line
    local source,index=N,N
    if context>0 then
      local lines=files[file]
      if not lines then
        lines=H.method(P.import_module("linecache",0),"getlines",file)
        files[file]=lines
      end
      if line>0 and line<=lines.n then
        local first=math.max(1,math.min(line-context//2,lines.n-context+1))
        source=P.list(table.move(lines.data,first,math.min(first+context-1,lines.n),1,{}))
        index=line-first
      end
    end
    local result
    if outer then result=H.call(G.FrameInfo,f,file,line,f.code.name,source,index)
    else result=H.call(G.Traceback,file,line,f.code.name,source,index) end
    local start=(obj.span or ""):match("^(%d+):")
    local finish=(obj.span or ""):match(":(%d+)$")
    result.positions=H.method(P.import_module("dis",0),"Positions",line,line,start and start-1 or N,finish and finish-1 or N)
    return result
  end
  local function size(context) return context==nil and 1 or P.index(context) end
  G.getframeinfo=fn({"frame","context"},1,function(obj,context)
    return info(obj,size(context),false,{})
  end)
  local function walk(obj,context,inner)
    local result,files={},{}
    local n=size(context)
    while obj and obj~=N do
      result[#result+1]=info(obj,n,true,files)
      if inner then obj=obj.next else obj=obj.parent or obj.caller end
    end
    return P.list(result)
  end
  G.getouterframes=fn({"frame","context"},1,walk)
  G.getinnerframes=fn({"tb","context"},1,function(tb,context) return walk(tb,context,true) end)
  G.stack=fn({"context"},0,function(context) return walk(P.current_frame(),context) end)
  G.trace=fn({"context"},0,function(context)
    local e=P.active()
    return walk(e and e.trace,context,true)
  end)
end
