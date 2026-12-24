-- SPDX-License-Identifier: MIT
-- Tokenize the XPath subset used by ElementTree. Keep namespace expansion
-- separate from traversal so each search sees the caller's current mapping.
local M={}
function M.tokens(P,path,namespaces)
  if type(path)~="string" then P.fail("TypeError", P.must_be("path","str",path)) end
  local tokens,i,attribute={},1,false
  local function expand(name)
    if name:sub(1,1)=="{" then return name end
    local prefix,localname=name:match("^([^:]+):(.+)$")
    if attribute and not prefix then return name end
    if namespaces and namespaces~=P.none then
      local uri=P.lookup(P.payload(namespaces),prefix or "")
      if uri then return "{"..uri.."}"..(localname or name) end
    end
    if prefix then P.fail("SyntaxError","prefix '"..prefix.."' not found in prefix map") end
    return name
  end
  while i<=#path do
    local pair,c=path:sub(i,i+1),path:sub(i,i)
    local op,name="",""
    if pair=="//" or pair==".." or pair=="!=" or pair=="()" then
      op,i=pair,i+2
    elseif c=="'" or c=='"' then
      local finish=path:find(c,i+1,true)
      if not finish then P.fail("SyntaxError","invalid predicate") end
      op,i=path:sub(i,finish),finish+1
    elseif c:find("%s") then
      i=path:match("^%s+()",i)
    elseif c:find("[/%[%]@*=%.()]") then
      op,i=c,i+1
    else
      local start=i
      if c=="{" then
        local close=path:find("}",i+1,true)
        if not close then P.fail("SyntaxError","invalid namespace") end
        i=close+1
      end
      i=path:match("^[^/%[%]@!=%s()]*()",i)
      if i==start then P.fail("SyntaxError","invalid path") end
      name=expand(path:sub(start,i-1))
    end
    tokens[#tokens+1]=P.tuple({op,name})
    attribute=op=="@"
  end
  return P.tuple(tokens)
end

local function matches(P,tag,name)
  if name=="*" then return true end
  if name:sub(1,1)~="{" then return P.eq(tag,name) end
  if type(tag)~="string" then return false end
  local uri,key=name:match("^{(.-)}(.*)$")
  local ns,localname=tag:match("^{(.-)}(.*)$")
  return (uri=="*" or uri==(ns or "")) and (key=="*" or key==(localname or tag))
end

local function steps(P,tokens)
  local result,axis={}, "/"
  local index=1
  local function take()
    while index<=tokens.n do
      local op,name=table.unpack(tokens.data[index].data)
      index=index+1
      if op~="" then return op end
      if name~="" then return name end
    end
  end
  local name=take()
  while name do
    local step={name=name,descend=axis=="//",filters={}}
    result[#result+1]=step
    local op=take()
    while op=="[" do
      local parts={}
      repeat
        op=take()
        if not op then P.fail("SyntaxError","invalid predicate") end
        if op~="]" then parts[#parts+1]=op end
      until op=="]"
      step.filters[#step.filters+1]=parts
      op=take()
    end
    if op and op~="/" and op~="//" then P.fail("SyntaxError","invalid path") end
    axis=op
    name=take()
  end
  return result
end

local function predicate(P,H,parts)
  local key=parts[1]
  local function syntax() P.fail("SyntaxError","invalid predicate") end
  if not key then syntax() end
  if #parts==1 and key:match("^%-?%d+$") then
    local index=tonumber(key)
    if index<1 then P.fail("SyntaxError","XPath position >= 1 expected") end
    return function(_,n) return n==index end
  end
  if key=="last" and parts[2]=="()" then
    local delta=tonumber(parts[3] or "0")
    if not delta or #parts>3 or parts[3] and delta>=0 then
      P.fail("SyntaxError","XPath offset from last() must be negative")
    end
    return function(_,n,total) return n==total+delta end
  end
  local attr=key=="@"
  local i=attr and 2 or 1
  key=parts[i]
  local op,value=parts[i+1],parts[i+2]
  if not key then syntax() end
  if op then
    if (op~="=" and op~="!=") or not value or #parts~=i+2 or not value:match("^[\"']") then syntax() end
    value=value:sub(2,-2)
  end
  local function accepts(s)
    return not op or (s==value)==(op=="=")
  end
  local function text(el)
    return H.method("","join",H.method(el,"itertext"))
  end
  return function(el)
    if attr then
      local val=H.method(el,"get",key)
      return val~=P.none and accepts(val)
    end
    if key=="." then return accepts(text(el)) end
    for child in P.iter(el.children) do
      if matches(P,P.attr(child,"tag"),key) and (not op or accepts(text(child))) then return true end
    end
    return false
  end
end

function M.search(P,H,paths)
  return function(root,path,namespaces)
    path=P.payload(path)
    if type(path)~="string" then P.fail("TypeError", P.must_be("path","str",path)) end
    if path:sub(1,1)=="/" then P.fail("SyntaxError","cannot use absolute path on element") end
    if path:sub(-1)=="/" then path=path.."*" end
    local cache=P.attr(paths,"_cache")
    local tokens
    if namespaces and namespaces~=P.none then tokens=M.tokens(P,path,namespaces)
    else
      tokens=P.lookup(cache,path)
      if not tokens then
        tokens=M.tokens(P,path)
        if P.length(cache)>100 then H.method(cache,"clear") end
        P.set(cache,path,tokens)
      end
    end
    local current,parents={root},{}
    for _,step in ipairs(steps(P,tokens)) do
      local result,seen,filters={},{},{}
      for i,parts in ipairs(step.filters) do filters[i]=predicate(P,H,parts) end
      local function visit(node)
        local counts,total={},{}
        if #filters>0 then
          for child in P.iter(node.children) do
            local tag=P.attr(child,"tag")
            total[tag]=(total[tag] or 0)+1
          end
        end
        for child in P.iter(node.children) do
          parents[child]=node
          local tag=P.attr(child,"tag")
          if matches(P,tag,step.name) then
            local keep=true
            if #filters>0 then
              counts[tag]=(counts[tag] or 0)+1
              for _,filter in ipairs(filters) do
                if not filter(child,counts[tag],total[tag]) then keep=false break end
              end
            end
            if keep then result[#result+1]=child end
          end
          if step.descend then visit(child) end
        end
      end
      for _,node in ipairs(current) do
        if step.name==".." then
          local parent=parents[node]
          if parent and not seen[parent] then result[#result+1]=parent; seen[parent]=true end
        elseif step.name=="." then result[#result+1]=node
        else visit(node) end
      end
      current=result
    end
    return current
  end
end
return M
