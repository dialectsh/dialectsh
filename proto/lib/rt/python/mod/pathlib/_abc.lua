-- SPDX-License-Identifier: MIT
-- Python imports pathlib._abc for the base interfaces of path objects and parsers.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  G.UnsupportedOperation=P.class("UnsupportedOperation",{P.builtins.NotImplementedError},{})
  local nativeMethod=P.native_method
  local function unsupported() raiseConstructed(P, H, G.UnsupportedOperation) end
  local parser={sep=P.call(P.builtins.property,{P.native(unsupported)},{})}
  for _,key in ipairs({"join","split","splitdrive","splitroot","normcase","isabs"}) do
    parser[key]=nativeMethod(unsupported)
  end
  G.ParserBase=P.class("ParserBase",{},parser)
  G.PurePathBase=P.class("PurePathBase",{P.attr(P.import_module("os",0),"PathLike")},{})
  G.PathBase=P.class("PathBase",{G.PurePathBase},{})
  local base=G.PathBase.namespace
  base.resolve=nativeMethod(function(a,k)
    local v=P.bind_slots(a,k,2,{strict=2})
    local x=a[1]
    local parser=P.attr(x,"parser")
    local path=H.method(parser,"normpath",H.call(P.builtins.str,x))
    local obj=H.method(x,"with_segments",path)
    if P.truth(v[2] or false) and H.get(obj,"stat")==P.none then unsupported() end
    return obj
  end)
  local function absent(a,k)
    H.bind(a,k,{"self"})
    return false
  end
  base.is_junction=nativeMethod(absent)
  base.is_mount=nativeMethod(absent)
  local kinds={
    is_dir=16384,is_file=32768,is_symlink=40960,exists=0,
    is_fifo=4096,is_socket=49152,is_block_device=24576,is_char_device=8192
  }
  for key,kind in pairs(kinds) do
    local followable=kind==0 or kind==16384 or kind==32768
    base[key]=nativeMethod(function(a,k)
      local opts=H.bind(a,k,{"self"},followable and {follow_symlinks=true})
      local follow=kind~=40960 and H.enabled(opts.follow_symlinks)
      local stat=P.attr(a[1],"stat")
      local ok,result=pcall(P.call,stat,{},{{"follow_symlinks",follow}})
      if not ok then
        if P.is_exception(result) and (P.matches(result,P.builtins.OSError) or P.matches(result,P.builtins.ValueError)) then return false end
        error(result,0)
      end
      return kind==0 or P.attr(result,"st_mode")&61440==kind
    end)
  end
  for _,key in ipairs({"read_bytes","write_bytes","read_text","write_text"}) do
    local binary=key:find("bytes")
    local write=key:find("write")
    base[key]=nativeMethod(function(a,k)
      local names={"self"}
      if write then names[#names+1]="data" end
      if not binary then
        for _,name in ipairs({"encoding","errors","newline"}) do names[#names+1]=name end
      end
      local v=H.bind(a,k,names)
      if write then
        if binary then P.buffer(v.data)
        elseif type(v.data)~="string" then P.fail("TypeError") end
      end
      local mode=(write and "w" or "r")..(binary and "b" or "")
      local file=H.method(a[1],"open",mode,-1,v.encoding or P.none,v.errors or P.none,v.newline or P.none)
      local ok,result=pcall(H.method,file,write and "write" or "read",v.data)
      H.method(file,"close")
      if not ok then error(result,0) end
      return result
    end)
  end
end
return M
