-- SPDX-License-Identifier: MIT
-- Python imports gzip for gzip headers, compressed streams and file access.
local helpers = R.need("python/mod/native-helpers")
local codec = require("dgzc")
local checkPositional = helpers.checkPositional
local defineDictClass = helpers.defineDictClass
local raiseConstructed = helpers.raiseConstructed
local trim = R.need("trim")
local skip = R.need("python/stream_skip")
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local io = P.import_name("io",nil,0)
  G.BadGzipFile = P.class("BadGzipFile",{P.builtins.OSError},{__module__="gzip"})
  G.READ,G.WRITE="rb","wb"
  local N=P.none
  local ns={__module__="gzip"}
  G.GzipFile=defineDictClass(P, "GzipFile",{P.Binary},ns)
  for _,key in ipairs({"fileno","readable","writable","seekable"}) do
    ns[key]=P.native_method(function(a,k)
      checkPositional(P, a, k, 1)
      if key=="fileno" then return H.method(a[1].attrs.fileobj,"fileno") end
      return key=="seekable" or a[1].stream[key]
    end)
  end
  ns.seek=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","offset","whence"})
    if v.offset==nil then P.missing_arguments(v, {"offset"}, 1) end
    return P.call(P.attr(P.Binary,"seek"),{v.self,v.offset,H.optional(v.whence,0)},{})
  end)
  ns.peek=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","n"})
    if v.n~=nil then P.index(v.n) end
    local s=a[1].stream
    if s.closed then P.fail("ValueError","I/O operation on closed file") end
    if not s.readable then P.fail("OSError","not readable") end
    if s.at>#s.buf then s.buf,s.at=s.pull(),1 end
    return P.bytes(s.buf:sub(s.at))
  end)
  local function timestamp(x)
    if x==nil or x==N then return os.time() end
    local n=H.call(P.builtins.int,x)
    if n<0 or n>0xffffffff then
      P.fail("OverflowError", "the modification time does not fit in the header")
    end
    return n
  end
  local function header(s,mtime)
    return s:sub(1,4)..string.pack("<I4",mtime)..s:sub(9,9)..string.char(255)..s:sub(11)
  end
  local function compression(x)
    local level=x==nil and 9 or P.index(x)
    if level < -1 or level > 9 then P.fail("ValueError","invalid compression level") end
    return level
  end
  G.compress=P.native(function(a,k)
    local v=P.bind_slots(a,k,2,{data=1,compresslevel=2,mtime=3})
    local raw,level,mtime=P.buffer(v[1]),compression(v[2]),timestamp(v[3])
    local ctx=codec.new("c",level)
    local head=ctx:feed(raw)
    local result=head..ctx:finish()
    ctx:close()
    return P.bytes(header(result,mtime))
  end)
  -- What the codec found wrong: damage in the compressed data itself is zlib's error.
  local own={["trailing data after the last gzip member"]="Not a gzipped file",["incorrect header check"]="Not a gzipped file",
    ["unknown compression method"]="Unknown compression method",["incorrect data check"]="CRC check failed",
    ["incorrect length check"]="Incorrect length of data produced"}
  local function bad(why,msg)
    if why~="data" or own[msg] then raiseConstructed(P,H,G.BadGzipFile,own[msg] or "Not a gzipped file") end
    if msg:find("memory") then P.fail("MemoryError",msg) end
    raiseConstructed(P,H,P.attr(P.import_module("zlib",0),"error"),"Error -3 while decompressing data: "..msg)
  end
  G.decompress=P.native(function(a,k)
    local raw=P.buffer(P.bind_slots(a,k,1,{data=1})[1])
    if raw=="" then return P.bytes("") end
    local ctx=codec.new("d")
    local result,why,msg=ctx:feed(raw)
    local done=result and ctx:finish()
    ctx:close()
    if not result then bad(why,msg) end
    if not done then P.fail("EOFError","truncated gzip stream") end
    return P.bytes(result)
  end)
  ns.read1=P.native_method(function(a)
    local n=P.index(a[2] or -1)
    return H.method(a[1],"read",n<0 and 8192 or n)
  end)
  ns.seekable=P.native_method(function() return true end)
  ns.rewind=P.native_method(function(a)
    H.method(a[1],"seek",0)
    return N
  end)
  local function parseOpenMode(a)
    local name,mode=a[1],a[2]
    if mode==nil or mode==N then mode="rb" end
    if type(mode)~="string" then P.fail("TypeError", P.must_be("mode","str",mode)) end
    local base,flag = mode:match("^([rwax])([bt]?)$")
    if not base then P.fail("ValueError","invalid mode: "..P.repr(mode)) end
    local text = {a[4],a[5],a[6]}
    if flag ~= "t" then
      local names = {"encoding","errors","newline"}
      for i=1,3 do
        if text[i] ~= nil and text[i] ~= P.none then
          P.fail("ValueError","Argument '"..names[i].."' not supported in binary mode")
        end
      end
    end
    if flag=="t" then
      if text[1]~=nil and text[1]~=N then
        if type(text[1])~="string" then
          P.fail("TypeError", P.must_be("open() argument 'encoding'","str or None",text[1]))
        end
        if text[1]:lower()~="ascii" and not text[1]:lower():match("^utf[-_]?8$") then P.fail("LookupError","unknown encoding: "..text[1]) end
      end
      if text[2]~=nil and text[2]~=N and type(text[2])~="string" then
        P.fail("TypeError", P.must_be("open() argument 'errors'","str or None",text[2]))
      end
      local nl=text[3]
      if nl~=nil and nl~=N and nl~="" and nl~="\n" and nl~="\r" and nl~="\r\n" then
        P.fail("ValueError", "illegal newline value: "..P.repr(nl))
      end
    end
    return name,base,flag,text
  end

  local function installStreamMethods(s,obj,file,own,ctx,reading,name,mtime)
    local pos=0
    local done,started = false,false
    function s.pull()
      while not done do
        local block = P.buffer(H.method(file,"read",8192))
        if block == "" then
          done = true
          if started and not ctx:finish() then P.fail("EOFError","truncated gzip stream") end
        else
          if not started and #block>=8 then obj.attrs.mtime=string.unpack("<I4",block,5) end
          started = true
          local raw,why,msg = ctx:feed(block)
          if not raw then bad(why,msg) end
          if raw ~= "" then
            pos=pos+#raw
            return raw
          end
        end
      end
      return ""
    end
    local function emit(block)
      if not started and #block>=10 then
        block=header(block,mtime)
        local filename=type(name)=="string" and trim.after(name,"/")
        if filename and not filename:find("[^%g ]") then
          filename=filename:gsub("%.gz$","")
          if filename~="" then block=block:sub(1,3).."\8"..block:sub(5,10)..filename.."\0"..block:sub(11) end
        end
        started=true
      end
      H.method(file,"write",P.bytes(block))
    end
    function s.push(raw)
      emit(ctx:feed(raw))
      pos=pos+#raw
    end
    function s.tell() return pos-(#s.buf-s.at+1) end
    function s.seek(n,origin)
      if reading then
        if origin=="end" then
          while s.pull()~="" do end
          s.buf,s.at="",1
          n=pos+n
        end
        n=math.max(n,0)
        if n<s.tell() then
          H.method(file,"seek",0)
          ctx:close()
          ctx=codec.new("d")
          pos,started,done,s.buf,s.at=0,false,false,"",1
        end
        return skip(s,n)
      else
        if origin=="end" or n<pos then P.fail("OSError","invalid seek") end
        while pos<n do s.push(("\0"):rep(math.min(65536,n-pos))) end
      end
      return s.tell()
    end
    function s.close()
      if not reading then emit(ctx:finish()) end
      ctx:close()
      if own then H.method(file,"close") end
      obj.attrs.fileobj=N
    end
  end

  local function open(a,file,mtime)
    local name,base,flag,text=parseOpenMode(a)
    local reading = base == "r"
    local level=reading and 9 or compression(a[3])
    if not reading then mtime=timestamp(mtime) end
    local own=file==nil or file==N
    if own then
      name=H.method(P.import_module("os",0),"fspath",name)
      file=H.call(P.builtins.open,H.method(P.import_module("os",0),"fsdecode",name),base.."b")
    elseif name==nil or name==N then
      name=H.get(file,"name")
      if type(name)~="string" and P.kind(name)~="bytes" then name="" end
    end
    local ctx=codec.new(reading and "d" or "c",level)
    local s={name=name,mode=reading and "rb" or "wb",binary=true,readable=reading,writable=not reading}
    if type(file)=="table" and file.stream then s.fd=file.stream.fd end
    local obj=P.stream(s,G.GzipFile)
    obj.attrs.fileobj,obj.attrs.mtime=file,N
    obj.attrs.myfileobj=own and file or N
    installStreamMethods(s,obj,file,own,ctx,reading,name,mtime)
    if flag == "t" then
      return H.method(io,"TextIOWrapper",obj,text[1] or P.none,text[2] or P.none,text[3] or P.none)
    end
    return obj
  end
  G.GzipFile.constructor=P.native(function(a,k)
    local v=P.bind_slots(a,k,5,{filename=1,mode=2,compresslevel=3,fileobj=4,mtime=5})
    if type(v[2])=="string" and v[2]:find("t") then P.fail("ValueError","invalid mode: "..P.repr(v[2])) end
    if (v[2]==nil or v[2]==N) and v[4]~=nil and v[4]~=N then
      local mode=H.get(v[4],"mode")
      if type(mode)=="string" and mode:match("^[wax]") then
        H.method(P.import_module("warnings",0),"warn","GzipFile was opened for writing without specifying a mode",P.builtins.FutureWarning)
        v[2]=mode:sub(1,1).."b"
      end
    end
    return open({v[1],v[2],v[3]},v[4],v[5])
  end)
  G.open=P.native(function(a,k)
    local v=P.bind_slots(a,k,6,{filename=1,mode=2,compresslevel=3,encoding=4,errors=5,newline=6})
    if v[1]==nil then P.bad_call(v, nil, 1) end
    if H.get(v[1],"read")~=N or H.get(v[1],"write")~=N then
      local file=v[1]
      v[1]=N
      return open(v,file)
    end
    return open(v)
  end)
end
M.entry=R.need("python/gzip_command")
return M
