-- SPDX-License-Identifier: MIT
-- Parse configuration lines for configparser.
return function(P,H)
  local function prefixes(v,default)
    if v==nil then return default end
    if v==P.none then return {} end
    local out=H.array(v)
    for _,item in ipairs(out) do
      if type(item)~="string" then P.fail("TypeError", P.must_be("a delimiter or prefix","str",item)) end
      if item=="" then P.fail("ValueError","empty separator") end
    end
    return out
  end
  local function setup(p,o)
    p.delimiters=prefixes(o.delimiters,{"=",":"})
    p.comments=prefixes(o.comment_prefixes,{";","#"})
    p.inline=prefixes(o.inline_comment_prefixes,{})
    if #p.delimiters==0 then P.fail("ValueError", "there must be a delimiter") end
  end
  local function uncomment(p,t)
    for _,prefix in ipairs(p.comments) do
      if t:sub(1,#prefix)==prefix then return nil end
    end
    for _,prefix in ipairs(p.inline) do
      local i=t:find(prefix,1,true)
      while i do
        if i==1 then return nil end
        if t:sub(i-1,i-1):match("%s") then
          t=t:sub(1,i-1):match("^.*%S") or ""
          break
        end
        i=t:find(prefix,i+1,true)
      end
    end
    return t
  end
  local function split(p,t)
    local first,last
    for _,sep in ipairs(p.delimiters) do
      local i,j=t:find(sep,1,true)
      if i and (not first or i<first) then first,last=i,j end
    end
    if not first then return end
    local start=t:sub(1,first-1):match("^.*%S") or ""
    if t:sub(first,last):match("^%s+$") then
      local pos=t:match("^%s*()",first)
      for _,sep in ipairs(p.delimiters) do
        if t:sub(pos,pos+#sep-1)==sep then
          last=pos+#sep-1
          break
        end
      end
    end
    return start,(t:sub(last+1):gsub("^%s+",""))
  end
  return setup,uncomment,split
end
