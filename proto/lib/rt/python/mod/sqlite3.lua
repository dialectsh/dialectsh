-- SPDX-License-Identifier: MIT
-- Python imports sqlite3 for SQLite connections, cursors and row conversion over the host database API.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {package = true}

local statements=R.need("python/mod/sqlite-sql")
local LEGACY_TRANSACTION_CONTROL=-1
local PARSE_DECLTYPES,PARSE_COLNAMES=1,2

function M.init(P, G)
  local constants=R.need("python/sqlite_constants")
  for key,value in pairs(constants) do G[key]=value end
  local H=R.need("python/stdlib")(P)
  local B,N=P.builtins,P.none
  local call,method=H.call,H.method
  local open=R.need("dsh").hostsqlite
  local function defineClassNamespace(name,base)
    local ns={__module__="sqlite3"}
    G[name]=P.class(name,{base},ns)
    return ns
  end
  defineClassNamespace("Warning",B.Exception)
  defineClassNamespace("Error",B.Exception)
  defineClassNamespace("InterfaceError",G.Error)
  defineClassNamespace("DatabaseError",G.Error)
  for _,name in ipairs({"DataError","OperationalError","IntegrityError","InternalError",
    "ProgrammingError","NotSupportedError"}) do
    defineClassNamespace(name,G.DatabaseError)
  end
  local function programming(s) raiseConstructed(P,H,G.ProgrammingError,s) end
  local database_error=R.need("python/sqlite_error")(P,G,H)
  local function check(x,e)
    if x then return x,e end
    if e=="prepare takes one statement" then programming("You can only execute one statement at a time.") end
    local cls=G.OperationalError
    if e=="the statement is closed" or e:find("^run: ") or e:find("unsupported type$") then cls=G.ProgrammingError
    elseif e:find("constraint failed") or e=="datatype mismatch" then cls=G.IntegrityError
    elseif e=="string or blob too big" then cls=G.DataError
    elseif e=="file is not a database" or e=="not authorized" or e:find("^access to .* is prohibited$") then
      cls=G.DatabaseError
    end
    database_error(cls,e)
  end
  local function query(db,sql,values)
    local _,rows=check(db:exec(sql,values or {},values and 1 or 0))
    return rows[1]
  end
  -- Keep internal bookkeeping queries out of authorization, progress and trace callbacks.
  local quiet=setmetatable({},{__mode="k"})
  local function hidden(db,sql,values)
    quiet[db]=true
    local ok,row=pcall(query,db,sql,values)
    quiet[db]=nil
    if not ok then error(row,0) end
    return row
  end
  G.apilevel,G.paramstyle="2.0","qmark"
  G.LEGACY_TRANSACTION_CONTROL,G.PARSE_DECLTYPES,G.PARSE_COLNAMES=LEGACY_TRANSACTION_CONTROL,PARSE_DECLTYPES,PARSE_COLNAMES
  local probe=check(open(":memory:","rwc"))
  G.sqlite_version=query(probe,"select sqlite_version()")[1]
  local serialized=query(probe,"select sqlite_compileoption_used('THREADSAFE=1'),sqlite_compileoption_used('THREADSAFE=2')")
  G.threadsafety=serialized[1]==1 and 3 or serialized[2]==1 and 1 or 0
  local parts={}
  for v in G.sqlite_version:gmatch("%d+") do parts[#parts+1]=tonumber(v) end
  G.sqlite_version_info=P.tuple(parts)
  local function warn(message)
    method(P.import_module("warnings",0),"warn",message,B.DeprecationWarning)
  end
  local versions={version="2.6.0",version_info=P.tuple({2,6,0})}
  G.__getattr__=P.native(function(a,k)
    if #k~=0 or #a~=1 then P.bad_call(a, k, 1, 1) end
    local name=a[1]
    if name=="dbapi2" then return P.import_module("sqlite3.dbapi2",0) end
    if not versions[name] then P.fail("AttributeError","module 'sqlite3' has no attribute "..P.repr(name)) end
    warn(name.." is deprecated and will be removed in Python 3.14")
    return versions[name]
  end)
  local function positional_warning(name)
    warn("Passing more than 1 positional argument to "..name.."() is deprecated. "..
      "Parameters 'timeout', 'detect_types', 'isolation_level', 'check_same_thread', "..
      "'factory', 'cached_statements' and 'uri' will become keyword-only parameters in Python 3.15.")
  end
  local _,bindArgs = R.need("python/nativeargs")(P)
  local function warnConnection(nargs)
    if nargs>2 then positional_warning("_sqlite3.Connection") end
  end
  local function bindNative(native,keys,min,f,positional,warning,limit)
    local names={}
    for name in keys:gmatch("[%w_]+") do names[#names+1]=name end
    local receiver=names[1]=="self" and 1 or 0
    return native(function(a,k)
      if positional and #k>0 then P.fail("TypeError",positional.."() takes no keyword arguments") end
      local nargs=#a
      bindArgs(a,k,names,min,limit,receiver)
      if warning then warning(nargs,k) end
      return f(table.unpack(a,1,#names))
    end)
  end
  local function bindMethod(keys,min,f,positional,warning,limit)
    return bindNative(P.native_method,"self "..keys,min+1,f,positional,warning,limit)
  end
  local function property(get,set,delete_error)
    return call(B.property,P.native(function(a) return get(a[1]) end),
      set and P.native(function(a)
        set(a[1],a[2])
        return N
      end) or N,delete_error and P.native(function() P.fail("AttributeError",delete_error) end) or N)
  end
  G.complete_statement=bindNative(P.native,"statement",1,function(sql)
    if type(sql)~="string" then
      P.fail("TypeError", P.must_be("complete_statement() argument 'statement'","str",sql))
    end
    if sql:find("\0") then P.fail("ValueError","embedded null character") end
    return statements.scan(sql).complete
  end)
  local dt=P.import_module("datetime",0)
  G.Date,G.Timestamp,G.Time=P.attr(dt,"date"),P.attr(dt,"datetime"),P.attr(dt,"time")
  for name,range in pairs({Date={0,2},Time={3,5},Timestamp={0,5}}) do
    G[name.."FromTicks"]=bindNative(P.native,"ticks",1,function(ticks)
      local t=method(P.import_module("time",0),"localtime",ticks)
      local args={}
      for i=range[1],range[2] do args[#args+1]=P.get(t,i) end
      return call(G[name],table.unpack(args))
    end)
  end
  G.Binary=B.memoryview
  defineClassNamespace("PrepareProtocol")
  local adapters,converters=P.dict(),P.dict()
  G.adapters,G.converters=adapters,converters
  local function register(t,f)
    P.set(adapters,P.tuple({t,G.PrepareProtocol}),f)
    return N
  end
  local function deprecated(kind)
    warn("The default "..kind.." is deprecated as of Python 3.12; see the sqlite3 documentation for suggested replacement recipes")
  end
  for key,cls in pairs({DATE=G.Date,TIMESTAMP=G.Timestamp}) do
    register(cls,P.native(function(a)
      deprecated((key=="DATE" and "date" or "datetime").." adapter")
      return call(B.str,a[1])
    end))
    P.set(converters,key,P.native(function(a)
      deprecated(key:lower().." converter")
      return method(cls,"fromisoformat",P.buffer(a[1]))
    end))
  end
  G.register_adapter=bindNative(P.native,"type adapter",2,register,"_sqlite3.register_adapter")
  G.register_converter=bindNative(P.native,"typename converter",2,function(name,f)
    if type(name)~="string" then
      P.fail("TypeError", P.must_be("register_converter() argument 1","str",name))
    end
    P.set(converters,name:upper(),f)
    return N
  end,"_sqlite3.register_converter")
  local function adapt(v,protocol,alt)
    protocol=H.optional(protocol,G.PrepareProtocol)
    local f=P.lookup(adapters,P.tuple({P.typeof(v),protocol}))
    if f~=nil then return call(f,v) end
    for _,key in ipairs({"__adapt__","__conform__"}) do
      local obj,arg=protocol,v
      if key=="__conform__" then obj,arg=v,protocol end
      f=H.get(obj,key)
      if f~=N then
        local ok,result=pcall(call,f,arg)
        if not ok and not P.matches(result,B.TypeError) then error(result,0) end
        if ok and result~=N then return result end
      end
    end
    if alt~=nil then return alt end
    programming("can't adapt")
  end
  G.adapt=bindNative(P.native,"obj protocol alt",1,adapt,"adapt")
  local function bindingAt(statement,index,dict,params)
    local name=statement.names[index]
    if dict then
      if not name then programming("Binding "..index.." has no name, but you supplied a dictionary (which has only names).") end
      local key=name:sub(2)
      local ok,value=pcall(P.get,params,key)
      if ok then return value end
      if P.is_exception(value) and P.matches(value,B.KeyError) then
        programming("You did not supply a value for binding parameter :"..key..".")
      end
      error(value,0)
    end
    if name and name:sub(1,1)~="?" then
      warn("Binding "..index.." ('"..name.."') is a named parameter, but you supplied a sequence "..
        "which requires nameless (qmark) placeholders. Starting with Python 3.14 an sqlite3.ProgrammingError will be raised.")
    end
    return P.get(params,index-1)
  end

  local function encodeBinding(value,index)
    local payload=P.payload(adapt(value,G.PrepareProtocol,value))
    if payload==N then return nil end
    if P.byte_kind(P.kind(payload)) or P.is_memoryview(payload) then
      local hex=P.buffer(payload):gsub(".",function(c) return ("%02x"):format(c:byte()) end)
      return hex,true
    end
    if type(payload)=="table" then
      if P.typeof(payload)==B.int then P.fail("OverflowError","Python int too large to convert to SQLite INTEGER") end
      programming("Error binding parameter "..index..": type '"..P.typeof(payload).name.."' is not supported")
    end
    if type(payload)=="string" and not utf8.len(payload) then method(payload,"encode") end
    return payload
  end

  local function parameters(s,params)
    local raw=P.payload(params)
    local dict=P.kind(raw)=="dict"
    if not dict then
      local count=0
      if params~=nil then
        local tag=P.kind(raw)
        if tag~="tuple" and tag~="list" and tag~="string" and tag~="range" and not P.byte_kind(tag)
            and not P.special(params,"__getitem__") then
          programming("parameters are of unsupported type")
        end
        count=P.length(params)
      end
      if count~=s.n then
        programming(("Incorrect number of bindings supplied. The current statement uses %d, and there are %d supplied."):format(s.n,count))
      end
    end
    local values,blob={},{}
    for i=1,s.n do
      local value=bindingAt(s,i,dict,params)
      -- SQL NULL leaves a hole, so bind by slot instead of appending.
      values[i],blob[i]=encodeBinding(value,i)
    end
    if not next(blob) then return s.sql,values end
    return statements.decodeBlobs(s,blob),values,blob
  end
  local conn,cur,row=defineClassNamespace("Connection"),defineClassNamespace("Cursor"),defineClassNamespace("Row")
  for _,name in ipairs({"Warning","Error","InterfaceError","DatabaseError","DataError","OperationalError",
    "IntegrityError","InternalError",
    "ProgrammingError","NotSupportedError"}) do
    conn[name]=G[name]
  end
  method(P.attr(P.import_module("collections.abc",0),"Sequence"),"register",G.Row)
  local function writable(key)
    return property(function(o) return o.attrs[key] end,function(o,v) o.attrs[key]=v end)
  end
  conn.row_factory,conn.text_factory=writable("row_factory"),writable("text_factory")
  cur.row_factory=writable("row_factory")
  local function batch_size(v)
    local n=P.wide_index(v)
    if P.ints.negative(n) then P.fail("ValueError","value must be positive") end
    if P.ints.cmp(n,0xffffffff)>0 then
      P.fail("OverflowError", "Python int too large to convert to C uint32")
    end
    return n
  end
  cur.arraysize=call(B.property,P.native(function(a) return a[1].attrs.arraysize end),P.native(function(a)
    a[1].attrs.arraysize=batch_size(a[2])
    return N
  end),P.native(function() P.fail("AttributeError","arraysize cannot be deleted") end))
  local function thread_id()
    local task=P.scheduler and P.scheduler.current
    return task and task.thread and task.thread.attrs.ident or 1
  end
  local function db(connection)
    if not connection then programming("Base Cursor.__init__ not called.") end
    if not connection.cursors then programming("Base Connection.__init__ not called.") end
    if connection.owner and connection.owner~=thread_id() then
      programming("SQLite objects created in a thread can only be used in that same thread. "..
        "The object was created in thread id "..connection.owner.." and this is thread id "..thread_id()..".")
    end
    if connection.inCallback then programming("Cannot use a connection from its own callback.") end
    -- the collector closes the connection of an object whose __del__ runs only later
    if not connection.h or connection.h:closed() then programming("Cannot operate on a closed database.") end
    return connection.h
  end
  local check_size=R.need("python/sqlite_limits")(P,G,H,conn,bindMethod,db,programming,probe)
  R.need("python/sqlite_blob")(P,G,conn,defineClassNamespace,bindMethod,db,check,programming)
  R.need("python/sqlite_callbacks")(P,G,conn,bindMethod,db,check,warn,quiet)
  local function setting(op)
    op=P.index(op)
    if op==G.SQLITE_DBCONFIG_ENABLE_FKEY then return "foreign_keys" end
    if op==G.SQLITE_DBCONFIG_LEGACY_ALTER_TABLE then return "legacy_alter_table" end
    P.fail("ValueError","unknown config '"..op.."'")
  end
  conn.getconfig=bindMethod("op",1,function(cx,op)
    local key=setting(op)
    return hidden(db(cx),"PRAGMA "..key)[1]~=0
  end,"getconfig")
  conn.setconfig=bindMethod("op enable",1,function(cx,op,enable)
    local key=setting(op)
    local value=(enable==nil or P.truth(enable)) and 1 or 0
    local h=db(cx)
    hidden(h,"PRAGMA "..key.."="..value)
    if hidden(h,"PRAGMA "..key)[1]~=value then
      raiseConstructed(P,H,G.OperationalError,"cannot change "..key.." during a transaction")
    end
    return N
  end,"setconfig")
  local statement=P.class("Statement",{},{__module__="sqlite3"})
  statement.constructor=P.native(function() P.fail("TypeError","cannot create sqlite3.Statement instances") end)
  G.Blob.constructor=P.native(function() P.fail("TypeError","cannot create sqlite3.Blob instances") end)
  conn.__call__=P.native_method(function(a,k)
    local handle=db(a[1])
    local sql=P.payload(a[2])
    if #k~=0 or #a~=2 or type(sql)~="string" then
      if #k~=0 or #a~=2 then P.bad_call(a,k,2,2) end
      P.fail("TypeError",P.must_be("argument 1","str",a[2]))
    end
    if not utf8.len(sql) then method(sql,"encode") end
    if sql:find("\0") then programming("the query contains a null character") end
    check_size(a[1],sql)
    local obj=P.instance(statement)
    if not statements.scan(sql).empty then
      obj.statement=check(handle:prepare(sql))
      a[1].statements[obj.statement]=true
    end
    return obj
  end)
  local function command(connection,sql)
    return query(db(connection),sql)
  end
  local function expanded(connection,s,values,blob)
    return statements.expand(s,values,blob,function(value)
      return hidden(db(connection),"SELECT quote(?)",{value})[1]
    end)
  end
  local function finish(connection,sql)
    local dbHandle=db(connection)
    if connection.auto==false or (connection.auto==LEGACY_TRANSACTION_CONTROL and dbHandle:intx()) then
      command(connection,sql)
      if connection.auto==false then command(connection,"BEGIN") end
    end
    return N
  end
  local function isolation(level)
    if level==N then return N end
    level=P.payload(level)
    if type(level)~="string" then P.fail("TypeError","isolation_level must be str or None") end
    level=level:upper()
    if level~="" and level~="DEFERRED" and level~="IMMEDIATE" and level~="EXCLUSIVE" then
      P.fail("ValueError","isolation_level string must be '', 'DEFERRED', 'IMMEDIATE', or 'EXCLUSIVE'")
    end
    return level
  end
  local function autocommit(v)
    if v~=LEGACY_TRANSACTION_CONTROL and type(v)~="boolean" then
      P.fail("ValueError","autocommit must be True, False, or sqlite3.LEGACY_TRANSACTION_CONTROL")
    end
    return v
  end
  conn.in_transaction=property(function(connection) return db(connection):intx() end)
  conn.total_changes=property(function(connection) return hidden(db(connection),"SELECT total_changes()")[1] end)
  conn.isolation_level=property(function(connection) db(connection) return connection.level end,function(connection,v)
    db(connection)
    v=isolation(v)
    if v==N then finish(connection,"COMMIT") end
    connection.level=v
  end,"cannot delete attribute")
  conn.autocommit=property(function(connection) db(connection) return connection.auto end,function(connection,v)
    local dbHandle=db(connection)
    autocommit(v)
    if v==true and dbHandle:intx() then command(connection,"COMMIT")
    elseif v==false and not dbHandle:intx() then command(connection,"BEGIN") end
    connection.auto=v
  end,"cannot delete autocommit attribute")
  local function pathmode(path,uri)
    if type(path)~="string" then path=P.payload(method(P.import_module("os",0),"fspath",path)) end
    if P.kind(path)=="bytes" then path=P.buffer(path) end
    if path:find("\0") then P.fail("ValueError","embedded null byte") end
    local mode="rwc"
    if uri and path:sub(1,5)=="file:" then
      local file,args=path:match("^file:([^?#]*)%??([^#]*)")
      file=file:gsub("^//localhost/","/"):gsub("^///","/")
      if file:sub(1,2)=="//" then check(nil,"invalid uri authority: "..file:match("^//([^/]*)")) end
      path=file:gsub("%%(%x%x)",function(x) return string.char(tonumber(x,16)) end)
      if path:find("\0") then P.fail("ValueError","embedded null byte") end
      mode=("&"..args):match("&mode=([^&]*)") or mode
      if mode=="ro" then mode="r"
      elseif mode=="memory" then path,mode=":memory:","rwc"
      elseif mode~="rw" and mode~="rwc" then check(nil,"no such access mode: "..mode) end
    end
    return path,mode
  end
  local function reset(cursor)
    if cursor.st then cursor.st:close() end
    cursor.st,cursor.pending=nil,nil
  end
  -- With its statements: SQLite keeps the file, and its lock, while one of them is left.
  local function closing(handle,cursors,prepared)
    return function()
      for cursor in pairs(cursors) do reset(cursor) end
      for statement in pairs(prepared) do statement:close() end
      handle:close()
    end
  end
  local keys="database timeout detect_types isolation_level check_same_thread factory cached_statements uri autocommit"
  -- The receiver and eight connection arguments precede keyword-only autocommit.
  conn.__init__=bindMethod(keys,1,function(connection,path,timeout,detect,level,same,factory,cache,uri,auto)
    timeout=H.optional(timeout,5)
    if type(timeout)~="number" or timeout~=timeout then
      P.fail("TypeError", "must be real number, not "..P.type_name(timeout))
    end
    detect=P.index(H.optional(detect,0))
    level=isolation(H.optional(level,""))
    local owner=(same==nil or P.truth(same)) and thread_id()
    if cache~=nil then P.index(cache) end
    auto=autocommit(H.optional(auto,LEGACY_TRANSACTION_CONTROL))
    local file,mode=pathmode(path,uri~=nil and P.truth(uri))
    if connection.h then
      db(connection)
      connection.close_warning.open=false
      connection.h,connection.cursors,connection.statements=nil,nil,nil
    end
    local dbHandle,why=open(file,mode)
    if not dbHandle then
      local text="unable to open database file"
      if why:find("^file is not a database") then text=why
      elseif why:find(": denied by policy$") then text=text.." ("..why..")" end
      check(nil,text)
    end
    dbHandle:busy(math.floor(math.max(0,math.min(timeout,3600))*1000))
    if auto==false then query(dbHandle,"BEGIN") end
    connection.owner=owner
    connection.close_warning=setmetatable({open=true},{__gc=function(g)
      if g.open then P.queue_gc_warning("ResourceWarning","unclosed database in <sqlite3.Connection object>") end
    end})
    connection.limits={}
    connection.h,connection.level,connection.auto,connection.detect=dbHandle,level,auto,detect
    connection.attrs.row_factory,connection.attrs.text_factory=N,B.str
    connection.cursors=setmetatable({},{__mode="k"})
    connection.statements=setmetatable({},{__mode="k"})
    connection.closing=closing(dbHandle,connection.cursors,connection.statements)
    -- Closed when the script ends, as CPython does: only the last close writes a WAL file back into the database.
    connection.exit_handle=R.need("python/disk").track(P,connection.closing)
    return N
  end,nil,warnConnection,9)
  G.connect=P.native(function(a,k)
    if #a>8 then P.bad_call(a, nil, 0, 8) end
    if #a>1 then positional_warning("sqlite3.connect") end
    local factory=H.optional(H.options(k).factory,H.optional(a[6],G.Connection))
    return P.call(factory,a,k)
  end)
  conn.commit=bindMethod("",0,function(connection) return finish(connection,"COMMIT") end)
  conn.rollback=bindMethod("",0,function(connection) return finish(connection,"ROLLBACK") end)
  conn.__enter__=bindMethod("",0,function(connection)
    db(connection)
    return connection
  end)
  conn.__exit__=bindMethod("type value traceback",3,function(connection,t)
    if t==N then
      local ok,e=pcall(finish,connection,"COMMIT")
      if not ok then
        finish(connection,"ROLLBACK")
        error(e,0)
      end
    else finish(connection,"ROLLBACK") end
    return false
  end)
  conn.close=bindMethod("",0,function(connection)
    if not connection.cursors then programming("Base Connection.__init__ not called.") end
    if connection.h and not connection.h:closed() then
      db(connection)
      if connection.auto==false and connection.h:intx() then command(connection,"ROLLBACK") end
      connection.closing()
    end
    if connection.h then connection.close_warning.open=false end
    connection.h=nil
    return N
  end)
  cur.__init__=bindMethod("connection",1,function(cursor,connection)
    if cursor.busy then programming("Recursive use of cursors not allowed.") end
    if not P.isinstance(connection,G.Connection) then
      P.fail("TypeError", P.must_be("Cursor() argument 1","sqlite3.Connection",connection))
    end
    db(connection)
    connection.cursors[cursor]=true
    cursor.c=connection
    cursor.attrs.connection,cursor.attrs.row_factory=connection,connection.attrs.row_factory
    cursor.attrs.description,cursor.attrs.lastrowid=N,N
    cursor.attrs.rowcount,cursor.attrs.arraysize=-1,1
    return N
  end)
  conn.cursor=bindMethod("factory",0,function(connection,factory)
    db(connection)
    local cursor=call(H.optional(factory,G.Cursor),connection)
    if not P.isinstance(cursor,G.Cursor) then P.fail("TypeError","factory must return a cursor, not "..P.attr(call(B.type,cursor),"__name__")) end
    return cursor
  end)
  local function active(cursor)
    if cursor.busy then programming("Recursive use of cursors not allowed.") end
    if cursor.closed then programming("Cannot operate on a closed cursor.") end
    return db(cursor.c)
  end
  cur.close=bindMethod("",0,function(cursor)
    if cursor.busy then programming("Recursive use of cursors not allowed.") end
    db(cursor.c)
    reset(cursor)
    cursor.closed=true
    return N
  end)
  local function ignoreSize() return N end
  cur.setinputsizes=bindMethod("sizes",1,ignoreSize,"Cursor.setinputsizes")
  cur.setoutputsize=bindMethod("size column",1,ignoreSize,"Cursor.setoutputsize")
  row.__init__=bindMethod("cursor data",2,function(r,cursor,data)
    if not P.isinstance(cursor,G.Cursor) or P.kind(data)~="tuple" then
      P.fail("TypeError",
        not P.isinstance(cursor,G.Cursor) and P.must_be("Row() argument 1","sqlite3.Cursor",cursor) or P.must_be("Row() argument 2","tuple",data))
    end
    r.data,r.desc=data,cursor.attrs.description
    return N
  end)
  row.keys=bindMethod("",0,function(r)
    local keys={}
    for i,d in ipairs(r.desc.data or {}) do keys[i]=d.data[1] end
    return P.list(keys)
  end)
  row.__getitem__=bindMethod("key",1,function(r,key)
    key=P.payload(key)
    if type(key)~="string" then
      if P.kind(key)~="slice" and not P.ints.isint(key) and type(key)~="boolean" then
        P.fail("IndexError","Index must be int or string")
      end
      return P.get(r.data,key)
    end
    for i,d in ipairs(r.desc.data or {}) do
      local name=d.data[1]
      if name==key or not key:find("[\128-\255]") and not name:find("[\128-\255]") and name:lower()==key:lower() then
        return r.data.data[i]
      end
    end
    if r.desc==N then P.fail("IndexError","No item with key "..P.repr(key)) end
    P.fail("IndexError","No item with that key")
  end)
  row.__iter__=bindMethod("",0,function(r) return call(B.iter,r.data) end)
  row.__len__=bindMethod("",0,function(r) return r.data.n end)
  row.__hash__=bindMethod("",0,function(r)
    return call(B.hash,r.desc) ~ call(B.hash,r.data)
  end)
  row.__eq__=bindMethod("other",1,function(r,o)
    return P.isinstance(o,G.Row) and P.eq(r.desc,o.desc) and P.eq(r.data,o.data)
  end)
  local function describe(cursor,names)
    local desc,convert={},{}
    local flags=cursor.c.detect
    for i=1,names.n do
      local name=names[i]
      if flags&PARSE_COLNAMES~=0 then
        local key=name:match("%[([^%]]+)%]")
        if key then
          convert[i]=P.lookup(converters,key:upper())
          name=name:gsub(" ?%[.*","")
        end
      end
      if flags&PARSE_DECLTYPES~=0 and not convert[i] then
        local key=names.decl[i]:match("^[^ (%s]+")
        if key then convert[i]=P.lookup(converters,key:upper()) end
      end
      desc[i]=P.tuple({name,N,N,N,N,N,N})
    end
    cursor.convert=convert
    cursor.attrs.description=#desc>0 and P.tuple(desc) or N
  end
  -- The streaming bridge returns only the message. For literal RAISE
  -- expressions SQLite exposes the constraint code and message register
  -- in the compiled program. EXPLAIN never executes the failed DML again.
  local function trigger_constraint(cursor,message)
    local columns,plan=db(cursor.c):iter("EXPLAIN "..cursor.sql,{},cursor.slots)
    if not columns then return false end
    local prev
    while true do
      local op=plan:step()
      if not op then return false end
      if op[2]=="Halt" and op[3]==constants.SQLITE_CONSTRAINT_TRIGGER and (op[6]==message or
          (prev and prev[2]=="String8" and prev[4]==op[5] and prev[6]==message)) then
        plan:close()
        return true
      end
      prev=op
    end
  end
  local function step(cursor)
    local st=cursor.st
    local values,types=st:step(true)
    cursor.pending,cursor.types=values,types
    if not values then
      cursor.st=nil
      if types then
        cursor.attrs.rowcount=-1
        if cursor.dml and trigger_constraint(cursor,types) then raiseConstructed(P,H,G.IntegrityError,types) end
        check(nil,types)
      end
      if cursor.dml then cursor.attrs.rowcount=cursor.attrs.rowcount+st:changes() end
    end
  end
  local function convertColumn(cursor,index,factory)
    local v=cursor.pending[index]
    if v==nil then v=N
    elseif cursor.convert[index] and v=="" then v=N
    elseif cursor.convert[index] then
      if type(v)=="number" then
        v=hidden(db(cursor.c),"SELECT CAST(? AS TEXT)",{v})[1]
      end
      v=call(cursor.convert[index],P.bytes(v))
    elseif cursor.types:sub(index,index)=="b" then v=P.bytes(v)
    elseif type(v)=="string" then
      if factory~=B.str then v=call(factory,P.bytes(v))
      elseif not utf8.len(v) then
        local name=cursor.attrs.description.data[index].data[1]
        local text=method(P.bytes(v),"decode","utf-8","replace")
        raiseConstructed(P,H,G.OperationalError,"Could not decode to UTF-8 column '"..name.."' with text '"..text.."'")
      end
    end
    return v
  end

  local release={__close=function(lock) lock.cursor.busy=false end}
  local function one(cursor)
    active(cursor)
    if not cursor.pending or cursor.attrs.description==N then return end
    local lock <close> = setmetatable({cursor=cursor},release)
    cursor.busy=true
    local out={}
    local factory=cursor.c.attrs.text_factory
    for i=1,cursor.attrs.description.n do
      local v=convertColumn(cursor,i,factory)
      -- Conversion callbacks can reset the cursor.
      if not cursor.pending then
        db(cursor.c)
        programming("Cursor was reset")
      end
      out[i]=v
    end
    step(cursor)
    -- The row factory may reuse the cursor.
    cursor.busy=false
    local value=P.tuple(out)
    if cursor.attrs.row_factory~=N then return call(cursor.attrs.row_factory,cursor,value) end
    return value
  end
  cur.__iter__=bindMethod("",0,function(cursor) return cursor end)
  cur.__next__=bindMethod("",0,function(cursor)
    local v=one(cursor)
    if v==nil then P.fail("StopIteration") end
    return v
  end)
  cur.fetchone=bindMethod("",0,function(cursor)
    local v=one(cursor)
    return H.optional(v,N)
  end)
  local function many(cursor,size)
    local out={}
    active(cursor)
    while size==nil or #out<size do
      local v=one(cursor)
      if v==nil then break end
      out[#out+1]=v
    end
    return P.list(out)
  end
  cur.fetchall=bindMethod("",0,function(cursor) return many(cursor) end)
  cur.fetchmany=bindMethod("size",0,function(cursor,size) return many(cursor,batch_size(H.optional(size,cursor.attrs.arraysize))) end)
  conn.iterdump=bindMethod("filter",0,function(connection,filter)
    if filter~=nil and filter~=N and type(filter)~="string" then
      P.fail("TypeError", P.must_be("iterdump() argument 'filter'","str or None",filter))
    end
    local dbHandle=db(connection)
    local lines,sequence={"BEGIN TRANSACTION;"},{}
    local function rows(sql,arg)
      local _,result=check(dbHandle:exec(sql,{arg},arg and 1 or 0))
      return result
    end
    if #rows("PRAGMA foreign_key_check")>0 then table.insert(lines,1,"PRAGMA foreign_keys=OFF;") end
    local pattern=type(filter)=="string" and filter or "%"
    local schema="SELECT name,sql FROM sqlite_master WHERE sql IS NOT NULL AND name LIKE ? AND "
    for _,entry in ipairs(rows(schema.."type='table' ORDER BY name",pattern)) do
      local name,ddl=entry[1],entry[2]
      local dest=lines
      if name=="sqlite_sequence" then
        dest=sequence
        dest[1]='DELETE FROM "sqlite_sequence";'
      elseif name:match("^sqlite_") then
        dest=nil
      else
        lines[#lines+1]=ddl..";"
      end
      if dest then
        local function ident(v) return '"'..v:gsub('"','""')..'"' end
        local cols={}
        for _,col in ipairs(rows("SELECT name FROM pragma_table_info(?)",name)) do
          cols[#cols+1]="quote("..ident(col[1])..")"
        end
        local select="SELECT "..table.concat(cols,",").." FROM "..ident(name)
        for _,values in ipairs(rows(select)) do
          dest[#dest+1]="INSERT INTO "..ident(name).." VALUES("..table.concat(values,",")..");"
        end
      end
    end
    for _,entry in ipairs(rows(schema.."type IN ('index','trigger','view')",pattern)) do
      lines[#lines+1]=entry[2]..";"
    end
    for _,line in ipairs(sequence) do lines[#lines+1]=line end
    lines[#lines+1]="COMMIT;"
    return call(B.iter,P.list(lines))
  end)
  local function isReadonly(dbHandle,sql,empty)
    if empty then return true end
    local statement=check(dbHandle:prepare(sql))
    local readonly=statement:readonly()
    statement:close()
    return readonly
  end
  local function beginLegacyTransaction(connection,dbHandle,s)
    if s.dml and connection.auto==LEGACY_TRANSACTION_CONTROL
        and connection.level~=N and not dbHandle:intx() then
      command(connection,"BEGIN "..connection.level)
    end
  end

  -- The script's own code has run (an iterator, an adapter) and may have closed the connection, or opened it anew.
  local function unchanged(connection,dbHandle)
    if db(connection)~=dbHandle then programming("Cannot operate on a closed database.") end
  end

  local function startStatement(cursor,connection,dbHandle,s,text,values,blob)
    unchanged(connection,dbHandle)
    local sql=s.sql
    if s.empty then return end
    -- Keep the original column labels even when rewritten SQL supplies blob values.
    local limit=connection.limits[G.SQLITE_LIMIT_LENGTH]
    if limit then
      for i=1,s.n do
        if type(values[i])=="string" and #values[i]>(blob and blob[i] and 2*limit or limit) then
          check(nil,"string or blob too big")
        end
      end
    end
    local names,st=check(dbHandle:iter(sql,values,s.n))
    if text~=sql then
      st:close()
      local _,decoded=check(dbHandle:iter(text,values,s.n))
      st=decoded
      if connection.tracing then connection.blobTrace=expanded(connection,s,values,blob) end
    end
    describe(cursor,names)
    cursor.st=st
    step(cursor)
  end

  local function execute(cursor,sql,args,operation)
    local batch=operation=="executemany"
    local script=operation=="executescript"
    local dbHandle=active(cursor)
    local lock <close> = setmetatable({cursor=cursor},release)
    cursor.busy=true
    if type(sql)~="string" then
      local prefix=script and "executescript() argument" or batch and "executemany() argument 1" or "execute() argument 1"
      P.fail("TypeError",prefix.." must be str, not "..P.typeof(sql).name)
    end
    if not utf8.len(sql) then method(sql,"encode") end
    if script and sql:find("\0") then P.fail("ValueError","embedded null character") end
    if sql:find("\0") then programming("the query contains a null character") end
    local connection=cursor.c
    check_size(connection,sql)
    if script then
      if connection.auto==LEGACY_TRANSACTION_CONTROL then finish(connection,"COMMIT") end
      command(connection,sql)
      return cursor
    end
    local s=statements.scan(sql)
    local bound=connection.limits[G.SQLITE_LIMIT_VARIABLE_NUMBER]
    if bound and s.n>bound then raiseConstructed(P,H,G.OperationalError,"too many SQL variables") end
    local readonly=isReadonly(dbHandle,sql,s.empty)
    if batch and readonly then programming("executemany() can only execute DML statements.") end
    local iter=batch and P.iter(args)
    reset(cursor)
    cursor.attrs.description=N
    cursor.attrs.rowcount=s.dml and 0 or -1
    cursor.dml,cursor.sql,cursor.slots=s.dml,sql,s.n
    unchanged(connection,dbHandle)
    beginLegacyTransaction(connection,dbHandle,s)
    if batch then
      for params in iter do
        startStatement(cursor,connection,dbHandle,s,parameters(s,params))
        while cursor.pending do step(cursor) end
      end
    else
      startStatement(cursor,connection,dbHandle,s,parameters(s,args))
      cursor.attrs.lastrowid=hidden(dbHandle,"SELECT last_insert_rowid()")[1]
    end
    return cursor
  end
  for name,keys in pairs({execute="sql parameters",executemany="sql seq_of_parameters",executescript="sql_script"}) do
    local min=name=="executemany" and 2 or 1
    local function executeOnCursor(cursor,sql,args) return execute(cursor,sql,args,name) end
    cur[name]=bindMethod(keys,min,executeOnCursor,"Cursor."..name)
    conn[name]=bindMethod(keys,min,function(connection,sql,args)
      return executeOnCursor(call(G.Cursor,connection),sql,args)
    end,"Connection."..name)
  end
end
return M
