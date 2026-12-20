-- SPDX-License-Identifier: MIT
-- Python imports html for escaping markup and resolving character references.
local M = {package = true}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local entities={amp="&",lt="<",gt=">",quot='"',apos="'",nbsp=" ",copy="©",reg="®",euro="€",trade="™",
    ndash="–",mdash="—",hellip="…",lsquo="‘",rsquo="’",ldquo="“",rdquo="”",eacute="é",cent="¢",pound="£",yen="¥"}
  for _,key in ipairs({"amp","lt","gt","quot","copy","reg"}) do entities[key:upper()]=entities[key] end
  local legacy={}
  for k in pairs(entities) do legacy[k]=true end
  legacy.apos,legacy.euro,legacy.trade=nil,nil,nil
  entities["not"],legacy["not"]="¬",true
  entities.notin,entities.alpha,entities.Eacute="∉","α","É"
  legacy.Eacute=true
  entities.CounterClockwiseContourIntegral,entities.acE="∳","∾̳"
  G.escape=P.native(function(a,k)
    local s=a[1]:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;")
    if H.enabled(H.optional(a[2],H.options(k).quote)) then s=s:gsub('"',"&quot;"):gsub("'","&#x27;") end
    return s
  end)
  local controls="€\u{81}‚ƒ„…†‡ˆ‰Š‹Œ\u{8d}Ž\u{8f}\u{90}‘’“”•–—˜™š›œ\u{9d}žŸ"
  local function num(s)
    local n=tonumber(s)
    if n>=0xfdd0 and n<=0xfdef then return "" end
    if n==0 or n>0x10ffff or n>=0xd800 and n<=0xdfff then return "�" end
    if n>=128 and n<=159 then return utf8.char(utf8.codepoint(controls,utf8.offset(controls,n-127))) end
    if n<9 or n==11 or n>=14 and n<=31 or n==127 or n%65536>=65534 then return "" end
    return utf8.char(n)
  end
  local function decode(s,attribute)
    return (s:gsub("&(#?%w+)(;?)()",function(key,semi,after)
      local digits=key:match("^#(%d+)")
      local hex=key:match("^#[xX](%x+)")
      if digits or hex then
        local tail=key:sub((digits and 2 or 3)+#(digits or hex))
        local value=digits or "0x"..hex
        local ch=#value:gsub("^0x",""):gsub("^0+","")>10 and "�" or num(value)
        return ch..tail..(tail=="" and "" or semi)
      end
      if entities[key] and semi~="" then return entities[key] end
      for n=math.min(6,#key),2,-1 do
        local prefix=key:sub(1,n)
        if legacy[prefix] then
          if attribute and (n<#key or s:sub(after,after)=="=") then return nil end
          return entities[prefix]..key:sub(n+1)..semi
        end
      end
    end))
  end
  G.unescape=P.native(function(a) return decode(a[1]) end)
  G._unescape_attribute=P.native(function(a) return decode(a[1],true) end)
end
return M
