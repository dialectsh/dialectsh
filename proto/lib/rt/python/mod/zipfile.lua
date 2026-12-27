-- SPDX-License-Identifier: MIT
-- Python imports zipfile for ZIP member lookup, writing and extraction.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local raiseConstructed = helpers.raiseConstructed
local STORED, DEFLATED = 0, 8
local UTF8_FLAG = 2048
local CENTRAL_HEADER_SIZE, LOCAL_HEADER_SIZE = 46, 30
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local A=R.need("python/archive")(P)
  local z=P.import_module("zlib",0)
  local os=P.import_module("os",0)
  local path=P.attr(os,"path")
  local ns={}
  G.ZIP_STORED,G.ZIP_DEFLATED=STORED,DEFLATED
  G.BadZipFile=P.class("BadZipFile",{P.builtins.Exception},{})
  G.ZipFile=H.class("ZipFile",ns)
  local function bad() raiseConstructed(P,H,G.BadZipFile,"invalid ZIP archive") end
  local function method(n)
    if n~=STORED and n~=DEFLATED then P.fail("NotImplementedError","ZIP compression method") end
    return n
  end
  local function crc(data) return H.method(z,"crc32",P.bytes(data)) end
  local function encode(entries)
    local body,central,offset={},{},0
    for i,e in ipairs(entries) do
      local data,name=e.data,e.name
      local packed=data
      if e.method==DEFLATED then packed=P.buffer(H.method(z,"compress",P.bytes(data),e.level,-15)) end
      if #name>65535 or offset>0xffffffff then P.fail("OverflowError","ZIP64 required") end
      -- Require ZIP 2.0 and use the DOS epoch (1980-01-01 at midnight).
      local common=string.pack("<I2I2I2I2I2I4I4I4I2I2",
        20,UTF8_FLAG,e.method,
        0,33,
        crc(data),#packed,#data,
        #name,0)
      body[i]="PK\3\4"..common..name..packed
      -- The creator field identifies Unix and ZIP 2.0.
      local creator=string.pack("<I2",788)
      local attributes=string.pack("<I2I2I2I4I4",
        0,0,0,
        e.dir and 16 or 0,offset)
      central[i]="PK\1\2"..creator..common..attributes..name
      offset=offset+#body[i]
    end
    local index=table.concat(central)
    if #entries>65535 or offset>0xffffffff or #index>0xffffffff then P.fail("OverflowError","ZIP64 required") end
    local tail=string.pack("<I2I2I2I2I4I4I2",
      0,0,#entries,#entries,
      #index,offset,0)
    return table.concat(body)..index.."PK\5\6"..tail
  end
  local cp437={}
  local upper="ÇüéâäàåçêëèïîìÄÅÉæÆôöòûùÿÖÜ¢£¥₧ƒ"
    .."áíóúñÑªº¿⌐¬½¼¡«»░▒▓│┤╡╢╖╕╣║╗╝╜╛┐"
    .."└┴┬├─┼╞╟╚╔╩╦╠═╬╧╨╤╥╙╘╒╓╫╪┘┌█▄▌▐▀"
    .."αßΓπΣσµτΦΘΩδ∞φε∩≡±≥≤⌠⌡÷≈°∙·√ⁿ²■ "
  local index=128
  for c in upper:gmatch(utf8.charpattern) do
    cp437[string.char(index)]=c
    index=index+1
  end
  local function decode(s)
    local pos=s:match(".*()PK\5\6")
    if not pos or pos+21>#s then bad() end
    local count,length,offset=string.unpack("<I2I4I4",s,pos+10)
    if length+offset~=pos-1 then bad() end
    local entries={}
    local i=offset+1
    for j=1,count do
      if i+CENTRAL_HEADER_SIZE>pos or s:sub(i,i+3)~="PK\1\2" then bad() end
      local flags,kind=string.unpack("<I2I2",s,i+8)
      if flags&1~=0 then P.fail("NotImplementedError","encrypted archive") end
      method(kind)
      local check,size,full,nameLength,extraLength,commentLength=string.unpack("<I4I4I4I2I2I2",s,i+16)
      local at=string.unpack("<I4",s,i+42)+1
      local nameStart=i+CENTRAL_HEADER_SIZE
      local name=s:sub(nameStart,nameStart+nameLength-1)
      if at+LOCAL_HEADER_SIZE-1>offset or s:sub(at,at+3)~="PK\3\4" or name:find("%z") then bad() end
      local localNameLength,localExtraLength=string.unpack("<I2I2",s,at+26)
      local localNameStart=at+LOCAL_HEADER_SIZE
      if s:sub(localNameStart,localNameStart+localNameLength-1)~=name then bad() end
      if flags&UTF8_FLAG~=0 then name=P.codec.decode(name,"utf-8","strict")
      else name=name:gsub("[\128-\255]",cp437) end
      local start=localNameStart+localNameLength+localExtraLength
      if start+size-1>offset then bad() end
      local data=s:sub(start,start+size-1)
      if kind==DEFLATED then data=P.buffer(H.method(z,"decompress",P.bytes(data),-15)) end
      if full~=#data or crc(data)~=check then bad() end
      entries[j]={name=name,data=data,dir=name:sub(-1)=="/",method=kind}
      i=nameStart+nameLength+extraLength+commentLength
    end
    if i~=pos then bad() end
    return entries
  end
  G.ZipFile.constructor=P.native(function(a,k)
    local v=H.bind(a,k,{"file","mode","compression","allowZip64","compresslevel"})
    local mode=H.optional(v.mode,"r")
    if mode~="r" and mode~="w" and mode~="x" then P.fail("ValueError","unsupported ZIP mode") end
    local obj=P.instance(G.ZipFile)
    obj.method=method(P.index(H.optional(v.compression,STORED)))
    obj.level=v.compresslevel==P.none and -1 or P.index(H.optional(v.compresslevel,-1))
    if obj.level< -1 or obj.level>9 then P.fail("ValueError","invalid compression level") end
    obj.attrs.mode=mode
    -- (byname: the last entry of a name, for read())
    obj.entries,obj.byname={},{}
    local stream=type(v.file)=="table" and v.file.stream
    if mode=="r" then
      if stream then H.method(v.file,"seek",0) end
      obj.entries=decode(stream and P.buffer(H.method(v.file,"read")) or A.read(v.file))
      for _,e in ipairs(obj.entries) do obj.byname[e.name]=e end
    else
      obj.owned=not stream
      obj.file=stream and v.file or H.call(P.builtins.open,v.file,mode.."b")
    end
    return obj
  end)
  ns.__enter__=P.native_method(function(a) return a[1] end)
  ns.close=P.native_method(function(a,k)
    checkPositional(P, a, k, 1)
    local t=a[1]
    local file=t.file
    t.closed,t.file=true,nil
    if file then
      local ok,err=pcall(function()
        H.method(file,"write",P.bytes(encode(t.entries)))
      end)
      if t.owned then H.method(file,"close") end
      if not ok then error(err,0) end
    end
    return P.none
  end)
  ns.__exit__=P.native_method(function(a) return H.method(a[1],"close") end)
  ns.namelist=P.native_method(function(a)
    local out={}
    for i,e in ipairs(a[1].entries) do out[i]=e.name end
    return P.list(out)
  end)
  local function append(t,name,data,kind,level)
    if not t.file then P.fail("ValueError","archive is not writable") end
    if type(name)~="string" or name=="" or name:find("%z") then P.fail("ValueError","invalid ZIP name") end
    local dir=name:sub(-1)=="/"
    if kind==nil or kind==P.none then kind=t.method end
    if level==nil or level==P.none then level=t.level end
    kind,level=method(P.index(kind)),P.index(level)
    if level< -1 or level>9 then P.fail("ValueError","invalid compression level") end
    local e={name=name,data=data,dir=dir,method=dir and STORED or kind,level=level}
    t.entries[#t.entries+1],t.byname[name]=e,e
    return P.none
  end
  ns.writestr=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","zinfo_or_arcname","data","compress_type","compresslevel"})
    local data=type(v.data)=="string" and v.data or P.buffer(v.data)
    return append(a[1],v.zinfo_or_arcname,data,v.compress_type,v.compresslevel)
  end)
  ns.write=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","filename","arcname","compress_type","compresslevel"})
    local arc=v.arcname
    if arc==nil or arc==P.none then arc=v.filename end
    local name=H.method(path,"normpath",arc):gsub("^/+","")
    local dir=H.method(path,"isdir",v.filename)
    local data=dir and "" or A.read(v.filename)
    return append(a[1],dir and name.."/" or name,data,v.compress_type,v.compresslevel)
  end)
  ns.read=P.native_method(function(a)
    if a[1].closed then P.fail("ValueError", "Attempt to use ZIP archive that was already closed") end
    local entry=a[2]~=nil and a[1].byname[a[2]]
    if entry then return P.bytes(entry.data) end
    P.fail("KeyError",a[2])
  end)
  ns.extractall=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","path"})
    if a[1].closed then P.fail("ValueError", "Attempt to use ZIP archive that was already closed") end
    return A.extract(a[1].entries,v.path or ".")
  end)
  G.is_zipfile=P.native(function(a,k)
    checkPositional(P, a, k, 1)
    local ok,err=pcall(H.call,G.ZipFile,a[1])
    if not ok and not P.is_exception(err) then error(err,0) end
    return ok
  end)
end
return M
