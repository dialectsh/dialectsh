-- SPDX-License-Identifier: MIT
-- Python imports _strptime for time and datetime parsing hooks.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  G._strptime_time = P.attr(P.import_module("time",0),"strptime")
  G._strptime_datetime=P.native(function(a,k)
    local o=H.bind(a,k,{"cls","data_string","format"})
    if o.cls==nil or o.data_string==nil then P.missing_arguments(o, {"cls", "data_string"}, 2) end
    local dt=P.attr(P.import_module("datetime",0),"datetime")
    local x=H.method(dt,"strptime",o.data_string,H.optional(o.format,"%a %b %d %H:%M:%S %Y"))
    if o.cls==dt then return x end
    local args={x.year,x.month,x.day,x.hour,x.minute,x.second,x.microsecond}
    if x.tzinfo~=P.none then args[8]=x.tzinfo end
    return H.call(o.cls,table.unpack(args))
  end)
end
return M
