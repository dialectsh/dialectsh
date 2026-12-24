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
  local char = utf8.charpattern
  local function letter(c)
    if c:byte() < 128 then return c:find("[%a_]") ~= nil end
    return P.truth(H.method(c,"isalpha"))
  end
  local function word_char(c) return c ~= nil and (c:find("^%d$") ~= nil or letter(c)) end
  local function word_end(s) return word_char(s:sub(-4):match(char.."$")) end
  local function word_start(s) return word_char(s:match("^"..char)) end
  -- a hyphen divides a word between two letters, or letter-hyphen-letter, on both sides
  local function letters(first,second,third)
    if not first then return false end
    return letter(first) and (letter(second) or second == "-" and third ~= nil and letter(third))
  end
  local function letters_end(s)
    local third,second,first = s:match("("..char..")("..char..")("..char..")$",utf8.offset(s,-3) or #s+1)
    if not first then second,first = s:match("^("..char..")("..char..")$") end
    return letters(first,second,third)
  end
  local function letters_start(s)
    local first,second,third = s:match("^("..char..")("..char..")("..char..")")
    if not first then first,second = s:match("^("..char..")("..char..")$") end
    return letters(first,second,third)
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
          local left,right=chunk:sub(math.max(1,j-12),j-1),chunk:sub(after,after+11)
          if #dashes>1 and (left:find("[!?'\"&.,]$") or word_end(left)) and word_start(right) then
            add(chunk:sub(start,j-1))
            add(dashes)
            start=after
          elseif #dashes==1 and letters_end(left) and letters_start(right) then
            add(chunk:sub(start,j))
            start=after
          end
        end
      end
      add(chunk:sub(start))
    end
    return words
  end
  -- (str.strip knows more blanks than %s: a no-break space, an ideographic space)
  -- Is WORD blank from the place FROM on? Its first character says no for most, however long it is.
  local function blank(word,from)
    from=from or 1
    local first=word:match("^"..char,from)
    if first and not first:find("^[%s\28-\31\128-\255]") or first and H.method(first,"strip")~="" then return false end
    return H.method(word:sub(from),"strip")==""
  end
  local function wrap(s,o)
    for k,v in pairs(defaults) do
      if type(v)=="boolean" then o[k]=P.truth(o[k]) end
    end
    local width = P.index(o.width)
    if width <= 0 then P.fail("ValueError","invalid width "..width.." (must be > 0)") end
    if o.max_lines ~= N then
      local indent = P.compare("Gt",o.max_lines,1) and o.subsequent_indent or o.initial_indent
      if P.length(indent)+P.length(H.method(o.placeholder,"lstrip")) > width then
        P.fail("ValueError","placeholder too large for max width")
      end
    end
    if o.expand_tabs then s = H.method(s,"expandtabs",o.tabsize) end
    if o.replace_whitespace then s = s:gsub("%s"," ") end
    local words,lines=split(s,o.break_on_hyphens),{}
    if o.fix_sentence_endings then
      for j=2,#words do
        if words[j]==" " and words[j-1]:find("%l[.!?]['\"]?$") then words[j]="  " end
      end
    end
    -- The next word, and the place in it where the text not yet written begins: a long word is cut into lines.
    local i,from=1,1
    while i <= #words do
      local prefix = #lines == 0 and o.initial_indent or o.subsequent_indent
      local cap = width-P.length(prefix)
      local room,line = cap,{}
      if o.drop_whitespace and #lines > 0 and blank(words[i],from) then i,from = i+1,1 end
      while words[i] do
        local word = words[i]
        -- The length matters only up to the width: do not measure the rest of a long word for each line.
        local n = math.max(cap,0)+1
        if #word-from < 4*n then n = P.length(word:sub(from)) end
        if n <= room or (#line == 0 and not o.break_long_words) then
          line[#line+1],i,from,room = word:sub(from),i+1,1,room-n
        else
          if n > cap and o.break_long_words and (room > 0 or #line == 0) then
            local j = utf8.offset(word,math.max(1,room)+1,from)
            if o.break_on_hyphens then
              -- after the last hyphen, when more than hyphens stands before it
              local part=word:sub(from,j-1)
              local hyphen=part:match("^.*()%-")
              if hyphen and (part:find("[^%-]") or hyphen)<hyphen then j=from+hyphen end
            end
            line[#line+1],from = word:sub(from,j-1),j
            if from > #word then i,from = i+1,1 end
          end
          break
        end
      end
      if o.drop_whitespace and #line > 0 and blank(line[#line]) then table.remove(line) end
      if #line > 0 then
        local rest = words[i] and not (o.drop_whitespace and not words[i+1] and blank(words[i],from))
        if o.max_lines ~= N and #lines+1 >= o.max_lines and (rest or P.length(table.concat(line)) > cap) then
          local mark = o.placeholder
          while #line > 0 and (blank(line[#line]) or P.length(table.concat(line)..mark) > cap) do table.remove(line) end
          if #line==0 and #lines>0 then
            local prev=H.method(lines[#lines],"rstrip")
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
      if pred == N and not blank(line) or pred ~= N and P.truth(H.call(pred,line)) then line = prefix..line end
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
        local same = 0
        while same < #margin and margin:byte(same+1) == leading:byte(same+1) do same = same+1 end
        margin = margin:sub(1,same)
      end
      lines[#lines+1] = line
    end
    for i,line in ipairs(lines) do lines[i] = line:sub(#(margin or "")+1) end
    return table.concat(lines,"\n")
  end)
end
return M
