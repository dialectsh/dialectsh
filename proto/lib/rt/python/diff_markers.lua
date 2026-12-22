-- SPDX-License-Identifier: MIT
-- Align ndiff changes in two columns and mark runs of changed characters.
return function(P,G,H,bind)
  local N=P.none
  local function marked(text,guide)
    local parts,last,i={},nil,0
    for ch in P.iter(text) do
      i=i+1
      local mark=guide:sub(i,i):match("[+^-]")
      if mark~=last then
        if last then parts[#parts+1]="\1" end
        if mark then parts[#parts+1]="\0"..mark end
        last=mark
      end
      parts[#parts+1]=ch
    end
    if last then parts[#parts+1]="\1" end
    return table.concat(parts)
  end
  local function cell(item,sign,hints)
    if not item then return P.tuple({"","\n"}) end
    local text=item.text
    if hints then text=marked(text,item.guide or "")
    else text="\0"..sign..(text=="" and " " or text).."\1" end
    return P.tuple({item.number,text})
  end
  G._mdiff=P.native(function(a,k)
    local o=bind(a,k,"fromlines tolines context linejunk charjunk",2)
    local context=o.context
    if context==N then context=nil elseif context~=nil then context=P.index(context) end
    local stream=H.call(G.ndiff,o.fromlines,o.tolines,H.optional(o.linejunk,N),H.optional(o.charjunk,G.IS_CHARACTER_JUNK))
    local left,right,rows,changes={},{},{},{}
    local x,y,last=0,0
    local function flush()
      for i=1,math.max(#left,#right) do
        local l,r=left[i],right[i]
        local hints=l and l.guide or r and r.guide
        rows[#rows+1]=P.tuple({cell(l,"-",hints),cell(r,"+",hints),true})
        changes[#changes+1]=#rows
      end
      left,right={},{}
    end
    for line in P.iter(stream) do
      local tag,text=line:sub(1,1),line:sub(3)
      if tag=="?" then last.guide=text
      elseif tag==" " then
        flush()
        x,y=x+1,y+1
        rows[#rows+1]=P.tuple({P.tuple({x,text}),P.tuple({y,text}),false})
      else
        local side
        if tag=="-" then x,side=x+1,left else y,side=y+1,right end
        last={number=tag=="-" and x or y,text=text}
        side[#side+1]=last
      end
    end
    flush()
    if context then
      local out,previous={},0
      for _,i in ipairs(changes) do
        local start,stop=math.max(previous+1,i-context),math.min(#rows,i+context)
        if start>previous+1 then out[#out+1]=P.tuple({N,N,N}) end
        for j=start,stop do out[#out+1]=rows[j] end
        previous=stop
      end
      rows=out
    end
    return P.iter_object(P.list(rows))
  end)
end
