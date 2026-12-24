-- SPDX-License-Identifier: MIT
-- Python imports importlib.metadata for distribution metadata and entry points.
local M = {}
function M.init(P, G)
  local fn,bindArgs = R.need("python/nativeargs")(P)
  local H = R.need("python/stdlib")(P)
  local path,search,entries,regular = R.need("python/packagefiles")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local ep,eps,dist,headers = {},{},{},{}
  G.EntryPoint = P.class("EntryPoint",{},ep)
  G.EntryPoints = P.class("EntryPoints",{B.tuple},eps)
  G.Distribution = P.class("Distribution",{},dist)
  G.PackageNotFoundError = P.class("PackageNotFoundError",{B.ModuleNotFoundError},{
    __str__=nativeMethod(function(a) return "No package metadata was found for "..P.show(P.get(P.attr(a[1],"args"),0)) end)
  })
  local Metadata = P.class("PackageMetadata",{},headers)
  local function prop(ns,name,read)
    ns[name] = H.call(B.property,P.native(function(a) return read(a[1]) end))
  end
  local function field(ns,key)
    prop(ns,key,function(obj) return obj[key] end)
  end
  local function normalized(name)
    return (name:lower():gsub("[-_.]+","-"))
  end
  local function trim(s) return (s:match("^%s*(.-)%s*$")) end
  local function read(dir,name)
    local file = dir.."/"..name
    if not regular(file) then return N end
    return H.method(path(file),"read_text")
  end
  local function metadata(data)
    local obj = P.instance(Metadata)
    obj.fields,obj.keys = {},{}
    local last
    for line in (data.."\n"):gmatch("([^\n]*)\n") do
      if line == "" then break end
      if line:match("^%s") and last then last[#last] = last[#last].."\n"..line
      else
        local key,v = line:match("^([^:]+):%s*(.*)$")
        if key then
          obj.keys[#obj.keys+1] = key
          key = key:lower()
          last = obj.fields[key] or {}
          obj.fields[key] = last
          last[#last+1] = v
        end
      end
    end
    return obj
  end
  local function lookup(obj,key,default,all)
    if type(key) ~= "string" then P.fail("TypeError", P.must_be("the name of a header","str",key)) end
    local values = obj.fields[key:lower()]
    if values then return all and P.list({table.unpack(values)}) or values[1] end
    return H.optional(default,N)
  end
  headers.__getitem__ = nativeMethod(function(a) return lookup(a[1],a[2]) end)
  headers.get = nativeMethod(function(a,k) return lookup(bindArgs(a,k,{"self","name","failobj"},2)) end)
  headers.get_all = nativeMethod(function(a,k)
    local obj,key,d = bindArgs(a,k,{"self","name","failobj"},2)
    return lookup(obj,key,d,true)
  end)
  headers.__iter__ = nativeMethod(function(a) return P.iter_object(P.list(a[1].keys)) end)
  headers.__contains__ = nativeMethod(function(a) return lookup(a[1],a[2]) ~= N end)
  headers.keys = nativeMethod(function(a) return P.list({table.unpack(a[1].keys)}) end)
  local function point(name,value,group,owner)
    if type(name) ~= "string" or type(value) ~= "string" or type(group) ~= "string" then
      P.fail("TypeError", "the name, value and group of an entry point must be strings")
    end
    local obj = P.instance(G.EntryPoint)
    obj.name,obj.value,obj.group,obj.dist = name,value,group,owner or N
    obj.module = value:match("^%s*([%w_.]+)") or ""
    obj.attr = value:match(":%s*([%w_.]+)") or N
    local extras = {}
    for item in (value:match("%[(.-)%]") or ""):gmatch("[%w_.-]+") do extras[#extras+1] = item end
    obj.extras = P.list(extras)
    return obj
  end
  G.EntryPoint.constructor = fn({"name","value","group"},3,point)
  for _,key in ipairs({"name","value","group","dist","module","attr","extras"}) do field(ep,key) end
  ep.load = nativeMethod(function(a,k)
    local obj = bindArgs(a,k,{"self"},1)
    local result = P.import_module(obj.module,0)
    if obj.attr ~= N then
      for key in obj.attr:gmatch("[^.]+") do result = P.attr(result,key) end
    end
    return result
  end)
  ep.__repr__ = nativeMethod(function(a)
    local x = a[1]
    return "EntryPoint(name="..P.repr(x.name)..", value="..P.repr(x.value)..", group="..P.repr(x.group)..")"
  end)
  local function sequence(values)
    local obj = P.instance(G.EntryPoints)
    obj.storage = P.tuple(values)
    return obj
  end
  local function selected(values,kw)
    local result = {}
    for _,obj in ipairs(values) do
      local ok = true
      for _,pair in ipairs(kw) do
        if not P.eq(P.attr(obj,pair[1]),pair[2]) then
          ok = false
          break
        end
      end
      if ok then result[#result+1] = obj end
    end
    return sequence(result)
  end
  eps.select = nativeMethod(function(a,k)
    if #a ~= 1 then P.bad_call(a, nil, 1, 1) end
    return selected(a[1].storage.data,k)
  end)
  eps.__getitem__ = nativeMethod(function(a)
    for _,obj in ipairs(a[1].storage.data) do
      if obj.name == a[2] then return obj end
    end
    P.fail("KeyError",a[2])
  end)
  for _,key in ipairs({"group","name"}) do
    prop(eps,key.."s",function(obj)
      local values = P.setof({})
      for _,x in ipairs(obj.storage.data) do P.push(values,x[key]) end
      return values
    end)
  end
  local function points(obj)
    local text = read(obj.dir,"entry_points.txt")
    local items,group = {}
    if text ~= N then
      for line in text:gmatch("[^\n]+") do
        line = trim(line)
        if line:sub(1,1) == "[" then group = line:match("^%[(.-)%]$")
        elseif group and not line:find("^[#;]") then
          local name,v = line:match("^([^=]+)=(.*)$")
          if name then items[#items+1] = point(trim(name),trim(v),group,obj) end
        end
      end
    end
    return items
  end
  prop(dist,"requires",function(obj) return lookup(obj.metadata,"Requires-Dist",N,true) end)
  prop(dist,"entry_points",function(obj) return sequence(points(obj)) end)
  for _,key in ipairs({"name","version","metadata"}) do field(dist,key) end
  dist.read_text = nativeMethod(function(a,k)
    local obj,file = bindArgs(a,k,{"self","filename"},2)
    if type(file) ~= "string" or file:find("%z") then
      P.fail("TypeError", type(file) ~= "string" and P.must_be("filename","str",file) or "embedded null character")
    end
    return read(obj.dir,file)
  end)
  dist.locate_file = nativeMethod(function(a,k)
    local obj,file = bindArgs(a,k,{"self","path"},2)
    return path(obj.root,file)
  end)
  local function discover(paths,name)
    local result = {}
    for root in P.iter(paths) do
      if type(root) ~= "string" then root = H.call(P.attr(P.import_module("os",0),"fspath"),root) end
      if root == "" then root = "." end
      for _,folder in ipairs(entries(root)) do
        local stem = folder:match("^(.-)%.dist%-info$")
        if stem and (not name or normalized(stem:match("^[^-]+") or stem) == name) then
          local dir = root.."/"..folder
          local data = read(dir,"METADATA")
          if data ~= N then
            local obj = P.instance(G.Distribution)
            obj.root,obj.dir,obj.metadata = root,dir,metadata(data)
            obj.name,obj.version = lookup(obj.metadata,"Name"),lookup(obj.metadata,"Version")
            if obj.name ~= N and (not name or normalized(obj.name) == name) then
              result[#result+1] = obj
              if name then return result end
            end
          end
        end
      end
    end
    return result
  end
  local function distribution(name)
    if type(name) ~= "string" then P.fail("TypeError", P.must_be("the name of a distribution","str",name)) end
    if name == "" then P.fail("ValueError","A distribution name is required.") end
    local obj = discover(search(),normalized(name))[1]
    if not obj then
      local err = H.call(G.PackageNotFoundError,name)
      err.attrs.name = name
      P.raise(err)
    end
    return obj
  end
  G.distribution = fn({"distribution_name"},1,distribution)
  G.version = fn({"distribution_name"},1,function(name) return distribution(name).version end)
  G.metadata = fn({"distribution_name"},1,function(name) return distribution(name).metadata end)
  G.requires = fn({"distribution_name"},1,function(name) return P.attr(distribution(name),"requires") end)
  G.distributions = fn({"path","name"},0,function(paths,name)
    if name == N then name = nil end
    if name ~= nil and type(name) ~= "string" then P.fail("TypeError", P.must_be("name","str",name)) end
    return P.iter_object(P.list(discover(H.optional(paths,search()),name and normalized(name))))
  end,0)
  G.entry_points = P.native(function(a,k)
    if #a ~= 0 then P.bad_call(a, nil, 0, 0) end
    local values,seen = {},{}
    for _,obj in ipairs(discover(search())) do
      local key = normalized(obj.name)
      if not seen[key] then
        seen[key] = true
        for _,item in ipairs(points(obj)) do values[#values+1] = item end
      end
    end
    return selected(values,k)
  end)
end
return M
