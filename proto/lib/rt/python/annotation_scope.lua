-- SPDX-License-Identifier: MIT
-- Type parameters shadow globals without changing the caller's mapping.
return function(P,H,owner,locals,priority)
  local params=H.get(owner,"__type_params__")
  if P.kind(params)~="tuple" or #params.data==0 then return locals end
  local scope=P.dict()
  if priority and locals~=P.none then H.method(scope,"update",locals) end
  for parameter in P.iter(params) do
    local name=P.attr(parameter,"__name__")
    local value=parameter
    if priority and P.kind(owner)=="class" and owner.namespace[name]~=nil then value=owner.namespace[name] end
    P.set(scope,name,value)
  end
  if not priority and locals and locals~=P.none then H.method(scope,"update",locals) end
  return scope
end
