-- SPDX-License-Identifier: MIT
-- Python imports tarfile for tar member decoding, extraction and archive writing.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local CHECKSUM_SPACES = 8 * string.byte(" ")
local POSIX_MAGIC = "ustar\00000"
local GNU_MAGIC = "ustar  \0"
local BLOCK_SIZE = 512
local RECORD_SIZE = 10240
local MAX_SPARSE_EXPANDED_BYTES = 64*1024*1024
local USTAR_FORMAT,GNU_FORMAT,PAX_FORMAT = 0,1,2
local raiseConstructed = helpers.raiseConstructed
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local os = P.import_name("os",nil,0)
  local gzip = P.import_name("gzip",nil,0)
  local ns = {}
  G.USTAR_FORMAT,G.GNU_FORMAT,G.PAX_FORMAT,G.DEFAULT_FORMAT=USTAR_FORMAT,GNU_FORMAT,PAX_FORMAT,PAX_FORMAT
  G.GNUTYPE_LONGNAME,G.XHDTYPE=P.bytes("L"),P.bytes("x")
  G.SYMTYPE,G.LNKTYPE,G.REGTYPE,G.DIRTYPE=P.bytes("2"),P.bytes("1"),P.bytes("0"),P.bytes("5")
  G.AREGTYPE,G.CHRTYPE,G.BLKTYPE,G.FIFOTYPE=P.bytes("\0"),P.bytes("3"),P.bytes("4"),P.bytes("6")
  G.CONTTYPE,G.GNUTYPE_LONGLINK,G.GNUTYPE_SPARSE=P.bytes("7"),P.bytes("K"),P.bytes("S")
  G.XGLTYPE,G.SOLARIS_XHDTYPE=P.bytes("g"),P.bytes("X")
  G.ENCODING="utf-8"
  local exported={}
  for name in ([[TarFile TarInfo is_tarfile TarError ReadError CompressionError StreamError ExtractError HeaderError
    ENCODING USTAR_FORMAT GNU_FORMAT PAX_FORMAT DEFAULT_FORMAT open fully_trusted_filter data_filter tar_filter
    FilterError AbsoluteLinkError OutsideDestinationError SpecialFileError AbsolutePathError
    LinkOutsideDestinationError LinkFallbackError]]):gmatch("%S+") do exported[#exported+1]=name end
  G.__all__=P.list(exported)
  G.PAX_FIELDS=P.tuple({"path","linkpath","size","mtime","uid","gid","uname","gname"})
  G.PAX_NAME_FIELDS=H.call(P.builtins.set,P.tuple({"path","linkpath","uname","gname"}))
  G.PAX_NUMBER_FIELDS=P.dict()
  for _,key in ipairs({"mtime","ctime","atime"}) do P.set(G.PAX_NUMBER_FIELDS,key,P.builtins.float) end
  for _,key in ipairs({"uid","gid","size"}) do P.set(G.PAX_NUMBER_FIELDS,key,P.builtins.int) end
  G.NUL,G.BLOCKSIZE,G.RECORDSIZE=P.bytes("\0"),BLOCK_SIZE,RECORD_SIZE
  G.POSIX_MAGIC,G.GNU_MAGIC=P.bytes(POSIX_MAGIC),P.bytes(GNU_MAGIC)
  G.LENGTH_NAME,G.LENGTH_LINK,G.LENGTH_PREFIX=100,100,155
  G.TarError=P.class("TarError",{P.builtins.Exception},{})
  for _,key in ipairs({"ReadError","CompressionError","StreamError","ExtractError","HeaderError","FilterError"}) do
    G[key]=P.class(key,{G.TarError},{})
  end
  for _,key in ipairs({"InvalidHeaderError","EmptyHeaderError","TruncatedHeaderError","EOFHeaderError"}) do
    G[key]=P.class(key,{G.HeaderError},{})
  end
  for key,suffix in pairs({taropen="",gzopen="gz",bz2open="bz2",xzopen="xz"}) do
    ns[key]=P.native(function(a,k)
      local v=H.bind(a,k,{"name","mode","fileobj"},{preset=true,compresslevel=true,encoding=true,errors=true,ignore_zeros=true,stream=true})
      local opts={}
      if v.errors~=nil then opts[#opts+1]={"errors",v.errors} end
      if v.encoding~=nil then opts[#opts+1]={"encoding",v.encoding} end
      if v.ignore_zeros~=nil then opts[#opts+1]={"ignore_zeros",v.ignore_zeros} end
      if v.stream~=nil then opts[#opts+1]={"stream",v.stream} end
      if v.preset~=nil then opts[#opts+1]={"preset",v.preset} end
      if v.compresslevel~=nil then opts[#opts+1]={"compresslevel",v.compresslevel} end
      return P.call(G.open,{v.name,(v.mode or "r")..":"..suffix,v.fileobj},opts)
    end)
  end
  ns.__setattr__=P.native_method(function(a)
    if a[2]=="format" then
      if a[3]~=USTAR_FORMAT and a[3]~=GNU_FORMAT and a[3]~=PAX_FORMAT then P.fail("ValueError","invalid format") end
      a[1].attrs.format=a[3]
      return P.none
    end
    return P.write_attribute(a[1],a[2],a[3])
  end)
  G.TarFile = H.class("TarFile",ns)
  local A=R.need("python/archive")(P)
  local info={}
  local encode,global=R.need("python/tar_headers")(P,G,H,info,POSIX_MAGIC,GNU_MAGIC,BLOCK_SIZE,CHECKSUM_SPACES)
  info.__setattr__=P.native_method(function(a)
    a[1].attrs[a[2]]=a[3]
    return P.none
  end)
  G.TarInfo=H.class("TarInfo",info)
  G.TarInfo.constructor=P.native(function(a,k)
    local name=P.bind_slots(a,k,1,{name=1})[1] or ""
    local obj=P.instance(G.TarInfo)
    obj.attrs={devmajor=0,devminor=0,chksum=0,offset=0,offset_data=0,
      name=name,pax_headers=P.dict(),size=0,mode=420,uid=0,gid=0,mtime=0,type=G.REGTYPE,linkname="",uname="",gname=""}
    return obj
  end)
  info.isdir=P.native_method(function(a) return P.buffer(a[1].attrs.type)=="5" end)
  info.isfile=P.native_method(function(a)
    local tag=P.buffer(a[1].attrs.type)
    return tag=="0" or tag=="7" or tag=="\0" or tag=="S"
  end)
  info.isreg=info.isfile
  info.replace=P.native_method(function(a,k)
    local keys={name=true,mtime=true,mode=true,linkname=true,uid=true,gid=true,uname=true,gname=true,deep=true}
    local v=H.bind(a,k,{"self"},keys)
    local deep=H.enabled(v.deep)
    local obj=P.instance(a[1].cls)
    obj.data,obj.extents,obj.truncated=a[1].data,a[1].extents,a[1].truncated
    for key,value in pairs(a[1].attrs) do
      if v[key]~=nil then value=v[key]
      elseif deep and key=="pax_headers" then value=H.method(P.import_module("copy",0),"deepcopy",value) end
      obj.attrs[key]=value
    end
    return obj
  end)
  for key,tag in pairs({issym="2",islnk="1",isfifo="6",ischr="3",isblk="4",issparse="S"}) do
    info[key]=P.native_method(function(a) return P.buffer(a[1].attrs.type)==tag end)
  end
  info.get_info=P.native_method(function(a,k)
    P.bind_slots(a,k,1,{})
    local attrs=a[1].attrs
    local result=P.dict()
    for key in ("name mode uid gid size mtime chksum type linkname uname gname devmajor devminor"):gmatch("%w+") do
      P.set(result,key,attrs[key])
    end
    if attrs.mode~=P.none then P.set(result,"mode",P.index(attrs.mode) & 4095) end
    if H.method(a[1],"isdir") and attrs.name:sub(-1)~="/" then P.set(result,"name",attrs.name.."/") end
    return result
  end)
  info.tobuf=P.native_method(function(a,k)
    local v=P.bind_slots(a,k,4,{format=2,encoding=3,errors=4})
    local o=a[1].attrs
    return P.bytes(encode(o.name,o,o.size,H.method(a[1],"isdir"),H.optional(v[2],PAX_FORMAT),v[3],v[4]))
  end)
  local read=R.need("python/mod/tar-reader")(P,G,H,{
    blockSize=BLOCK_SIZE, sparseLimit=MAX_SPARSE_EXPANDED_BYTES,
    info=info, checksumSpaces=CHECKSUM_SPACES, posixMagic=POSIX_MAGIC,
  })
  local function checkEnd(t)
    if t.truncated then raiseConstructed(P,H,G.ReadError,"unexpected end of data") end
  end
  ns.next=P.native_method(function(a,k)
    checkPositional(P, a, k, 1)
    local t=a[1]
    if t.attrs.closed or t.attrs.mode~="r" then P.fail("OSError","archive is not readable") end
    t.cursor=(t.cursor or 0)+1
    local obj=t.members[t.cursor]
    if not obj then
      checkEnd(t)
      return P.none
    end
    local o=obj.attrs
    if t.pipe then t.position=math.max(t.position or 0,o.offset_data) end
    t.attrs.offset=obj.next_offset
    return obj
  end)
  local kinds={["0"]="-",["2"]="l",["3"]="c",["4"]="b",["5"]="d",["6"]="p"}
  local function owner(name,id)
    if name==P.none or name=="" then return P.show(id) end
    return name
  end
  local function details(m,kind)
    local mode="??????????"
    if m.mode~=P.none then
      local perms=H.method(P.import_module("stat",0),"filemode",m.mode)
      mode=(kinds[kind] or "?")..perms:sub(2)
    end
    local stamp="????-??-?? ??:??:??"
    if m.mtime~=P.none then
      local time=P.import_module("time",0)
      stamp=H.method(time,"strftime","%Y-%m-%d %H:%M:%S",H.method(time,"localtime",m.mtime))
    end
    local size=P.show(m.size)
    if kind=="3" or kind=="4" then size=(m.devmajor or 0)..","..(m.devminor or 0) end
    local ids=owner(m.uname,m.uid).."/"..owner(m.gname,m.gid)
    return mode.." "..ids.." "..string.rep(" ",math.max(0,10-#size))..size.." "..stamp.." "
  end
  ns.list=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","verbose","members"})
    local verbose=P.truth(H.optional(v.verbose,true))
    local entries=H.optional(v.members,P.none)
    if entries==P.none then entries=v.self end
    local output=P.attr(P.import_module("sys",0),"stdout")
    local encoding=H.get(output,"encoding")
    for item in P.iter(entries) do
      local m=item.attrs
      local kind=P.buffer(m.type)
      local line=m.name..(kind=="5" and "/" or "")
      if verbose then
        line=details(m,kind)..line
        if kind=="2" then line=line.." -> "..m.linkname
        elseif kind=="1" then line=line.." link to "..m.linkname end
      end
      if not utf8.len(line,1,-1,true) then line=P.codec.decode(line,v.self.attrs.encoding,"surrogateescape") end
      if encoding~=P.none then
        line=P.codec.decode(P.codec.encode(line,encoding,"backslashreplace"),encoding,"strict")
      end
      H.method(output,"write",line.." \n")
    end
    return P.none
  end)
  ns.getnames=P.native_method(function(a)
    checkEnd(a[1])
    local names={}
    for i,e in ipairs(a[1].members) do names[i]=e.attrs.name end
    return P.list(names)
  end)
  ns.getmembers=P.native_method(function(a)
    checkEnd(a[1])
    if a[1].pipe then a[1].position=math.maxinteger end
    return P.list(a[1].members or {})
  end)
  ns.__iter__=P.native_method(function(a)
    local t=a[1]
    if t.pipe then
      return P.iterator(function()
        local item=H.method(t,"next")
        if item~=P.none then return item end
      end)
    end
    if not t.truncated then return H.call(P.builtins.iter,P.list(t.members)) end
    local i=0
    return P.iterator(function()
      i=i+1
      if not t.members[i] then checkEnd(t) end
      return t.members[i]
    end)
  end)
  ns.getmember=P.native_method(function(a)
    checkEnd(a[1])
    local members=a[1].members or {}
    local name=H.method(a[2],"rstrip","/")
    for i=#members,1,-1 do
      if members[i].attrs.name==name then return members[i] end
    end
    P.fail("KeyError",a[2])
  end)
  R.need("python/tarmember")(P,G,H,ns,os)
  R.need("python/tarextract")(P,G,H,ns,os,A)
  ns.__enter__ = P.native_method(function(a)
    if a[1].attrs.closed then P.fail("OSError","archive is closed") end
    return a[1]
  end)
  local function write(t,raw)
    H.method(t.output,"write",P.bytes(raw))
    t.length = t.length+#raw
    t.attrs.offset=t.length
  end
  ns.close = P.native_method(function(a,k)
    checkPositional(P, a, k, 1)
    local t = a[1]
    t.attrs.closed=true
    if t.input then
      H.method(t.input,"close")
      t.input=nil
    end
    if t.output then
      write(t,string.rep("\0",2 * BLOCK_SIZE + (-(t.length + 2 * BLOCK_SIZE))%RECORD_SIZE))
      if not t.external then H.method(t.output,"close") end
      t.output = nil
    end
    return P.none
  end)
  ns.__exit__ = P.native_method(function(a)
    local t=a[1]
    if a[2]==P.none then return H.method(t,"close") end
    t.attrs.closed=true
    if t.input then
      H.method(t.input,"close")
      t.input=nil
    end
    if t.output and not t.external then H.method(t.output,"close") end
    t.output=nil
    return P.none
  end)
  ns.gettarinfo=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","name","arcname","fileobj"})
    if not v.self.output then P.fail("OSError","archive is not writable") end
    if v.fileobj~=nil and v.fileobj~=P.none then P.fail("NotImplementedError","file object metadata") end
    local path=H.method(os,"fspath",v.name)
    local arc=H.optional(v.arcname,P.none)
    arc=arc==P.none and path or H.method(os,"fspath",arc)
    if type(arc)~="string" then
      P.fail("TypeError", "expected str, bytes or os.PathLike object, not "..P.type_name(arc))
    end
    local deref=P.truth(P.attr(v.self,"dereference"))
    local st=H.method(os,deref and "stat" or "lstat",path)
    local mode=P.attr(st,"st_mode")
    local kind=mode & 61440
    local obj=H.call(G.TarInfo,(arc:gsub("^/+","")))
    local o=obj.attrs
    if kind==16384 then o.type=G.DIRTYPE
    elseif kind==32768 then
      -- A file seen before under another name (same inode) is stored as a hard link to it.
      local inode=P.show(P.attr(st,"st_ino")).."/"..P.show(P.attr(st,"st_dev"))
      v.self.inodes=v.self.inodes or {}
      local first=v.self.inodes[inode]
      if not deref and P.attr(st,"st_nlink")>1 and first and first~=o.name then
        o.type,o.linkname=G.LNKTYPE,first
      else
        o.size=P.attr(st,"st_size")
        v.self.inodes[inode]=o.name
      end
    elseif kind==40960 then
      o.type=G.SYMTYPE
      o.linkname=H.method(os,"readlink",path)
    elseif kind==4096 then o.type=G.FIFOTYPE
    elseif kind==8192 or kind==24576 then
      o.type=kind==8192 and G.CHRTYPE or G.BLKTYPE
      local dev=P.attr(st,"st_rdev")
      o.devmajor,o.devminor=H.method(os,"major",dev),H.method(os,"minor",dev)
    else return P.none end
    o.mode,o.mtime=mode,P.attr(st,"st_mtime")
    o.uid,o.gid=P.attr(st,"st_uid"),P.attr(st,"st_gid")
    return obj
  end)
  ns.add = P.native_method(function(a,k)
    local opts = H.bind(a,k,{"self","name","arcname","recursive"}, {filter=true})
    local t,path = a[1],opts.name
    if path==nil then P.missing_arguments(opts,{"self","name"},2) end
    local filter=H.optional(opts.filter,P.none)
    if filter~=P.none and not H.call(P.builtins.callable,filter) then
      P.fail("TypeError", "'"..P.type_name(filter).."' object is not callable")
    end
    if not t.output then P.fail("OSError","archive is closed") end
    local arc = opts.arcname
    if arc==nil or arc==P.none then arc=path end
    if t.filename and H.method(P.attr(os,"path"),"abspath",path)==t.filename then return P.none end
    local member=H.method(t,"gettarinfo",path,arc)
    if member==P.none then P.fail("NotImplementedError","special tar member") end
    local original=member.attrs.type
    if filter~=P.none then
      member=H.call(filter,member)
      if member==P.none then return P.none end
      if not H.call(P.builtins.isinstance,member,G.TarInfo) then
        P.fail("TypeError", "the filter must return a TarInfo or None, not "..P.type_name(member))
      end
      if P.buffer(original)~=P.buffer(member.attrs.type) then P.fail("ValueError","cannot change member type") end
    end
    local dir=H.method(member,"isdir")
    local descend=dir and H.enabled(opts.recursive)
    local size=member.attrs.size
    local head=encode(member.attrs.name,member.attrs,size,dir,t.attrs.format,t.attrs.encoding,t.attrs.errors)
    local input=H.method(member,"isfile") and H.call(P.builtins.open,path,"rb")
    write(t,head)
    t.members[#t.members+1]=member
    t.attrs.members.n=#t.members
    if descend then
      local join=R.need("python/pathglob").join
      for _,name in ipairs(A.children(path)) do
        local child=join(H.method(os,"fspath",path),name)
        local entry=join(H.method(os,"fspath",arc),name)
        P.call(P.attr(t,"add"),{child,entry},{{"filter",filter}})
      end
    end
    if input then
      local left = size
      while left > 0 do
        local raw = P.buffer(H.method(input,"read",math.min(left,65536)))
        if raw == "" then P.fail("OSError","short read") end
        write(t,raw)
        left = left-#raw
      end
      H.method(input,"close")
      write(t,string.rep("\0",(-size)%BLOCK_SIZE))
    end
    return P.none
  end)
  ns.addfile=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","tarinfo","fileobj"})
    local t,member=v.self,v.tarinfo
    if not H.call(P.builtins.isinstance,member,G.TarInfo) then
      P.fail("TypeError", P.must_be("tarinfo","a TarInfo",member))
    end
    if not t.output then P.fail("OSError","archive is closed") end
    member=P.call(P.attr(member,"replace"),{},{{"deep",false}})
    local size=P.index(member.attrs.size)
    if size>0 and H.method(member,"isfile") and (v.fileobj==nil or v.fileobj==P.none) then
      P.fail("ValueError","fileobj not provided for non zero size regular file")
    end
    if size<0 then P.fail("ValueError", "the size of a member must not be negative") end
    if size>0 and (v.fileobj==nil or v.fileobj==P.none) and H.method(member,"isreg") then
      P.fail("ValueError","fileobj required for non zero-size regular files")
    end
    local head=P.buffer(H.method(member,"tobuf",t.attrs.format,t.attrs.encoding,t.attrs.errors))
    local raw=""
    if size>0 and v.fileobj~=nil and v.fileobj~=P.none then
      raw=P.buffer(H.method(v.fileobj,"read",size))
      if #raw~=size then P.fail("OSError","unexpected end of data") end
    end
    write(t,head)
    write(t,raw..string.rep("\0",(-#raw)%BLOCK_SIZE))
    t.members[#t.members+1]=member
    t.attrs.members.n=#t.members
    return P.none
  end)
  -- a file object's read() may require a size (CPython's tarfile always passes one)
  local function readall(file)
    local parts={}
    repeat parts[#parts+1]=P.buffer(H.method(file,"read",RECORD_SIZE*16)) until parts[#parts]==""
    return table.concat(parts)
  end
  local function append(t,opts,supplied)
    local file=opts.fileobj
    if not supplied then
      local ok,result=pcall(H.call,P.builtins.open,opts.name,"rb+")
      if not ok then
        if not P.matches(result,P.builtins.FileNotFoundError) then error(result,0) end
        t.output=H.call(P.builtins.open,opts.name,"xb")
        t.attrs.mode="w"
        return
      end
      file=result
    end
    local function position()
      local base=H.method(file,"tell")
      local offset=read(t,P.buffer(H.method(file,"read")),opts.encoding)
      if not offset then raiseConstructed(P,H,G.ReadError,"unexpected end of data") end
      H.method(file,"seek",base+offset)
      t.length,t.attrs.offset=offset,offset
    end
    local ok,err=pcall(position)
    if not ok then
      if not supplied then H.method(file,"close") end
      error(err,0)
    end
    t.output,t.external=file,supplied
  end
  local function read_archive(t,opts,supplied,codec,sep)
    local src=supplied and opts.fileobj or H.call(P.builtins.open,opts.name,"rb")
    t.attrs.fileobj=src
    if not supplied then t.input=src end
    local data=readall(src)
    local compressed=false
    if codec=="gz" or (sep=="" or codec=="*") and data:sub(1,2)=="\31\139" then
      local ok,result=pcall(H.method,gzip,"decompress",P.bytes(data))
      if not ok then
        local function is(module,name) return P.matches(result,P.attr(P.import_module(module,0),name)) end
        if P.is_exception(result) and (is("gzip","BadGzipFile") or is("zlib","error") or t.pipe and is("builtins","EOFError")) then
          raiseConstructed(P,H,G.ReadError,"not a gzip file")
        end
        error(result,0)
      end
      data=P.buffer(result)
      compressed=true
    end
    local function decompress(module)
      local ok,result=pcall(function()
        return P.buffer(H.method(P.import_module(module,0),"decompress",P.bytes(data)))
      end)
      if not ok then
        if not P.is_exception(result) then error(result,0) end
        raiseConstructed(P,H,G.ReadError,"not a "..module.." file")
      end
      return result
    end
    if codec=="xz" or (sep=="" or codec=="*") and data:sub(1,6)=="\2537zXZ\0" then
      data=decompress("lzma")
      compressed=true
    elseif codec=="bz2" or (sep=="" or codec=="*") and data:sub(1,3)=="BZh" then
      data=decompress("bz2")
      compressed=true
    end
    if compressed then
      if t.input then H.method(t.input,"close") end
      t.input=H.method(P.import_module("io",0),"BytesIO",P.bytes(data))
      t.attrs.fileobj=t.input
    end
    read(t,data,opts.encoding)
  end
  local function initialize(t,opts)
    local supplied=opts.fileobj~=nil and opts.fileobj~=P.none
    local mode=H.optional(opts.mode,"r")
    if opts.encoding~=nil and type(opts.encoding)~="string" then
      P.fail("TypeError", P.must_be("encoding","str",opts.encoding))
    end
    if opts.errors~=nil and type(opts.errors)~="string" then
      P.fail("TypeError", P.must_be("errors","str",opts.errors))
    end
    local stream=opts.stream~=nil and P.truth(opts.stream)
    if type(mode)~="string" then P.fail("TypeError", P.must_be("mode","str",mode)) end
    if not supplied and (opts.name==nil or opts.name==P.none) then P.fail("ValueError","nothing to open") end
    local op,sep,codec=mode:match("^([rwxa])([:|]?)(.*)$")
    if not op or sep=="" and codec~="" or sep=="|" and op~="r" and op~="w" then P.fail("ValueError","mode must be a supported tar mode") end
    if codec~="" and codec~="gz" and codec~="xz" and codec~="bz2" and not (op=="r" and codec=="*") then raiseConstructed(P,H,G.CompressionError,"unsupported mode") end
    if opts.compresslevel~=nil and codec~="gz" and codec~="bz2" then
      P.fail("TypeError", "open() got an unexpected keyword argument 'compresslevel'")
    end
    if opts.preset~=nil and (codec~="xz" or sep=="|") then
      P.fail("TypeError", "open() got an unexpected keyword argument 'preset'")
    end
    if op=="a" and (codec=="xz" or codec=="bz2" or codec=="gz") then P.fail("ValueError", "mode must be 'r', 'w' or 'x'") end
    if op=="r" and codec=="xz" and opts.preset~=nil then P.fail("ValueError","Cannot specify a preset compression level when opening a file for reading") end
    local format=H.optional(opts.format,G.DEFAULT_FORMAT)
    if format~=USTAR_FORMAT and format~=GNU_FORMAT and format~=PAX_FORMAT then P.fail("ValueError","invalid format") end
    t.pipe=sep=="|"
    t.attrs.closed=false
    t.attrs.name=opts.name or P.none
    if supplied and t.attrs.name==P.none then
      local name=H.get(opts.fileobj,"name")
      if (type(name)=="string" or P.kind(name)=="bytes") and P.truth(name) then t.attrs.name=name end
    end
    if t.attrs.name~=P.none then
      t.filename=H.method(P.attr(os,"path"),"abspath",t.attrs.name)
      t.attrs.name=t.filename
    end
    t.attrs.mode,t.attrs.format=op,format
    for _,key in ipairs({"errorlevel","debug","dereference","copybufsize"}) do
      if opts[key]~=nil and opts[key]~=P.none then t.attrs[key]=opts[key] end
    end
    t.attrs.ignore_zeros=opts.ignore_zeros~=nil and P.truth(opts.ignore_zeros)
    t.attrs.errors=opts.errors or "surrogateescape"
    t.attrs.encoding=opts.encoding or "utf-8"
    local pax=opts.pax_headers
    t.attrs.pax_headers=P.dict()
    local first
    if format==PAX_FORMAT and op~="r" and pax~=nil and pax~=P.none then
      if P.kind(P.payload(pax))~="dict" then P.fail("TypeError", "pax_headers must be a dict") end
      t.attrs.pax_headers=P.dict_copy(P.payload(pax))
      if t.attrs.pax_headers.n>0 then first=global(t.attrs.pax_headers) end
    end
    t.members={}
    t.length,t.attrs.offset=0,0
    if op=="r" then
      local ok,err=pcall(read_archive,t,opts,supplied,codec,sep)
      if not ok then
        if t.input then H.method(t.input,"close"); t.input=nil end
        t.attrs.closed=true
        if (sep=="" or codec=="*") and P.is_exception(err) and P.matches(err,G.ReadError) then
          raiseConstructed(P,H,G.ReadError,"file could not be opened successfully:\n- method tar: "..P.repr(err))
        end
        error(err,0)
      end
    elseif op=="a" then
      if codec~="" then raiseConstructed(P,H,G.CompressionError,"unsupported mode") end
      append(t,opts,supplied)
    elseif codec=="gz" then
      t.output=H.method(gzip,"GzipFile",t.attrs.name,op.."b",H.optional(opts.compresslevel,9),opts.fileobj or P.none)
    elseif codec=="xz" or codec=="bz2" then
      local module=P.import_module(codec=="xz" and "lzma" or "bz2",0)
      local kw={}
      if codec=="xz" and opts.preset~=nil then kw[1]={"preset",opts.preset} end
      if codec=="bz2" and opts.compresslevel~=nil then kw[1]={"compresslevel",opts.compresslevel} end
      t.output=P.call(P.attr(module,codec=="xz" and "LZMAFile" or "BZ2File"),{supplied and opts.fileobj or opts.name,op.."b"},kw)
    elseif supplied then
      t.external=true
      t.output=opts.fileobj
    else
      t.output=H.call(P.builtins.open,opts.name,op.."b")
    end
    if t.output then t.attrs.fileobj=t.output end
    if first then
      local ok,err=pcall(write,t,first)
      if not ok then
        if not t.external then H.method(t.output,"close") end
        error(err,0)
      end
    end
    t.attrs.members=P.list(stream and op=="r" and {} or t.members)
    return t
  end
  G.open = P.native(function(a,k)
    local opts=H.bind(a,k,{"name","mode","fileobj","bufsize"},{preset=true,compresslevel=true,encoding=true,errors=true,ignore_zeros=true,stream=true,format=true,pax_headers=true,
      errorlevel=true,debug=true,dereference=true,copybufsize=true,tarinfo=true})
    return initialize(P.instance(G.TarFile),opts)
  end)
  ns.open=G.open
  ns.__init__=P.native_method(function(a,k)
    local v=H.bind(a,k,{"self","name","mode","fileobj","format"},{pax_headers=true,encoding=true,errors=true,ignore_zeros=true,stream=true,
      errorlevel=true,debug=true,dereference=true,copybufsize=true,tarinfo=true})
    if v.mode==nil or v.mode=="r" then v.mode="r:" end
    initialize(v.self,v)
    return P.none
  end)
  G.is_tarfile=P.native(function(a,k)
    local src=H.bind(a,k,{"name"}).name
    if src==nil then P.fail("TypeError", "is_tarfile() missing 1 required positional argument: 'name'") end
    local file=H.get(src,"read")~=P.none
    local pos=file and H.method(src,"tell")
    local ok,err=pcall(H.call,G.open,file and P.none or src,"r",file and src or P.none)
    if file then H.method(src,"seek",pos) end
    if not ok and not P.is_exception(err) then error(err,0) end
    return ok
  end)
end
return M
