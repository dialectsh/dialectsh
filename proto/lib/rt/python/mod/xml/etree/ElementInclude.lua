-- SPDX-License-Identifier: MIT
-- Expand XInclude directives only when the caller explicitly requests it.
local M={}
function M.init(P,G)
  local H=R.need("python/stdlib")(P)
  local bind=R.need("python/testargs")(P)
  local raise=R.need("python/mod/native-helpers").raiseConstructed
  local B,N=P.builtins,P.none
  local call,method=H.call,H.method
  local et=P.import_module("xml.etree.ElementTree",0)
  local prefix="{http://www.w3.org/2001/XInclude}"
  G.XINCLUDE=prefix
  G.XINCLUDE_INCLUDE=prefix.."include"
  G.XINCLUDE_FALLBACK=prefix.."fallback"
  G.DEFAULT_MAX_INCLUSION_DEPTH=6
  G.FatalIncludeError=P.class("FatalIncludeError",{B.SyntaxError},{})
  G.LimitedRecursiveIncludeError=P.class("LimitedRecursiveIncludeError",{G.FatalIncludeError},{})
  local function fatal(msg)
    raise(P,H,G.FatalIncludeError,msg)
  end
  G.default_loader=P.native(function(a,k)
    local o=bind(a,k,"href parse encoding",2)
    if o.parse=="xml" then return method(method(et,"parse",o.href),"getroot") end
    local enc=o.encoding
    if enc==nil or enc==N then enc="utf-8" end
    local file=call(B.open,o.href,"r",-1,enc)
    local ok,result=pcall(method,file,"read")
    method(file,"close")
    if not ok then error(result,0) end
    return result
  end)
  local function append(node,key,value)
    local old=P.attr(node,key)
    if old==N then old="" end
    P.setattr(node,key,P.bin("Add",old,value))
  end
  G.include=P.native(function(a,k)
    local o=bind(a,k,"elem loader base_url max_depth",1)
    local limit=H.optional(o.max_depth,G.DEFAULT_MAX_INCLUSION_DEPTH)
    if limit==N then limit=math.huge
    else
      limit=P.index(limit)
      if limit<0 then P.fail("ValueError","expected non-negative depth or None") end
    end
    local loader=o.loader
    if loader==nil or loader==N then loader=G.default_loader end
    if not call(B.callable,loader) then
      P.fail("TypeError", "'"..P.type_name(loader).."' object is not callable")
    end
    local active={}
    local function expand(root,base,remaining,depth)
      if depth>P.recursion_limit then P.fail("RecursionError", "maximum recursion depth exceeded") end
      local i=0
      while i<P.length(root) do
        local child=P.get(root,i)
        local tag=P.attr(child,"tag")
        if tag==G.XINCLUDE_FALLBACK then
          fatal("xi:fallback tag must be child of xi:include ("..P.repr(tag)..")")
        elseif tag~=G.XINCLUDE_INCLUDE then
          expand(child,base,remaining,depth+1)
          i=i+1
        else
          local href=P.get(P.attr(child,"attrib"),"href")
          if base~=nil and base~=N then href=method(P.import_module("urllib.parse",0),"urljoin",base,href) end
          local mode=method(child,"get","parse","xml")
          local tail=P.attr(child,"tail")
          local function load(...)
            local value=call(loader,href,mode,...)
            if value==N then fatal("cannot load "..P.repr(href).." as "..P.repr(mode)) end
            return value
          end
          if mode=="xml" then
            if active[href] then fatal("recursive include of "..P.show(href)) end
            if remaining==0 then
              raise(P,H,G.LimitedRecursiveIncludeError,"maximum xinclude depth reached when including file "..P.show(href))
            end
            active[href]=true
            local node=method(P.import_module("copy",0),"copy",load())
            expand(node,href,remaining-1,depth+1)
            active[href]=nil
            if tail~=N then append(node,"tail",tail) end
            P.set(root,i,node)
            i=i+1
          elseif mode=="text" then
            local value=load(method(child,"get","encoding"))
            if tail~=N then value=P.bin("Add",value,tail) end
            if i==0 then append(root,"text",value)
            else append(P.get(root,i-1),"tail",value) end
            P.delete(root,i)
          else fatal("unknown parse type in xi:include tag ("..P.repr(mode)..")") end
        end
      end
    end
    local root=o.elem
    if H.get(root,"getroot")~=N then root=method(root,"getroot") end
    expand(root,o.base_url,limit,0)
    return N
  end)
end
return M
