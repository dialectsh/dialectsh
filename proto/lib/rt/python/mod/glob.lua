-- SPDX-License-Identifier: MIT
-- Python imports glob for filesystem expansion of wildcard patterns.
local paths=R.need("python/pathglob")
local fsname=R.need("python/fsname")
local M = {}
function M.init(P, G)
  local H=R.need("python/oshost").new(P,G)
  H.define("escape",1,1,function(a)
    local path,b=H.path(a[1],true)
    return H.wrap(path:gsub("[*?%[]","[%0]"),b)
  end,{pathname=1})
  local helpers=R.need("python/stdlib")(P)
  local component=R.need("python/mod/fnmatch").translate
  H.define("translate",1,1,function(a)
    local pattern=a[1]
    if type(pattern)~="string" then P.fail("TypeError", P.must_be("translate() argument","str",pattern)) end
    local recursive,hidden=P.truth(a[2] or false),P.truth(a[3] or false)
    local seps=a[4]
    if not seps or seps==P.none or not P.truth(seps) then seps="/" end
    local chars,quoted={},{}
    for c in P.iter(seps) do
      if type(c)~="string" or utf8.len(c)~=1 then
        P.fail("TypeError", "a separator must be a single character")
      end
      chars[c]=true
      quoted[#quoted+1]=c:gsub("[](){}.+*?%^$|\\%-%&#~%s%[]","\\%0")
    end
    local group=table.concat(quoted)
    local sep=#quoted==1 and group or "["..group.."]"
    local unit="[^"..group.."]"
    local name=hidden and unit.."+" or "[^"..group..".]"..unit.."*"
    local parts,chunk={},{}
    for c in pattern:gmatch(utf8.charpattern) do
      if chars[c] then
        parts[#parts+1]=table.concat(chunk)
        chunk={}
      else chunk[#chunk+1]=c end
    end
    parts[#parts+1]=table.concat(chunk)
    local out={}
    for i,part in ipairs(parts) do
      if recursive and part=="**" then
        if parts[i+1]~="**" then
          local dirs="(?:"..name..sep..")*"
          if i==#parts then out[i]=hidden and ".*" or dirs.."(?:"..name..")?"
          else out[i]=hidden and "(?:.+"..sep..")?" or dirs end
        else out[i]="" end
      else
        local guard=not hidden and part:find("^[*?]") and "(?!\\.)" or ""
        out[i]=(part=="*" and name or guard..component(part,unit))..(i<#parts and sep or "")
      end
    end
    return "(?s:"..table.concat(out)..")\\Z"
  end,{pat=1,recursive=2,include_hidden=3,seps=4})
  for _,name in ipairs({"glob0","glob1"}) do
    H.define(name,2,2,function(a)
      local root,b=H.path(a[1])
      local pat,bytes=H.path(a[2],true)
      if b~=bytes then P.fail("TypeError", "cannot use a string pattern on a bytes-like object") end
      helpers.method(P.import_module("warnings",0),"warn",name.." is deprecated",P.builtins.DeprecationWarning)
      if name=="glob0" then
        local path=paths.join(root,(H.path(a[2])))
        if require("dfs").stat(path,true) then return P.list({a[2]}) end
        return P.list({})
      end
      local match=paths.matcher(P)
      local out={}
      for _,entry in ipairs(require("dfs").readdir(root=="" and "." or root) or {}) do
        local file=b and entry[1] or fsname.decode(P,entry[1])
        if (file:sub(1,1)~="." or pat:sub(1,1)==".") and match(file,pat) then
          out[#out+1]=H.wrap(file,b)
        end
      end
      return P.list(out)
    end,{dirname=1,pattern=2})
  end
  for _,key in ipairs({"glob","iglob"}) do
    H.define(key,1,1,function(a)
      local pat,b=H.path(a[1],true)
      -- names are matched as strings, a bytes pattern's too
      if b then pat=fsname.decode(P,pat) end
      if pat:find("%z") then P.fail("ValueError","embedded null byte") end
      if a[5]~=nil and a[5]~=P.none then P.fail("NotImplementedError","dir_fd") end
      local root=""
      if a[2] and a[2]~=P.none then root=H.path(a[2]) end
      local it=paths.scan(P,root,pat,{
        recursive=P.truth(a[3] or false),hidden=P.truth(a[4] or false),follow=true,
        wrap=function(path)
          if not pat:find("[*?%[]") then path=pat end
          return H.wrap(b and fsname.encode(P,path) or path,b)
        end,
      })
      if key=="iglob" then return it end
      return P.call(P.builtins.list,{it},{})
    end,{pathname=1,root_dir=2,recursive=3,include_hidden=4,dir_fd=5})
  end
end
return M
