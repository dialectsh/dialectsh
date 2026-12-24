-- SPDX-License-Identifier: MIT
-- Python imports ntpath for Windows path conventions and operations.
local function windows(s) return (s:gsub("/","\\")) end

local function parts(s)
  local p = windows(s)
  if p:sub(1,2)=="\\\\" then
    local start = p:sub(1,8):upper()=="\\\\?\\UNC\\" and 9 or 3
    local server = p:find("\\",start,true)
    local share = server and p:find("\\",server+1,true)
    if not share then return s,"","" end
    return s:sub(1,share-1),s:sub(share,share),s:sub(share+1)
  end
  local n = p:sub(2,2)==":" and 2 or 0
  local root = p:sub(n+1,n+1)=="\\" and 1 or 0
  return s:sub(1,n),s:sub(n+1,n+root),s:sub(n+root+1)
end

local function split(s)
  local drive,root,tail = parts(s)
  local base = tail:match("^.*[/\\](.*)$") or tail
  return drive..root..tail:sub(1,#tail-#base):gsub("%f[/\\][/\\]+$",""),base
end

local function norm(s)
  local drive,root,tail = parts(windows(s))
  local stack = {}
  for x in tail:gmatch("[^\\]+") do
    if x==".." and #stack>0 and stack[#stack]~=".." then
      table.remove(stack)
    elseif x~="." and (x~=".." or root=="") then
      stack[#stack+1] = x
    end
  end
  local result = drive..root..table.concat(stack,"\\")
  return result=="" and "." or result
end

local M = {}
function M.init(P, G)
  local H = R.need("python/oshost").new(P,G)
  G.sep,G.altsep,G.pathsep,G.extsep,G.curdir,G.pardir,G.devnull = "\\","/",";",".",".","..","nul"
  local function unary(name,fn)
    H.define(name,1,1,function(a)
      local s,b = H.path(a[1],true)
      local values = {fn(s)}
      for i,v in ipairs(values) do values[i] = H.wrap(v,b) end
      if #values==1 then return values[1] end
      return P.tuple(values)
    end)
  end
  unary("normpath",norm)
  unary("normcase",function(s) return windows(s):lower() end)
  unary("splitroot",parts)
  unary("splitdrive",function(s)
    local d,r,t = parts(s)
    return d,r..t
  end)
  unary("split",split)
  unary("dirname",function(s) return (split(s)) end)
  unary("basename",function(s) return select(2,split(s)) end)
  unary("splitext",function(s)
    local _,base = split(s)
    local before,ext = base:match("^(.*)(%.[^.]*)$")
    if not before or not before:find("[^.]") then return s,"" end
    return s:sub(1,#s-#ext),ext
  end)
  H.define("isabs",1,1,function(a)
    local s = windows(H.path(a[1],true))
    return s:sub(1,2)=="\\\\" or s:sub(2,3)==":\\"
  end)
  H.define("join",1,math.huge,function(a)
    local s,b = H.path(a[1],true)
    local d,r,t = parts(s)
    for i=2,#a do
      local item,bytes = H.path(a[i],true)
      if bytes~=b then P.fail("TypeError","mixed path types") end
      local drive,root,tail = parts(item)
      if root~="" or drive~="" and drive:lower()~=d:lower() then
        r,t = root,tail
      else
        if t~="" and not t:find("[/\\]$") then t = t.."\\" end
        t = t..tail
      end
      if drive~="" then d = drive end
    end
    if d~="" and not d:find("[:\\/]$") and r=="" and t~="" then r = "\\" end
    return H.wrap(d..r..t,b)
  end)
end
return M
