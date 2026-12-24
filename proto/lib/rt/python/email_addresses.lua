-- SPDX-License-Identifier: MIT
-- Read address lists (RFC 5322) for email.utils.parseaddr and getaddresses. The reader forgives what it can, as
-- CPython's does. The strict forms then answer ("", "") for text that is not exactly the addresses it seems to be,
-- so that a check of the parsed domain cannot be misled.
return function(P,G,H)
  local N=P.none
  local LINE_END="\r"
  -- What ends an atom, and a word of a phrase: a phrase may hold dots.
  local ATOM='^[^%(%)<>@,:;%."%[%] \t\r\n]+'
  local WORD='^[^%(%)<>@,:;"%[%] \t\r\n]+'

  local function reader(text)
    local pos,comments=1,{}
    local read={}
    function read.peek() return text:sub(pos,pos) end
    function read.skip() pos=pos+1 end
    function read.mark() return pos end
    function read.reset(at) pos=at end
    function read.match(pattern)
      local word=text:match(pattern,pos)
      if word then pos=pos+#word end
      return word
    end
    -- The text from the delimiter here to the closing one or the end of the line, without the backslashes.
    function read.delimited(close)
      pos=pos+1
      local out={}
      local plain="^[^\r\\%"..close.."]+"
      while pos<=#text do
        local part=read.match(plain)
        if part then out[#out+1]=part
        elseif text:sub(pos,pos)=="\\" then
          out[#out+1]=text:sub(pos+1,pos+1)
          pos=pos+2
        else
          pos=pos+1
          break
        end
      end
      return table.concat(out)
    end
    -- Comments nest. Count the levels, so that their number is not limited by the stack.
    function read.comment()
      local depth,out=0,{}
      repeat
        local c=text:sub(pos,pos)
        if c=="(" then depth=depth+1
        elseif c==")" or c==LINE_END then depth=depth-1
        elseif c=="\\" then
          pos=pos+1
          out[#out+1]=text:sub(pos,pos)
        else out[#out+1]=c end
        pos=pos+1
      until depth==0 or pos>#text
      comments[#comments+1]=table.concat(out)
    end
    -- Skip blanks and keep comments aside. Returns the blanks.
    function read.gap()
      local blanks={}
      while true do
        local blank=read.match("^[ \t\r\n]+")
        if blank then blanks[#blanks+1]=blank:gsub("[\r\n]","")
        elseif read.peek()=="(" then read.comment()
        else break end
      end
      return table.concat(blanks)
    end
    function read.comments() return comments[1] and table.concat(comments," ") end
    function read.forget() comments={} end
    function read.done() return pos>#text end
    return read
  end

  local function phrase(read)
    local words={}
    while true do
      local c=read.peek()
      if read.match("^[ \t\r\n]+") then goto continue end
      if c=='"' then words[#words+1]=read.delimited('"')
      elseif c=="(" then read.comment()
      else
        local word=read.match(WORD)
        if not word then break end
        words[#words+1]=word
      end
      ::continue::
    end
    return words
  end

  -- An address with a second "@" has no meaning that all programs share.
  local function domain(read)
    local parts={}
    while not read.done() do
      local c=read.peek()
      if read.match("^[ \t]+") then goto continue end
      if c=="(" then read.comment()
      elseif c=="[" then parts[#parts+1]="["..read.delimited("]").."]"
      elseif c=="." then
        read.skip()
        parts[#parts+1]="."
      elseif c=="@" then return ""
      else
        local atom=read.match(ATOM)
        if not atom then break end
        parts[#parts+1]=atom
      end
      ::continue::
    end
    return table.concat(parts)
  end

  local function mailbox(read)
    local parts={}
    read.gap()
    while not read.done() do
      local keep=true
      local c=read.peek()
      if c=="." then
        if parts[#parts] and not parts[#parts]:find("[^ \t]") then parts[#parts]=nil end
        read.skip()
        parts[#parts+1]="."
        keep=false
      elseif c=='"' then parts[#parts+1]='"'..read.delimited('"'):gsub('[\\"]',"\\%0")..'"'
      else
        local atom=read.match(ATOM)
        if not atom then
          if parts[#parts] and not parts[#parts]:find("[^ \t]") then parts[#parts]=nil end
          break
        end
        parts[#parts+1]=atom
      end
      local blank=read.gap()
      if keep and blank~="" then parts[#parts+1]=blank end
    end
    local user=table.concat(parts)
    if read.peek()~="@" then return user end
    read.skip()
    read.gap()
    local host=domain(read)
    return host=="" and "" or user.."@"..host
  end

  -- <@route,@route:user@host>: the route is obsolete and dropped.
  local function angle(read)
    local address=""
    read.skip()
    read.gap()
    while not read.done() do
      local c=read.peek()
      if c==">" then
        read.skip()
        break
      elseif c=="@" then
        read.skip()
        read.gap()
        domain(read)
      elseif c==":" then read.skip()
      else
        address=mailbox(read)
        read.skip()
        break
      end
      read.gap()
    end
    return address
  end

  local function read_address(read,out)
    read.forget()
    read.gap()
    local start=read.mark()
    local words=phrase(read)
    read.gap()
    local c=read.peek()
    local function add(name,address) out[#out+1]={name,address} end
    if c=="" then
      if words[1] then add(read.comments() or "",words[1]) end
    elseif c=="." or c=="@" then
      -- Comments before the "@" are read a second time, and CPython too has them twice in the name.
      read.reset(start)
      local address=mailbox(read)
      add(read.comments() or "",address)
    elseif c==":" then
      read.skip()
      while not read.done() do
        read.gap()
        if read.peek()==";" then
          read.skip()
          break
        end
        read_address(read,out)
      end
    elseif c=="<" then
      local address=angle(read)
      local name,note=table.concat(words," "),read.comments()
      add(note and name.." ("..note..")" or name,address)
    elseif words[1] then add(read.comments() or "",words[1])
    else read.skip() end
    read.gap()
    if read.peek()=="," then read.skip() end
  end

  local function read_all(text)
    local read,out=reader(text),{}
    while not read.done() do
      local before=#out
      read_address(read,out)
      if #out==before then out[#out+1]={"",""} end
    end
    return out
  end

  -- Drop the quoted strings: a comma or parenthesis in one has no meaning.
  local function unquoted(text)
    text=text:gsub('\\["\\]',"")
    return (text:gsub('"[^"]*"',""))
  end
  local function balanced(text)
    local depth=0
    for c in unquoted(text):gsub("\\.",""):gmatch("[()]") do
      depth=depth+(c=="(" and 1 or -1)
      if depth<0 then return false end
    end
    return depth==0
  end
  local function checked(text) return balanced(text) and text or "('', '')" end
  local function without_literals(list)
    for i,pair in ipairs(list) do
      if pair[2]:find("[",1,true) then list[i]={"",""} end
    end
    return list
  end
  local function answer(list)
    for i,pair in ipairs(list) do list[i]=P.tuple(pair) end
    return P.list(list)
  end

  G.getaddresses=P.native(function(a,k)
    local o=H.bind(a,k,{"fieldvalues"},{strict=true})
    if o.fieldvalues==nil then P.missing_arguments(o,{"fieldvalues"},1) end
    local texts={}
    for value in P.iter(o.fieldvalues) do texts[#texts+1]=P.show(value) end
    if not H.enabled(o.strict) then return answer(read_all(table.concat(texts,", "))) end
    local expected=0
    for i,text in ipairs(texts) do
      texts[i]=checked(text)
      local _,commas=unquoted(texts[i]):gsub(",","")
      expected=expected+1+commas
    end
    local list=without_literals(read_all(table.concat(texts,", ")))
    if #list~=expected then list={{"",""}} end
    return answer(list)
  end)

  G.parseaddr=P.native(function(a,k)
    local o=H.bind(a,k,{"addr"},{strict=true})
    if o.addr==nil then P.missing_arguments(o,{"addr"},1) end
    local text=o.addr
    if not H.enabled(o.strict) then
      local list=read_all(P.payload(text))
      return P.tuple(list[1] or {"",""})
    end
    if P.kind(P.payload(text))=="list" then text=P.get(text,0) end
    text=P.payload(text)
    if type(text)~="string" then return P.tuple({"",""}) end
    local list=without_literals(read_all(checked(text)))
    return P.tuple(#list==1 and list[1] or {"",""})
  end)
end
