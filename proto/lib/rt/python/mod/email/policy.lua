-- SPDX-License-Identifier: MIT
-- Python imports email.policy for the message handling policies of SMTP and HTTP.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  for key,name in pairs({compat32="Compat32",default="EmailPolicy"}) do
    local ns={__module__="email.policy",linesep="\n",max_line_length=78,utf8=false,message_factory=P.none,content_manager=P.none}
    ns.mangle_from_=key=="compat32"
    ns.cte_type,ns.refold_source="8bit","long"
    ns.raise_on_defect,ns.verify_generated_headers=false,true
    if key=="default" then ns.header_factory=H.method(P.import_module("email.headerregistry",0),"HeaderRegistry") end
    G[name]=P.class(name,{},ns,{})
    G[key]=P.instance(G[name])
    ns.header_max_count=P.native_method(function(a,k)
      checkPositional(P, a, k, 2)
      if key=="compat32" then return P.none end
      return P.attr(P.get(P.attr(a[1],"header_factory"),a[2]),"max_count")
    end)
    ns.register_defect=P.native_method(function(a)
      if #a~=3 then P.bad_call(a, nil, 3, 3) end
      return H.method(P.attr(a[2],"defects"),"append",a[3])
    end)
    ns.handle_defect=P.native_method(function(a)
      if #a~=3 then P.bad_call(a, nil, 3, 3) end
      if P.truth(P.attr(a[1],"raise_on_defect")) then P.raise(a[3]) end
      return H.method(a[1],"register_defect",a[2],a[3])
    end)
    local function configure(x,k)
      for _,pair in ipairs(k) do
        if not H.call(P.builtins.hasattr,x.cls,pair[1]) then
          P.fail("TypeError", P.repr(pair[1]).." is an invalid keyword argument for "..x.cls.name)
        end
      end
      for _,pair in ipairs(k) do P.setattr(x,pair[1],pair[2]) end
    end
    ns.__init__=P.native_method(function(a,k)
      if #a~=1 then P.bad_call(a, nil, 1, 1) end
      configure(a[1],k)
      return P.none
    end)
    ns.clone=P.native_method(function(a,k)
      if #a~=1 then P.bad_call(a, nil, 1, 1) end
      local x=P.instance(a[1].cls)
      P.update(P.attr(x,"__dict__"),P.attr(a[1],"__dict__"))
      configure(x,k)
      return x
    end)
  end
  local function clone(k) return P.call(P.attr(G.default,"clone"),{},k) end
  G.SMTP=clone({{"linesep","\r\n"}})
  G.SMTPUTF8=clone({{"linesep","\r\n"},{"utf8",true}})
  G.HTTP=clone({{"linesep","\r\n"},{"max_line_length",P.none}})
  G.strict=clone({{"raise_on_defect",true}})
end
return M
