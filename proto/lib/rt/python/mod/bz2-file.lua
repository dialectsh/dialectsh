-- SPDX-License-Identifier: MIT
-- bz2.BZ2File and bz2.open (installed by bz2.lua). Reading follows CPython's _compression.DecompressReader: one
-- stream after another, what follows them and is none ignored, a refill of
-- _compression.BUFFER_SIZE raw bytes, a seek backwards by decompressing again from the start. libbzip2 runs in process
-- (core/mod_bz2.c); at most CHUNK decompressed bytes are made per refill, so a small bomb never fills memory.
local dbz2 = require("dbz2")
local skip = R.need("python/stream_skip")
local CHUNK = 65536
local M = {}
-- What follows a stream: DATA from the next one on, or "" when there is none. READ gives more, "" at the end. Zero bytes
-- are padding. Other bytes are ignored, as CPython does, but not a stream with damage in its first bytes, which it
-- ignores too, so that the data is lost: one has "BZh", a digit and then the mark of a block or of its end. The mark
-- may stand further ahead, when bytes before it became zero.
function M.following(data,read)
  while true do
    if data:byte() == 0 then data = data:sub(data:find("[^%z]") or #data+1) end
    if #data >= 10 then break end
    local more = read()
    if more == "" then break end
    data = data..more
  end
  local head = data:sub(1,10)
  if data:find("^BZh[1-9]") or #data < 4 and ("BZh"):sub(1,#data) == data
    or head:find("1AY&SY",1,true) or head:find("\x17rE8P\x90",1,true) then return data end
  return ""
end
function M.install(P,G,H)
  local io = P.import_module("io",0)
  local compression = P.import_module("_compression",0)
  local N,fail,B = P.none,P.fail,P.builtins
  local function unsupported(msg) P.raise(P.make_exception(P.UnsupportedOperation,{msg})) end
  local function checked(out,kind,msg)
    if out == nil then fail(kind,msg ~= "" and msg or nil) end
    return out
  end
  local ns = {__module__="bz2"}
  G.BZ2File = P.class("BZ2File",{P.Binary},ns)
  local function stream(obj)
    local s = type(obj) == "table" and obj.stream
    if not s then fail("TypeError", P.wrong_receiver("close","BZ2File",obj)) end
    if s.closed then fail("ValueError","I/O operation on closed file") end
    return s
  end
  ns.name = P.call(B.property,{P.native(function(a) return P.attr(stream(a[1]).fp,"name") end)},{})
  ns.fileno = P.native_method(function(a,k)
    H.bind(a,k,{"self"})
    return H.method(stream(a[1]).fp,"fileno")
  end)
  ns.seekable = P.native_method(function(a,k)
    H.bind(a,k,{"self"})
    local s = stream(a[1])
    return s.readable and P.truth(H.method(s.fp,"seekable"))
  end)
  local function reading(s)
    if not s.readable then unsupported("File not open for reading") end
    return s
  end
  ns.peek = P.native_method(function(a,k)
    local v = H.bind(a,k,{"self","n"})
    if v.n ~= nil then P.index(v.n) end
    local s = reading(stream(a[1]))
    if s.at > #s.buf then s.buf,s.at = s.pull(),1 end
    return P.bytes(s.buf:sub(s.at))
  end)
  -- read: whole refills at a time (the generic stream reads a sized read byte by byte)
  ns.read = P.native_method(function(a,k)
    local v = H.bind(a,k,{"self","size"})
    local size = (v.size == nil or v.size == N) and -1 or P.index(v.size)
    local s = reading(stream(a[1]))
    local parts = {s.buf:sub(s.at,size >= 0 and s.at+size-1 or -1)}
    s.at = s.at+#parts[1]
    local need = size-#parts[1]
    while size < 0 or need > 0 do
      local chunk = s.pull()
      if chunk == "" then break end
      if size >= 0 and #chunk > need then s.buf,s.at,chunk = chunk,need+1,chunk:sub(1,need) end
      parts[#parts+1] = chunk
      need = need-#chunk
    end
    return P.bytes(table.concat(parts))
  end)
  -- read1: what one refill gives (or what the buffer holds), at most size bytes
  ns.read1 = P.native_method(function(a,k)
    local v = H.bind(a,k,{"self","size"})
    local size = v.size == nil and -1 or P.index(v.size)
    local s = reading(stream(a[1]))
    if size < 0 then size = P.index(P.attr(io,"DEFAULT_BUFFER_SIZE")) end
    if size == 0 then return P.bytes("") end
    if s.at > #s.buf then s.buf,s.at = s.pull(),1 end
    local out = s.buf:sub(s.at,s.at+size-1)
    s.at = s.at+#out
    return P.bytes(out)
  end)
  local function readinto(a,k)
    local v = H.bind(a,k,{"self","b"})
    local target = P.payload(v.b)
    if P.kind(target) ~= "bytearray" and not P.is_memoryview(target) then
      fail("TypeError", "a read-write bytes-like object is required, not '"..P.type_name(target).."'")
    end
    local raw = P.buffer(H.method(a[1],"read",H.call(B.len,target)))
    for i = 1,#raw do P.set(target,i-1,raw:byte(i)) end
    return #raw
  end
  ns.readinto,ns.readinto1 = P.native_method(readinto),P.native_method(readinto)
  -- BZ2File's readline and readlines take an int (or an __index__), never None
  for _,key in ipairs({"readline","readlines"}) do
    local base = P.attr(P.Binary,key)
    ns[key] = P.native_method(function(a,k)
      local v = H.bind(a,k,{"self","size"})
      if v.size == N then fail("TypeError","Integer argument expected") end
      return P.call(base,{v.self,v.size == nil and -1 or P.index(v.size)},{})
    end)
  end
  ns.seek = P.native_method(function(a,k)
    local v = H.bind(a,k,{"self","offset","whence"})
    if v.offset == nil then P.missing_arguments(v, {"offset"}, 1) end
    local s = stream(v.self)
    local offset,whence = P.index(v.offset),v.whence == nil and 0 or P.index(v.whence)
    if not s.readable then unsupported("Seeking is only supported on files open for reading") end
    if not P.truth(H.method(s.fp,"seekable")) then unsupported("The underlying file object does not support seeking") end
    if whence == 1 then offset = s.tell()+offset
    elseif whence == 2 then offset = s.size()+offset
    elseif whence ~= 0 then fail("ValueError","Invalid value for whence: "..whence) end
    return s.seek(offset)
  end)

  local function install_reader(s)
    local fp,pos,d,done = s.fp,0,checked(dbz2.decompressor()),false
    local function raw()
      return P.buffer(H.method(fp,"read",P.attr(compression,"BUFFER_SIZE")))
    end
    function s.pull()
      while not done do
        local eof,needs,unused = d:state()
        local data
        if eof then
          local block = M.following(unused,raw)
          if block == "" then break end
          d = checked(dbz2.decompressor())
          data = checked(d:decompress(block,CHUNK))
        else
          local block = ""
          if needs then
            block = raw()
            if block == "" then fail("EOFError","Compressed file ended before the end-of-stream marker was reached") end
          end
          data = checked(d:decompress(block,CHUNK))
        end
        if data ~= "" then
          pos = pos+#data
          return data
        end
      end
      done = true
      return ""
    end
    function s.tell() return pos-(#s.buf-s.at+1) end
    function s.size()
      s.buf,s.at = "",1
      while s.pull() ~= "" do end
      return pos
    end
    function s.seek(offset)
      if offset < s.tell() then
        H.method(fp,"seek",0)
        d,pos,done,s.buf,s.at = checked(dbz2.decompressor()),0,false,"",1
      end
      return skip(s,offset)
    end
  end
  local function install_writer(s,level)
    local fp,pos,c = s.fp,0,checked(dbz2.compressor(level))
    function s.push(data)
      H.method(fp,"write",P.bytes(checked(c:compress(data))))
      pos = pos+#data
    end
    function s.tell() return pos end
    s.finish = function() H.method(fp,"write",P.bytes(checked(c:flush()))) end
  end

  local MODES = {[""]="r",r="r",rb="r",w="w",wb="w",x="x",xb="x",a="a",ab="a"}
  local function make(a,k)
    if #a > 2 then fail("TypeError","BZ2File.__init__() takes from 2 to 3 positional arguments but "..(#a+1).." were given") end
    local v = H.bind(a,k,{"filename","mode","compresslevel"})
    if v.filename == nil then P.missing_arguments(v, {"filename"}, 1) end
    local level = v.compresslevel == nil and 9 or P.index(v.compresslevel)
    if level < 1 or level > 9 then fail("ValueError","compresslevel must be between 1 and 9") end
    local mode = H.optional(v.mode,"r")
    local base = type(mode) == "string" and MODES[mode]
    if not base then fail("ValueError","Invalid mode: "..P.repr(mode)) end
    local file,own = v.filename,false
    if type(file) == "string" or P.kind(file) == "bytes" or H.get(file,"__fspath__") ~= N then
      file,own = H.call(B.open,file,base.."b"),true
    elseif H.get(file,"read") == N and H.get(file,"write") == N then
      fail("TypeError","filename must be a str, bytes, file or PathLike object")
    end
    local r = base == "r"
    local s = {mode=r and "rb" or "wb",binary=true,readable=r,writable=not r,fp=file}
    if r then install_reader(s) else install_writer(s,level) end
    function s.close()
      local ok,err = pcall(function() if s.finish then s.finish() end end)
      if own then H.method(file,"close") end
      if not ok then error(err,0) end
    end
    return P.stream(s,G.BZ2File)
  end
  G.BZ2File.constructor = P.native(make)
  G.open = P.native(function(a,k)
    local v = H.bind(a,k,{"filename","mode","compresslevel","encoding","errors","newline"})
    local mode = H.optional(v.mode,"rb")
    if type(mode) ~= "string" then fail("TypeError", P.must_be("open() argument 'mode'","str",mode)) end
    local text = {H.optional(v.encoding,N),H.optional(v.errors,N),H.optional(v.newline,N)}
    if mode:find("t",1,true) then
      if mode:find("b",1,true) then fail("ValueError","Invalid mode: "..P.repr(mode)) end
    else
      for i,key in ipairs({"encoding","errors","newline"}) do
        if text[i] ~= N then fail("ValueError","Argument '"..key.."' not supported in binary mode") end
      end
    end
    local kw = {{"compresslevel",H.optional(v.compresslevel,9)}}
    local file = P.call(G.BZ2File,{v.filename,(mode:gsub("t",""))},kw)
    if not mode:find("t",1,true) then return file end
    return H.method(io,"TextIOWrapper",file,table.unpack(text))
  end)
end
return M
