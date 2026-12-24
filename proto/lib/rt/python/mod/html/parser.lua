-- SPDX-License-Identifier: MIT
-- Python imports html.parser for HTML tokenization and parser callbacks.
local defineDictClass = R.need("python/mod/native-helpers").defineDictClass
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,nativeMethod = P.none,P.native_method
  local unescape=P.attr(P.import_module("html",0),"unescape")
  local attribute=P.attr(P.import_module("html",0),"_unescape_attribute")
  local ns={}
  local base=P.attr(P.import_module("_markupbase",0),"ParserBase")
  G.HTMLParser=defineDictClass(P, "HTMLParser",{base},ns)
  for key in ("starttag endtag data comment decl pi entityref charref"):gmatch("%w+") do
    ns["handle_"..key]=nativeMethod(function() return N end)
  end
  ns.unknown_decl=nativeMethod(function() return N end)
  ns._set_support_cdata=nativeMethod(function(a)
    a[1].cdata=P.truth(a[2])
    return N
  end)
  ns.handle_startendtag=nativeMethod(function(a)
    H.method(a[1],"handle_starttag",a[2],a[3])
    return H.method(a[1],"handle_endtag",a[2])
  end)
  ns.reset=nativeMethod(function(a)
    H.method(base,"reset",a[1])
    local p=a[1]
    p.rcdata=false
    p.buf,p.raw,p.last,p.line,p.col="",nil,N,1,0
    p.wait,p.more=nil,{}
    return N
  end)
  ns.__init__=nativeMethod(function(a,k)
    H.method(base,"__init__",a[1])
    a[1].cdata=true
    a[1].scripting=P.truth(H.options(k).scripting or false)
    a[1].attrs.convert_charrefs=H.optional(H.options(k).convert_charrefs,true)
    return H.method(a[1],"reset")
  end)
  ns.getpos=nativeMethod(function(a) return P.tuple({a[1].line,a[1].col}) end)
  ns.get_starttag_text=nativeMethod(function(a) return a[1].last end)
  local raw={script=true,style=true,xmp=true,iframe=true,noembed=true,noframes=true,plaintext=true}
  local BLANK="[ \t\r\n\f]*"
  -- The attributes from i on, the place of the ">" that ends the tag, or nil, and whether a "/" closes it.
  -- A quote opens a value only right after the "=". When nothing closes it the tag has no end, but at the end of
  -- the document a quote with blanks before it is an ordinary character, and the value is empty.
  -- When the tag has no end: the place of the attribute that more text may change, and the quote it waits for.
  local function attributes(s,i,final)
    local attrs={}
    local from=i
    while true do
      if i<=#s then from=i end
      local blank
      blank,i=s:match("^([ \t\r\n\f/]*)()",i)
      if s:sub(i,i)==">" then return attrs,i,blank:sub(-1)=="/" end
      local key,after,j=s:match("^([^ \t\r\n\f/>][^ \t\r\n\f=/>]*)()"..BLANK.."()",i)
      if not key then return attrs,nil,nil,from end
      i=j
      local v=N
      if s:sub(i,i)=="=" then
        local first=i+1
        i=s:match("^"..BLANK.."()",first)
        local q=s:sub(i,i)
        if q=="'" or q=='"' then
          j=s:find(q,i+1,true)
          if j then v,i=s:sub(i+1,j-1),j+1
          elseif not final or i==first and first==after+1 then return attrs,nil,nil,from,q
          elseif i==first then i=first-1
          else v="" end
        else v,i=s:match("^([^ \t\r\n\f>]*)()",i) end
      end
      attrs[#attrs+1]={key,v}
    end
  end
  local function tag(p,s)
    if s:sub(1,4)=="<!--" then return H.method(p,"handle_comment",s:sub(5,-4)) end
    local c=s:sub(2,2)
    if c=="!" then
      local kind=s:lower():match("^<!doctype") and "handle_decl" or "handle_comment"
      return H.method(p,kind,s:sub(3,-2))
    end
    if c=="?" then return H.method(p,"handle_pi",s:sub(3,-2)) end
    if s=="</>" then return end
    if c=="/" and not s:match("^</%a") then return H.method(p,"handle_comment",s:sub(3,-2)) end
    local name,i=s:lower():match("^</?([^ \t\r\n\f/>]+)()")
    if not name then return H.method(p,"handle_data",s) end
    if c=="/" then
      p.raw,p.rcdata=nil,false
      return H.method(p,"handle_endtag",name)
    end
    p.last=s
    local attrs={}
    local found,_,single=attributes(s,i,true)
    for n,pair in ipairs(found) do
      attrs[n]=P.tuple({pair[1]:lower(),pair[2]==N and N or H.call(attribute,pair[2])})
    end
    if not single then
      p.rcdata=name=="title" or name=="textarea"
      if raw[name] or p.rcdata or name=="noscript" and p.scripting then p.raw=name end
    end
    H.method(p,single and "handle_startendtag" or "handle_starttag",name,P.list(attrs))
  end
  local function tag_end(s,i,final)
    local j=s:match("^</?%a[^ \t\r\n\f/>]*()",i)
    if not j then return (s:find(">",i,true)) end
    if j>#s and not final then return end
    local _,stop,_,from,quote=attributes(s,j,final)
    return stop,from,quote
  end
  -- Each piece of an unfinished tag, comment or script is read once, not the text from its beginning. WAIT says what can
  -- end it: a pattern FIND, looked for in the piece and the KEEP bytes before it, or for a start tag the end of its
  -- attributes, read from the last one on in PARTS when the QUOTE of its value or a ">" comes.
  local function still_open(p,piece)
    local wait=p.wait
    if wait.find then
      if wait.reference and piece:find("&",1,true) then return false end
      local text=(wait.tail..piece):lower()
      wait.tail=text:sub(math.max(#text-wait.keep,0)+1)
      if wait.text then return not piece:find("<",1,true) and wait.tail:find(wait.find)~=nil end
      return not text:find(wait.find)
    end
    local parts=wait.parts
    parts[#parts+1]=piece
    if not piece:find(wait.quote or ">",1,true) then return true end
    local text=table.concat(parts)
    local _,stop,_,from,quote=attributes(text,1,false)
    wait.parts,wait.quote={text:sub(from or 1)},quote
    return not stop
  end
  local function waiting(p,s,find,keep,text)
    p.wait={find=find,keep=keep,tail=s:sub(math.max(#s-keep,0)+1):lower(),text=text}
  end
  local function scan(p,final)
    local s,i=p.buf..table.concat(p.more),1
    p.wait,p.more=nil,{}
    -- Where the raw element ends. Kept, so that each piece of its text does not search the rest again.
    local lower,searched,close_at
    local function raw_end()
      if searched~=p.raw or close_at and close_at<i then
        lower=lower or s:lower()
        searched=p.raw
        close_at=lower:find("</"..p.raw.."[ \t\r\n\f/>]",i)
      end
      return close_at
    end
    while i<=#s do
      local convert=P.truth(P.attr(p,"convert_charrefs"))
      local literal=p.raw and not p.rcdata
      local j
      if p.raw then
        if p.raw~="plaintext" then j=raw_end() end
        if p.rcdata and not convert then j=math.min(j or #s+1,s:find("&",i,true) or #s+1) end
      else j=s:find(convert and "<" or "[<&]",i) end
      if not j then j=#s+1 end
      if j>i then
        local data=s:sub(i,j-1)
        if j>#s and not final and p.raw then
          -- (nothing ends plain text)
          if p.raw=="plaintext" then waiting(p,s,"^$^",0)
          else
            waiting(p,s,"</"..p.raw.."[ \t\r\n\f/>]",#p.raw+2)
            p.wait.reference=not literal and not convert
          end
          break
        end
        if j>#s and not final and convert and data:sub(-34):match("&[^%s;]*$") then
          waiting(p,data,"&[^%s;]*$",34,true)
          break
        end
        H.method(p,"handle_data",convert and not literal and H.call(unescape,data) or data)
      elseif s:sub(i,i)=="&" then
        local key=s:match("^&#([xX]%x+)",i) or s:match("^&#(%d+)",i)
        local numeric=key~=nil
        key=key or s:match("^&(%a[%w.%-]*)",i)
        local stop=key and i+#key+(numeric and 2 or 1)
        if not final and (stop==#s+1 or s:match("^&#?[xX]?$",i)) then
          if key then waiting(p,s,not numeric and "[^%w.%-]" or key:find("^[xX]") and "%X" or "%D",0) end
          break
        end
        if key then
          H.method(p,numeric and "handle_charref" or "handle_entityref",key)
          j=stop+(s:sub(stop,stop)==";" and 1 or 0)
        elseif s:sub(i+1,i+1)~="#" then
          H.method(p,"handle_data","&")
          j=i+1
        elseif i+2<#s then
          H.method(p,"handle_data","&#")
          j=i+2
        else
          if not final then break end
          H.method(p,"handle_data",s:sub(i))
          j=#s+1
        end
      elseif p.cdata and s:sub(i,i+8)=="<![CDATA[" then
        local stop=s:find("]]>",i+9,true)
        if not stop and not final then waiting(p,s,"%]%]>",2) break end
        H.method(p,"unknown_decl",s:sub(i+3,(stop or #s+1)-1))
        j=stop and stop+3 or #s+1
      elseif s:match("^<[^%a/!?]",i) then
        H.method(p,"handle_data","<")
        j=i+1
      else
        if s:sub(i,i+3)=="<!--" then
          local start,stop=s:find("%-%-!?>",i+4)
          if s:match("^<!%-%-%-?>",i) then start,stop=i+4,s:find(">",i,true) end
          if not start and not final then waiting(p,s,"%-%-!?>",3) break end
          local body=s:sub(i+4,(start or #s+1)-1)
          if not start then body=body:gsub("%-%-!$",""):gsub("%-?%-$","") end
          H.method(p,"handle_comment",body)
          j=(stop or #s)+1
        else
          local from,quote
          j,from,quote=tag_end(s,i,final)
          if not j then
            if not final then
              if from then p.wait={parts={s:sub(from)},quote=quote} else waiting(p,s,">",0) end
              break
            end
            if s:sub(i,i+1)=="<!" then tag(p,s:sub(i)..">")
            elseif s:sub(i,i+1)=="<?" then H.method(p,"handle_pi",s:sub(i+2))
            elseif s:match("^</[^%a]",i) then H.method(p,"handle_comment",s:sub(i+2))
            elseif not p.raw and not s:match("^</?%a",i) then H.method(p,"handle_data",s:sub(i)) end
            j=#s+1
          else tag(p,s:sub(i,j)) j=j+1 end
        end
      end
      for _,cp in utf8.codes(s:sub(i,j-1)) do
        if cp==10 then p.line,p.col=p.line+1,0 else p.col=p.col+1 end
      end
      i=j
    end
    p.buf=s:sub(i)
    return N
  end
  ns.feed=nativeMethod(function(a)
    local p=a[1]
    p.more[#p.more+1]=a[2]
    if p.wait and still_open(p,a[2]) then return N end
    return scan(p,false)
  end)
  ns.close=nativeMethod(function(a) return scan(a[1],true) end)
end
return M
