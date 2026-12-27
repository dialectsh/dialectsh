-- SPDX-License-Identifier: MIT
-- An immutable image holds Lua initializers. Only modules and namespaces
-- belong in the per-interpreter cache.
local source = R.need("python/source")
local image = R.need("python/frozen")
-- File conventions replace a registration manifest. For example,
-- collections.abc loads through R.need from mod/collections/abc.lua. Only the
-- library loader's existence check decides, so a release build finds them in
-- its embedded library.
local MODDIR = (DSH_LIB or ".") .. "/rt/python/mod/"
local EXTDIR = (DSH_LIB or ".") .. "/rt/python/ext/"
-- no-pyext beside a development binary (build.sh DSH_PYEXT=0) turns ext/
-- off; a release build embeds ext/ and never looks for the marker.
local exe = not vp.libembedded() and vp.realpath("/proc/self/exe")
local extensions = not (exe and vp.stat(exe:match("^.*/") .. "no-pyext"))
-- Cache initializer paths across scripts, with false for missing files.
local native_paths = {}
local function native(name, ext)
  if type(name) ~= "string" then return false end
  local key = (ext and "ext/" or "mod/") .. name
  local known = native_paths[key]
  if known ~= nil then return known end
  local parts = {}
  for part in (name .. "."):gmatch("([^.]*)%.") do
    if not part:match("^[%a_][%w_]*$") then
      parts = {}
      break
    end
    parts[#parts + 1] = part
  end
  local rel = table.concat(parts, "/")
  local path = false
  if rel ~= "" and #rel == #name and vp.libhas((ext and EXTDIR or MODDIR) .. rel .. ".lua") then
    path = (ext and "python/ext/" or "python/mod/") .. rel
  end
  native_paths[key] = path
  return path
end
local function split_module_name(name)
  return name:match("^(.+)%.([^.]+)$")
end

local M = {}

function M.install(P)
  local B, kind, fail, N = P.builtins, P.kind, P.fail, P.none
  if image.version ~= 1 then P.unsupported("incompatible frozen image") end
  local modules = P.dict()
  P.modules = modules
  local cache = setmetatable({}, {
    __index = function(_, key) return P.lookup(modules, key) end,
    __newindex = function(_, key, value)
      if value == nil then
        if P.has(modules, key) then P.delete(modules, key) end
      else P.set(modules, key, value) end
    end,
  })
  local ns = {}
  local Module = P.class("module", {B.object}, ns)
  Module.has_dict = true
  local function module(name, mapping)
    local obj = P.instance(Module)
    obj.attributes, obj.module_name = mapping, name
    -- Publish before execution so circular imports see the partial module.
    cache[name] = obj
    return obj
  end
  function P.setup_modules(globals, file)
    module("__main__", globals).origin = file
    module("builtins", P.default_builtins())
  end
  ns.__dict__ = P.call(B.property, {P.native(function(args)
    if kind(args[1]) ~= "instance" or args[1].cls ~= Module then
      fail("TypeError", P.wrong_receiver("__dict__", "module", args[1]))
    end
    return args[1].attributes
  end)}, {})
  ns.__getattr__ = P.native_method(function(args, kw)
    if #args ~= 2 or #kw ~= 0 then P.bad_call(args, kw, 2, 2) end
    local obj, name = args[1], args[2]
    if not P.isinstance(obj, Module) then fail("AttributeError", name) end
    local hook = P.read_attribute(obj, "__getattr__")
    if hook ~= nil then return P.call(hook, {name}, {}) end
    local module = P.read_attribute(obj, "__name__")
    if type(module) == "string" then
      fail("AttributeError", "module "..P.repr(module).." has no attribute "..P.repr(name))
    end
    fail("AttributeError", "module has no attribute "..P.repr(name))
  end)
  ns.__repr__ = P.native_method(function(args)
    local obj = args[1]
    if kind(obj) ~= "instance" or obj.cls ~= Module then
      fail("TypeError", P.wrong_receiver("__repr__", "module", obj))
    end
    if obj.origin then return "<module '" .. obj.module_name .. "' from '" .. obj.origin .. "'>" end
    local source = (obj.module_name == "builtins" or obj.module_name == "sys") and "built-in" or "frozen"
    return "<module '" .. obj.module_name .. "' (" .. source .. ")>"
  end)
  Module.constructor = P.native(function() fail("TypeError", "module construction is unsupported") end)

  local function missing(name, detail, cls, path)
    local obj = P.make_exception(cls or B.ModuleNotFoundError, {detail or "No module named '" .. name .. "'"})
    obj.attrs.name, obj.attrs.path = name, path or N
    P.raise(obj)
  end
  local function optional(obj, name)
    local ok, value = pcall(P.attr, obj, name)
    if ok then return value end
    if P.is_exception(value) and P.matches(value, B.AttributeError) then return nil end
    error(value, 0)
  end
  local name_classes = R.need("python/module_classes")(P)
  local Spec = P.class("ModuleSpec", {}, {})
  Spec.has_dict = true
  local function find(name, owner, key)
    local record = image.modules[name]
    if not record then
      local path = native(name)
      if path then record = R.need(path) end
    end
    if record then return record end
    if key and name=="encodings."..key and R.need("python/codec_names")[key]==key then
      return {init=function(runtime,G)
        local H=R.need("python/stdlib")(runtime)
        local info=H.method(runtime.import_module("codecs",0),"lookup",key)
        G.getregentry=runtime.native(function() return info end)
        for _,field in ipairs({"IncrementalDecoder","IncrementalEncoder","StreamReader","StreamWriter"}) do
          G[field]=runtime.attr(info,field:lower())
        end
      end}
    end
    local paths
    if owner ~= nil then
      paths = optional(owner, "__path__")
      if paths == nil then
        local parent = name:match("^(.+)%.")
        missing(name, "No module named '" .. name .. "'; '" .. parent .. "' is not a package")
      end
    elseif P.sys then
      paths = P.lookup(P.sys, "path")
    else
      paths = P.path
    end
    if paths then record = source.find(P, paths, key or name) end
    local ext = extensions and native(name, true)
    if ext then
      if not record then return R.need(ext), true end
      for _, dir in ipairs(record.dirs or {}) do
        for _, entry in ipairs(require("dfs").readdir(dir) or {}) do
          if entry[1]:match("%.so$") and not R.need(ext).prefer_source then return R.need(ext), true end
        end
      end
    end
    return record
  end

  local function specification(record, name, parent)
    local package = record.package and name or parent or ""
    local paths = record.package and P.list(record.dirs or {}) or N
    local spec = P.instance(Spec)
    spec.attrs.name, spec.attrs.parent = name, package
    spec.attrs.origin = record.filename or record.origin or N
    spec.attrs.has_location = record.filename ~= nil
    spec.attrs.submodule_search_locations = paths
    return spec
  end

  function P.find_spec(name)
    if cache[name] == N then return N end
    if cache[name] then return optional(cache[name],"__spec__") or N end
    local parent,key = split_module_name(name)
    local owner = parent and P.import_module(parent,0)
    local record = find(name,owner,key)
    if not record then return N end
    return specification(record,name,parent)
  end

  local function initialize(obj, record, name, parent, main, extension)
    local mapping = obj.attributes
    local spec = specification(record,name,parent)
    local package,paths = spec.attrs.parent,spec.attrs.submodule_search_locations
    P.set(mapping, "__spec__", spec)
    P.set(mapping, "__name__", main and "__main__" or name)
    P.set(mapping, "__package__", package)
    if record.filename or record.namespace then P.set(mapping, "__file__", record.filename or N) end
    if record.package then P.set(mapping, "__path__", paths) end
    obj.extension = extension
    obj.package, obj.origin = record.package, record.filename
    if obj.initializing then spec.attrs._initializing = true end
    local guard <close> = setmetatable({}, {__close=function()
      if obj.initializing then spec.attrs._initializing = false end
    end})
    local first = P.class_serial
    source.execute(P, record, mapping)
    if record.init and not record.filename then name_classes(name, mapping, first) end
  end

  local function cached(name)
    local value = cache[name]
    if value ~= nil and value ~= N then
      -- A spec descriptor can replace or remove the module while it runs.
      local spec = optional(value,"__spec__")
      if spec ~= nil and spec ~= N then
        local initializing = optional(spec,"_initializing")
        if initializing ~= nil then P.truth(initializing) end
      end
      value = cache[name]
    end
    if value == N then missing(name, "import of " .. name .. " halted; None in sys.modules") end
    return value
  end

  local function load_module(name, optional_child)
    local existing = cached(name)
    if existing ~= nil then return existing end
    local parent, key = split_module_name(name)
    local owner
    if parent then
      owner = load_module(parent)
      -- Importing a package may have initialized this very child.
      existing = cached(name)
      if existing ~= nil then return existing end
    end
    local record, extension = find(name, owner, key)
    if not record then
      if optional_child then return end
      missing(name)
    end
    local mapping = P.dict()
    P.set(mapping, "__doc__", N)
    local obj = module(name, mapping)
    obj.initializing = true
    local ok, err = pcall(initialize, obj, record, name, parent, nil, extension)
    obj.initializing = false
    if not ok then
      cache[name] = nil
      error(err, 0)
    end
    -- Initialization can replace the module in sys.modules.
    obj = cache[name]
    if obj == nil then fail("KeyError", name) end
    if owner then P.setattr(owner, key, obj) end
    return obj
  end

  -- The module -m NAME runs: its record, its whole name and its package. Loading a package needs a frame to run in.
  local function find_command(name)
    local mapping = cache.__main__.attributes
    local context = {globals=mapping, locals=mapping, filename="<"..name..">", builtins=P.default_builtins()}
    local frame <close> = P.frame(P.code("<module>",1,{},{},{},context), context, {}, mapping)
    local asked, parent, key = name, split_module_name(name)
    local record = find(name, parent and load_module(parent), key)
    if record and record.package then
      parent, name = name, name .. ".__main__"
      record = find(name, load_module(parent), "__main__")
    end
    -- Of the native modules those run that have a command: M.entry, or M.command where main() is it, as in CPython.
    if record and record.entry then return nil, record.entry(P) end
    if record and record.command then
      P.set(P.attr(load_module("sys"),"argv"), 0, name:gsub("%.","/")..".py")
      return nil, P.call(P.attr(load_module(name),"main"), {}, {})
    end
    local function refuse(message) P.raise(P.call(B.SystemExit, {"dialectsh-python: " .. message}, {})) end
    if native(asked) then
      refuse(R.need("hints_python").module(asked, true) .. "; docs/frontends/python.md names the modules -m runs")
    end
    if not record and name ~= asked then
      refuse("No module named " .. name .. "; '" .. asked .. "' is a package and cannot be directly executed")
    end
    if not record then refuse(R.need("hints_python").module(name)) end
    if record.package or not record.filename then missing(name, "No executable source for " .. name) end
    return record, name, parent
  end

  function P.run_module(name)
    local sys = load_module("sys")
    P.set(P.path, 0, vp.getcwd())
    P.set(P.attr(sys,"argv"), 0, "-m")
    local record, full, parent = find_command(name)
    if not record then return end
    P.set(P.attr(sys,"argv"), 0, record.filename)
    initialize(cache.__main__, record, full, parent, true)
  end

  local function resolve(name, level, globals)
    if level == 0 then
      if name == "" then fail("ValueError", "Empty module name") end
      return name
    end
    if level < 0 then fail("ValueError", "level must be >= 0") end
    if kind(P.payload(globals)) ~= "dict" then fail("KeyError", "'__name__' not in globals") end
    local mapping = P.payload(globals)
    local package = P.lookup(mapping, "__package__")
    if package == nil or package == N then
      package = P.lookup(mapping, "__name__")
      if package == nil then fail("KeyError", "'__name__' not in globals") end
      if type(package) == "string" and not P.has(mapping, "__path__") then package = package:match("^(.*)%.") or "" end
    end
    if type(package) ~= "string" then fail("TypeError", "package must be a string") end
    if package == "" then missing(N, "attempted relative import with no known parent package", B.ImportError) end
    for i = 2, level do
      package = package:match("^(.*)%.")
      if not package then missing(N, "attempted relative import beyond top-level package", B.ImportError) end
    end
    return name == "" and package or package .. "." .. name
  end


  function P.import_module(name, level, package)
    local globals = P.dict()
    if level > 0 then P.set(globals, "__package__", package) end
    return load_module(resolve(name, level, globals))
  end

  function P.reload_module(obj)
    if kind(obj) ~= "instance" or obj.cls ~= Module then
      fail("TypeError", "reload() argument must be a module")
    end
    local name = obj.module_name
    if cache[name] ~= obj then missing(name, "module " .. name .. " not in sys.modules", B.ImportError) end
    if obj.reloading or obj.extension or native(name) or name == "builtins" then return obj end
    local parent, key = split_module_name(name)
    local owner
    if parent then
      owner = cache[parent]
      if owner == nil then missing(parent, "parent '" .. parent .. "' not in sys.modules", B.ImportError) end
    end
    local record, extension = find(name, owner, key)
    if not record then missing(name, "spec not found for the module '" .. name .. "'") end
    obj.reloading = true
    local ok, err = pcall(initialize, obj, record, name, parent, nil, extension)
    obj.reloading = false
    if not ok then error(err, 0) end
    return cache[name]
  end

  local function preload(obj, names, nested)
    if kind(obj) ~= "instance" or not obj.package then return end
    for key in P.iter(names) do
      key = P.payload(key)
      if type(key) ~= "string" then
        fail("TypeError", "Item in ``from list'' must be str, not " .. P.type_name(key))
      end
      if key == "*" and not nested then
        local all = optional(obj, "__all__")
        if all ~= nil then preload(obj, all, true) end
      elseif optional(obj, key) == nil then
        local name = obj.module_name .. "." .. key
        load_module(name, true)
      end
    end
  end

  local positions = {name=1, globals=2, locals=3, fromlist=4, level=5}
  B.__import__ = P.native(function(args, kw)
    if #args > 5 then P.bad_call(args, nil, 0, 5) end
    for _, pair in ipairs(kw) do
      local pos = positions[pair[1]]
      if not pos or args[pos] ~= nil then P.bad_keyword(pair[1], pos ~= nil) end
      args[pos] = pair[2]
    end
    local name = P.payload(args[1])
    if type(name) ~= "string" then
      fail("TypeError",
        name == nil and "__import__() missing required argument 'name' (pos 1)" or "module name must be a string")
    end
    local level = args[5] ~= nil and P.index(args[5]) or 0
    local full = resolve(name, level, args[2])
    local obj = load_module(full)
    local names = args[4]
    if names ~= nil and names ~= N and P.truth(names) then
      preload(obj, names)
      return obj
    end
    if level == 0 then return cache[full:match("^[^.]+")] end
    if name == "" then return obj end
    return cache[full:sub(1, #full - #name) .. name:match("^[^.]+")]
  end)

  function P.import_name(name, from, level)
    local context = P.current_context()
    local b = context.builtins
    local hook
    if kind(b) == "dict" then
      hook = P.lookup(b, "__import__")
    elseif b ~= nil and b ~= N then
      local ok, value = pcall(P.get, b, "__import__")
      if ok then hook = value
      elseif not (P.is_exception(value) and P.matches(value, B.KeyError)) then error(value, 0) end
    end
    if not hook then fail("ImportError", "__import__ not found") end
    local names = from and P.tuple(from) or N
    return P.call(hook, {name, context.globals, P.locals(), names, level}, {})
  end

  function P.import_from(obj, name)
    local result = optional(obj, name)
    if result ~= nil then return result end
    local parent = optional(obj, "__name__")
    if type(parent) ~= "string" then parent = "<unknown>" end
    local child = cache[parent .. "." .. name]
    if child then return child end
    local path = optional(obj, "__file__")
    local location = type(path) == "string" and path or "unknown location"
    local message = "cannot import name '" .. name .. "' from "
    if kind(obj) == "instance" and obj.initializing then
      message = message .. "partially initialized module '" .. parent .. "' (most likely due to a circular import)"
    else
      message = message .. "'" .. parent .. "'"
    end
    missing(parent, message .. " (" .. location .. ")", B.ImportError, path)
  end

  function P.import_star(obj, env)
    local names = optional(obj, "__all__")
    local implicit = names == nil
    if implicit then names = P.attr(obj, "__dict__") end
    for key in P.iter(names) do
      local raw = P.payload(key)
      if type(raw) ~= "string" then
        fail("TypeError",
          (implicit and "Key in " or "Item in ") .. P.show(P.attr(obj, "__name__")) .. (implicit and ".__dict__" or ".__all__") .. " must be str, not " .. P.type_name(key))
      end
      if not implicit or raw:sub(1,1) ~= "_" then env[raw] = P.attr(obj, raw) end
    end
  end
end

return M
