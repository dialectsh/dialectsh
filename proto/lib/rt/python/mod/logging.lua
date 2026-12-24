-- SPDX-License-Identifier: MIT
-- Python imports logging for loggers, formatters and handler dispatch.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local defineDictClass = helpers.defineDictClass
local M = {package = true}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,B,nativeMethod = P.none,P.builtins,P.native_method
  local sys,time=P.import_module("sys",0),P.import_module("time",0)
  -- Slot one holds the receiver, including the root logger for module calls.
  local function bindMethodOptions(a,k,names)
    local opts,keys={},{}
    for key in names:gmatch("[%w_]+") do keys[#keys+1]=key end
    if #a>#keys+1 then
      P.fail("TypeError", "too many positional arguments: "..#a-1 .." for at most "..#keys)
    end
    for i=2,#a do opts[keys[i-1]]=a[i] end
    for _,pair in ipairs(k) do
      local key=pair[1]
      -- Duplicate and unknown keywords share this diagnostic.
      if opts[key]~=nil or not (" "..names.." "):find(" "..key.." ",1,true) then P.fail("TypeError","unexpected argument "..key) end
      opts[key]=pair[2]
    end
    return opts
  end
  local DEBUG,INFO,WARNING,ERROR,CRITICAL=10,20,30,40,50
  local levels={[0]="NOTSET",[DEBUG]="DEBUG",[INFO]="INFO",[WARNING]="WARNING",[ERROR]="ERROR",[CRITICAL]="CRITICAL"}
  local names={WARN=WARNING,FATAL=CRITICAL}
  for n,s in pairs(levels) do names[s]=n end
  G._nameToLevel,G._levelToName=P.dict(),P.dict()
  for s,n in pairs(names) do
    G[s]=n
    P.set(G._nameToLevel,s,n)
  end
  for n,s in pairs(levels) do P.set(G._levelToName,n,s) end
  G.getLevelNamesMapping=P.native(function(a,k)
    checkPositional(P,a,k,0)
    return H.method(G._nameToLevel,"copy")
  end)
  local function level(v)
    if math.type(v)=="integer" then return v end
    if type(v)~="string" then P.fail("TypeError","Level not an integer or a valid string: "..P.repr(v)) end
    return P.lookup(G._nameToLevel,v) or P.fail("ValueError","Unknown level: "..P.repr(v))
  end
  local function label(v) return P.lookup(G._levelToName,v) or P.lookup(G._nameToLevel,v) or "Level "..P.show(v) end
  G.getLevelName=P.native(function(a) return label(a[1]) end)
  G.addLevelName=P.native(function(a,k)
    checkPositional(P,a,k,2)
    P.set(G._levelToName,a[1],a[2])
    P.set(G._nameToLevel,a[2],a[1])
    return N
  end)
  local record,fmt,handler,stream,file,logger={},{},{},{},{},{}
  record.__dict__=H.call(B.property,P.native(function(a)
    local d=P.attribute_dict(a[1])
    for key,v in pairs(a[1].attrs) do P.set(d,key,v) end
    return d
  end))
  G.LogRecord=H.class("LogRecord",record)
  G.Formatter=H.class("Formatter",fmt)
  G.Handler=H.class("Handler",handler)
  G.StreamHandler=defineDictClass(P, "StreamHandler",{G.Handler},stream)
  G.FileHandler=defineDictClass(P, "FileHandler",{G.StreamHandler},file)
  G.NullHandler=defineDictClass(P, "NullHandler",{G.Handler},{emit=nativeMethod(function() return N end)})
  G.Logger=H.class("Logger",logger)
  R.need("python/logging_adapter")(P,G,H)
  local filter={}
  G.Filter=H.class("Filter",filter)
  filter.__init__=nativeMethod(function(a,k)
    local name=H.optional(bindMethodOptions(a,k,"name").name,"")
    a[1].attrs.nlen=P.length(name)
    a[1].attrs.name=name
    return N
  end)
  filter.filter=nativeMethod(function(a)
    local prefix=P.attr(a[1],"name")
    local name=P.attr(a[2],"name")
    return prefix=="" or name==prefix or name:sub(1,#prefix+1)==prefix.."."
  end)
  for _,ns in ipairs({logger,handler}) do
    ns.addFilter=nativeMethod(function(a)
      local filters=P.attr(a[1],"filters")
      for f in P.iter(filters) do
        if P.truth(P.eq(f,a[2])) then return N end
      end
      H.method(filters,"append",a[2])
      return N
    end)
    ns.removeFilter=nativeMethod(function(a)
      local filters=P.attr(a[1],"filters")
      for f in P.iter(filters) do
        if P.truth(P.eq(f,a[2])) then return H.method(filters,"remove",f) end
      end
      return N
    end)
    ns.filter=nativeMethod(function(a)
      local r=a[2]
      for f in P.iter(P.attr(a[1],"filters")) do
        local fn=H.get(f,"filter")
        local result=H.call(fn==N and f or fn,r)
        if not P.truth(result) then return false end
        if P.isinstance(result,G.LogRecord) then r=result end
      end
      return r
    end)
  end
  local function filtered(obj,r)
    local result=H.method(obj,"filter",r)
    if not P.truth(result) then return nil end
    return P.isinstance(result,G.LogRecord) and result or r
  end
  G.logMultiprocessing,G.logProcesses=true,true
  local epoch=H.method(time,"time")
  record.__init__=nativeMethod(function(a,k)
    local r=a[1].attrs
    local o=bindMethodOptions(a,k,"name level pathname lineno msg args exc_info func sinfo")
    for key in ("name level pathname lineno msg args exc_info"):gmatch("%S+") do
      if o[key]==nil then P.fail("TypeError","missing argument "..key) end
    end
    r.name,r.levelno,r.levelname=o.name,o.level,label(o.level)
    r.pathname,r.lineno,r.funcName=o.pathname,o.lineno,o.func or N
    if type(o.pathname)=="string" then
      r.filename=o.pathname:match("[^/]*$")
      r.module=r.filename:gsub("%.[^.]*$","")
    else
      r.filename,r.module=o.pathname,"Unknown module"
    end
    r.msg,r.args,r.exc_info,r.exc_text,r.stack_info=o.msg,o.args,o.exc_info,N,o.sinfo or N
    if P.truth(r.args) and P.length(r.args)==1 and P.kind(r.args)=="tuple" then
      local v=P.get(r.args,0)
      if P.kind(v)=="dict" and P.truth(v) then r.args=v end
    end
    r.created=H.method(time,"time")
    r.msecs=math.floor(r.created%1*1000)+0.0
    r.relativeCreated=(r.created-epoch)*1000
    r.processName,r.threadName,r.taskName=N,"MainThread",N
    if P.truth(G.logMultiprocessing) then
      r.processName="MainProcess"
      local mp=P.lookup(P.modules,"multiprocessing")
      if mp and mp~=N then
        local ok,proc=pcall(H.method,mp,"current_process")
        if ok then r.processName=H.call(B.getattr,proc,"name","MainProcess") end
      end
    end
    r.process=P.truth(G.logProcesses) and H.method(P.import_module("os",0),"getpid") or N
    return N
  end)
  local factory=G.LogRecord
  G.getLogRecordFactory=P.native(function(a,k)
    checkPositional(P,a,k,0)
    return factory
  end)
  G.setLogRecordFactory=P.native(function(a,k)
    factory=R.need("python/testargs")(P)(a,k,"factory",1).factory
    return N
  end)
  logger.makeRecord=nativeMethod(function(a,k)
    local o=R.need("python/testargs")(P)(a,k,"self name level fn lno msg args exc_info func extra sinfo",8)
    local r=H.call(factory,o.name,o.level,o.fn,o.lno,o.msg,o.args,o.exc_info,H.optional(o.func,N),H.optional(o.sinfo,N))
    if o.extra and o.extra~=N then
      P.merge_mapping(o.extra,function(key,v)
        if r.attrs[key]~=nil or key=="message" or key=="asctime" then
          P.fail("KeyError","Attempt to overwrite '"..P.show(key).."' in LogRecord")
        end
        r.attrs[key]=v
      end)
    end
    return r
  end)
  G.makeLogRecord=P.native(function(a,k)
    local o=R.need("python/testargs")(P)(a,k,"dict",1)
    local r=H.call(factory,N,N,"",0,"",P.tuple({}),N)
    P.merge_mapping(o.dict,function(key,v) r.attrs[key]=v end)
    return r
  end)
  record.getMessage=nativeMethod(function(a)
    local r=a[1].attrs
    local s=P.show(r.msg)
    if P.truth(r.args) then return P.bin("Mod",s,r.args) end
    return s
  end)
  fmt.__init__=nativeMethod(function(a,k)
    local f,o=a[1],bindMethodOptions(a,k,"fmt datefmt style validate defaults")
    f.style=H.optional(o.style,"%")
    if f.style~="%" and f.style~="{" and f.style~="$" then P.fail("ValueError","Style must be one of: %,{,$") end
    f.pattern=H.optional(o.fmt,N)
    if f.pattern==N or f.pattern=="" then
      f.pattern=({["%"]="%(message)s",["{"]="{message}",["$"]="${message}"})[f.style]
    end
    if type(f.pattern)~="string" or o.datefmt~=nil and o.datefmt~=N and type(o.datefmt)~="string" then
      P.fail("TypeError", "the format and the date format must be strings")
    end
    if f.style=="$" then f.template=H.call(P.attr(P.import_module("string",0),"Template"),f.pattern) end
    if H.enabled(o.validate) then
      if f.style=="%" then
        if not f.pattern:find("%%%([%w_]+%)[#0 +%.%d%-]*%a") then
          P.fail("ValueError","Invalid format '"..f.pattern.."' for '%' style")
        end
      elseif f.template and not H.method(f.template,"is_valid") then
        P.fail("ValueError","invalid format: bare '$' not allowed")
      elseif f.template and P.length(H.method(f.template,"get_identifiers"))==0
          or f.style=="{" and not f.pattern:find("{[%w_]+[^}]*}") then
        P.fail("ValueError","invalid format: no fields")
      end
    end
    f.attrs.datefmt,f.attrs._fmt=o.datefmt or N,f.pattern
    f.defaults=o.defaults
    return N
  end)
  fmt.formatTime=nativeMethod(function(a)
    local r=a[2].attrs
    local t=H.method(time,"localtime",r.created)
    if a[3] and a[3]~=N then return H.method(time,"strftime",a[3],t) end
    return H.method(time,"strftime","%Y-%m-%d %H:%M:%S",t)..string.format(",%03d",r.msecs)
  end)
  fmt.formatException=nativeMethod(function(a)
    local info=a[2]
    if P.get(info,1)==N then return "NoneType: None" end
    local lines=H.method(P.import_module("traceback",0),"format_exception",P.get(info,0),P.get(info,1),P.get(info,2))
    return (table.concat(H.array(lines)):gsub("\n$",""))
  end)
  fmt.format=nativeMethod(function(a)
    local f,r=a[1],a[2].attrs
    r.message=H.method(a[2],"getMessage")
    if f.pattern:find("asctime",1,true) then r.asctime=H.method(f,"formatTime",a[2],f.attrs.datefmt) end
    local d=P.dict()
    if f.defaults and f.defaults~=N then P.update(d,f.defaults) end
    P.update(d,P.attr(a[2],"__dict__"))
    local found,text=pcall(function()
      if f.style=="%" then return P.bin("Mod",f.pattern,d) end
      if f.template then return H.method(f.template,"substitute",d) end
      return P.str_format(f.pattern,{},{},d)
    end)
    if not found then
      if not P.is_exception(text) or not P.matches(text,P.builtins.KeyError) then error(text,0) end
      P.fail("ValueError","Formatting field not found in record: "..P.show(text))
    end
    if P.truth(r.exc_info) and r.exc_text==N then r.exc_text=H.method(f,"formatException",r.exc_info) end
    if r.exc_text and P.truth(r.exc_text) then text=text..(text:sub(-1)=="\n" and "" or "\n")..r.exc_text end
    return text
  end)
  local default=H.call(G.Formatter)
  G._defaultFormatter=default
  local buffering={}
  G.BufferingFormatter=H.class("BufferingFormatter",buffering)
  buffering.__init__=nativeMethod(function(a,k)
    local o=bindMethodOptions(a,k,"linefmt")
    P.setattr(a[1],"linefmt",o.linefmt and o.linefmt~=N and o.linefmt or default)
    return N
  end)
  buffering.formatHeader=nativeMethod(function(a,k)
    checkPositional(P,a,k,2)
    return ""
  end)
  buffering.formatFooter=buffering.formatHeader
  buffering.format=nativeMethod(function(a,k)
    local records=bindMethodOptions(a,k,"records").records
    if records==nil then
      P.fail("TypeError", "BufferingFormatter.format() missing 1 required positional argument: 'records'")
    end
    if P.length(records)==0 then return "" end
    local out={H.method(a[1],"formatHeader",records)}
    for r in P.iter(records) do
      out[#out+1]=H.method(P.attr(a[1],"linefmt"),"format",r)
    end
    out[#out+1]=H.method(a[1],"formatFooter",records)
    return H.method("","join",P.list(out))
  end)
  R.need("python/logging_shutdown")(P,G,H,handler)
  G._handlerList,G._handlers=P.list({}),P.dict()
  local weakref=G.weakref
  local function unregister(h)
    local name=h.attrs._name
    if name and P.lookup(G._handlers,name)==h then H.method(G._handlers,"pop",name) end
  end
  handler.get_name=nativeMethod(function(a) return a[1].attrs._name end)
  handler.set_name=nativeMethod(function(a,k)
    checkPositional(P,a,k,2)
    local h,name=a[1],a[2]
    local named=P.truth(name)
    if named then H.call(B.hash,name) end
    unregister(h)
    h.attrs._name=name
    if named then P.set(G._handlers,name,h) end
    return N
  end)
  handler.name=H.call(B.property,handler.get_name,handler.set_name)
  G.getHandlerByName=P.native(function(a,k)
    checkPositional(P,a,k,1)
    return P.lookup(G._handlers,a[1]) or N
  end)
  G.getHandlerNames=P.native(function(a,k)
    checkPositional(P,a,k,0)
    return H.call(B.frozenset,G._handlers)
  end)
  local function setup(h,n)
    H.method(h,"createLock")
    h.attrs.filters=P.list({})
    h.attrs.level,h.attrs.formatter,h.attrs._name=n,N,N
    H.method(G._handlerList,"append",H.method(weakref,"ref",h))
    return N
  end
  handler.__init__=nativeMethod(function(a,k) return setup(a[1],level(H.optional(bindMethodOptions(a,k,"level").level,0))) end)
  handler.setLevel=nativeMethod(function(a)
    a[1].attrs.level=level(a[2])
    return N
  end)
  handler.setFormatter=nativeMethod(function(a)
    a[1].attrs.formatter=a[2]
    return N
  end)
  handler.format=nativeMethod(function(a)
    local f=a[1].attrs.formatter
    return H.method(f==N and default or f,"format",a[2])
  end)
  handler.handle=nativeMethod(function(a)
    local r=filtered(a[1],a[2])
    if not r then return false end
    H.method(a[1],"emit",r)
    return true
  end)
  handler.flush=nativeMethod(function() return N end)
  handler.close=nativeMethod(function(a)
    unregister(a[1])
    a[1].attrs._closed=true
    return N
  end)
  stream.__init__=nativeMethod(function(a,k)
    local s=H.optional(bindMethodOptions(a,k,"stream").stream,N)
    a[1].attrs.stream=s==N and P.attr(sys,"stderr") or s
    P.setattr(a[1],"terminator","\n")
    return setup(a[1],0)
  end)
  stream.flush=nativeMethod(function(a)
    local s=a[1].attrs.stream
    if s~=N and H.get(s,"flush")~=N then H.method(s,"flush") end
    return N
  end)
  G.raiseExceptions=true
  handler.handleError=nativeMethod(function(a)
    if P.truth(G.raiseExceptions) then
      H.method(P.attr(sys,"stderr"),"write","--- Logging error ---\nMessage: "..P.repr(P.attr(a[2],"msg")).."\n")
    end
    return N
  end)
  function P.logging_emit(emit)
    return nativeMethod(function(a,k)
      checkPositional(P, a, k, 2)
      local ok,err=P.pcall(emit,a[1],a[2])
      if not ok then
        if not P.is_exception(err) or not P.matches(err,B.Exception) or P.matches(err,B.RecursionError) then error(err,0) end
        H.method(a[1],"handleError",a[2])
      end
      return N
    end)
  end
  stream.emit=P.logging_emit(function(h,r)
    H.method(h.attrs.stream,"write",H.method(h,"format",r)..P.attr(h,"terminator"))
    return H.method(h,"flush")
  end)
  local function open(h)
    local d=h.attrs
    return H.call(B.open,d.baseFilename,d.mode,-1,d.encoding,d.errors)
  end
  file.__init__=nativeMethod(function(a,k)
    local h,o=a[1],bindMethodOptions(a,k,"filename mode encoding delay errors")
    local d=h.attrs
    d.baseFilename=H.method(P.import_module("posixpath",0),"abspath",o.filename)
    d.mode,d.encoding,d.errors=H.optional(o.mode,"a"),H.optional(o.encoding,N),H.optional(o.errors,N)
    if d.mode~="w" and d.mode~="a" and d.mode~="x" then P.fail("ValueError","invalid mode: "..P.repr(d.mode)) end
    if d.encoding~=N and (type(d.encoding)~="string" or not d.encoding:lower():match("^utf[-_]?8$")) then
      P.fail("LookupError", "unknown encoding: "..P.show(d.encoding))
    end
    if d.errors~=N and type(d.errors)~="string" then
      P.fail("TypeError", P.must_be("errors","str or None",d.errors))
    end
    if d.errors~=N and d.errors:find("%z") then P.fail("ValueError","embedded null character") end
    d.delay=P.truth(H.optional(o.delay,false))
    P.setattr(h,"terminator","\n")
    d.stream=d.delay and N or open(h)
    return setup(h,0)
  end)
  file._open=nativeMethod(function(a) return open(a[1]) end)
  file.emit=nativeMethod(function(a)
    local h=a[1]
    if h.attrs.stream==N then
      if h.closed and h.attrs.mode=="w" then return N end
      h.attrs.stream=open(h)
    end
    return H.call(P.attr(G.StreamHandler,"emit"),h,a[2])
  end)
  file.close=nativeMethod(function(a,k)
    checkPositional(P, a, k, 1)
    local h=a[1]
    if h.attrs.stream~=N then H.method(h.attrs.stream,"close") end
    unregister(h)
    h.attrs.stream,h.closed=N,true
    return N
  end)
  function P.logging_reset()
    H.call(G.shutdown)
    H.method(G._handlerList,"clear")
  end
  local loggers=P.dict()
  logger.__init__=nativeMethod(function(a,k)
    local d=a[1].attrs
    d.name,d.level=a[2],level(H.optional(a[3],H.optional(H.options(k).level,0)))
    d.handlers,d.parent=P.list({}),N
    d.filters=P.list({})
    P.setattr(a[1],"propagate",true)
    P.setattr(a[1],"disabled",false)
    return N
  end)
  P.logging_loggers=loggers
  local root=H.call(G.Logger,"root",WARNING)
  G.root=root
  local manager={}
  G.Manager=H.class("Manager",manager)
  manager.__init__=nativeMethod(function(a,k)
    checkPositional(P,a,k,2)
    P.setattr(a[1],"root",a[2])
    P.setattr(a[1],"disable",0)
    P.setattr(a[1],"loggerDict",P.dict())
    return N
  end)
  local registry=H.call(G.Manager,root)
  P.setattr(registry,"loggerDict",loggers)
  logger.manager=registry
  logger.root=root
  local function get(name)
    if name==nil or name==N or name=="" or name=="root" then return root end
    if type(name)~="string" then P.fail("TypeError","A logger name must be a string") end
    if not P.lookup(loggers,name) then
      P.set(loggers,name,H.call(G.Logger,name))
      for key in P.iter(loggers) do
        local prefix=key:match("^(.*)%.")
        while prefix and not P.lookup(loggers,prefix) do prefix=prefix:match("^(.*)%.") end
        P.get(loggers,key).attrs.parent=prefix and P.get(loggers,prefix) or root
      end
    end
    return P.get(loggers,name)
  end
  G.getLogger=P.native(function(a,k) return get(H.optional(a[1],H.options(k).name)) end)
  G.disable=P.native(function(a,k)
    P.setattr(registry,"disable",level(H.optional(a[1],H.optional(H.options(k).level,CRITICAL))))
    return N
  end)
  logger.getChild=nativeMethod(function(a) return get((a[1]==root and "" or a[1].attrs.name..".")..a[2]) end)
  logger.setLevel=handler.setLevel
  for key,op in pairs({addHandler="append",removeHandler="remove"}) do
    logger[key]=nativeMethod(function(a)
      local list=a[1].attrs.handlers
      local found=false
      for handler in P.iter(list) do
        if handler==a[2] then found=true end
      end
      if found==(op=="remove") then H.method(list,op,a[2]) end
      return N
    end)
  end
  local function effective(currentLogger)
    while currentLogger~=N do
      if currentLogger.attrs.level~=0 then return currentLogger.attrs.level end
      currentLogger=currentLogger.attrs.parent
    end
    return 0
  end
  local function enabled(currentLogger,levelNumber)
    return not P.truth(P.attr(currentLogger,"disabled")) and levelNumber>P.attr(registry,"disable") and levelNumber>=effective(currentLogger)
  end
  logger.getEffectiveLevel=nativeMethod(function(a) return effective(a[1]) end)
  logger.isEnabledFor=nativeMethod(function(a) return enabled(a[1],a[2]) end)
  local function visitHandlers(currentLogger,record)
    local sawHandler=false
    while currentLogger~=N do
      for handler in P.iter(currentLogger.attrs.handlers) do
        -- hasHandlers probes without a record and stops at the first handler.
        if not record then return true end
        -- Even a handler above the record level suppresses fallback output.
        sawHandler=true
        if P.truth(P.compare("GtE",P.attr(record,"levelno"),P.attr(handler,"level"))) then H.method(handler,"handle",record) end
      end
      if not P.truth(P.attr(currentLogger,"propagate")) then break end
      currentLogger=currentLogger.attrs.parent
    end
    if record and not sawHandler and P.truth(P.compare("GtE",P.attr(record,"levelno"),WARNING)) then H.method(H.call(G.StreamHandler),"handle",record) end
    return sawHandler
  end
  logger.hasHandlers=nativeMethod(function(a) return visitHandlers(a[1]) end)
  logger.handle=nativeMethod(function(a)
    if not P.truth(P.attr(a[1],"disabled")) then
      local record=filtered(a[1],a[2])
      if record then visitHandlers(a[1],record) end
    end
    return N
  end)
  G.BASIC_FORMAT="%(levelname)s:%(name)s:%(message)s"
  local valid={}
  for key in ("filename filemode format datefmt style level stream handlers force encoding errors"):gmatch("%w+") do valid[key]=true end
  local function basic(o)
    local d=root.attrs
    if not P.truth(H.optional(o.force,false)) and P.truth(d.handlers) then return N end
    for key in pairs(o) do
      if not valid[key] then P.fail("ValueError","Unrecognised argument(s): "..key) end
    end
    if o.stream~=nil and o.filename~=nil then
      P.fail("ValueError","'stream' and 'filename' should not be specified together")
    end
    if o.handlers~=nil and (o.stream~=nil or o.filename~=nil) then
      P.fail("ValueError","'stream' or 'filename' should not be specified together with 'handlers'")
    end
    local levelNumber=d.level
    if o.level~=nil and o.level~=N then levelNumber=level(o.level) end
    local style=H.optional(o.style,"%")
    local pattern=style=="{" and "{levelname}:{name}:{message}" or G.BASIC_FORMAT
    local formatter=H.call(G.Formatter,H.optional(o.format,pattern),H.optional(o.datefmt,N),style)
    local list
    if o.handlers~=nil and o.handlers~=N then
      list=H.array(o.handlers)
      for _,handler in ipairs(list) do
        if not P.isinstance(handler,G.Handler) then
          P.fail("TypeError", P.must_be("a handler","a logging.Handler",handler))
        end
      end
    elseif o.filename~=nil and o.filename~=N then
      list={H.call(G.FileHandler,o.filename,
        H.optional(o.filemode,"a"),H.optional(o.encoding,N),false,
        H.optional(o.errors,"backslashreplace"))}
    else list={H.call(G.StreamHandler,H.optional(o.stream,N))} end
    for handler in P.iter(d.handlers) do H.method(handler,"close") end
    d.handlers,d.level=P.list({}),levelNumber
    for _,handler in ipairs(list) do
      if handler.attrs.formatter==N then H.method(handler,"setFormatter",formatter) end
      H.method(root,"addHandler",handler)
    end
    return N
  end
  G.basicConfig=P.native(function(a,k)
    if #a>0 then P.bad_call(a, nil, 0, 0) end
    return basic(H.options(k))
  end)
  local function log(currentLogger,levelNumber,msg,args,o)
    if not enabled(currentLogger,levelNumber) then return N end
    local frame=P.current_frame()
    for i=2,o.stacklevel or 1 do frame=frame.parent or frame end
    local exc=H.optional(o.exc_info,N)
    if P.is_exception(exc) then exc=P.tuple({P.typeof(exc),exc,exc.trace or N}) end
    if P.truth(exc) and P.kind(exc)~="tuple" then exc=H.method(sys,"exc_info") end
    local record=H.method(currentLogger,"makeRecord",currentLogger.attrs.name,levelNumber,frame.code.filename,
      frame.line,msg,P.tuple(args),exc,frame.code.name,H.optional(o.extra,N))
    return H.method(currentLogger,"handle",record)
  end
  local function emit(key,defaultLevel,isModuleCall)
    return function(a,k)
      local currentLogger=isModuleCall and root or a[1]
      local messageIndex=isModuleCall and 1 or 2
      local levelNumber=defaultLevel
      if key=="log" then levelNumber,messageIndex=a[messageIndex],messageIndex+1 end
      local o=bindMethodOptions({currentLogger},k,"msg exc_info stacklevel stack_info extra")
      if o.msg~=nil and a[messageIndex]~=nil then
        P.fail("TypeError", "got multiple values for argument 'msg'")
      end
      if o.stacklevel~=nil then o.stacklevel=P.index(o.stacklevel) end
      if o.stack_info~=nil then o.stack_info=P.truth(o.stack_info) end
      local msg=H.optional(a[messageIndex],o.msg)
      if math.type(levelNumber)~="integer" or msg==nil then
        P.fail("TypeError",
          msg==nil and "Logger."..key.."() missing 1 required positional argument: 'msg'" or "level must be an integer")
      end
      if key=="exception" and o.exc_info==nil then o.exc_info=true end
      if isModuleCall and not P.truth(root.attrs.handlers) then basic({}) end
      return log(currentLogger,levelNumber,msg,{table.unpack(a,messageIndex+1)},o)
    end
  end
  for key,defaultLevel in pairs({
    debug=DEBUG, info=INFO, warning=WARNING, warn=WARNING,
    error=ERROR, exception=ERROR, critical=CRITICAL, fatal=CRITICAL, log=0,
  }) do
    logger[key]=nativeMethod(emit(key,defaultLevel,false))
    G[key]=P.native(emit(key,defaultLevel,true))
  end
  G.captureWarnings=P.native(function(a)
    local callback=N
    if P.truth(a[1]) then
      callback=P.native(function(args)
        local currentLogger=get("py.warnings")
        if not P.truth(currentLogger.attrs.handlers) then H.method(currentLogger,"addHandler",H.call(G.NullHandler)) end
        return log(currentLogger,WARNING,args[1],{},{})
      end)
    end
    P.logging_capture=callback
    return N
  end)
end
return M
