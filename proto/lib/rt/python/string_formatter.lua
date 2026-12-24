-- SPDX-License-Identifier: MIT
-- Implement field parsing and expansion for string.Formatter.
return function(P,G,H)
  local B,N,m=P.builtins,P.none,P.native_method
  local call,method=H.call,H.method
  local fmt={}
  G.Formatter=H.class("Formatter",fmt)
  local function invalid() P.fail("ValueError","invalid format string") end
  fmt.parse=m(function(a)
    local text,pos=a[2],1
    if type(text)~="string" then P.fail("TypeError", P.must_be("argument","str",text)) end
    return P.iterator(function()
      if pos>#text then return end
      local mark=text:find("[{}]",pos) or #text+1
      local literal=text:sub(pos,mark-1)
      pos=mark+1
      if mark>#text then return P.tuple({literal,N,N,N}) end
      local c=text:sub(mark,mark)
      if text:sub(pos,pos)==c then
        pos=pos+1
        return P.tuple({literal..c,N,N,N})
      end
      if c=="}" then invalid() end
      local start=pos
      while true do
        pos=text:find("[{}!:%[]",pos)
        if not pos or text:sub(pos,pos)=="{" then invalid() end
        if text:sub(pos,pos)~="[" then break end
        pos=(text:find("]",pos,true) or invalid())+1
      end
      local key,conversion,spec=text:sub(start,pos-1),N,""
      if text:sub(pos,pos)=="!" then
        conversion=text:match("^"..utf8.charpattern,pos+1) or ""
        pos=pos+1+math.max(1,#conversion)
      end
      if text:sub(pos,pos)==":" then
        start=pos+1
        local depth=1
        while depth>0 do
          pos=text:find("[{}]",pos+1) or invalid()
          depth=depth+(text:sub(pos,pos)=="{" and 1 or -1)
        end
        spec=text:sub(start,pos-1)
      end
      if text:sub(pos,pos)~="}" then invalid() end
      pos=pos+1
      return P.tuple({literal,key,spec,conversion})
    end)
  end)
  fmt.get_value=m(function(a) return P.get(type(a[2])=="number" and a[3] or a[4],a[2]) end)
  fmt.get_field=m(function(a)
    local s=a[2]
    local first=s:match("^[^%.%[]*")
    local key=tonumber(first:match("^%d+$")) or first
    local v=method(a[1],"get_value",key,a[3],a[4])
    local pos=#first+1
    while pos<=#s do
      local name,stop=s:match("^%.([^%.%[]+)()",pos)
      if name then v=P.attr(v,name)
      else
        name,stop=s:match("^%[([^%]]+)%]()",pos)
        if not name then invalid() end
        v=P.get(v,tonumber(name:match("^%d+$")) or name)
      end
      pos=stop
    end
    return P.tuple({v,key})
  end)
  fmt.convert_field=m(function(a)
    if a[3]==N then return a[2] end
    local fn=({s=B.str,r=B.repr,a=B.ascii})[a[3]]
    if not fn then P.fail("ValueError","Unknown conversion specifier") end
    return call(fn,a[2])
  end)
  fmt.format_field=m(function(a) return call(B.format,a[2],a[3]) end)
  fmt.check_unused_args=m(function() return N end)
  fmt._vformat=m(function(a,k)
    local obj,s,args,kw,used,depth=table.unpack(a)
    if depth<0 then P.fail("ValueError","Max string recursion exceeded") end
    local index=H.optional(a[7],H.optional(H.options(k).auto_arg_index,0))
    local parts={}
    for token in P.iter(method(obj,"parse",s)) do
      local text,name,spec,conv=table.unpack(H.array(token))
      table.insert(parts,text)
      if name~=N then
        if name=="" then
          if index==false then invalid() end
          name=tostring(index)
          index=index+1
        elseif name:match("^%d+$") then
          if index and index>0 then invalid() end
          index=false
        end
        local pair=method(obj,"get_field",name,args,kw)
        method(used,"add",P.get(pair,1))
        local value=method(obj,"convert_field",P.get(pair,0),conv)
        local nested=method(obj,"_vformat",spec,args,kw,used,depth-1,index)
        index=P.get(nested,1)
        local formatted=method(obj,"format_field",value,P.get(nested,0))
        if type(formatted)~="string" then
          P.fail("TypeError", "sequence item 0: expected str instance, "..P.type_name(formatted).." found")
        end
        table.insert(parts,formatted)
      end
    end
    return P.tuple({table.concat(parts),index})
  end)
  fmt.vformat=m(function(a,k)
    local bind_named = R.need("python/testargs")(P)
    local o = bind_named(a,k,"self format_string args kwargs",4)
    local used=call(B.set)
    local result=method(o.self,"_vformat",o.format_string,o.args,o.kwargs,used,2)
    method(o.self,"check_unused_args",used,o.args,o.kwargs)
    return P.get(result,0)
  end)
  fmt.format=m(function(a,k)
    if type(a[2])~="string" then P.fail("TypeError","expected format_string") end
    return method(a[1],"vformat",a[2],P.tuple({table.unpack(a,3)}),P.call(B.dict,{},k))
  end)
end
