-- SPDX-License-Identifier: MIT
-- Python imports pydoc for object descriptions, documentation and interactive help.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local fn,bindArgs,get=R.need("python/nativeargs")(P)
  local inspect=P.import_module("inspect",0)
  local N=P.none
  local function describe(x)
    local name=get(x,"__name__")
    if type(name)=="string" then
      if P.is_type(x) then return "class "..name end
      if H.method(inspect,"ismodule",x) then return "module "..name end
      if H.method(inspect,"isfunction",x) then return "function "..name end
      if H.method(inspect,"isbuiltin",x) then return "built-in function "..name end
      if H.method(inspect,"ismethod",x) then return "method "..name end
    end
    return P.attr(H.call(P.builtins.type,x),"__name__")
  end
  local function doc(x)
    local s=H.method(inspect,"getdoc",x)
    return s==N and "" or s
  end
  local function render(x,title)
    local label=describe(x)
    local mod=get(x,"__module__")
    if type(mod)=="string" then label=label.." in module "..mod end
    local heading=H.method(title or "Python Library Documentation: %s","__mod__",label)
    return heading.."\n\n"..describe(x).."\n"..doc(x)
  end
  G.describe=fn({"thing"},1,describe)
  G.getdoc=fn({"object"},1,doc)
  G.render_doc=fn({"thing","title"},1,render)
  G.Helper=H.class("Helper",{
    __init__=P.native_method(function(a,k)
      local self,_,output=bindArgs(a,k,{"self","input","output"},1)
      self.output=output or N
      return N
    end),
    __call__=P.native_method(function(a,k)
      local self,x=bindArgs(a,k,{"self","request"},2)
      local out=self.output
      if out==N then out=P.attr(P.import_module("sys",0),"stdout") end
      H.method(out,"write",render(x,"Help on %s:").."\n")
      return N
    end)
  })
end
return M
