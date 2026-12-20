-- SPDX-License-Identifier: MIT
-- Install directory traversal and entry operations for os.
local dfs = require("dfs")
local function join(dir,name)
  if dir == "" or dir:sub(-1) == "/" then return dir .. name end
  return dir .. "/" .. name
end
local function install(P,G,H)
  local N = P.none
  local entry,scan = {},{}
  G.DirEntry = P.class("DirEntry",{G.PathLike},entry)
  local Scanner = P.class("ScandirIterator",{},scan)
  local function method(ns,key,fn,follow)
    ns[key] = P.native_method(function(a,k)
      if #a ~= 1 or #k > 1 then P.fail("TypeError") end
      if #k == 1 and (not follow or k[1][1] ~= "follow_symlinks") then P.fail("TypeError") end
      return fn(a[1],#k == 1 and not P.truth(k[1][2]))
    end)
  end
  method(entry,"__fspath__",function(e) return e.path end)
  method(entry,"__repr__",function(e) return "<DirEntry "..P.repr(e.name)..">" end)
  method(entry,"stat",function(e,nf) return H.stat(e.path,nf) end,true)
  method(entry,"inode",function(e) return H.check(e.path,nil,dfs.stat(e.raw,true)).ino end)
  method(entry,"is_symlink",function(e) return e.ft == "l" end)
  for key,ft in pairs({is_dir="d",is_file="f"}) do
    method(entry,key,function(e,nf)
      if e.ft ~= "l" or nf then return e.ft == ft end
      local st,msg,n = dfs.stat(e.raw)
      if n == 2 then return false end
      return H.check(e.path,nil,st,msg,n).type == ft
    end,true)
  end
  local function close(it)
    it.rows = {}
    return N
  end
  method(scan,"close",close)
  method(scan,"__enter__",function(it) return it end)
  scan.__exit__ = P.native_method(function(a) return close(a[1]) end)
  method(scan,"__iter__",function(it) return it end)
  method(scan,"__next__",function(it)
    it.i = it.i+1
    local row = it.rows[it.i]
    if not row then P.fail("StopIteration") end
    local e = P.instance(G.DirEntry)
    e.raw,e.ft = join(it.dir,row[1]),row[2]
    e.name,e.path = H.wrap(row[1],it.b),H.wrap(e.raw,it.b)
    P.write_attribute(e,"name",e.name)
    P.write_attribute(e,"path",e.path)
    return e
  end)
  for _,key in ipairs({"listdir","scandir"}) do
    H.define(key,0,1,function(a)
      local dir,b,obj = H.path((a[1] == nil or a[1] == N) and "." or a[1])
      local rows = H.check(obj,nil,dfs.readdir(dir))
      if key == "listdir" then
        for i,row in ipairs(rows) do rows[i] = H.wrap(row[1],b) end
        return P.list(rows)
      end
      local it = P.instance(Scanner)
      it.dir,it.b,it.rows,it.i = dir,b,rows,0
      return it
    end,{path=1})
  end
  H.define("walk",1,4,function(a)
    local down = a[2] == nil or P.truth(a[2])
    local follow = P.truth(a[4] or false)
    local function visit(top)
      local dir,b,obj = H.path(top)
      local rows,msg,n = dfs.readdir(dir)
      if not rows then
        if a[3] ~= nil and a[3] ~= N then
          local _,exc = pcall(H.check,obj,nil,nil,msg,n)
          P.call(a[3],{exc},{})
        end
        return
      end
      local dirs,files = {},{}
      for _,row in ipairs(rows) do
        local ft = row[2]
        if ft == "l" then ft = (dfs.stat(join(dir,row[1])) or {}).type end
        local target = ft == "d" and dirs or files
        target[#target+1] = H.wrap(row[1],b)
      end
      local names = P.list(dirs)
      local result = P.tuple({obj,names,P.list(files)})
      if down then P.yieldval(result) end
      for name in P.iter(names) do
        local child = join(dir,H.path(name))
        if follow or (dfs.stat(child,true) or {}).type ~= "l" then visit(H.wrap(child,b)) end
      end
      if not down then P.yieldval(result) end
    end
    return P.generator(function()
      visit(a[1])
      return N
    end)
  end,{top=1,topdown=2,onerror=3,followlinks=4})
end
return {install=install}
