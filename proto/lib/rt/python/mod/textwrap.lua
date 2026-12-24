-- SPDX-License-Identifier: MIT
-- Python imports textwrap for paragraph wrapping, indentation and dedenting.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,nativeMethod = P.none,P.native_method
  local defaults = {width=70,initial_indent="",subsequent_indent="",expand_tabs=true,replace_whitespace=true,
    fix_sentence_endings=false,drop_whitespace=true,break_long_words=true,break_on_hyphens=true,tabsize=8,placeholder=" [...]",max_lines=N}
  local function options(a,kw)
    local opts = H.options(kw)
    if a[2] ~= nil then opts.width = a[2] end
    for k,v in pairs(defaults) do
      if opts[k] == nil then opts[k] = v end
    end
    return opts
  end
  local function split(s,hyphens)
    local words={}
    local function add(word)
      if word~="" then words[#words+1]=word end
    end
    local i=1
    while i<=#s do
      local chunk=s:match("^%s+",i) or s:match("^%S+",i)
      i=i+#chunk
      local start=1
      if hyphens then
        for j,dashes,after in chunk:gmatch("()(%-+)()") do
          local left,right=chunk:sub(1,j-1),chunk:sub(after)
          if #dashes>1 and left:find("[%w!?'\".,\128-\255]$") and right:find("^[%w\128-\255]") then
            add(chunk:sub(start,j-1))
            add(dashes)
            start=after
          elseif #dashes==1 and (left:find("[%a\128-\255][%a\128-\255]$") or left:find("%a%-%a$"))
              and (right:find("^[%a\128-\255][%a\128-\255]") or right:find("^%a%-%a")) then
            add(chunk:sub(start,j))
            start=after
          end
        end
      end
      add(chunk:sub(start))
    end
    return words
  end
  local function wrap(s,o)
    for k,v in pairs(defaults) do
      if type(v)=="boolean" then o[k]=P.truth(o[k]) end
    end
    local width = P.index(o.width)
    if width <= 0 then P.fail("ValueError","invalid width "..width.." (must be > 0)") end
    if o.expand_tabs then s = H.method(s,"expandtabs",o.tabsize) end
    if o.replace_whitespace then s = s:gsub("%s"," ") end
    local words,lines=split(s,o.break_on_hyphens),{}
    if o.fix_sentence_endings then
      for j=2,#words do
        if words[j]==" " and words[j-1]:find("%l[.!?]['\"]?$") then words[j]="  " end
      end
    end
    local i=1
    while i <= #words do
      local prefix = #lines == 0 and o.initial_indent or o.subsequent_indent
      local cap = width-P.length(prefix)
      local room,line = cap,{}
      if o.drop_whitespace and #lines > 0 and words[i]:match("^%s+$") then i = i+1 end
      while words[i] do
        local word = words[i]
        local n = P.length(word)
        if n <= room or (#line == 0 and not o.break_long_words) then
          line[#line+1],i,room = word,i+1,room-n
        else
          if n > cap and o.break_long_words and (room > 0 or #line == 0) then
            local j = utf8.offset(word,math.max(1,room)+1)
            if o.break_on_hyphens then
              j=word:sub(1,j-1):match(".*[^%-].*%-()") or j
            end
            line[#line+1],words[i] = word:sub(1,j-1),word:sub(j)
            if words[i] == "" then i = i+1 end
          end
          break
        end
      end
      if o.drop_whitespace and #line > 0 and line[#line]:match("^%s+$") then table.remove(line) end
      if #line > 0 then
        if o.max_lines ~= N and #lines+1 >= o.max_lines and words[i] and (words[i+1] or words[i]:find("%S")) then
          local mark = o.placeholder
          while #line > 0 and (line[#line]:match("^%s+$") or P.length(table.concat(line)..mark) > cap) do table.remove(line) end
          if #line==0 and #lines>0 then
            local prev=lines[#lines]:gsub("%s+$","")
            if P.length(prev..mark)<=width then
              lines[#lines]=prev..mark
              break
            end
          end
          if #line == 0 then mark = mark:gsub("^%s+","") end
          if P.length(mark) > cap then P.fail("ValueError","placeholder too large for max width") end
          lines[#lines+1] = prefix..table.concat(line)..mark
          break
        end
        lines[#lines+1] = prefix..table.concat(line)
      end
    end
    return lines
  end
  local ns = {}
  G.TextWrapper = H.class("TextWrapper",ns)
  ns._split=nativeMethod(function(a)
    return P.list(split(a[2],P.truth(P.attr(a[1],"break_on_hyphens"))))
  end)
  ns.__init__ = nativeMethod(function(a,kw)
    for k,v in pairs(options(a,kw)) do P.write_attribute(a[1],k,v) end
    return N
  end)
  for _,name in ipairs({"wrap","fill"}) do
    local function result(s,o)
      local lines = wrap(s,o)
      if name == "fill" then return table.concat(lines,"\n") end
      return P.list(lines)
    end
    ns[name] = nativeMethod(function(a)
      local opts = {}
      for k in pairs(defaults) do opts[k] = P.attr(a[1],k) end
      return result(a[2],opts)
    end)
    G[name] = P.native(function(a,kw) return result(a[1],options(a,kw)) end)
  end
  G.shorten = P.native(function(a,kw)
    local o = options(a,kw)
    o.max_lines = 1
    local s = table.concat(H.array(H.method(a[1],"split"))," ")
    return table.concat(wrap(s,o),"\n")
  end)
  G.indent = P.native(function(a,kw)
    local o = H.options(kw)
    local pred,prefix = a[3] or o.predicate or N,a[2] or o.prefix
    local out = {}
    for line in P.iter(H.method(a[1],"splitlines",true)) do
      if pred == N and line:find("%S") or pred ~= N and P.truth(H.call(pred,line)) then line = prefix..line end
      out[#out+1] = line
    end
    return table.concat(out)
  end)
  G.dedent = P.native(function(a,k)
    local text = P.payload(P.bind_slots(a,k,1,{text=1})[1])
    if text==nil then P.missing_arguments({}, {"text"}, 1) end
    if type(text)~="string" then
      P.fail("TypeError","expected string or bytes-like object, got '"..P.type_name(text).."'")
    end
    local lines,margin = {},nil
    for line in (text.."\n"):gmatch("(.-)\n") do
      local leading = line:match("^[ \t]*")
      if leading == line then line = ""
      else
        margin = margin or leading
        while leading:sub(1,#margin) ~= margin do margin = margin:sub(1,-2) end
      end
      lines[#lines+1] = line
    end
    for i,line in ipairs(lines) do lines[i] = line:sub(#(margin or "")+1) end
    return table.concat(lines,"\n")
  end)
end
return M
