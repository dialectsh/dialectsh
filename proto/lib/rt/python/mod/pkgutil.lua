-- SPDX-License-Identifier: MIT
-- Python imports pkgutil for package discovery, resources and dotted name resolution.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local fn,_,get = R.need("python/nativeargs")(P)
  local path,search,entries,regular = R.need("python/packagefiles")(P)
  local N,B = P.none,P.builtins
  G.ModuleInfo = H.method(P.import_module("collections",0),"namedtuple","ModuleInfo","module_finder name ispkg")
  local function modules(paths,prefix,recurse,onerror)
    if paths == nil or paths == N then paths = search() end
    if type(paths) == "string" then P.fail("ValueError","path must be None or list of paths to look for modules in") end
    if prefix == nil then prefix = "" end
    if type(prefix) ~= "string" then P.fail("TypeError", P.must_be("prefix","str",prefix)) end
    if onerror ~= nil and onerror ~= N and not H.call(B.callable,onerror) then
      P.fail("TypeError", "'"..P.type_name(onerror).."' object is not callable")
    end
    local result,seen,visited = {},{},{}
    local function scan(dir,base)
      if type(dir) ~= "string" then return end
      if dir == "" then dir = "." end
      local real = vp.realpath(dir)
      if not real or visited[real] then return end
      visited[real] = true
      for _,item in ipairs(entries(dir)) do
        local name = item:match("^([^.]+)%.py$")
        local folder = dir.."/"..item
        local pkg = not item:find("%.") and regular(folder.."/__init__.py")
        if pkg then name = item end
        if name and name ~= "__init__" and not seen[base..name] then
          local key = base..name
          seen[key] = true
          result[#result+1] = H.call(G.ModuleInfo,N,key,pkg)
          if pkg and recurse then
            local ok,mod = pcall(P.import_module,key,0)
            if ok then
              for child in P.iter(P.attr(mod,"__path__")) do scan(child,key..".") end
            elseif onerror ~= nil and onerror ~= N then H.call(onerror,key)
            elseif not P.is_exception(mod) or not P.matches(mod,B.ImportError) then error(mod,0) end
          end
        end
      end
    end
    for dir in P.iter(paths) do scan(dir,prefix) end
    return P.iter_object(P.list(result))
  end
  G.iter_modules = fn({"path","prefix"},0,modules)
  G.walk_packages = fn({"path","prefix","onerror"},0,function(paths,prefix,err) return modules(paths,prefix,true,err) end)
  G.extend_path = fn({"path","name"},2,function(paths,name)
    if P.kind(paths) ~= "list" then return paths end
    if type(name) ~= "string" or name:find("%z") then
      P.fail("TypeError", type(name) ~= "string" and P.must_be("name","str",name) or "embedded null character")
    end
    local result = H.array(paths)
    local parent,leaf = name:match("^(.+)%.([^.]+)$")
    local dirs = search()
    if parent then dirs = get(P.lookup(P.modules,parent) or N,"__path__",P.list({})) end
    for dir in P.iter(dirs) do
      if type(dir) == "string" then
        local p = H.method(path(dir,leaf or name),"absolute")
        local s = P.show(p)
        if H.method(p,"is_dir") and H.method(P.list(result),"count",s) == 0 then result[#result+1] = s end
      end
    end
    return P.list(result)
  end)
  G.get_data = fn({"package","resource"},2,function(name,file)
    if type(name) ~= "string" or type(file) ~= "string" then
      P.fail("TypeError",
        P.must_be(type(name) ~= "string" and "package" or "resource","str",type(name) ~= "string" and name or file))
    end
    if file:find("%z") then P.fail("ValueError","embedded null byte") end
    local ok,mod = pcall(P.import_module,name,0)
    if not ok then
      if P.is_exception(mod) and P.matches(mod,B.ModuleNotFoundError) and get(mod,"name") == name then return N end
      error(mod,0)
    end
    local origin = get(mod,"__file__")
    if origin == N then return N end
    return H.method(H.method(P.attr(path(origin),"parent"),"joinpath",file),"read_bytes")
  end)
  local function valid(s)
    for part in (s.."."):gmatch("([^.]*)%.") do
      if not H.method(part,"isidentifier") then return false end
    end
    return true
  end
  G.resolve_name = fn({"name"},1,function(name)
    if type(name) ~= "string" then
      P.fail("TypeError", "expected string or bytes-like object, got '"..P.type_name(name).."'")
    end
    local left,right = name:match("^([^:]+):(.*)$")
    local text = left or name
    if not valid(text) or (right and right ~= "" and not valid(right)) then
      P.fail("ValueError","invalid format: "..P.repr(name))
    end
    local obj,mod
    for part in text:gmatch("[^.]+") do
      if not mod then mod,obj = part,P.import_module(part,0)
      elseif mod == "" then obj = P.attr(obj,part)
      else
        local ok,nextobj = pcall(P.import_module,mod.."."..part,0)
        if ok then mod,obj = mod.."."..part,nextobj
        elseif not left and P.is_exception(nextobj) and P.matches(nextobj,B.ImportError) then mod,obj = "",P.attr(obj,part)
        else error(nextobj,0) end
      end
    end
    for part in (right or ""):gmatch("[^.]+") do obj = P.attr(obj,part) end
    return obj
  end)
end
return M
