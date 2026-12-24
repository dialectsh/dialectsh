-- SPDX-License-Identifier: MIT
-- Python imports dbm.dumb for file-backed dictionary storage.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local osmod=P.import_module("os",0)
  local paths=P.import_module("os.path",0)
  local ns={__module__="dbm.dumb"}
  local cls=P.class("_Database",{},ns)
  G.error=B.OSError
  local function bytes(x)
    if type(x)=="string" then return P.bytes(x) end
    if P.kind(x)=="bytes" then return x end
    P.fail("TypeError","keys and values must be bytes or strings")
  end
  local function data(x,write)
    if not x.items then P.fail("OSError","DBM object has already been closed") end
    if write and x.readonly then P.fail("OSError","The database is opened for reading only") end
    return x.items
  end
  local function sync(x)
    local items=data(x)
    if not x.dirty then return N end
    local index,blocks,pos={},{},0
    for key in P.iter(items) do
      local v=P.buffer(P.get(items,key))
      local pad=(-pos)%512
      pos=pos+pad
      blocks[#blocks+1]=string.rep("\0",pad)..v
      index[#index+1]=string.format("%s, (%d, %d)\n",P.repr(key):sub(2),pos,#v)
      pos=pos+#v
    end
    for _,ext in ipairs({"dat","dir"}) do
      local h=x.files[ext]
      H.method(h,"seek",0)
      H.method(h,"truncate",0)
      H.method(h,"write",P.bytes(table.concat(ext=="dat" and blocks or index)))
    end
    x.dirty=false
    return N
  end
  local function close(x)
    if not x.items then return N end
    local ok,err=pcall(sync,x)
    x.items=nil
    for _,h in pairs(x.files) do H.method(h,"close") end
    if not ok then error(err,0) end
    return N
  end
  for key,fn in pairs({sync=sync,close=close}) do
    ns[key]=nativeMethod(function(a,k)
      checkPositional(P, a, k, 1)
      return fn(a[1])
    end)
  end
  ns.__exit__=nativeMethod(function(a) return close(a[1]) end)
  ns.__enter__=nativeMethod(function(a)
    data(a[1])
    return a[1]
  end)
  ns.__len__=nativeMethod(function(a) return P.length(data(a[1])) end)
  ns.__iter__=nativeMethod(function(a) return H.call(B.iter,data(a[1])) end)
  ns.keys=nativeMethod(function(a) return H.call(B.list,data(a[1])) end)
  ns.__contains__=nativeMethod(function(a) return P.has(data(a[1]),bytes(a[2])) end)
  ns.__getitem__=nativeMethod(function(a) return P.get(data(a[1]),bytes(a[2])) end)
  ns.get=nativeMethod(function(a) return H.method(data(a[1]),"get",bytes(a[2]),H.optional(a[3],N)) end)
  ns.__setitem__=nativeMethod(function(a)
    P.set(data(a[1],true),bytes(a[2]),bytes(a[3]))
    a[1].dirty=true
    return N
  end)
  ns.__delitem__=nativeMethod(function(a)
    P.delete(data(a[1],true),bytes(a[2]))
    a[1].dirty=true
    return N
  end)
  local function readkey(s)
    local out,i={},2
    while i<#s do
      local c=s:sub(i,i)
      if c=="\\" then
        i=i+1
        c=s:sub(i,i)
        if c=="x" then
          local n=tonumber(s:sub(i+1,i+2),16)
          if not n then P.fail("ValueError","invalid key") end
          c=string.char(n)
          i=i+2
        else c=({t="\t",r="\r",n="\n"})[c] or c end
      end
      out[#out+1]=c
      i=i+1
    end
    return P.bytes(table.concat(out))
  end
  G.open=P.native(function(a,k)
    local opts=H.bind(a,k,{"file","flag","mode"})
    if opts.file==nil then P.missing_arguments(opts, {"file"}, 1) end
    local flag=H.optional(opts.flag,"c")
    if flag~="c" and flag~="r" and flag~="n" and flag~="w" then P.fail("ValueError","invalid flag") end
    local mode=P.index(H.optional(opts.mode,438))
    local path=H.method(osmod,"fsdecode",opts.file)
    local x=P.instance(cls)
    x.items,x.readonly,x.files=P.dict(),flag=="r",{}
    local create=flag=="n" or flag=="c" and not H.method(paths,"exists",path..".dat")
    local guard <close> = setmetatable({},{__close=function(_,err)
      if err then
        for _,h in pairs(x.files) do H.method(h,"close") end
      end
    end})
    for _,ext in ipairs({"dat","dir"}) do
      local access=create and "w+b" or x.readonly and "rb" or "r+b"
      x.files[ext]=H.call(B.open,path.."."..ext,access)
    end
    if create then
      x.dirty=true
      sync(x)
      for _,ext in ipairs({".dat",".dir"}) do
        local permissions=P.attr(H.method(osmod,"stat",path..ext),"st_mode")
        H.method(osmod,"chmod",path..ext,permissions&mode&511)
      end
    else
      local function read(h) return P.buffer(H.method(h,"read")) end
      local raw=read(x.files.dat)
      for line in read(x.files.dir):gmatch("[^\r\n]+") do
        local key,pos,len=line:match("^(.+), %((%d+), (%d+)%)$")
        pos,len=tonumber(pos),tonumber(len)
        if not key or pos>#raw or len>#raw-pos then P.fail("ValueError","invalid database index") end
        P.set(x.items,readkey(key),P.bytes(raw:sub(pos+1,pos+len)))
      end
    end
    return x
  end)
end
return M
