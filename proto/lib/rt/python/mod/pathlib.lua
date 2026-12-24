-- SPDX-License-Identifier: MIT
-- Python imports pathlib for path objects and the method adapters used by pathfiles.
local paths=R.need("python/pathglob")
local function split(s,raw)
  local anchor=s:match("^/*")
  if #anchor>2 then anchor="/" end
  local parts={}
  if anchor~="" then parts[1]=anchor end
  for p in s:gmatch("[^/]+") do
    if raw or p~="." then parts[#parts+1]=p end
  end
  if raw and #s>#anchor and s:sub(-1)=="/" then parts[#parts+1]="" end
  return parts,anchor
end

local function render(parts,anchor,n)
  local s=anchor..table.concat(parts,"/",anchor=="" and 1 or 2,n)
  return s=="" and "." or s
end

local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {package = true}
function M.init(P, G)
  local U=R.need("python/stdlib")(P)
  local os=P.import_name("os",nil,0)
  local posix=P.attr(os,"path")
  local N,B=P.none,P.builtins
  local pure,concrete={},{}
  pure.parser=posix
  pure.__module__="pathlib"
  local abc=P.import_module("pathlib._abc",0)
  G.UnsupportedOperation=P.attr(abc,"UnsupportedOperation")
  G.PurePath=P.class("PurePath",{P.attr(abc,"PurePathBase"),P.attr(os,"PathLike")},pure)
  G.PurePosixPath=P.class("PurePosixPath",{G.PurePath},{})
  G.Path=P.class("Path",{G.PurePath,P.attr(abc,"PathBase")},concrete)
  G.PosixPath=P.class("PosixPath",{G.Path,G.PurePosixPath},{})
  G.PureWindowsPath=P.class("PureWindowsPath",{G.PurePath},{})
  G.WindowsPath=P.class("WindowsPath",{G.Path,G.PureWindowsPath},{})
  for _,cls in ipairs({G.WindowsPath}) do
    cls.constructor=P.native(function()
      raiseConstructed(P, U, G.UnsupportedOperation, "Windows paths are unsupported")
    end)
  end
  local nt=P.import_module("ntpath",0)
  G.PureWindowsPath.namespace.parser=nt
  local function winparts(s)
    local root=P.call(P.attr(nt,"splitroot"),{(s:gsub("/","\\"))},{})
    local drive,sep,tail=P.get(root,0),P.get(root,1),P.get(root,2)
    if sep=="" then
      local host=drive:match("^\\\\([^\\]+)\\[^\\]+$")
      if host and host~="." and host~="?" or drive:upper():match("^\\\\%?\\UNC\\[^\\]+\\[^\\]+$") then sep="\\" end
    end
    local parts=split((tail:gsub("\\","/")))
    if parts[1] and parts[1]:find("/") then table.remove(parts,1) end
    if drive..sep~="" then table.insert(parts,1,drive..sep) end
    return parts,drive..sep,drive,sep
  end
  pure._parse_path=P.call(B.classmethod,{P.native(function(a,k)
    local s=P.bind_slots(a,k,2,{path=2})[2]
    if type(s)~="string" then
      P.fail("TypeError", "expected str, bytes or os.PathLike object, not "..P.type_name(s))
    end
    local parts,anchor,drive,root
    if P.attr(a[1],"parser")==nt then
      parts,anchor,drive,root=winparts(s)
    else
      parts,anchor=split(s)
      drive,root="",anchor
    end
    if anchor~="" then table.remove(parts,1) end
    return P.tuple({drive,root,P.list(parts)})
  end)},{})
  local funcs={}
  local H=R.need("python/oshost").new(P,funcs)
  local function bindMethod(ns,key,low,high,fn,keys)
    H.define(key,low+1,high+1,function(a)
      local args={}
      for i,v in pairs(a) do
        if i>1 then args[i-1]=v end
      end
      return fn(a[1],args)
    end,keys)
    ns[key]=P.native_method(funcs[key].body)
  end
  local function property(key,fn)
    pure[key]=P.call(B.property,{P.native(function(a)
      if a[1].unsupported then raiseConstructed(P,U,G.UnsupportedOperation) end
      return fn(a[1])
    end)},{})
  end
  local function text(obj)
    if P.isinstance(obj,P.attr(abc,"PurePathBase")) then return P.show(obj) end
    local s,b=H.path(obj,true)
    if b then
      P.fail("TypeError","argument should be a str or an os.PathLike object where __fspath__ returns a str, not 'bytes'")
    end
    return s
  end
  local function require_parser(x)
    if x.unsupported then raiseConstructed(P,U,G.UnsupportedOperation) end
  end
  local function make(cls,...)
    local x=P.instance(cls)
    x.raw_path=not P.issubclass(cls,G.PurePath)
    x.unsupported=P.typeof(P.attr(cls,"parser"))==P.attr(abc,"ParserBase")
    local s=""
    if P.attr(cls,"parser")==nt then
      local items={}
      for i=1,select("#",...) do items[i]=text(select(i,...)) end
      if #items>0 then s=P.call(P.attr(nt,"join"),items,{}) end
      x.parts,x.anchor,x.drive,x.root=winparts(s)
      x.path=render(x.parts,x.anchor):gsub("/","\\")
      if x.anchor=="" and x.path:sub(2,2)==":" then x.path=".\\"..x.path end
    else
      for i=1,select("#",...) do
        local item=select(i,...)
        local part=text(item)
        if type(item)=="table" and item.drive and item.parts then part=part:gsub("\\","/") end
        s=part:sub(1,1)=="/" and part or paths.join(s,part)
      end
      x.parts,x.anchor=split(s,x.raw_path)
      x.path=x.raw_path and s or render(x.parts,x.anchor)
    end
    x.name=x.parts[#x.parts] or ""
    if x.name==x.anchor then x.name="" end
    x.suffix=x.name:match("^.+(%.[^.]+)$") or ""
    x.stem=x.name:sub(1,#x.name-#x.suffix)
    return x
  end
  local function warn(message)
    U.method(P.import_module("warnings",0),"warn",message,B.DeprecationWarning)
  end
  pure.__init__=P.native_method(function(a,k)
    if #k>0 then warn("Passing keyword arguments to pathlib constructors is deprecated") end
    local obj=make(a[1].cls,table.unpack(a,2))
    a[1].raw_path,a[1].unsupported=obj.raw_path,obj.unsupported
    for _,key in ipairs({"parts","anchor","path","name","suffix","stem","drive","root"}) do a[1][key]=obj[key] end
    return N
  end)
  G.PureWindowsPath.constructor=P.native(function(a,k)
    if #k>0 then warn("Passing keyword arguments to pathlib constructors is deprecated") end
    return make(G.PureWindowsPath,table.unpack(a))
  end)
  for _,cls in ipairs({G.PurePath,G.PurePosixPath,G.Path,G.PosixPath}) do
    cls.constructor=P.native(function(a,k)
      if #k>0 then warn("Passing keyword arguments to pathlib constructors is deprecated") end
      return make((cls==G.Path or cls==G.PosixPath) and G.PosixPath or G.PurePosixPath,table.unpack(a))
    end)
  end
  for _,key in ipairs({"anchor","root","drive","name","suffix","stem"}) do
    property(key,function(x)
      if key=="drive" then return x.drive or "" end
      return key=="root" and (x.root or x.anchor) or x[key]
    end)
  end
  property("parts",function(x)
    if not x.parts then P.fail("AttributeError","parts") end
    return P.tuple(x.parts)
  end)
  property("suffixes",function(x)
    local out={}
    if x.suffix~="" then
      for ext in x.name:gsub("^%.*",""):gmatch("%.[^.]*") do out[#out+1]=ext end
    end
    return P.list(out)
  end)
  local function derive(x,...)
    require_parser(x)
    return U.method(x,"with_segments",...)
  end
  local function parent(x,n)
    n=n or #x.parts-1
    if n<=0 and x.raw_path then return derive(x,x.anchor) end
    return derive(x,render(x.parts,x.anchor,n))
  end
  property("parent",parent)
  property("parents",function(x)
    local out={}
    for i=#x.parts-1,x.anchor=="" and 0 or 1,-1 do out[#out+1]=parent(x,i) end
    return P.tuple(out)
  end)
  bindMethod(pure,"__str__",0,0,function(x) return x.path end)
  pure.__fspath__=pure.__str__
  bindMethod(pure,"__bytes__",0,0,function(x)
    return P.call(P.attr(os,"fsencode"),{x.path},{})
  end)
  bindMethod(pure,"__reduce__",0,0,function(x)
    return P.tuple({x.cls,P.tuple({x.path})})
  end)
  bindMethod(pure,"as_posix",0,0,function(x)
    if x.drive then return (x.path:gsub("\\","/")) end
    return x.path
  end)
  local function folded(x,s) return x.drive and U.method(s,"lower") or s end
  local function comparable(x)
    local out={}
    for i,s in ipairs(x.parts) do out[i]=folded(x,s) end
    return P.tuple(out)
  end
  bindMethod(pure,"__repr__",0,0,function(x) return x.cls.name.."("..P.repr(x.drive and x.path:gsub("\\","/") or x.path)..")" end)
  bindMethod(pure,"__hash__",0,0,function(x) return P.call(B.hash,{folded(x,x.path)},{}) end)
  for key,op in pairs({__eq__="Eq",__lt__="Lt",__le__="LtE",__gt__="Gt",__ge__="GtE"}) do
    bindMethod(pure,key,1,1,function(x,a)
      local y=a[1]
      if not x.parts or type(y)~="table" or not y.parts then return P.notimpl end
      if (x.drive==nil)~=(y.drive==nil) then return P.notimpl end
      return P.compare(op,comparable(x),comparable(y))
    end)
  end
  bindMethod(pure,"joinpath",0,math.huge,function(x,a) return derive(x,x.path,table.unpack(a)) end)
  local function divide(x,lhs,rhs)
    local ok,result=pcall(derive,x,lhs,rhs)
    if ok then return result end
    if P.is_exception(result) and P.matches(result,B.TypeError) then return P.notimpl end
    error(result,0)
  end
  bindMethod(pure,"__truediv__",1,1,function(x,a) return divide(x,x.path,a[1]) end)
  bindMethod(pure,"__rtruediv__",1,1,function(x,a) return divide(x,a[1],x.path) end)
  bindMethod(pure,"is_absolute",0,0,function(x)
    require_parser(x)
    if x.drive then return x.drive:sub(1,2)=="\\\\" or x.drive~="" and x.root~="" end
    return x.anchor~=""
  end)
  for _,key in ipairs({"with_name","with_suffix","with_stem"}) do
    bindMethod(pure,key,1,1,function(x,a)
      require_parser(x)
      local name=a[1]
      if type(name)~="string" then P.fail("TypeError", P.must_be(key.."() argument","str",name)) end
      if key=="with_suffix" then
        if x.name=="" then P.fail("ValueError", P.repr(x).." has an empty name") end
        if name~="" and not name:match("^%..+") then P.fail("ValueError", "Invalid suffix "..P.repr(name)) end
        name=x.stem..name
      elseif key=="with_stem" then
        if name=="" and (not x.raw_path or x.suffix~="") then
          P.fail("ValueError", P.repr(x).." has a non-empty suffix")
        end
        name=name..x.suffix
      end
      if not x.raw_path and (x.name=="" or name=="" or name==".") or name:find("/") or x.drive and name:find("\\") then
        P.fail("ValueError", x.name=="" and P.repr(x).." has an empty name" or "Invalid name "..P.repr(name))
      end
      if x.drive and name:sub(2,2)==":" then name="./"..name end
      return derive(x,parent(x),name)
    end,{[key:sub(6)]=2})
  end
  bindMethod(pure,"is_reserved",0,0,function(x)
    warn("pathlib.PurePath.is_reserved() is deprecated and scheduled for removal in Python 3.15")
    if not x.drive or x.drive:sub(1,2)=="\\\\" then return false end
    local name=x.name:match("^[^.:]*"):upper():match("^.*[^ ]") or ""
    return name=="CON" or name=="PRN" or name=="AUX" or name=="NUL" or name=="CONIN$" or name=="CONOUT$"
      or name:match("^COM[1-9]$")~=nil or name:match("^LPT[1-9]$")~=nil
  end)
  for _,key in ipairs({"relative_to","is_relative_to"}) do
    pure[key]=P.native_method(function(args,k)
      local x=args[1]
      local opts=U.bind({x,args[2]},k,{"self","other"},key=="relative_to" and {walk_up=true})
      if opts.other==nil then P.missing_arguments(opts, {"other"}, 1) end
      if #args>2 then warn("Passing more than one argument to "..key.."() is deprecated") end
      local y=derive(x,opts.other,table.unpack(args,3))
      if y.raw_path and y.parts[#y.parts]=="" then y=parent(y) end
      local i=1
      while x.parts[i] and y.parts[i] and folded(x,x.parts[i])==folded(y,y.parts[i]) do i=i+1 end
      local same=folded(x,x.anchor)==folded(y,y.anchor)
      if key=="is_relative_to" then return same and not y.parts[i] end
      if not same or (y.parts[i] and not P.truth(opts.walk_up or false)) then
        P.fail("ValueError",
          (same or not P.truth(opts.walk_up or false)) and P.repr(P.show(x)).." is not in the subpath of "..P.repr(P.show(y)) or P.repr(P.show(x)).." and "..P.repr(P.show(y)).." have different anchors")
      end
      local out={}
      for j=i,#y.parts do
        if y.parts[j]==".." then
          P.fail("ValueError", "'..' segment in "..P.repr(P.show(y)).." cannot be walked")
        end
        out[#out+1]=".."
      end
      return derive(x,table.concat(out,"/"),table.unpack(x.parts,i))
    end)
  end
  for _,key in ipairs({"match","full_match"}) do
    bindMethod(pure,key,1,1,function(x,a)
      require_parser(x)
      local parse=x.drive and winparts or split
      local pat,anchor=parse(text(a[1]),x.raw_path)
      local full=key=="full_match"
      if not full and #pat==0 then P.fail("ValueError", "empty pattern") end
      if anchor~="" and x.anchor=="" then return false end
      local sensitive=a[2]
      if x.drive and (sensitive==nil or sensitive==N) then sensitive=false end
      local test=paths.matcher(P,sensitive)
      local function matches(i,j)
        if j==0 then return i==0 or (not full and anchor=="") end
        if full and pat[j]=="**" then
          return matches(i,j-1) or (i>0 and matches(i-1,j))
        end
        if i<=0 or (i==1 and x.anchor~="" and anchor=="") then return false end
        return test(x.parts[i],pat[j]) and matches(i-1,j-1)
      end
      return matches(#x.parts,#pat)
    end,{[key=="match" and "path_pattern" or "pattern"]=2,case_sensitive=3})
  end
  bindMethod(pure,"with_segments",0,math.huge,function(x,a) return P.call(x.cls,a,{}) end)
  bindMethod(pure,"as_uri",0,0,function(x)
    if x.anchor=="" or x.drive and (x.drive=="" or x.root=="") then P.fail("ValueError","relative path cannot be expressed as a file URI") end
    local prefix,path="file://",x.path
    if x.drive then
      path=path:gsub("\\","/")
      if x.drive:sub(-1)==":" then prefix,path="file:///"..x.drive,path:sub(3)
      else prefix="file:" end
    end
    return prefix..path:gsub("[^%w/_.~-]",function(c) return string.format("%%%02X",c:byte()) end)
  end)
  local base=P.attr(abc,"PurePathBase").namespace
  for key,fn in pairs(pure) do
    if key~="parser" and key~="as_uri" and key~="is_reserved" and not key:match("^__") then base[key]=fn end
  end
  for _,key in ipairs({"__init__","__str__","__truediv__","__rtruediv__"}) do
    base[key]=pure[key]
  end
  base.parser=P.instance(P.attr(abc,"ParserBase"))
  R.need("python/pathfiles").install(P,G,H,bindMethod,make,derive,concrete,os,posix)
end
return M
