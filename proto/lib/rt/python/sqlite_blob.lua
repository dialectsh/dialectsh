-- SPDX-License-Identifier: MIT
-- Implement incremental blob access for sqlite3.
return function(P,G,conn,class,m,db,check,programming)
  local H,N=R.need("python/stdlib")(P),P.none
  local ns=class("Blob")
  local function operational(msg) P.raise(H.call(G.OperationalError,msg)) end
  local function ident(name)
    if type(name)~="string" then P.fail("TypeError", P.must_be("argument","str",name)) end
    if name:find("\0") then P.fail("ValueError","embedded null character") end
    return '"'..name:gsub('"','""')..'"'
  end
  local function handle(b)
    if not b.cx then programming("Cannot operate on a closed blob.") end
    return db(b.cx)
  end
  local function current(b)
    local _,rows=check(handle(b):exec(b.select,{b.row},1))
    if #rows~=1 then operational("no such rowid: "..b.row) end
    local raw=rows[1][1]
    if b.raw and b.raw~=raw then operational("query aborted") end
    if type(raw)~="string" then operational("cannot open value of type "..rows[1][2]) end
    return raw
  end
  conn.blobopen=P.native_method(function(a,k)
    if #a~=4 then P.bad_call(a, nil, 4, 4) end
    local opts=H.bind({},k,{},{name=true,readonly=true})
    local name=H.optional(opts.name,"main")
    local tbl,col=ident(name).."."..ident(a[2]),ident(a[3])
    local row=P.index(a[4])
    local ro=opts.readonly~=nil and P.truth(opts.readonly)
    local h=db(a[1])
    local names,cols=h:exec("SELECT name FROM pragma_table_xinfo(?,?)",{a[2],name},2)
    if not names and cols:match("^unknown database ") then operational("no such table: "..name.."."..a[2]) end
    check(names,cols)
    local fields={}
    for _,v in ipairs(cols) do fields[v[1]:lower()]=true end
    if #cols==0 then operational("no such table: "..name.."."..a[2]) end
    if not fields[a[3]:lower()] then operational("no such column: "..a[3]) end
    local alias
    for _,key in ipairs({"rowid","_rowid_","oid"}) do
      if not fields[key] then
        alias=key
        break
      end
    end
    if not alias then operational("no accessible rowid") end
    local where=" WHERE "..alias.."=?"
    local b=P.instance(G.Blob)
    b.select="SELECT "..col..",typeof("..col..") FROM "..tbl..where
    b.update="UPDATE "..tbl.." SET "..col.."=?"..where.." AND CAST("..col.." AS BLOB)=?"
    b.cx,b.row,b.ro,b.pos=a[1],row,ro,0
    b.raw=current(b)
    return b
  end)
  local function store(b,raw)
    if b.ro then operational("attempt to write a readonly database") end
    local h=handle(b)
    local st=check(h:prepare(b.update))
    local ok,err=st:run({raw,b.row,b.raw},3,"b.b")
    st:close()
    check(ok,err)
    local _,rows=check(h:exec("SELECT changes()",{},0))
    if rows[1][1]~=1 then operational("query aborted") end
    b.raw=raw
  end
  ns.close=m("",0,function(b) b.cx=nil return N end)
  ns.__enter__=m("",0,function(b) handle(b) return b end)
  ns.__exit__=m("type value traceback",3,function(b) handle(b) b.cx=nil return false end)
  ns.tell=m("",0,function(b) handle(b) return b.pos end)
  ns.__len__=m("",0,function(b) handle(b) return #b.raw end)
  ns.seek=m("offset origin",1,function(b,n,origin)
    handle(b)
    n=P.index(n)
    origin=P.index(H.optional(origin,0))
    local base=({[0]=0,b.pos,#b.raw})[origin]
    if not base then P.fail("ValueError","'origin' should be os.SEEK_SET, os.SEEK_CUR, or os.SEEK_END") end
    if n>2147483647-base then P.fail("OverflowError","seek offset results in overflow") end
    if n+base<0 or n+base>#b.raw then P.fail("ValueError","offset out of blob range") end
    b.pos=n+base
    return N
  end,"Blob.seek")
  ns.read=m("length",0,function(b,n)
    n=P.index(H.optional(n,-1))
    local raw=current(b)
    local last=n<0 and #raw or math.min(n,#raw-b.pos)+b.pos
    local result=raw:sub(b.pos+1,last)
    b.pos=last
    return P.bytes(result)
  end,"Blob.read")
  ns.write=m("data",1,function(b,v)
    local bytes=P.buffer(v)
    local raw=current(b)
    local last=b.pos+#bytes
    if last>#raw then P.fail("ValueError","data longer than blob length") end
    store(b,raw:sub(1,b.pos)..bytes..raw:sub(last+1))
    b.pos=last
    return N
  end,"Blob.write")
  ns.__iter__=m("",0,function() P.fail("TypeError","'sqlite3.Blob' object is not iterable") end)
  ns.__delitem__=m("key",1,function() P.fail("TypeError","Blob doesn't support item deletion") end)
  local function index(key)
    if P.kind(key)=="slice" then return key end
    if not P.ints.isint(key) and type(key)~="boolean" and not P.special(key,"__index__") then
      P.fail("TypeError","Blob indices must be integers")
    end
    return key
  end
  ns.__getitem__=m("key",1,function(b,key) return P.get(P.bytes(current(b)),index(key)) end)
  ns.__setitem__=m("key value",2,function(b,key,v)
    local buf=P.bytearray(current(b))
    index(key)
    if P.kind(key)=="slice" then
      local bytes=P.buffer(v)
      if #bytes~=P.length(P.get(buf,key)) then P.fail("IndexError","Blob slice assignment is wrong size") end
      v=P.bytes(bytes)
    else
      key=P.index(key)
      if key< -#b.raw or key>=#b.raw then P.fail("IndexError","Blob index out of range") end
      v=P.wide_index(v)
      if P.ints.negative(v) or P.ints.cmp(v,255)>0 then P.fail("ValueError","byte must be in range(0, 256)") end
    end
    P.set(buf,key,v)
    store(b,P.buffer(buf))
    return N
  end)
end
