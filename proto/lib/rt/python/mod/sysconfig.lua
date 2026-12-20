-- SPDX-License-Identifier: MIT
-- Python imports sysconfig for installation paths and configuration variables.
local M = {}
function M.init(P, G)
  local fn = R.need("python/nativeargs")(P)
  local H = R.need("python/stdlib")(P)
  local os = P.import_module("os",0)
  local user = H.method(os,"getenv","PYTHONUSERBASE",H.method(os,"getenv","HOME","~").."/.local")
  local prefix = "/usr/local"
  local vars = P.dict()
  for key,v in pairs({
    prefix=prefix,exec_prefix=prefix,base=prefix,platbase=prefix,installed_base=prefix,installed_platbase=prefix,
    VERSION="3.13",py_version_short="3.13",py_version_nodot="313",py_version="3.13.0",userbase=user,
    implementation="dialectsh",platlibdir="lib",BINDIR=prefix.."/bin",LIBDIR=prefix.."/lib",SIZEOF_VOID_P=string.packsize("T"),
  }) do P.set(vars,key,v) end
  local default = "posix_prefix"
  local preferred = {prefix=default,user="posix_user",home="posix_home"}
  local names = {"stdlib","platstdlib","purelib","platlib","include","scripts","data"}
  G.get_config_var = fn({"name"},1,function(key) return H.optional(P.lookup(vars,key),P.none) end)
  G.get_config_vars = P.native(function(a,k)
    if #k > 0 then P.fail("TypeError") end
    if #a == 0 then return vars end
    local out = {}
    for i,key in ipairs(a) do out[i] = H.call(G.get_config_var,key) end
    return P.list(out)
  end)
  G.get_python_version = fn({},0,function() return "3.13" end)
  G.get_platform = fn({},0,function() return "linux-x86_64" end)
  G.get_default_scheme = fn({},0,function() return default end)
  G.get_preferred_scheme = fn({"key"},1,function(key)
    if not preferred[key] then P.fail("KeyError",key) end
    return preferred[key]
  end)
  G.get_scheme_names = fn({},0,function() return P.tuple({"posix_home",default,"posix_user","venv"}) end)
  G.get_path_names = fn({},0,function() return P.tuple(names) end)
  local function paths(scheme,overrides,expand)
    scheme = H.optional(scheme,default)
    local home,personal = scheme == "posix_home",scheme == "posix_user"
    if not home and not personal and scheme ~= default and scheme ~= "venv" then P.fail("KeyError",scheme) end
    local options = P.dict_copy(vars)
    if overrides ~= nil and overrides ~= P.none then P.update(options,overrides) end
    local base = personal and "{userbase}" or "{base}"
    local plat = (home or personal) and base or "{platbase}"
    local lib = home and "/lib/python" or "/lib/python{py_version_short}"
    local site = home and lib or lib.."/site-packages"
    local inc = base.."/include/python"..(home and "" or "{py_version_short}")
    local result = P.dict()
    local resolve = H.enabled(expand)
    for key,v in pairs({
      stdlib=base..lib,platstdlib=plat..lib,purelib=base..site,platlib=plat..site,
      include=inc,platinclude=inc,scripts=base.."/bin",data=base,
    }) do
      if resolve then v = v:gsub("{([%w_]+)}",function(name) return P.show(P.get(options,name)) end) end
      P.set(result,key,v)
    end
    return result
  end
  G.get_paths = fn({"scheme","vars","expand"},0,paths)
  G.get_path = fn({"name","scheme","vars","expand"},1,function(key,...) return P.get(paths(...),key) end)
end
return M
