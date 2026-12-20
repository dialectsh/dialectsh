-- SPDX-License-Identifier: MIT
-- Parameter scanning and SQL rewriting for sqlite3 bindings and tracing.
local M = {}

-- Track SQLite parameter slots and token boundaries for blob decoding.
function M.scan(sql)
  local i,n,first=1,0,nil
  local complete=false
  local slots,names,tokens={},{},{}
  local depth,projection=0,{}
  local stop={FROM=true,WHERE=true,GROUP=true,HAVING=true,ORDER=true,LIMIT=true,
    UNION=true,EXCEPT=true,INTERSECT=true,WINDOW=true}
  -- Hold a candidate token until the next boundary confirms it stands alone.
  -- Only a bare parameter needs its original column label after unhex wrapping.
  local function advanceProjection(word)
    local item=projection[depth]
    if item and (word=="," or word==")" or word==";" or stop[word]) then
      if type(item)=="table" then item.projected=true end
      projection[depth]=word=="," and "start" or nil
    elseif word=="SELECT" then projection[depth]="start"
    elseif item and not (item=="start" and (word=="ALL" or word=="DISTINCT")) then
      projection[depth]="expression"
    end
    if word=="(" then depth=depth+1
    elseif word==")" then
      depth=depth-1
      if projection[depth] then projection[depth]="expression" end
    end
  end
  while i<=#sql do
    local c,p=sql:sub(i,i),sql:sub(i,i+1)
    if p=="--" then
      i=sql:find("\n",i+2,true) or #sql+1
      if i>#sql then complete=false end
    elseif p=="/*" then
      local commentEnd=sql:find("*/",i+2,true)
      if not commentEnd then complete=false end
      i=(commentEnd or #sql)+2
    elseif c:match("%s") then
      i=i+1
    else
      complete=c==";"
      local word=(sql:match("^[%w_$]+",i) or c):upper()
      first=first or word
      local bare=projection[depth]=="start"
      advanceProjection(word)
      if c=="'" or c=='"' or c=="`" or c=="[" then
        i=(sql:find(c=="[" and "]" or c,i+1,true) or #sql)+1
      elseif c=="?" or c:match("[:@$]") then
        local key=sql:match(c=="?" and "^%?%d*" or "^.[$%w_\128-\255]+",i) or c
        local j=slots[key] or (c=="?" and tonumber(key:sub(2))) or n+1
        if key~="?" then
          slots[key]=j
          names[j]=names[j] or key
        end
        n=math.max(j,n)
        tokens[#tokens+1]={offset=i, spelling=key, slot=j}
        if bare then projection[depth]=tokens[#tokens] end
        i=i+#key
      else
        i=sql:match("^[%w_$\128-\255]+()",i) or i+1
      end
    end
  end
  advanceProjection(";")
  return {complete=complete,sql=sql,n=n,names=names,tokens=tokens,
    dml=first=="INSERT" or first=="UPDATE" or first=="DELETE" or first=="REPLACE",
    empty=not first or not sql:find("[^;%s]")}
end

local function splice(statement, replace)
  local parts,start={},1
  for _,token in ipairs(statement.tokens) do
    local text=replace(token)
    if text then
      parts[#parts+1]=statement.sql:sub(start,token.offset-1)..text
      start=token.offset+#token.spelling
    end
  end
  return table.concat(parts)..statement.sql:sub(start)
end

function M.decodeBlobs(statement, blob)
  return splice(statement,function(token)
    if not blob[token.slot] then return end
    local text="unhex("..token.spelling..")"
    if token.projected then text=text..' AS "'..token.spelling..'"' end
    return text
  end)
end

function M.expand(statement, values, blob, quote)
  return splice(statement,function(token)
    local value=values[token.slot]
    if blob and blob[token.slot] then return "x'"..value.."'" end
    return quote(value)
  end)
end

return M
