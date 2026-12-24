-- SPDX-License-Identifier: MIT
-- Python sqlite3 callbacks over the host database methods (spec/16 §6.7).
-- SQLite reports function and aggregate failures through the statement. Collation
-- and backup exceptions propagate directly. Host cancellation must always escape.
return function(P,G,conn,bindMethod,db,check,warn,quiet)
  local H,B,N=R.need("python/stdlib")(P),P.builtins,P.none
  local call=H.call
  -- Refuse reentry with a Python exception before the host rejects the operation.
  -- A connection cannot nest its callbacks, so the guard can be reused.
  local release={__close=function(guard) guard.connection.inCallback=nil end}
  local function lock(connection)
    connection.inCallback=true
    if not connection.guard then connection.guard=setmetatable({connection=connection},release) end
    return connection.guard
  end
  local tracebacks=false
  G.enable_callback_tracebacks=P.native(function(a,k)
    if #a~=1 or #k>0 then P.fail("TypeError","enable_callback_tracebacks() takes exactly one argument") end
    tracebacks=P.truth(a[1])
    return N
  end)
  local function callable(f) return P.truth(call(B.callable,f)) end
  local function str(v,what)
    v=P.payload(v)
    if type(v)~="string" then P.fail("TypeError",what.." must be str, not "..P.typeof(v).name) end
    if not utf8.len(v) then H.method(v,"encode") end
    if v:find("\0") then P.fail("ValueError","embedded null character") end
    return v
  end
  local function keywords(method,names)
    local list,set={},{}
    for name in names:gmatch("%S+") do
      list[#list+1]="'"..name.."'"
      set[name]=true
    end
    local joined=#list==1 and list[1] or table.concat(list,", ",1,#list-1).." and "..list[#list]
    local noun=#list==1 and "argument " or "arguments "
    local param=#list==1 and "Parameter " or "Parameters "
    local text="Passing keyword "..noun..joined.." to _sqlite3.Connection."..method.."() is deprecated. "..
      param..joined.." will become positional-only in Python 3.15."
    return function(_,k)
      for _,pair in ipairs(k) do
        if set[pair[1]] then return warn(text) end
      end
    end
  end
  local function report(e,owner)
    local hook=P.sys and P.lookup(P.sys,"unraisablehook")
    if not hook or hook==N then return P.unraisable(e,owner) end
    local namespace=P.attr(P.import_module("types",0),"SimpleNamespace")
    local args=P.call(namespace,{},{
      {"exc_type",P.typeof(e)},{"exc_value",e},{"exc_traceback",P.attr(e,"__traceback__")},
      {"err_msg",N},{"object",owner}
    })
    local ok,err=pcall(call,hook,args)
    if not ok then
      if not P.is_exception(err) then error(err,0) end
      P.unraisable(err,hook)
    end
  end
  local function swallow(e,owner)
    local exc=P.is_exception(e)
    if not exc and type(e)~="string" then error(e,0) end
    if exc and tracebacks then report(e,owner) end
    return exc
  end
  local function failed(e,owner,msg)
    local exc=swallow(e,owner)
    if exc and P.isinstance(e,B.MemoryError) then error(e,0) end
    if exc and P.isinstance(e,B.OverflowError) then msg="string or blob too big" end
    error(msg,0)
  end
  -- SQL arguments as Python values: types has a letter for each (i, f, t, b, n)
  local function arguments(types,...)
    local n,a=select("#",...),{...}
    for i=1,n do
      local c=types:sub(i,i)
      if c=="n" then a[i]=N
      elseif c=="b" then a[i]=P.bytes(a[i]) end
    end
    return a
  end
  local function result(v)
    v=P.payload(v)
    if v==N or v==nil then return nil end
    local t=type(v)
    if t=="boolean" then return v and 1 or 0 end
    if t=="string" and not utf8.len(v) then H.method(v,"encode") end
    if t=="number" or t=="string" then return v end
    if P.byte_kind(P.kind(v)) or P.is_memoryview(v) then return P.buffer(v),"b" end
    if P.typeof(v)==B.int then P.fail("OverflowError","Python int too large to convert to SQLite INTEGER") end
    P.raise(call(G.ProgrammingError,"User-defined functions cannot return '"..P.typeof(v).name.."' values to SQLite"))
  end
  local function protect(owner,msg,f,...)
    local r=table.pack(P.pcall(f,...))
    if not r[1] then failed(r[2],owner,msg) end
    return table.unpack(r,2,r.n)
  end
  local function created(ok,r,msg)
    if not ok or not r then P.raise(call(G.OperationalError,msg)) end
    return N
  end
  local function nargs(n)
    n=P.index(n)
    if math.type(n)~="integer" then P.fail("OverflowError","Python int too large to convert to C int") end
    return n
  end
  local FUNC="user-defined function raised exception"
  conn.create_function=bindMethod("name narg func deterministic",3,function(connection,name,narg,f,det)
    local h=db(connection)
    name=str(name,"create_function() argument 'name'")
    narg=nargs(narg)
    det=det~=nil and P.truth(det)
    local function fn(types,...)
      local guard <close> = lock(connection)
      local v=protect(f,FUNC,P.call,f,arguments(types,...),{})
      return protect(f,FUNC,result,v)
    end
    local ok,r=pcall(h.func,h,name,narg,fn,det,true)
    return created(ok,r,"Error creating function")
  end,nil,keywords("create_function","name narg func"),4)
  local function msg(method,what)
    return "user-defined aggregate's '"..method.."' method "..what
  end
  -- An aggregate instance per group, made by the first step; final, value and inverse call its methods.
  local function aggregate(connection,cls)
    local function method(s,name)
      local ok,m=P.pcall(P.attr,s[1],name)
      if not ok then failed(m,cls,msg(name,"not defined")) end
      return m
    end
    local function step(s,types,...)
      local guard <close> = lock(connection)
      if s==nil then s={protect(cls,msg("__init__","raised error"),call,cls)} end
      local m=method(s,"step")
      protect(cls,msg("step","raised error"),P.call,m,arguments(types,...),{})
      return s
    end
    local function inverse(s,types,...)
      local guard <close> = lock(connection)
      if s==nil then return nil end
      local m=method(s,"inverse")
      protect(cls,msg("inverse","raised error"),P.call,m,arguments(types,...),{})
      return s
    end
    local function ask(s,name,convert)
      local guard <close> = lock(connection)
      if s==nil then return nil end
      local ok,v=P.pcall(H.method,s[1],name)
      if not ok then
        local attr=P.is_exception(v) and P.isinstance(v,B.AttributeError)
        failed(v,cls,msg(name,attr and "not defined" or "raised error"))
      end
      return protect(cls,convert,result,v)
    end
    local function final(s) return ask(s,"finalize",msg("finalize","raised error")) end
    local function value(s)
      return ask(s,"value","unable to set result from user-defined aggregate's 'value' method")
    end
    return step,final,value,inverse
  end
  conn.create_aggregate=bindMethod("name n_arg aggregate_class",3,function(connection,name,narg,cls)
    local h=db(connection)
    name=str(name,"create_aggregate() argument 'name'")
    narg=nargs(narg)
    local step,final=aggregate(connection,cls)
    local ok,r=pcall(h.aggregate,h,name,narg,step,final,nil,nil,false,true)
    return created(ok,r,"Error creating aggregate")
  end,nil,keywords("create_aggregate","name n_arg aggregate_class"),4)
  conn.create_window_function=bindMethod("name num_params aggregate_class",3,function(connection,name,narg,cls)
    local h=db(connection)
    name=str(name,"create_window_function() argument 1")
    narg=nargs(narg)
    local ok,r,e
    if cls==N then ok,r,e=pcall(h.aggregate,h,name,narg,nil)
    else
      local step,final,value,inverse=aggregate(connection,cls)
      ok,r,e=pcall(h.aggregate,h,name,narg,step,final,value,inverse,false,true)
    end
    if not ok or not r then P.raise(call(G.ProgrammingError,ok and e or "bad parameter or other API misuse")) end
    return N
  end,"create_window_function")
  -- A collation's exception comes out of execute; a result that is not an int compares equal.
  conn.create_collation=bindMethod("name callback",2,function(connection,name,f)
    local h=db(connection)
    name=str(name,"create_collation() argument 1")
    if f~=N and not callable(f) then P.fail("TypeError","parameter must be callable") end
    local function cmp(a,b)
      local guard <close> = lock(connection)
      local r=P.payload(call(f,a,b))
      if type(r)=="boolean" then return r and 1 or 0 end
      if math.type(r)=="integer" then return r end
      if P.typeof(r)==B.int then return P.ints.negative(r) and -1 or 1 end
      return 0
    end
    check(h:collation(name,f~=N and cmp or nil))
    return N
  end,"create_collation")
  -- An authorizer that fails, or gives something that is not an int, denies.
  conn.set_authorizer=bindMethod("authorizer_callback",1,function(connection,f)
    local h=db(connection)
    if f==N then h:authorizer(nil) return N end
    local function auth(op,a,b,c,d)
      local guard <close> = lock(connection)
      if quiet[h] then return 0 end
      local ok,r=P.pcall(call,f,op,a or N,b or N,c or N,d or N)
      if not ok then
        swallow(r,f)
        return 1
      end
      r=P.payload(r)
      if type(r)=="boolean" then return r and 1 or 0 end
      return math.type(r)=="integer" and r or 1
    end
    h:authorizer(auth)
    return N
  end,nil,keywords("set_authorizer","authorizer_callback"))
  -- A progress handler that gives a true value, or fails, interrupts the statement.
  conn.set_progress_handler=bindMethod("progress_handler n",2,function(connection,f,n)
    local h=db(connection)
    n=P.index(n)
    if f==N then h:progress(0) return N end
    local function progress()
      local guard <close> = lock(connection)
      if quiet[h] then return false end
      local ok,r=P.pcall(function() return P.truth(call(f)) end)
      if ok then return r end
      swallow(r,f)
      return true
    end
    h:progress(math.type(n)=="integer" and n or 0,progress)
    return N
  end,nil,keywords("set_progress_handler","progress_handler"))
  conn.set_trace_callback=bindMethod("trace_callback",1,function(connection,f)
    local h=db(connection)
    local function trace(sql,expanded)
      local guard <close> = lock(connection)
      if quiet[h] then return end
      local text=connection.blobTrace or expanded or sql
      local limit=connection.limits[G.SQLITE_LIMIT_LENGTH]
      if limit and #text>limit then
        if tracebacks then report(call(G.DataError,"Expanded SQL string exceeds the maximum string length"),f) end
        text=sql
      end
      connection.blobTrace=nil
      local ok,e=P.pcall(call,f,text)
      if not ok then swallow(e,f) end
    end
    h:trace(f~=N and trace or nil)
    connection.tracing=f~=N
    return N
  end,nil,keywords("set_trace_callback","trace_callback"))
  local function backup(connection,target,pages,progress,name,sleep)
    local h=db(connection)
    if not P.isinstance(target,G.Connection) then
      P.fail("TypeError","backup() argument 'target' must be sqlite3.Connection, not "..P.typeof(target).name)
    end
    local t=db(target)
    if target==connection then P.fail("ValueError","target cannot be the same connection instance") end
    progress=H.optional(progress,N)
    if progress~=N and not callable(progress) then P.fail("TypeError","progress argument must be a callable") end
    pages=P.index(H.optional(pages,-1))
    if pages==0 then pages=-1 end
    name=str(H.optional(name,"main"),"backup() argument 'name'")
    sleep=P.payload(H.optional(sleep,0.25))
    if type(sleep)~="number" then P.fail("TypeError","must be real number, not "..P.typeof(sleep).name) end
    local fn=progress~=N and function(status,rem,total)
      local source <close> = lock(connection)
      local destination <close> = lock(target)
      call(progress,status,rem,total)
    end or nil
    check(h:backup(t,pages,fn,name,math.floor(sleep*1000)))
    return N
  end
  conn.backup=bindMethod("target pages progress name sleep",1,backup,nil,nil,2)
end
