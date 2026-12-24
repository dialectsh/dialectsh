-- SPDX-License-Identifier: MIT
-- Python imports site for site directories and Python search path setup.
local M = {}
function M.init(P, G)
  local fn = R.need("python/nativeargs")(P)
  local H = R.need("python/stdlib")(P)
  local conf = P.import_module("sysconfig",0)
  local path,search = R.need("python/packagefiles")(P)
  G.USER_BASE = H.method(conf,"get_config_var","userbase")
  G.USER_SITE = H.method(conf,"get_path","purelib","posix_user")
  local venv = H.method(P.import_module("os",0),"getenv","VIRTUAL_ENV")
  if not P.truth(venv) then venv = H.method(conf,"get_config_var","prefix") end
  G.PREFIXES = P.list({venv})
  G.ENABLE_USER_SITE = true
  G.getuserbase = fn({},0,function() return G.USER_BASE end)
  G.getusersitepackages = fn({},0,function() return G.USER_SITE end)
  G.getsitepackages = fn({"prefixes"},0,function(prefixes)
    if prefixes == nil or prefixes == P.none then prefixes = G.PREFIXES end
    local out,seen = {},{}
    for prefix in P.iter(prefixes) do
      if P.truth(prefix) and not seen[prefix] then
        seen[prefix] = true
        out[#out+1] = P.show(path(prefix,"lib/python3.13/site-packages"))
      end
    end
    return P.list(out)
  end)
  local source = R.need("python/source")
  G.addsitedir = fn({"sitedir","known_paths"},1,function(dir,known)
    local name = P.show(H.method(path(dir),"absolute"))
    local paths = search()
    local reset = known == nil or known == P.none
    if not reset and P.kind(known) ~= "set" then
      P.fail("TypeError", P.must_be("known_paths","a set or None",known))
    end
    local function present(entry)
      if reset then return vp.stat(entry) and H.method(paths,"count",entry) > 0 end
      return P.set_contains(known,entry)
    end
    local function add(entry,existing)
      entry = source.absolute_entry(entry)
      if existing then
        local st = vp.stat(entry)
        if not st or st.type ~= "d" then return end
      end
      if present(entry) then return end
      if not reset then P.push(known,entry) end
      H.method(paths,"append",entry)
    end
    add(name)
    source.pth(name,add)
    return reset and P.none or known
  end)
end
return M
