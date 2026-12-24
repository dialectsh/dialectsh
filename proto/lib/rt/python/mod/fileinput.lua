-- SPDX-License-Identifier: MIT
-- Python imports fileinput for iteration across input files and in-place editing.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,B,nativeMethod = P.none,P.builtins,P.native_method
  local sys,os=P.import_module("sys",0),P.import_module("os",0)
  G._state=N
  G.__all__=P.list({"input","close","nextfile","filename","lineno","filelineno","fileno","isfirstline","isstdin",
    "FileInput","hook_compressed","hook_encoded"})
  local function builtin(file,mode,enc,errors)
    local open=P.attr(P.import_module("builtins",0),"open")
    if open==B.open and enc=="locale" then enc="utf-8" end
    return P.call(open,{file,mode},{{"encoding",enc},{"errors",errors}})
  end
  G.hook_compressed=P.native(function(a,k)
    if #a>2 then P.bad_call(a, nil, 0, 2) end
    local o=H.bind(a,k,{"filename","mode","encoding","errors"})
    if not o.filename or type(o.mode)~="string" then
      P.missing_arguments(o,{"filename","mode"},2)
      P.fail("TypeError",P.must_be("mode","str",o.mode))
    end
    local name=H.method(os,"fspath",o.filename)
    local suffix=type(name)=="string" and name:match("%.([^./]+)$")
    local enc,errors=H.optional(o.encoding,N),H.optional(o.errors,N)
    if suffix=="gz" or suffix=="bz2" then
      local lib=P.import_module(suffix=="gz" and "gzip" or "bz2",0)
      local file=H.method(lib,suffix=="gz" and "open" or "BZ2File",name,o.mode)
      if o.mode:find("b") then return file end
      return H.method(P.import_module("io",0),"TextIOWrapper",file,enc,errors)
    end
    if enc==N and not o.mode:find("b") then enc="locale" end
    return builtin(name,o.mode,enc,errors)
  end)
  G.hook_encoded=P.native(function(a,k)
    local o=H.bind(a,k,{"encoding","errors"})
    if o.encoding==nil then P.missing_arguments(o, {"encoding"}, 1) end
    return P.native(function(args,kw)
      local file=H.bind(args,kw,{"filename","mode"})
      if not file.filename or not file.mode then P.missing_arguments(file, {"filename", "mode"}, 2) end
      return builtin(file.filename,file.mode,o.encoding,H.optional(o.errors,N))
    end)
  end)
  local ns={}
  ns._files=H.call(B.property,P.native(function(a)
    local f=a[1]
    return P.tuple({table.unpack(f.files,f.index+1)})
  end))
  G.FileInput=H.class("FileInput",ns)
  ns.__init__=nativeMethod(function(a,k)
    local f=a[1]
    local o={}
    local names={"files","inplace","backup"}
    if #a>4 then P.bad_call(a, nil, 0, 4) end
    for i=2,#a do o[names[i-1]]=a[i] end
    P.fill_keywords(o,k,function(key)
      if (" files inplace backup mode encoding errors openhook "):find(" "..key.." ",1,true) then return key end
    end)
    P.write_attribute(f,"_file",N)
    f.edit=P.truth(H.optional(o.inplace,false))
    f.mode=H.optional(o.mode,"r")
    if f.mode~="r" and f.mode~="rb" then P.fail("ValueError","FileInput opening mode must be 'r' or 'rb'") end
    if o.backup~=nil and type(o.backup)~="string" then
      P.fail("TypeError", P.must_be("backup","str",o.backup))
    end
    f.keep=o.backup and o.backup~=""
    f.suffix=f.keep and o.backup or ".bak"
    if o.openhook~=nil and o.openhook~=N then
      if f.edit or not H.call(B.callable,o.openhook) then
        P.fail("ValueError",
          f.edit and "FileInput cannot use an opening hook in inplace mode" or "FileInput openhook must be callable")
      end
      f.hook=o.openhook
    end
    f.enc,f.errors=H.optional(o.encoding,N),H.optional(o.errors,N)
    if f.errors~=N and type(f.errors)~="string" then
      P.fail("TypeError", P.must_be("errors","str or None",f.errors))
    end
    if f.enc~=N then H.method(P.import_module("codecs",0),"lookup",f.enc) end
    if f.mode=="rb" and (f.enc~=N or f.errors~=N) then
      P.fail("ValueError", "binary mode doesn't take an encoding argument")
    end
    local files=o.files
    if files==nil or files==N then files=P.list({table.unpack(H.array(P.attr(sys,"argv")),2)}) end
    if type(files)=="string" or H.get(files,"__fspath__")~=N then files=P.list({files}) end
    f.files=H.array(files)
    for i,path in ipairs(f.files) do f.files[i]=H.method(os,"fspath",path) end
    if #f.files==0 then f.files={"-"} end
    f.index,f.name,f.total,f.line,f.stdin=0,N,0,0,false
    return N
  end)
  local function finish(f)
    if f.output then
      P.setattr(sys,"stdout",f.stdout)
      H.method(f.output,"close")
      f.output=nil
    end
    if f.stream and not f.stdin then H.method(f.stream,"close") end
    f.stream,f.stdin=nil,false
    P.write_attribute(f,"_file",N)
    if f.backup and not f.keep then
      local ok,e=pcall(H.method,os,"unlink",f.backup)
      if not ok and not (P.is_exception(e) and P.matches(e,B.OSError)) then error(e,0) end
    end
    f.backup=nil
    return N
  end
  local function start(f,path)
    f.line,f.name=0,path
    if path=="-" then
      f.name,f.stdin,f.stream="<stdin>",true,P.attr(sys,"stdin")
      if f.mode=="rb" then f.stream=H.call(B.getattr,f.stream,"buffer",f.stream) end
      return
    end
    local function open_mode(path,mode)
      if f.hook then
        if f.enc==N and f.errors==N then return H.call(f.hook,path,mode) end
        return P.call(f.hook,{path,mode},{{"encoding",f.enc},{"errors",f.errors}})
      end
      return H.call(B.open,path,mode,-1,f.enc,f.errors)
    end
    f.stream=open_mode(path,f.mode)
    if f.edit then
      local backup=path..f.suffix
      local function move()
        if H.method(P.import_module("posixpath",0),"lexists",backup) then H.method(os,"unlink",backup) end
        H.method(os,"replace",path,backup)
      end
      local moved,err=pcall(move)
      if not moved then
        finish(f)
        error(err,0)
      end
      local function output()
        local mode=f.mode=="r" and "w" or "wb"
        local ok,st=pcall(H.method,os,"fstat",H.method(f.stream,"fileno"))
        if not ok then
          if not P.matches(st,B.OSError) then error(st,0) end
          return open_mode(path,mode)
        end
        local perm=P.attr(st,"st_mode") & 4095
        local flags=P.attr(os,"O_CREAT") | P.attr(os,"O_WRONLY") | P.attr(os,"O_EXCL")
        local fd=H.method(os,"open",path,flags,perm)
        local opened,stream=pcall(open_mode,fd,mode)
        if not opened then
          H.method(os,"close",fd)
          error(stream,0)
        end
        local changed,err=pcall(H.method,os,"chmod",path,perm)
        if not changed and not P.matches(err,B.OSError) then
          H.method(stream,"close")
          error(err,0)
        end
        return stream
      end
      local ok,out=pcall(output)
      if not ok then
        finish(f)
        H.method(os,"replace",backup,path)
        error(out,0)
      end
      f.backup,f.output,f.stdout=backup,out,P.attr(sys,"stdout")
      P.setattr(sys,"stdout",out)
    end
  end
  local function read(f)
    while true do
      if not f.stream then
        f.index=f.index+1
        local path=f.files[f.index]
        if not path then return nil end
        start(f,path)
      end
      P.write_attribute(f,"_file",f.stream)
      local s=H.method(f.stream,"readline")
      if P.truth(s) then
        f.total,f.line=f.total+1,f.line+1
        return s
      end
      finish(f)
    end
  end
  ns.__iter__=nativeMethod(function(a) return a[1] end)
  ns.__enter__=ns.__iter__
  local function line(a,k)
    checkPositional(P, a, k, 1)
    return read(a[1])
  end
  ns.__next__=nativeMethod(function(a,k) return line(a,k) or P.fail("StopIteration") end)
  ns.readline=nativeMethod(function(a,k)
    return line(a,k) or (a[1].mode=="r" and "" or P.bytes(""))
  end)
  ns.nextfile=nativeMethod(function(a,k)
    checkPositional(P, a, k, 1)
    return finish(a[1])
  end)
  ns.close=nativeMethod(function(a,k)
    checkPositional(P, a, k, 1)
    a[1].files={}
    return finish(a[1])
  end)
  ns.__exit__=nativeMethod(function(a) return H.method(a[1],"close") end)
  ns.filename=nativeMethod(function(a) return a[1].name end)
  ns.fileno=nativeMethod(function(a,k)
    checkPositional(P, a, k, 1)
    local file=P.attr(a[1],"_file")
    if file==N then return -1 end
    local ok,value=pcall(H.method,file,"fileno")
    if ok then return value end
    if P.is_exception(value) and P.matches(value,B.ValueError) then return -1 end
    error(value,0)
  end)
  ns.lineno=nativeMethod(function(a) return a[1].total end)
  ns.filelineno=nativeMethod(function(a) return a[1].line end)
  ns.isstdin=nativeMethod(function(a) return a[1].stdin end)
  ns.isfirstline=nativeMethod(function(a) return a[1].line==1 end)
  G.input=P.native(function(a,k)
    if G._state~=N and P.truth(P.attr(G._state,"_file")) then P.fail("RuntimeError","input() already active") end
    G._state=P.call(G.FileInput,a,k)
    return G._state
  end)
  for key in ("filename fileno lineno filelineno isstdin isfirstline nextfile close"):gmatch("%w+") do
    G[key]=P.native(function(a,k)
      checkPositional(P, a, k, 0)
      if key=="close" then
        local f=G._state
        G._state=N
        if f~=N then H.method(f,key) end
        return N
      end
      if G._state==N then P.fail("RuntimeError","no active input()") end
      return H.method(G._state,key)
    end)
  end
end
return M
