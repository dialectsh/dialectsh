-- SPDX-License-Identifier: MIT
-- Share file and path operations across shutil, tarfile and zipfile.
local dfs=require("dfs")
local join=R.need("python/pathglob").join
return function(P)
  local H=R.need("python/stdlib")(P)
  local os=P.import_module("os",0)
  local function close(f) H.method(f,"close") end
  local guard={__close=function(g) close(g.file) end}
  local A={}
  function A.read(path)
    local f <close> = setmetatable({file=H.call(P.builtins.open,path,"rb")},guard)
    return P.buffer(H.method(f.file,"read"))
  end
  function A.write(path,s,mode)
    local f <close> = setmetatable({file=H.call(P.builtins.open,path,mode or "wb")},guard)
    if type(s)=="function" then return s(f.file) end
    H.method(f.file,"write",P.bytes(s))
  end
  function A.children(path)
    local names=H.array(H.method(os,"listdir",path))
    table.sort(names)
    return names
  end
  function A.extract(entries,root,overwrite)
    root=H.method(os,"fspath",root)
    if type(root)~="string" then P.fail("TypeError", P.must_be("the directory","str",root)) end
    local dirs,files={},{}
    local function directory(path)
      if dirs[path] then return end
      local st=dfs.stat(path,true)
      if files[path] or st and st.type~="d" then P.fail("OSError","unsafe extraction directory") end
      dirs[path]=true
      dirs[#dirs+1]=path
    end
    directory(root)
    for _,entry in ipairs(entries) do
      local path,name=root,entry.name
      if name:find("^/") or name:find("%z") or entry.special then P.fail("ValueError","unsafe archive member") end
      local parts={}
      for part in name:gmatch("[^/]+") do
        if part==".." then P.fail("ValueError","parent traversal in archive") end
        if part~="." then parts[#parts+1]=part end
      end
      for i,part in ipairs(parts) do
        path=join(path,part)
        if i<#parts or entry.dir then directory(path) end
      end
      if not entry.dir then
        local st=dfs.stat(path,true)
        if dirs[path] or not overwrite and (files[path] or st) or st and st.type~="f" then
          P.fail("FileExistsError",path)
        end
        files[path]=entry.data
      end
    end
    for _,path in ipairs(dirs) do H.method(os,"makedirs",path,511,true) end
    for path,data in pairs(files) do
      if overwrite then
        local st=dfs.stat(path,true)
        if st then
          if st.type~="f" then P.fail("FileExistsError",path) end
          H.method(os,"unlink",path)
        end
      end
      A.write(path,data,"xb")
    end
    return P.none
  end
  return A
end
