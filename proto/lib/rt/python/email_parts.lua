-- SPDX-License-Identifier: MIT
-- Handle message parts and MIME content for email.message.
return function(P,H,base,part,G)
  local m,N,method=P.native_method,P.none,H.method
  local function content(x) return method(x,"get_content_type") end
  base.get_content_maintype=m(function(a) return content(a[1]):match("^[^/]+") end)
  base.get_content_subtype=m(function(a) return content(a[1]):match("/(.+)$") end)
  base.get_content_disposition=m(function(a)
    local s=method(a[1],"get","content-disposition","")
    return s:lower():match("^%s*([^;%s]+)") or N
  end)
  local function attached(x) return method(x,"get_content_disposition")=="attachment" end
  part.is_attachment=m(function(a) return attached(a[1]) end)
  local function children(x)
    local body=P.attr(x,"_payload")
    return P.kind(body)=="list" and body or P.list({})
  end
  part.iter_parts=m(function(a) return P.iter_object(children(a[1])) end)
  base.walk=m(function(a)
    local stack={P.iter(P.list({a[1]}))}
    return P.iterator(function()
      while #stack>0 do
        local x=stack[#stack]()
        if x then
          stack[#stack+1]=P.iter(children(x))
          return x
        end
        table.remove(stack)
      end
    end)
  end)
  local function root(x)
    local id=method(x,"get_param","start")
    local parts=children(x)
    if id~=N then
      for item in P.iter(parts) do
        if method(item,"get","Content-ID")==id then return item end
      end
    end
    return parts.data[1]
  end
  part.get_body=m(function(a,k)
    local opts=H.bind(a,k,{"self","preferencelist"})
    local order=opts.preferencelist and H.array(opts.preferencelist) or {"related","html","plain"}
    local found={}
    local function visit(x,level)
      if level>300 then P.fail("RecursionError", "maximum recursion depth exceeded") end
      if attached(x) then return end
      local t=content(x)
      local text=t:match("^text/(.+)$")
      if text then found[text]=found[text] or x
      elseif t=="multipart/related" then
        found.related=found.related or x
        local first=root(x)
        if first then visit(first,level+1) end
      elseif t:match("^multipart/") then
        for item in P.iter(children(x)) do visit(item,level+1) end
      end
    end
    visit(a[1],0)
    for _,key in ipairs(order) do
      if found[key] then return found[key] end
    end
    return N
  end)
  part.iter_attachments=m(function(a)
    local x=a[1]
    local t=content(x)
    local result=P.list({})
    if t:match("^multipart/") and t~="multipart/alternative" then
      local related=t=="multipart/related"
      local first=related and root(x)
      local skip={["text/plain"]=true,["text/html"]=true,["multipart/alternative"]=true,["multipart/related"]=true}
      for item in P.iter(children(x)) do
        local kind=content(item)
        if not related and not attached(item) and skip[kind] then skip[kind]=nil
        elseif item~=first then P.push(result,item) end
      end
    end
    return P.iter_object(result)
  end)
  for _,name in ipairs({"clear","clear_content"}) do
    part[name]=m(function(a,k)
      if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
      local keep=P.list({})
      if name=="clear_content" then
        for pair in P.iter(P.attr(a[1],"_headers")) do
          if not pair.data[1]:lower():match("^content%-") then P.push(keep,pair) end
        end
      end
      P.setattr(a[1],"_headers",keep)
      P.setattr(a[1],"_payload",N)
      return N
    end)
  end
  local function manager(x,k)
    local obj,kw=N,{}
    for _,pair in ipairs(k) do
      if pair[1]=="content_manager" then obj=pair[2]
      else table.insert(kw,pair) end
    end
    if obj==N then obj=H.get(P.attr(x,"policy"),"content_manager") end
    return obj,kw
  end
  part.get_content=m(function(a,k)
    local x=a[1]
    local cm,kw=manager(x,k)
    if cm~=N then return P.call(P.attr(cm,"get_content"),a,kw) end
    local opts=H.bind(a,kw,{"self","errors"})
    local data=method(x,"get_payload",N,true)
    if data==N then P.fail("KeyError",content(x)) end
    if content(x):match("^text/") then
      return method(data,"decode",method(x,"get_content_charset","ascii"),opts.errors or "replace")
    end
    return data
  end)
  part.set_content=m(function(a,k)
    local x=a[1]
    local cm,kw=manager(x,k)
    if cm==N then return P.call(base.set_content,a,kw) end
    P.call(P.attr(cm,"set_content"),a,kw)
    if P.isinstance(x,G.EmailMessage) and method(x,"get","MIME-Version")==N then
      P.set(x,"MIME-Version","1.0")
    end
    return N
  end)
  local order={related=1,alternative=2,mixed=3}
  local function validate(x,kind)
    local current=content(x):match("^multipart/(.+)$")
    if current and order[current] and order[current]>=order[kind] then
      P.fail("ValueError","Cannot convert "..current.." to "..kind)
    end
  end
  local function newpart(x)
    return P.call(x.cls,{},{{"policy",P.attr(x,"policy")}})
  end
  for kind in pairs(order) do
    part["make_"..kind]=m(function(a,k)
      if #a~=1 then P.bad_call(a, nil, 1, 1) end
      local x=a[1]
      local boundary=H.bind({},k,{"boundary"}).boundary
      validate(x,kind)
      local ct="multipart/"..kind
      if boundary~=nil and boundary~=N then
        if type(boundary)~="string" then P.fail("TypeError", P.must_be("the boundary","str",boundary)) end
        if boundary:find("[\r\n]") then P.fail("ValueError", "the boundary must not contain a line break") end
        ct=ct..'; boundary="'..boundary:gsub('(["\\])','\\%1')..'"'
      end
      local keep,move,parts=P.list({}),P.list({}),P.list({})
      for pair in P.iter(P.attr(x,"_headers")) do
        P.push(pair.data[1]:lower():match("^content%-") and move or keep,pair)
      end
      if move.n>0 then
        local first=newpart(x)
        P.setattr(first,"_headers",move)
        P.setattr(first,"_payload",P.attr(x,"_payload"))
        P.push(parts,first)
      end
      P.push(keep,P.tuple({"Content-Type",ct}))
      P.setattr(x,"_headers",keep)
      P.setattr(x,"_payload",parts)
      return N
    end)
    local action=kind=="mixed" and "attachment" or kind
    part["add_"..action]=m(function(a,k)
      local x=a[1]
      local convert=content(x)~="multipart/"..kind
      if convert then validate(x,kind) end
      local item=newpart(x)
      P.call(P.attr(item,"set_content"),{table.unpack(a,2)},k)
      if kind~="alternative" and method(item,"get","Content-Disposition")==N then
        P.set(item,"Content-Disposition",kind=="mixed" and "attachment" or "inline")
      end
      if convert then method(x,"make_"..kind) end
      return method(x,"attach",item)
    end)
  end
end
