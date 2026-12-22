-- SPDX-License-Identifier: MIT
-- Share path matching and traversal between glob and pathlib.
local dfs=require("dfs")
local fsname=R.need("python/fsname")
local M={}
function M.join(dir,name)
  if dir=="" or dir:sub(-1)=="/" then return dir..name end
  return dir.."/"..name
end

function M.matcher(P,sensitive)
  if sensitive~=nil and sensitive~=P.none then sensitive=P.truth(sensitive) end
  local fn=P.attr(P.import_name("fnmatch",nil,0),"fnmatchcase")
  return function(name,pat)
    if sensitive==false then
      name=P.call(P.attr(name,"lower"),{},{})
      pat=P.call(P.attr(pat,"lower"),{},{})
    end
    return P.call(fn,{name,pat},{})
  end
end

function M.scan(P,root,pattern,opt)
  if opt.sensitive~=nil and opt.sensitive~=P.none then opt.sensitive=P.truth(opt.sensitive) end
  local match=M.matcher(P,opt.sensitive)
  local parts={}
  for p in pattern:gmatch("[^/]+") do
    if not (opt.path and p=="**" and parts[#parts]=="**") then parts[#parts+1]=p end
  end
  local slash=pattern:sub(-1)=="/"
  local start=""
  if pattern:sub(1,1)=="/" then start="/" root="" end
  local function disk(path)
    path=fsname.encode(P,path)
    local full=M.join(root,path)
    if path=="" then full=root end
    return full=="" and "." or full
  end
  local function directory(path)
    if opt.isdir then return opt.isdir(path) end
    return (dfs.stat(disk(path)) or {}).type=="d"
  end
  local function emit(path)
    if slash and not directory(path) then return end
    if slash and (not opt.path or opt.preserve_slash) then path=M.join(path,"") end
    if path~="" or opt.path then P.yieldval(opt.wrap(path,true)) end
  end
  local function visit(path,i,nested)
    local part=parts[i]
    if not part then return emit(path) end
    local deep=opt.recursive and part=="**"
    if deep and not nested and not directory(path) then return end
    if deep then
      if i<#parts then visit(path,i+1)
      elseif opt.preserve_slash and not nested and path~="" then emit(M.join(path,""))
      elseif opt.path or nested then emit(path)
      elseif path~="" then emit(M.join(path,"")) end
    elseif opt.sensitive~=false and not part:find("[*?%[]") then
      if opt.path and part==".." then
        if directory(path) then visit(M.join(path,part),i+1) end
        return
      end
      local child=M.join(path,part)
      local exists
      if opt.exists then exists=opt.exists(child)
      else exists=dfs.stat(disk(child),true) end
      if exists then visit(child,i+1) end
      return
    end
    local rows
    if opt.entries then rows=opt.entries(path,deep)
    else rows=dfs.readdir(disk(path)) end
    for _,row in ipairs(rows or {}) do
      local name=row[1]
      if not opt.entries then name=fsname.decode(P,name) end
      if opt.hidden or name:sub(1,1)~="." or part:sub(1,1)=="." then
        local child=M.join(path,name)
        if deep then
          local descend=row[2]=="d" or (opt.follow and row[2]=="l" and directory(child))
          if descend then visit(child,i,true)
          elseif i==#parts and not (opt.path and slash) then emit(child) end
        elseif match(name,part) then visit(child,i+1) end
      end
    end
  end
  return P.generator(function()
    if pattern~="" or opt.path then visit(start,1) end
    return P.none
  end)
end
return M
