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
    while i<#s do
      local key,j=s:match("^[ \t\r\n\f/]*([^ \t\r\n\f/>][^ \t\r\n\f=/>]*)[ \t\r\n\f]*()",i)
      if not key then break end
      i=j
      local v=N
      if s:sub(i,i)=="=" then
        i=s:match("^=[ \t\r\n\f]*()",i)
        local q=s:sub(i,i)
        if q=="'" or q=='"' then
          j=s:find(q,i+1,true)
          if not j then return end
          v,i=s:sub(i+1,j-1),j+1
        else v,i=s:match("^([^ \t\r\n\f>]*)()",i) end
        v=H.call(attribute,v)
      end
      attrs[#attrs+1]=P.tuple({key:lower(),v})
    end
    local single=i<#s and s:sub(-2)=="/>"
    if not single then
      p.rcdata=name=="title" or name=="textarea"
      if raw[name] or p.rcdata or name=="noscript" and p.scripting then p.raw=name end
    end
    H.method(p,single and "handle_startendtag" or "handle_starttag",name,P.list(attrs))
  end
  local function scan(p,final)
    local s,i=p.buf,1
    while i<=#s do
      local convert=P.truth(P.attr(p,"convert_charrefs"))
      local literal=p.raw and not p.rcdata
      local j
      if p.raw then
        if p.raw~="plaintext" then j=s:lower():find("</"..p.raw.."[ \t\r\n\f/>]",i) end
        if p.rcdata and not convert then j=math.min(j or #s+1,s:find("&",i,true) or #s+1) end
      else j=s:find(convert and "<" or "[<&]",i) end
      if not j then j=#s+1 end
      if j>i then
        local data=s:sub(i,j-1)
        if j>#s and not final and (p.raw or convert and data:match("&#?%w*$")) then break end
        H.method(p,"handle_data",convert and not literal and H.call(unescape,data) or data)
      elseif s:sub(i,i)=="&" then
        local key=s:match("^&#([xX]%x+)",i) or s:match("^&#(%d+)",i)
        local numeric=key~=nil
        key=key or s:match("^&(%a[%w.%-]*)",i)
        local stop=key and i+#key+(numeric and 2 or 1)
        if not final and (stop==#s+1 or s:sub(i):match("^&#?[xX]?$")) then break end
        if key then
          H.method(p,numeric and "handle_charref" or "handle_entityref",key)
          j=stop+(s:sub(stop,stop)==";" and 1 or 0)
        else
          H.method(p,"handle_data","&")
          j=i+1
        end
      elseif p.cdata and s:sub(i,i+8)=="<![CDATA[" then
        local stop=s:find("]]>",i+9,true)
        if not stop and not final then break end
        H.method(p,"unknown_decl",s:sub(i+3,(stop or #s+1)-1))
        j=stop and stop+3 or #s+1
      elseif s:match("^<[^%a/!?]",i) then
        H.method(p,"handle_data","<")
        j=i+1
      else
        if s:sub(i,i+3)=="<!--" then
          local start,stop=s:find("%-%-!?>",i+4)
          if s:match("^<!%-%-%-?>",i) then start,stop=i+4,s:find(">",i,true) end
          if not start and not final then break end
          local body=s:sub(i+4,(start or #s+1)-1)
          if not start then body=body:gsub("%-%-!$",""):gsub("%-?%-$","") end
          H.method(p,"handle_comment",body)
          j=(stop or #s)+1
        else
          local quote
          j=i
          while j<=#s do
            local c=s:sub(j,j)
            if quote then
              if c==quote then quote=nil end
            elseif (c=="'" or c=='"') and s:sub(i,j-1):find("=[ \t\r\n\f]*$") then quote=c
            elseif c==">" then break end
            j=j+1
          end
          if not j or j>#s then
            if not final then break end
            if s:sub(i,i+1)=="<!" then tag(p,s:sub(i)..">")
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
    a[1].buf=a[1].buf..a[2]
    return scan(a[1],false)
  end)
  ns.close=nativeMethod(function(a) return scan(a[1],true) end)
end
return M
