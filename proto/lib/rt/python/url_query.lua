-- SPDX-License-Identifier: MIT
-- Handle query strings for the URL parsing helpers.
return function(P,G,H,percent_decode,unquote_text)
  local function parse(a,k,group)
    if #a>6 then P.bad_call(a, nil, 0, 6) end
    local o=H.bind(a,k,{"qs","keep_blank_values","strict_parsing","encoding","errors","max_num_fields","separator"})
    if o.qs==nil then P.missing_arguments(o, {"qs"}, 1) end
    local sep=H.optional(o.separator,"&")
    if (type(sep)~="string" and P.kind(sep)~="bytes") or not P.truth(sep) then
      P.fail("ValueError","Separator must be of type string or bytes.")
    end
    local out=group and P.dict() or P.list({})
    if not P.truth(o.qs) then return out end
    local bytes=type(o.qs)~="string"
    local s=o.qs
    if bytes then
      s=P.bytes(P.buffer(s))
      if type(sep)=="string" then sep=H.method(sep,"encode","ascii") end
    elseif P.kind(sep)=="bytes" then sep=H.method(sep,"decode","ascii") end
    local fields=H.method(s,"split",sep)
    local limit=o.max_num_fields
    if limit~=nil and limit~=P.none and fields.n>P.index(limit) then P.fail("ValueError","Max number of fields exceeded") end
    local function unquote(part)
      part=part:gsub("%+"," ")
      if bytes then return P.bytes(percent_decode(part)) end
      return unquote_text(part,o.encoding,o.errors)
    end
    for part in P.iter(fields) do
      if bytes then part=part.raw end
      local key,val=part:match("^([^=]*)=(.*)$")
      if not key and P.truth(o.strict_parsing or false) then P.fail("ValueError","bad query field: "..P.repr(part)) end
      if val and val~="" or part~="" and P.truth(o.keep_blank_values or false) then
        key,val=unquote(key or part),unquote(val or "")
        if group then
          local values=P.lookup(out,key)
          if not values then
            values=P.list({})
            P.set(out,key,values)
          end
          P.push(values,val)
        else P.push(out,P.tuple({key,val})) end
      end
    end
    return out
  end
  G.parse_qs=P.native(function(a,k) return parse(a,k,true) end)
  G.parse_qsl=P.native(function(a,k) return parse(a,k,false) end)
end
