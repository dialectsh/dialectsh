-- fe_sh.lua - POSIX sh frontend: source -> AST -> Lua text. SPDX-License-Identifier: MIT
local fe={} local concat=table.concat
local longlists=require("longlists")
local RES={["if"]=1,["then"]=1,["else"]=1,["elif"]=1,fi=1,["do"]=1,done=1,case=1,esac=1,["while"]=1,["until"]=1,["for"]=1,["{"]=1,["}"]=1,["!"]=1,["in"]=1}
local function literalname(w)
  if not w then return end
  local name={}
  for i,p in ipairs(w) do
    if p.t~="lit" then return end
    name[i]=p.s
  end
  return concat(name)
end
-- Recognize the assignment prefix only in the initial unquoted literal.
local function assignment(w,indexed)
  local f=w[1]
  if not f or f.t~="lit" or f.q then return end
  local name,op,rest=f.s:match("^([%a_][%w_]*)(%+?=)(.*)$")
  if not name and indexed then
    name,op,rest=f.s:match("^([%a_][%w_]*%[%d+%])(=)(.*)$")
  end
  if not name then return end
  local value={}
  if rest~="" then value[1]={t="lit",s=rest} end
  for i=2,#w do value[#value+1]=w[i] end
  return {name,value,append=op=="+="}
end
-- Split an indexed assignment only at an unquoted ]= or ]+=. The
-- subscript and value are still ordinary shell fragments at this point.
local function element_assignment(w)
  local first=w[1]
  if not first or first.t~="lit" or first.q then return end
  local name,rest=first.s:match("^([%a_][%w_]*)%[(.*)$")
  if not name then return end
  local index,depth={},0
  for i,p in ipairs(w) do
    if p.t=="lit" and not p.q then
      local text=i==1 and rest or p.s
      -- An arithmetic subscript can itself read an array. Count
      -- brackets across fragments, leaving quoted keys untouched.
      for pos,c in text:gmatch("()([%[%]])") do
        if c=="[" then
          depth=depth+1
        elseif depth>0 then
          depth=depth-1
        else
          local op,after=text:match("^(%+?=)(.*)$",pos+1)
          if not op then return end
          if pos>1 then index[#index+1]={t="lit",s=text:sub(1,pos-1)} end
          local value={}
          if after~="" then value[1]={t="lit",s=after} end
          for j=i+1,#w do value[#value+1]=w[j] end
          return {t="arrayput",name=name,index=index,value=value,append=op=="+="}
        end
      end
      if text~="" then index[#index+1]={t="lit",s=text} end
    else
      index[#index+1]=p
    end
  end
end
local function parser(src,pos,O,line,requireDelimiter)
  local active,aliasnext={},{}
  local P={src=src,i=pos or 1,line=line or 1,here={}}
  local tok -- lookahead
  local function tokname(t)
    if not t then
      return "end of file"
    end
    if t.t=="word" then
      return t.raw or t.v or "word"
    end
    if t.t=="nl" then
      return "newline"
    end
    if t.t=="eof" then
      return "end of file"
    end
    if t.t=="redir" then
      return t.op
    end
    return t.t
  end
  local function err(m) local n=tokname(tok) if n~="newline" and n~="end of file" then n='"'..n..'"' end
    -- <(cmd) and >(cmd): dash's words, then bash's feature named and the way out told (blind test 041)
    local ps=not m and tok and tok.t=="(" and src:sub(P.i-2,P.i-1):match("^[<>]%($")
        and " (process substitution "..src:sub(P.i-2,P.i-1).."…) is bash syntax: use a temporary file or a pipe in sh, or run the script with bash)" or ""
    error({k="syntax",m=m or ("syntax error: "..n.." unexpected"..ps),line=tok and tok.t=="nl" and tok.line or P.line},0) end
  local function ch(o) return src:sub(P.i+(o or 0),P.i+(o or 0)) end
  local program, list, command, command0
  local word_until
  local function join(i) local r=false while src:sub(i,i+1)=="\\\n" do src=src:sub(1,i-1)..src:sub(i+2) P.src=src P.line=P.line+1 r=true end return r end
  local function mt(pat,i) join(i) while true do local m=src:match(pat,i) if not m then return nil end if not join(i+#m) then return m end end end
  local function name_at(i) return mt("^[%a_][%w_]*",i) end
  local parens=0
  local function sub_parse(stop) -- parse $( ... ) starting after "$("; returns list, leaves P.i after ")"
    local save=tok tok=nil
    local h=P.here P.here={}
    parens=parens+1
    local l=list({[")"]=1})
    parens=parens-1
    if not tok or tok.t~=")" then
      if tok and tok.t=="eof" then
        error({k="syntax",m="syntax error: end of file unexpected",eof=true,line=P.line},0)
      end err()
    end
    -- In "$(cat <<END)" the body starts on the next line, after the
    -- closing parenthesis. Keep its place among pending redirections.
    for _,r in ipairs(P.here) do h[#h+1]=r end
    tok=save
    P.here=h
    return l
  end
  local dollar
  -- Both $((...)) and ((...)) can begin a nested subshell instead.
  -- Keep the lookahead local until the matching double close is found.
  -- noarith: where that failed, by the text and the place in it: true, or the error of the $( ( ) ) read instead (each
  -- $(( inside another would else be tried again at each level, twice as often at each)
  local noarith={}
  local function arithmetic(skip)
    local start,line,original=P.i,P.line,src
    local failed=noarith[src]
    if failed and failed[start] then return nil end
    local saved_tok,saved_here,nesting=tok,P.here,parens
    local here_count=#saved_here
    local depth,parts,lit=0,{},{}
    local function flush()
      if #lit>0 then
        parts[#parts+1]={t="lit",s=concat(lit),q=true}
        lit={}
      end
    end
    P.i=P.i+skip
    local ok,closed=pcall(function()
      while true do
        local k=ch()
        if k=="" or skip==1 and k==";" then return false end
        if k=="$" or k=="`" then
          flush()
          if k=="$" then dollar(parts,true) else P.bq(parts,true) end
        elseif k==")" and depth==0 then
          join(P.i+1)
          if ch(1)~=")" then return false end
          P.i=P.i+2
          return true
        else
          if k=="(" then depth=depth+1 end
          if k==")" then depth=depth-1 end
          if k=="\\" and ch(1)=="\n" then
            P.line=P.line+1
            P.i=P.i+1
          elseif k~='"' then
            if k=="\n" then P.line=P.line+1 end
            lit[#lit+1]=k
          end
          P.i=P.i+1
        end
      end
    end)
    if ok and closed then
      flush()
      return parts
    end
    -- (nested too deep, or no memory: no use to read it once more as another thing)
    if not ok and type(closed)~="table" then error(closed,0) end
    tok,P.here,parens=saved_tok,saved_here,nesting
    for i=#saved_here,here_count+1,-1 do saved_here[i]=nil end
    P.i,P.line,src,P.src=start,line,original,original
    noarith[src]=noarith[src] or {}
    noarith[src][start]=true
  end
  function dollar(parts,q) -- at "$"
    join(P.i+1)
    local c=ch(1)
    -- In the absence of a message catalogue, $"..." is ordinary double
    -- quoting. Leave the opening quote for the enclosing word reader.
    if c=='"' and not q then
      P.i=P.i+1
      return
    end
    -- $'...': its end first (a backslash takes the character after it, so \c' or \' leaves the quote open), then the
    -- escapes as bash decodes them: \u four and \U eight hex digits at most, past 31 bits nothing; \c at the end stays
    if c=="'" and not q then local i=P.i+2 local o={}
      while true do
        local k=src:sub(i,i)
        if k=="" then
          error({k="syntax",m="Unterminated quoted string",eof=true,line=P.line},0)
        end
        if k=="'" then
          break
        end i=i+(k=="\\" and 2 or 1)
      end
      local body,b=src:sub(P.i+2,i-1),1
      for _ in body:gmatch("\n") do P.line=P.line+1 end
      while b<=#body do local k=body:sub(b,b)
        if k~="\\" then
          o[#o+1]=k b=b+1
        else
          local d=body:sub(b+1,b+1)
          local m={n="\n",t="\t",r="\r",a="\a",b="\b",f="\f",v="\v",e="\27",E="\27",["\\"]="\\",["'"]="'",['"']='"'}
          if m[d] then
            o[#o+1]=m[d] b=b+2
          elseif d=="x" then
            local h=body:match("^%x%x?",b+2) o[#o+1]=h and string.char(tonumber(h,16)) or "\\x" b=b+2+#(h or "")
        elseif d=="u" or d=="U" then
          local h=body:match(d=="u" and "^%x%x?%x?%x?" or "^%x%x?%x?%x?%x?%x?%x?%x?",b+2)
          local n=h and tonumber(h,16) o[#o+1]=not h and "\\"..d or n<=0x7FFFFFFF and utf8.char(n) or "" b=b+2+#(h or "")
        elseif d=="c" then
          local x=body:sub(b+2,b+2)
          if x=="" then
            o[#o+1]="\\c" b=b+2
          else
            o[#o+1]=string.char(x=="?" and 127 or x:byte()&31) b=b+3
            if x=="\\" and body:sub(b,b)=="\\" then
              b=b+1
            end
          end
          elseif d:match("[0-7]") then local h=body:match("^[0-7][0-7]?[0-7]?",b+1) o[#o+1]=string.char(tonumber(h,8)&255) b=b+1+#h
          elseif d=="" then o[#o+1]="\\" b=b+1 else o[#o+1]="\\"..d b=b+2 end end end
      P.i=i+1
      parts[#parts+1]={t="lit",s=concat(o):match("^[^%z]*"),q=true}
      return
    end
    if c=="(" then join(P.i+2)
      if ch(2)=="(" then
        local sp=arithmetic(3)
        if sp then
          parts[#parts+1]={t="arith",parts=sp,q=q}
          return
        end
      end
      local failed=noarith[src]
      local start=P.i
      if failed and type(failed[start])=="table" then error(failed[start],0) end
      P.i=P.i+2
      local ok,l=pcall(sub_parse)
      if not ok then
        if failed and failed[start] and type(l)=="table" and l.k=="syntax" then failed[start]=l end
        error(l,0)
      end
      -- Only a lone input redirection gets the $(<file) shorthand.
      -- In a command list, <file remains an ordinary null command.
      local n=l[1]
      if #l==1 and n.t=="simple" and #n.as==0 and #n.ws==0 and n.rd and #n.rd==1 then
        local r=n.rd[1]
        if r.fd==0 and (r.op=="<" or r.op=="<<" or r.op=="<<<") then
          n.t="copyinput"
        end
      end
      parts[#parts+1]={t="csub",body=l,q=q}
      return
    elseif c=="{" then
      local st=P.i P.i=P.i+2 join(P.i) if ch()=="#" then join(P.i+1) end
      local n,len
      if ch()=="#" and ch(1)~="}" and not (ch(1):match("[%-%?%+=:%%#]") and not (ch(1):match("[%-%?#]") and ch(2)=="}")) then len=true P.i=P.i+1 end
      local columns=ch()=="%" and not len and ch(1)~="@" and ch(1)~="*"
      if columns then P.i=P.i+1 end
      local keys=not len and not columns and src:match("^![%a_][%w_]*%[",P.i)
      if keys then P.i=P.i+1 end
      n=name_at(P.i) or mt("^%d+",P.i) or src:match("^[@%*#%?%-%$!]",P.i)
      if not n then
        local e=src:find("}",P.i,true)
        if not e then
          error({k="syntax",m="Missing '}'",eof=true,line=P.line},0)
        end P.i=e+1 parts[#parts+1]={t="bad",q=q,s=src:sub(st,P.i-1)}
        return
      end P.i=P.i+#n
      if ch()=="[" and n:match("^[%a_]") then
        P.i=P.i+1
        local index=word_until("]",false)
        P.i=P.i+1
        join(P.i)
        local op=columns and "columns" or len and "len" or keys and "keys" or nil
        local pattern
        if not op and (ch()=="#" or ch()=="%") then
          op=ch()
          P.i=P.i+1
          join(P.i)
          if ch()==op then
            op=op..op
            P.i=P.i+1
          end
          pattern=word_until("}",false)
        end
        if ch()~="}" then err("Bad substitution") end
        P.i=P.i+1
        parts[#parts+1]={t="array",n=n,index=index,op=op,q=q,pattern=pattern}
        return
      end
      if len or columns then
        join(P.i)
        if ch()~="}" then
          error({k="syntax",m="Bad substitution",line=P.line},0)
        end P.i=P.i+1 parts[#parts+1]={t="var",n=n,op=columns and "columns" or "len",q=q}
        return
      end
      join(P.i) if ch()=="}" then P.i=P.i+1 parts[#parts+1]={t="var",n=n,q=q} return end
      join(P.i) local colon=false if ch()==":" then colon=true P.i=P.i+1 join(P.i) end
      local op=ch()
      if colon and not op:match("[%-=%?%+#%%@]") and n~="@" and n~="*" then
        local off=word_until("}",false,":")
        local size
        if ch()==":" then
          P.i=P.i+1
          size=word_until("}",false)
        end
        P.i=P.i+1
        parts[#parts+1]={t="slice",n=n,off=off,size=size,q=q}
        return
      end
      if op=="/" and not colon and ch(1)~="}" then
        P.i=P.i+1
        if ch()=="/" or ch()=="#" or ch()=="%" then
          op=op..ch()
          P.i=P.i+1
        end
        -- An empty anchored pattern inserts at the selected end. For //
        -- the next slash instead begins the pattern itself.
        local pat={}
        if ch()~="/" or op=="//" then
          pat=word_until("}",false,"/")
        end
        local rep={}
        if ch()=="/" then
          P.i=P.i+1
          rep=word_until("}",false)
        end
        P.i=P.i+1
        parts[#parts+1]={t="replace",n=n,op=op,pat=pat,rep=rep,q=q}
        return
      end
      if not op:match("[%-=%?%+#%%]") then
        local d=0
        while true do
          local c=ch()
          if c=="" then
            error({k="syntax",m="Missing '}'",eof=true,line=P.line},0)
          end
          if c=="{" then
            d=d+1
          elseif c=="}" then
            if d==0 then
              break
            end d=d-1
          elseif c=="\\" then
            P.i=P.i+1
          end P.i=P.i+1
        end P.i=P.i+1 parts[#parts+1]={t="bad",q=q,s=src:sub(st,P.i-1)}
        return
      end P.i=P.i+1
      join(P.i) if (op=="#" or op=="%") and ch()==op then op=op..op P.i=P.i+1 end
      local w=word_until("}",q and not op:match("[#%%]")) P.i=P.i+1
      parts[#parts+1]={t="var",n=n,op=op,colon=colon,w=w,q=q} return
    end
    local n=name_at(P.i+1) or src:match("^[%d@%*#%?%-%$!]",P.i+1)
    if n then P.i=P.i+1+#n parts[#parts+1]={t="var",n=n,q=q} return end
    parts[#parts+1]={t="lit",s="$",q=q} P.i=P.i+1
  end
  function P.bq(parts,q)
    P.i=P.i+1
    local b={}
    while true do
      local c=ch()
      if c=="" then
        error({k="syntax",m="unterminated backquote",eof=true,line=P.line},0)
      end
      if c=="`" then
        P.i=P.i+1
        break
      end
      if c=="\\" then
        local d=ch(1)
        if d=="\n" then
          P.line=P.line+1
        elseif d=="`" or d=="\\" or d=="$" or (q and d=='"') then
          b[#b+1]=d
        else
          b[#b+1]="\\"..d
        end P.i=P.i+2
      else
        if c=="\n" then P.line=P.line+1 end
        b[#b+1]=c P.i=P.i+1
      end
    end -- (a line joined: before the text inside is read, as any line)
    local p=parser(concat(b),nil,O) parts[#parts+1]={t="csub",body=p.whole(),q=q} end
  local function dquote(parts,term,delim) -- after opening quote; stops at term
    local lit={} local function fl() if #lit>0 then parts[#parts+1]={t="lit",s=concat(lit),q=true} lit={} end end
    local n0=#parts
    while true do local c=ch()
      if c=="" then if term==nil then break end error({k="syntax",m="Unterminated quoted string",eof=true,line=P.line},0) end
      if c==term then P.i=P.i+1 break end
      if c=="\\" then
        local d=ch(1)
        if d=="\n" then
          P.line=P.line+1
        elseif d=="$" or d=="`" or d=="\\" or (d=='"' and term=='"') then
          lit[#lit+1]=d
        else
          lit[#lit+1]="\\"..d
        end P.i=P.i+2
      elseif c=="$" and not delim then fl() dollar(parts,true)
      elseif c=="`" and not delim then fl() P.bq(parts,true)
      else if c=="\n" then P.line=P.line+1 end lit[#lit+1]=c P.i=P.i+1 end end
    fl() if #parts==n0 then parts[#parts+1]={t="lit",s="",q=true} end
  end
  local function squote(parts)
    local e=src:find("'",P.i+1,true)
    if not e then
      error({k="syntax",m="Unterminated quoted string",eof=true,line=P.line},0)
    end
    local s=src:sub(P.i+1,e-1)
    for _ in s:gmatch("\n") do
      P.line=P.line+1
    end parts[#parts+1]={t="lit",s=s,q=true} P.i=e+1
  end
  -- Extended patterns @(...) etc. keep the shell's ordinary quote and
  -- expansion rules, but operators inside the group are pattern text.
  local function pattern_open(lit)
    return #lit>0 and lit[#lit]:match("[@!+*?]$")
  end
  function word_until(term,inq,sep)
    local parts,lit={},{}
    local function fl()
      if #lit>0 then
        parts[#parts+1]={t="lit",s=concat(lit),q=inq or false,sp=true} lit={}
      end
    end
    local start=P.i
    local ternaries,groups,brackets=0,0,0
    while true do
      local c=ch()
      if c=="" or term=="]" and c=="}" then
        error({k="syntax",m="Missing '"..term.."'",eof=c=="",line=P.line},0)
      end
      if c==term and brackets==0 then break end
      if term=="]" then
        if c=="[" then brackets=brackets+1
        elseif c=="]" then brackets=brackets-1 end
      end
      -- A colon paired with ? belongs to the arithmetic offset, not the
      -- slice length. Nested expansions consume their own punctuation.
      if sep==":" and c=="?" then
        ternaries=ternaries+1
      elseif c==":" and ternaries>0 then
        ternaries=ternaries-1
      elseif sep=="/" and c=="(" and (groups>0 or pattern_open(lit)) then
        groups=groups+1
      elseif groups>0 and c==")" then
        groups=groups-1
      elseif c==sep and groups==0 and (sep==":" or P.i>start) then
        break
      end
      if c=="\\" then
        local d=ch(1)
        if d=="\n" then
          P.line=P.line+1
        elseif inq and not d:match("[%$`\"\\}]") then
          lit[#lit+1]="\\"..d
        else
          fl() parts[#parts+1]={t="lit",s=d,q=true}
        end P.i=P.i+2
      elseif c=="'" and not inq then fl() squote(parts) elseif c=='"' then fl() P.i=P.i+1 if inq then -- nested quotes toggle
          local n0=#parts dquote(parts,'"') else dquote(parts,'"') end
      elseif c=="$" then
        fl()
        -- A default or alternate word can supply an ANSI-C quoted literal
        -- even when the whole parameter expansion is double quoted.
        local ansi=inq and not P.inhere and ch(1)=="'"
        dollar(parts,inq and not ansi)
      elseif c=="`" then fl() P.bq(parts,inq)
      else if c=="\n" then P.line=P.line+1 end lit[#lit+1]=c P.i=P.i+1 end end
    fl() return parts end
  -- An alias can introduce a continuation after the raw input has
  -- already been checked. Request another line only when we consume it.
  local function continuation()
    if P.i+1==#src and O and O.strict and requireDelimiter then
      error({k="syntax",m="line continues",eof=true},0)
    end
    P.i=P.i+2
    P.line=P.line+1
  end
  local function readword(pattern,delim)
    local parts,lit={},{} local function fl() if #lit>0 then parts[#parts+1]={t="lit",s=concat(lit)} lit={} end end
    local depth=0
    while true do
      local c=ch()
      if c=="" then
        if depth>0 then
          error({k="syntax",m="missing ')' in pattern",eof=true,line=P.line},0)
        end
        break
      end
      -- Leave a leading !( for pipeline negation until we know the
      -- parser wants an argument or pattern instead of a command.
      if c=="(" and not pattern and #parts==0 and #lit==1 and lit[1]=="!" then break end
      if c=="(" and (depth>0 or pattern_open(lit)) then
        parts.grouped=true
        depth=depth+1
        lit[#lit+1]=c
        P.i=P.i+1
      elseif depth>0 and c==")" then
        depth=depth-1
        lit[#lit+1]=c
        P.i=P.i+1
      elseif c:match("[ \t\n;&|<>()]") then
        if depth==0 then break end
        if c=="\n" then P.line=P.line+1 end
        lit[#lit+1]=c
        P.i=P.i+1
      elseif c=="\\" then
        local d=ch(1)
        if d=="\n" then
          continuation()
        elseif d=="" then
          lit[#lit+1]="\\" P.i=P.i+1
        else
          fl() parts[#parts+1]={t="lit",s=d,q=true} P.i=P.i+2
        end
      elseif c=="'" then fl() squote(parts) elseif c=='"' then fl() P.i=P.i+1 dquote(parts,'"',delim)
      elseif delim and (c=="`" or c=="$" and ch(1)~="'" and ch(1)~='"') then
        -- A here-document marker undergoes quote removal only. Keep dollar
        -- quotes, but leave an unquoted parenthesis for the command parser.
        lit[#lit+1]=c
        P.i=P.i+1
      elseif c=="$" then fl() dollar(parts,false) elseif c=="`" then fl() P.bq(parts,false)
      else local s=src:match("^[^ \t\n;&|<>()\\'\"$`]+",P.i) lit[#lit+1]=s P.i=P.i+#s end end
    fl() return parts end
  local function readhere() local hs=P.here P.here={}
    for index,h in ipairs(hs) do
      local b={}
      local close,closeLine,count
      while true do
        if P.i>#src then
          if close then
            P.i,P.line=close,closeLine
            for j=#b,count+1,-1 do b[j]=nil end
            break
          end
          if requireDelimiter then
            error({k="syntax",m="unterminated here-document",eof=true,line=P.line},0)
          end
          break
        end
        local e=src:find("\n",P.i,true) or #src+1
        local l=src:sub(P.i,e-1)
        local t=l
        if h.strip then
          t=l:gsub("^\t+","")
        end
        if not h.quoted then
          while t:match("\\*$") and #t:match("\\*$")%2==1 and e<=#src do
            local e2=src:find("\n",e+1,true) or #src+1
            local n=src:sub(e+1,e2-1)
            -- Only the start of a logical line loses indentation with <<-.
            t=t:sub(1,-2)..n
            e=e2
            P.line=P.line+1
          end
        end
        if t==h.delim then P.i=e+1 P.line=P.line+1 break end -- (lines joined first: E\<newline>F ends <<EF)
        -- Accept a closing parenthesis beside the last delimiter only if
        -- there is no standalone delimiter later in the here-document.
        if parens>0 and index==#hs and not close and t==h.delim..")" then
          close,closeLine,count=e-1,P.line,#b
        end
        b[#b+1]=t.."\n" P.i=e+1 P.line=P.line+1 end
      local body=concat(b)
      if h.quoted then
        h.parts={{t="lit",s=body,q=true}}
      else
        h.parts=parser(body,nil,O).heredoc()
      end
    end
  end
  local function lex(delim)
    while true do local c=ch()
      if c==" " or c=="\t" or c=="\r" and ch(1)=="\n" then
        P.i=P.i+1
      elseif c=="\\" and ch(1)=="\n" then
        continuation()
      elseif c=="#" then local e=src:find("\n",P.i,true) P.i=e or #src+1
      else break end end
    P.ts=P.i
    if ch():match("[;&|<>]") then join(P.i+1) if ch(1):match("[<>&|%-]") then join(P.i+2) end end
    local c,c2=ch(),src:sub(P.i,P.i+1)
    if c=="" then return {t="eof"} end
    if c=="\n" then local l=P.line P.i=P.i+1 P.line=P.line+1 if #P.here>0 then readhere() end return {t="nl",line=l} end
    if c2==";;" and ch(2)=="&" then
      P.i=P.i+3
      return {t=";|"}
    end
    if c2=="&&" or c2=="||" or c2==";;" or c2==";&" or c2==";|" then
      P.i=P.i+2
      return {t=c2}
    end
    if c==";" or c=="&" or c=="|" or c=="(" or c==")" then P.i=P.i+1 return {t=c} end
    local n,op=src:match("^(%d*)([<>][<>&|%-]*)",P.i)
    if op then
      if op:sub(1,3)=="<<-" or op:sub(1,3)=="<<<" then
        op=op:sub(1,3)
      else
        op=op:sub(1,2)
        if not ({["<<"]=1,[">>"]=1,["<&"]=1,[">&"]=1,[">|"]=1,["<>"]=1})[op] then
          op=op:sub(1,1)
        end
      end
      P.i=P.i+#n+#op return {t="redir",op=op,fd=n~="" and tonumber(n) or (op:sub(1,1)=="<" and 0 or 1)} end
    local a=P.i local w=readword(false,delim) if P.i==a then P.i=P.i+1 err("unexpected "..c) end
    local plain=#w==1 and w[1].t=="lit" and not w[1].q and w[1].s or nil
    return {t="word",w=w,v=plain,raw=src:sub(a,P.i-1),line=P.line,a=a}
  end
  local function peek() if not tok then tok=lex() tok.s=tok.s or P.ts end return tok end
  local function expand(t) -- t: word token in command position
    local A=O and O.aliases and O.aliases() if not A or not t.v then return false end
    local al=A[t.v] if not al then return false end
    for n,tail in pairs(active) do if #src-P.i+1<tail then active[n]=nil end end
    if active[t.v] then return false end
    local rest=src:sub(P.i) active[t.v]=#rest src=src:sub(1,t.a-1)..al..rest P.src=src P.i=t.a tok=nil
    if al:match("[ \t]$") then aliasnext[#aliasnext+1]=#rest end
    return true
  end
  -- Nested aliases can each end in a blank. Offsets from the end survive insertion of more text.
  local function following()
    local t=peek()
    if t.t~="word" then return t end
    local hit=false
    while #aliasnext>0 and #src-t.a+1<=aliasnext[#aliasnext] do
      aliasnext[#aliasnext]=nil
      hit=true
    end
    if hit then
      while t.t=="word" and expand(t) do t=peek() end
    end
    return t
  end
  local function nextt()
    local t=peek()
    tok=nil
    if t.v=="!" and ch()=="(" then
      P.i=t.a
      t.w=readword(true)
      t.raw=src:sub(t.a,P.i-1)
      t.v=nil
    end
    return t
  end
  local function skipnl() while peek().t=="nl" do tok=nil end end
  local function commandword()
    local t=peek()
    while t.t=="word" and not RES[t.v] do
      -- A definition names the function even if an alias already shadows it.
      if t.v and src:match("^[ \t]*%([ \t]*%)",P.i) then break end
      if not expand(t) then break end
      skipnl()
      t=peek()
    end
    return t
  end
  local function kw(k) local t=peek() return t.t=="word" and t.v==k end
  local function expect(k)
    if not kw(k) then
      if peek().t=="eof" then
        error({k="syntax",m="syntax error: end of file unexpected (expecting \""..k.."\")",eof=true,line=P.line},0)
      end err('syntax error: expecting "'..k..'"')
    end tok=nil
  end
  local function redir()
    local r=nextt()
    local here=r.op=="<<" or r.op=="<<-"
    local t
    if here then
      t=lex(true)
    else
      t=nextt()
    end
    if t.t~="word" then tok=t err() end
    local x={fd=r.fd,op=r.op,w=t.w}
    if here then
      x.op="<<"
      x.strip=r.op=="<<-"
      x.delim=literalname(t.w)
      for _,p in ipairs(t.w) do
        if p.q then x.quoted=true end
      end
      P.here[#P.here+1]=x
    end
    return x
  end
  local function redirs()
    -- After a compound command an alias can introduce a redirection or pipe.
    local l
    local t=peek()
    while true do
      if t.t=="redir" then
        l=l or {line=P.line}
        l[#l+1]=redir()
      elseif t.t~="word" or RES[t.v] or not expand(t) then
        return l
      end
      t=peek()
    end
  end
  local function group(stop)
    local l=list(stop)
    if #l==0 then
      if peek().t=="eof" then
        error({k="syntax",m="syntax error: end of file unexpected",eof=true,line=P.line},0)
      end err()
    end
    return l
  end
  local function definition(name,keyword)
    if not name or name:match("[$`\"'/=]") then
      err("Bad function name")
    end
    if peek().t=="(" then
      tok=nil
      if peek().t~=")" then err() end
      tok=nil
    end
    skipnl()
    local body=command()
    if keyword and body.t=="simple" then err() end
    return {t="func",n=name,b=body,keyword=keyword}
  end
  local function array_assignment(t)
    if t.t~="word" then return end
    local name,op=t.raw:match("^([%a_][%w_]*)(%+?=)$")
    if name and ch()=="(" then
      tok=nil
      P.i=P.i+1
      local words={}
      skipnl()
      while peek().t=="word" do
        words[#words+1]=nextt().w
        skipnl()
      end
      if peek().t=="eof" then
        error({k="syntax",m="missing ')' in array assignment",eof=true,line=P.line},0)
      end
      if peek().t~=")" then err() end
      tok=nil
      return {t="arrayassign",name=name,ws=words,append=op=="+="}
    end
    local a=element_assignment(t.w)
    if a then tok=nil end
    return a
  end
  -- Prefer nested subshells for ordinary command names, as in ((true))
  -- or ((echo hello)). An arithmetic operator or a numeric operand
  -- distinguishes the common counter, assignment and condition forms.
  -- after(i): the place behind the ( at i and its partner, as %b() pairs them; false: it has none. The pairs inside are
  -- kept, so that ((((...)))) is read once, not once for each.
  local pairs_of,closes=nil,{}
  local function after(i)
    if pairs_of~=src then pairs_of,closes=src,{} end
    local open,at={},i
    while closes[i]==nil do
      at=src:find("[()]",at)
      if not at then
        for _,k in ipairs(open) do closes[k]=false end
      elseif src:sub(at,at)=="(" then
        open[#open+1]=at
        at=at+1
      else
        closes[table.remove(open)]=at+1
        at=at+1
      end
    end
    return closes[i]
  end
  -- the first place behind a run of ( and blanks; kept for the ones inside the run
  local run_src,run_from,run_end
  local function behind(i)
    if run_src~=src or i<run_from or i>=run_end then
      run_src,run_from,run_end=src,i,src:match("^[(%s]*()",i)
    end
    return run_end
  end
  local function arithmetic_start()
    if ch()~="(" then return false end
    join(P.i+1)
    local operand=src:match("^%(%s*()",P.i)
    if src:sub(operand,operand)=="(" then
      -- A grouped expression often starts with a mask, as in
      -- (( (mode & mask) == 0 )). The comparison follows the group.
      -- Keep >=file and <=file available as ordinary redirections.
      local compare=after(operand)
      compare=compare and src:match("^%s*()",compare)
      if compare and (src:find("^[=!]=",compare) or src:find("^[<>]=%s",compare)) then
        return true
      end
      operand=behind(operand)
    end
    if src:match("^[%+%-!~]?%d",operand)
        or src:match("^%+%+",operand) or src:match("^%-%-",operand) then
      return true
    end
    local op=src:match("^[%a_][%w_]*%s*()",operand)
    if not op then return false end
    -- Avoid taking a pipeline, option or file redirection for arithmetic.
    return src:match("^[+%-%*/%%=<>^&|!]?[=]",op)
        or src:match("^%+%+",op) or src:match("^%-%-",op)
        or src:match("^[<>]%s*[%d$]",op)
        or src:match("^[<>][%a_][%w_]*%s*%)",op)
  end
  function command0()
    local t=commandword()
    if t.t=="(" then
      local line = P.line
      tok=nil
      join(P.i)
      if arithmetic_start() then
        local parts=arithmetic(1)
        if parts then return {t="arithcmd",parts=parts,rd=redirs(),line=line} end
      end
      parens=parens+1
      local l=group({[")"]=1})
      parens=parens-1
      if peek().t~=")" then
        if peek().t=="eof" then
          error({k="syntax",m="syntax error: end of file unexpected",eof=true,line=P.line},0)
        end err()
      end tok=nil
      return {t="subshell",body=l,rd=redirs(),line=line}
    end
    if t.t~="word" and t.t~="redir" then if t.t=="eof" then error({k="syntax",m="syntax error: end of file unexpected",eof=true,line=P.line},0) end err() end
    local k=t.v local line=t.line or P.line
    if k=="function" and src:match("^[ \t]+[%a_]",P.i) then
      tok=nil
      local name=peek()
      if name.t~="word" then err() end
      tok=nil
      return definition(name.v,true)
    end
    if k=="{" then
      tok=nil
      -- An empty brace group is a no-op (also useful for stub functions).
      local l=list({["}"]=1})
      expect("}")
      return {t="group",body=l,rd=redirs()}
    end
    if k=="if" then tok=nil local n={t="if",arms={}} n.arms[1]={c=group({["then"]=1})} expect("then") n.arms[1].b=group({["else"]=1,["elif"]=1,fi=1})
      while kw("elif") do tok=nil local a={c=group({["then"]=1})} expect("then") a.b=group({["else"]=1,["elif"]=1,fi=1}) n.arms[#n.arms+1]=a end
      if kw("else") then tok=nil n.els=group({fi=1}) end expect("fi") n.rd=redirs() return n end
    if k=="while" or k=="until" then
      tok=nil
      local c=group({["do"]=1}) expect("do")
      local b=group({done=1}) expect("done")
      return {t="while",neg=k=="until",c=c,b=b,rd=redirs()}
    end
    if k=="for" then
      tok=nil
      following()
      local n=nextt()
      if n.t~="word" or not (n.v or ""):match("^[%a_][%w_]*$") then err("Bad for loop variable") end
      local ws
      skipnl()
      following()
      if kw("in") then
        tok=nil ws={}
        while following().t=="word" do
          ws[#ws+1]=nextt().w
        end
        if peek().t==";" then
          tok=nil
        elseif peek().t~="nl" then
          err()
        end
      elseif peek().t==";" then
        tok=nil
      end
      skipnl()
      expect("do")
      local b=group({done=1})
      expect("done")
      return {t="for",n=n.v,ws=ws,b=b,rd=redirs(),line=line}
    end
    if k=="case" then
      tok=nil
      following()
      local w=nextt()
      if w.t~="word" then err() end
      skipnl()
      -- In the Korn brace form "esac" is an ordinary pattern.
      local closing=kw("{") and "}" or "esac"
      expect(closing=="}" and "{" or "in")
      -- Only now do we know which closer the stdin reader should wait
      -- for. Waiting unconditionally for esac reads past a brace case.
      if not P.outer or P.cd<=P.od then
        P.outer,P.od=closing=="}" and "{" or "case",P.cd
      end
      skipnl()
      local n={t="case",w=w.w,arms={},line=w.line}
      local stops={[";;"]=1,[";&"]=1,[";|"]=1,[closing]=1}
      while not kw(closing) do
        if peek().t=="(" then
          tok=nil
        end
        local ps={}
        while true do
          local p=nextt()
          if p.t~="word" then
            if p.t=="eof" then
              error({k="syntax",m="syntax error: end of file unexpected",eof=true,line=P.line},0)
            end tok=p err()
          end ps[#ps+1]=p.w
          if peek().t=="|" then
            tok=nil
          else
            break
          end
        end
        if peek().t~=")" then
          err()
        end tok=nil
        local b=list(stops)
        local a={ps=ps,b=b} n.arms[#n.arms+1]=a
        if peek().t==";;" then
          tok=nil skipnl()
        elseif peek().t==";&" then
          tok=nil a.fall=true skipnl()
        elseif peek().t==";|" then
          tok=nil a.retest=true skipnl()
        else
          break
        end
      end
      if peek().t=="eof" then
        error({k="syntax",m="syntax error: end of file unexpected",eof=true,line=P.line},0)
      end
      expect(closing)
      n.rd=redirs()
      return n
    end
    if k and RES[k] and k~="in" then err() end
    local array=array_assignment(t)
    if array then
      array.line=line
      array.rd=redirs()
      return array
    end
    -- simple or function
    local n={t="simple",as={},ws={},rd=nil,line=line}
    while true do t=peek()
      if t.t=="word" and #n.ws==0 and (#n.as>0 or n.rd) then while t.t=="word" and expand(t) do t=peek() end end
      if #n.ws>0 and #aliasnext>0 then t=following() end
      if t.t=="redir" then n.rd=n.rd or {} n.rd[#n.rd+1]=redir()
      elseif t.t=="word" then
        local a=#n.ws==0 and assignment(t.w)
        if a then
          tok=nil
          n.as[#n.as+1]=a
        else
          -- A conditional pattern must never be expanded against the
          -- filesystem. Keep rejecting this unsupported bash construct.
          if k=="[[" and t.w.grouped then
            error({k="syntax",m="conditional patterns require bash",line=line},0)
          end
          n.ws[#n.ws+1]=nextt().w
          if #n.ws==1 and #n.as==0 and t.v and peek().t=="(" then
            return definition(t.v)
          end
        end
      elseif t.t=="(" then
        if not n.rd or #n.ws>0 or #n.as>0 then err() end
        -- Leading redirections precede any written after the group.
        local group=command()
        for _,r in ipairs(group.rd or {}) do n.rd[#n.rd+1]=r end
        group.rd=n.rd
        return group
      else
        break
      end
    end
    if #aliasnext>0 then aliasnext={} end
    return n
  end
  -- a job's text, as typed (jobs, fg)
  local function bgtext(s0) local e0=peek().s return s0 and e0 and (src:sub(s0,e0-1):gsub("%s+$","")) or nil end
  -- P.outer: the shallowest compound command still open, at depth P.od (P.cd: how deep the command being parsed is).
  -- A reader that adds a line at a time (R.stdin) parses again only when a line holds its closer
  function command() local d=(P.cd or 0)+1 P.cd=d local t=peek() local k=t.t=="(" and "(" or t.t=="word" and t.v
    if (k=="(" or k=="{" or k=="if" or k=="while" or k=="until" or k=="for") and (not P.outer or d<=P.od) then P.outer,P.od=k,d end
    local r=command0()
    if O and O.name=="line" and r.t=="simple" and r.rd then r.rd.jobtext=bgtext(t.s) end
    if P.od==d then P.outer,P.od=nil,nil end P.cd=d-1 return r end
  local function pipeline()
    local neg=false
    local s={}
    repeat
      -- A ! after a pipe negates the remaining pipeline, whose status
      -- also determines the status of the whole pipeline.
      while kw("!") do
        tok=nil
        neg=not neg
      end
      s[#s+1]=command()
      if peek().t~="|" then break end
      tok=nil
      skipnl()
    until false
    if #s==1 and not neg then return s[1] end return {t="pipe",s=s,neg=neg} end
  local function andor()
    local l=pipeline()
    while peek().t=="&&" or peek().t=="||" do
      local o=nextt().t skipnl() l={t="andor",op=o,l=l,r=pipeline()}
    end
    return l
  end
  local function stopped(stop)
    local t=peek()
    if t.t=="eof" then
      return true
    end
    if stop then
      if t.t=="word" then
        return t.v and stop[t.v]
      else
        return stop[t.t]
      end
    end
  end
  function list(stop)
    local l={} skipnl()
    while true do
      commandword()
      if stopped(stop) then break end
      local s0=peek().s
      local a=andor()
      local t=peek().t
      if t=="&" then
        a={t="bg",b=a,text=bgtext(s0)} tok=nil
      elseif t==";" then
        tok=nil
      elseif t~="nl" and not stopped(stop) then
        err()
      end l[#l+1]=a skipnl()
    end
    return l
  end
  function P.one() -- next complete line
    skipnl() if commandword().t=="eof" then return nil end local l={}
    while true do
      local s0=peek().s l[#l+1]=andor()
      local t=peek().t
      if t=="&" then
        l[#l]={t="bg",b=l[#l],text=bgtext(s0)} tok=nil
      elseif t==";" then
        tok=nil
      elseif t~="nl" and t~="eof" then
        err()
      end
      if peek().t=="nl" then tok=nil break elseif peek().t=="eof" then if #P.here>0 then readhere() end break end end
    return l end
  function P.atend() if tok then return tok.t=="eof" end return src:sub(P.i):gsub("#[^\n]*",""):match("^%s*$")~=nil end
  function P.whole()
    local l=list(nil)
    if peek().t~="eof" then
      err()
    end
    if #P.here>0 then
      readhere()
    end
    return l
  end -- (a here-document the text ends in: what is left)
  function P.heredoc()
    P.inhere=true
    local parts={}
    dquote(parts,nil)
    return parts
  end
  return P
end
fe.parser=parser
-- codegen -----------------------------------------------------------------------
local gen local function tailmark_(l) return fe.tailmark(l) end
local function q(s) return string.format("%q",s):gsub("\\\n","\\n"):gsub("\r","\\r"):gsub("%z","\\0") end
local Q=function(s) return (q(s)) end
-- K(code): the value of code, made once in each state and kept in the table K by its text (runtime.lua). Only code
-- whose value never changes and that nothing writes to: a literal fragment, a list of them, a closure that uses
-- only those. (Generated functions are copied as bytecode, without upvalues: a chunk's own locals would not do.)
local function K(code) return "K["..Q(code).."]" end
local frags
local function fn(b) return "function(S) "..b.." end" end
local function kfn(b,const) if const then return K(fn(b)) end return fn(b) end
-- (a constant pattern: its closure is made once)
local function patfn(parts)
  local f,const=frags(fe.tilde(parts))
  return kfn("return R.pat(S,"..f..")",const)
end
-- frag(p,ctx) -> one table constructor; for a literal, its K slot and the constructor itself
local function frag(p,ctx)
  local tag=p.q and 3 or 2
  if p.t=="lit" then
    local c="{"..(p.q and 3 or ((ctx=="w" or ctx=="assignword") and 2 or 1))..","..Q(p.s).."}"
    return K(c),c
  end
  if p.t=="arith" then
    local l=#p.parts==1 and p.parts[1].t=="lit" and Q(p.parts[1].s) or (#p.parts==0 and '""') or "R.str(S,"..frags(p.parts)..")"
    return "{"..tag..",tostring(R.arith(S,"..l.."))}"
  end
  if p.t=="csub" then return "{"..tag..",R.csub(S,"..fn(gen(tailmark_(p.body))).."  )}" end
  if p.t=="array" then
    local index="R.str(S,"..frags(p.index)..")"
    local op=p.op and Q(p.op) or "nil"
    -- Subscript arithmetic may change variables used by the pattern.
    local pattern=p.pattern and ","..patfn(p.pattern) or ""
    return "R.sharrays.frag(S,"..Q(p.n)..","..index..","..op..","..tostring(p.q or false)..pattern..")"
  end
  if p.t=="slice" then
    local function number(parts)
      local f,const=frags(parts)
      return kfn("return R.arith(S,R.str(S,"..f.."))",const)
    end
    local size=p.size and number(p.size) or "nil"
    return "{"..tag..",R.param(S,"..Q(p.n)..",'slice',false,"..number(p.off)..","..size..")}"
  end
  if p.t=="replace" then
    local pat,cp=frags(fe.tilde(p.pat))
    local rep,cr=frags(fe.tilde(p.rep))
    local apply="function(S,v) return R.bx.replace(S,v,"..Q(p.op)..",R.pat(S,"..pat.."),R.rep(S,"..rep..")) end"
    if cp and cr then apply=K(apply) end
    return "{"..tag..",R.param(S,"..Q(p.n)..",'replace',false,"..apply..")}"
  end
  if p.t=="bad" then
    return "{3,R.die(S,"..Q((p.s and (p.s:find("^%${![%a_][%w_]*[@*]?}$") or p.s:find("^%${[%w_@*#?$-]+[:/^,]"))
        and p.s..": Bad substitution (bash syntax: sh has no case or indirect expansion; run the script with bash)") or (p.s
        and p.s..": " or "").."Bad substitution")..",2)}"
  end
  if p.t=="tilde" then return "{3,R.tilde(S,"..Q(p.u)..")}" end
  if not p.op then
    if p.n=="@" then
      return p.q and "{4,R.pos(S)}" or "{5,R.pos(S)}"
    elseif p.n=="*" and not p.q then
      return "{5,R.pos(S),true}"
    end
    return "{"..tag..",R.sv(S,"..Q(p.n)..")}"
  end
  if p.op=="len" or p.op=="columns" then return "{"..tag..",R.param(S,"..Q(p.n)..","..Q(p.op)..")}" end
  if p.op:match("[#%%]") and (p.n=="@" or p.n=="*") then
    return "R.ptrim(S,"..Q(p.n)..","..Q(p.op)..","..patfn(p.w)..","..tostring(p.q or false)..")"
  end
  if p.op:match("[#%%]") then return "{"..tag..",R.param(S,"..Q(p.n)..","..Q(p.op)..",false,"..patfn(p.w)..")}" end
  local assign=ctx=="assign" or ctx=="assignword"
  -- (R.pword adds to the list its word returns: a new list each time)
  local w,const=frags(p.q and p.w or fe.tilde(p.w,assign),assign and "assignword" or "w",true)
  return "{6,R.pword(S,"..Q(p.n)..","..Q(p.op)..","..tostring(p.colon or false)..","..kfn("return "..w,const)..","..tostring(p.q or false)..")}"
end
-- frags(parts,ctx,fresh) -> the list's constructor, and true when every part is a literal; such a list is a K
-- slot unless fresh (its user changes it)
function frags(parts,ctx,fresh)
  local o,lits,const={},{},true
  for i,p in ipairs(parts) do
    o[i],lits[i]=frag(p,ctx)
    const=const and lits[i]~=nil
  end
  if const and not fresh then return K("{"..concat(lits,",").."}"),true end
  return "{"..concat(o,",").."}",const
end
local function tilde(w,assign)
  local out={} local changed=false
  local function piece(txt,first,last) -- txt starts at a tilde position
    local u,rest=txt:match("^~([%w_+%-%.]*)(.*)$")
    if u and ((rest=="" and last) or rest:sub(1,1)=="/" or (assign and rest:sub(1,1)==":")) then
      changed=true out[#out+1]={t="tilde",u=u} txt=rest
    end
    return txt
  end
  for k,f in ipairs(w) do
    if f.t=="lit" and not f.q then local txt=f.s local last=k==#w
      if k==1 then txt=piece(txt,true,last) end
      if assign then
        local pos=1
        while true do
          local c=txt:find(":~",pos,true)
          if not c then
            break
          end
          local before=txt:sub(1,c)
          local n0=#out out[#out+1]={t="lit",s=before}
          local r=piece(txt:sub(c+1),false,last) txt=r pos=1
          if #out==n0+1 then
            pos=2
            if txt:sub(1,1)~="~" then
              pos=1
            end
          end
        end
      end
      if txt~="" then out[#out+1]={t="lit",s=txt,sp=f.sp} end
    else out[#out+1]=f end end
  return changed and out or w end
function fe.tilde(w,assign) return tilde(w,assign) end
-- catx(w,ctx,field): a word of several parts as one Lua concatenation, which is what R.str makes of its list, or nil.
-- Each part gives a string: a literal, an expansion of kind 2 or 3, R.str of R.pword's list. field: the word is one
-- argument, as R.fields would make it: a part quoted, no unquoted part an expansion or a pattern character, no
-- R.pword.
local function catx(w,ctx,field)
  if #w<2 or #w>40 then return nil end
  local o,quoted={},false
  for i,p in ipairs(w) do
    if p.t=="lit" then
      if p.q then quoted=true elseif field and p.s:find("[%*%?%[%]%(%)+@!~\\]") then return nil end
      o[i]=Q(p.s)
    else
      if p.t=="tilde" or field and not p.q then return nil end
      quoted=quoted or p.q
      local c=frag(p,ctx)
      local e=c:match("^{[23],(.*)}$")
      -- (not for an argument: a quoted ${x-"$@"} is several)
      if not e and not field then e=c:match("^{6,(R%.pword%(.*%))}$") e=e and "R.str(S,"..e..")" end
      if not e then return nil end
      o[i]="("..e..")"
    end
  end
  if field and not quoted then return nil end
  return concat(o,"..")
end
-- (strx(w,plain): an assignment's value expands a tilde after a colon too; plain, a redirection's or case's word, only at its start)
local strx function fe.strx(w) return strx(w) end
function strx(w,plain)
  w=tilde(w,not plain)
  if #w==0 then
    return '""'
  end
  if #w==1 and w[1].t=="lit" then
    return Q(w[1].s)
  end
  if #w==1 and w[1].t=="arith" then
    local p=w[1].parts
    if #p==1 and p[1].t=="lit" then
      return "tostring(R.arith(S,"..Q(p[1].s).."))"
    end
  end
  if #w==1 and w[1].t=="var" and not w[1].op and w[1].n~="@" and w[1].n~="*" then
    return "R.sv(S,"..Q(w[1].n)..")"
  end
  -- (one expansion that gives a string: R.str returns it as it is)
  if #w==1 and w[1].t~="tilde" then
    local c=frag(w[1],not plain and "assign" or nil)
    local e=c:match("^{[23],(.*)}$")
    if e then return e end
    -- (R.str of {{6,list}} is R.str of the list; for - and +, R.pwstr gives it)
    local n,op,rest=c:match('^{6,R%.pword%(S,("[%w_]+"),"([-+])",(.*),(%a+)%)}$')
    if n then return "R.pwstr(S,"..n..',"'..op..'",'..rest..")" end
    e=c:match("^{6,(R%.pword%(.*%))}$")
    if e then return "R.str(S,"..e..")" end
  end
  local cat=catx(w,not plain and "assign" or nil)
  if cat then return cat end
  return "R.str(S,"..frags(w,not plain and "assign")..")"
end
local function needs_fields(s)
  return s:find("[%*%?%[~]") or s:find("[@!+]%(")
end
function fe.wone(w)
  if #w==1 and w[1].t=="lit" and (w[1].q or w[1].s=="[" or not needs_fields(w[1].s)) then
    return "a[#a+1]="..Q(w[1].s)
  end
  -- (one unquoted expansion: its kind and value without the fragment tables)
  if #w==1 and w[1].t~="lit" and w[1].t~="tilde" then
    local c=frag(w[1])
    local k,e=c:match("^{([12]),(.*)}$")
    if k then return "R.field1(S,a,"..k..","..e..")" end
    -- (a quoted one is one field as it is)
    e=c:match("^{3,(.*)}$")
    if e then return "a[#a+1]="..e end
  end
  local cat=catx(w,nil,true)
  if cat then return "a[#a+1]="..cat end
  return "R.fields(S,a,"..frags(tilde(w))..")"
end
local DECLS={integer=1,typeset=1,export=1,readonly=1,["local"]=1}
local function valueof(a)
  local v=strx(a[2])
  if not a.append then return v end
  -- Expand first: the RHS may itself set the variable. An unset target
  -- contributes the empty prefix even under set -u.
  return "R.param(S,"..Q(a[1])..",'+=',false,"..v..")"
end
local argv0
local function argv(ws)
  local h=literalname(ws[1])
  local i=1
  while h=="command" or h=="builtin" do
    i=i+1
    if literalname(ws[i])=="--" then i=i+1 end
    h=literalname(ws[i])
  end
  if not h then
    local j=i+1
    while j<=#ws and not assignment(ws[j]) do j=j+1 end
    if j>#ws then return argv0(ws) end
  end
  if DECLS[h] or not h then
    local o={}
    local indexed=h=="typeset" or h=="integer"
    for j,w in ipairs(ws) do
      local a=j>i and assignment(w,indexed)
      if a then
        if h then
          o[j]="a[#a+1]="..Q(a[1].."=").."..("..valueof(a)..")"
        else
          local marker=a.append and Q(a[1]) or "true"
          o[j]="R.fields(S,a,"..frags(w)..","..marker..")"
        end
      else
        o[j]=fe.wone(w)
      end
    end
    return concat(o," "),false
  end
  return argv0(ws) end
argv0=function(ws,head)
  local simple=true
  for _,w in ipairs(ws) do
    for _,p in ipairs(w) do
      if p.t~="lit" or (not p.q and needs_fields(p.s) and not (p.s=="[" and #w==1)) then
        if not (p.t=="var" and p.q and not p.op and p.n~="@" and #w==1) then
          simple=false
        end
      end
    end
  end
  if simple then local o={} for i,w in ipairs(ws) do o[i]=strx(w) if #w>1 then o[i]="R.str(S,"..frags(w)..")" end end return "{"..concat(o,",").."}",true end
  local o={} for _,w in ipairs(ws) do o[#o+1]=fe.wone(w) end return concat(o," "),false end
local function lazy(e,lit) if lit then return e end return "function(S) return "..e.." end" end
local function rdl(rd)
  local o={}
  for i,r in ipairs(rd) do
    if r.op=="<<" then
      o[i]="{"..r.fd..",'<<',"..lazy("R.str(S,"..frags(r.parts).." )",#r.parts==1 and r.parts[1].t=="lit").."}"
    elseif r.op=="<<<" then
      -- One expanded string plus a newline, with no splitting or globbing.
      o[i]="{"..r.fd..",'<<',"..fn("return ("..strx(r.w)..") .. '\\n'").."}"
    else
      o[i]="{"..r.fd..","..Q(r.op)..","..lazy(strx(r.w,true),#r.w==1 and r.w[1].t=="lit").."}"
    end
  end
  if rd.jobtext then o[#o+1]="jobtext="..Q(rd.jobtext) end
  return "{"..concat(o,",").."}" end
local function wrap(n,body,whole) if not n.rd then return body end
  return (n.rd.line and "S.line="..n.rd.line.." " or "").."R.with(S,"..rdl(n.rd)..","..fn(body)..(whole and ",true" or "")..")" end
local G={} local strandbody
local function one(n) return G[n.t](n) end
function gen(l) local o={} for i,n in ipairs(l) do o[i]=one(n) end if #o==0 then return "S.st=0" end return concat(o,"\n") end
local DECL={export=1,readonly=1,["local"]=1}
local function array_command(n,body)
  local code="do S.csubst=nil "..body.." R.status(S,S.csubst or 0) end"
  return "S.line="..n.line.." "..wrap(n,code)
end
function G.arrayassign(n)
  local a,simple=argv0(n.ws)
  local fields=simple and "local a="..a or "local a={} "..a
  return array_command(n,fields.." R.sharrays.assign(S,"..Q(n.name)..",a,"..tostring(n.append)..")")
end
function G.arrayput(n)
  local index="R.str(S,"..frags(n.index)..")"
  -- Preserve the distinction between literal string keys and arithmetic
  -- subscripts even after quote removal. Quoted expansions can be numeric.
  local literal = #n.index==1 and n.index[1].t=="lit" and n.index[1].q or false
  local flags=tostring(n.append)..","..tostring(literal)
  return array_command(n,"R.sharrays.put(S,"..Q(n.name)..","..index..","..strx(n.value)..","..flags..")")
end
function G.arithcmd(n)
  local value="R.str(S,"..frags(n.parts)..")"
  return "S.line="..n.line.." "..wrap(n,"R.status(S,R.arith(S,"..value..")==0 and 1 or 0)")
end
function G.copyinput(n)
  return "S.line="..n.line.." R.with(S,"..rdl(n.rd)..",R.copyinput)"
end
function G.simple(n)
  if n.tail then
    local m={}
    for k,v in pairs(n) do
      m[k]=v
    end m.tail=nil
    return "S.tail=true "..G.simple(m)
  end
  if n.line then
    return "S.line="..n.line.." "..G.simple1(n)
  end
  return G.simple1(n)
end
function G.simple1(n)
  local as="nil"
  if #n.as>0 then
    local o={}
    for i,a in ipairs(n.as) do
      local lit=not a.append and (#a[2]==0 or (#a[2]==1 and a[2][1].t=="lit"))
      o[i]="{"..Q(a[1])..","..lazy(valueof(a),lit).."}"
    end
    if #n.ws==0 then
      if not n.rd then
        local s={"S.csubst=nil"}
        for i,a in ipairs(n.as) do
          s[#s+1]="R.set(S,"..Q(a[1])..","..valueof(a)..")"
        end s[#s+1]="R.status(S,S.csubst or 0)"
        return "do "..concat(s," ").." end"
      end
      return "do S.csubst=nil R.simple(S,{},{"..concat(o,",").."},"..rdl(n.rd)..","..(n.line or 0)..") end" end
    as="{"..concat(o,",").."}" end
  local a,simple=argv(n.ws) local rd=n.rd and rdl(n.rd) or "nil" local ln=tostring(n.line or 0)
  if simple then return "R.simple(S,"..a..","..as..","..rd..","..ln..")" end
  return "do local a={} "..a.." R.simple(S,a,"..as..","..rd..","..ln..") end" end
function G.pipe(n)
  if #n.s==1 then
    return "S.noerr=S.noerr+1 "..fnsafe(n.s[1])
  end
  local o={}
  for i,s in ipairs(n.s) do
    o[i]=fn(strandbody(s))
  end
  return (n.tail and "S.tail=true " or "").."R.pipeline(S,{"..concat(o,",").."},"..tostring(n.neg)..")"
end
function fnsafe(n) return "S.noerr=S.noerr-1 R.cond(S,"..fn(one(n))..") S.st=S.st==0 and 1 or 0" end
function G.andor(n) return longlists.andor(n,one,fn) end
local function tailmark(l)
  local n=l[#l]
  if n and (n.t=="simple" or n.t=="pipe") and not n.neg then
    local t={}
    for k,v in pairs(n) do
      t[k]=v
    end t.tail=true
    local c={}
    for i,x in ipairs(l) do
      c[i]=x
    end c[#l]=t
    return c
  end
  return l
end
fe.tailmark=tailmark
function strandbody(n)
  if n.t=="simple" then
    n=tailmark({n})[1]
  elseif n.t=="subshell" and not n.rd then
    n={t="subshell",body=tailmark(n.body)}
  end
  if n.t=="subshell" and not n.rd then
    return gen(n.body)
  end
  return one(n)
end -- already a new strand
function G.bg(n) return "R.shbg(S,"..fn(strandbody(n.b))..(n.text and ","..Q(n.text) or "")..")" end -- a process; its last command execs (strandbody marks it)
function G.group(n) return wrap(n,"do "..gen(n.body).." end") end
function G.subshell(n)
  return "S.line="..n.line.." "..wrap(n,"R.subshell(S,"..fn(gen(tailmark_(n.body)))..")",true)
end
G["if"]=function(n)
  local o={}
  for i,a in ipairs(n.arms) do
    o[i]={"R.cond(S,"..fn(gen(a.c))..")",gen(a.b)}
  end
  return wrap(n,longlists.arms(o,n.els and gen(n.els) or "S.st=0"))
end
-- (continue in the condition: the condition again, dash)
G["while"]=function(n)
  return wrap(n,"R.whilel(S,"..fn(gen(n.c))..","..fn(gen(n.b))..","..(n.neg and "true" or "false")..")")
end
G["for"]=function(n) local ws if n.ws then local a,s=argv0(n.ws) ws=s and "local a="..a or "local a={} "..a else ws="local a=table.move(S.pos,1,#S.pos,1,{})" end
  return "S.line="..n.line.." "..wrap(n,"do "..ws.." R.forl(S,"..Q(n.n)..",a,"..fn(gen(n.b))..") end")
end
function G.case(n)
  local o={"do S.csubst=nil S.line="..(n.line or 0).." local w="..strx(n.w,true).." local fall,matched=false,false repeat "}
  for _,a in ipairs(n.arms) do
    local c={}
    for i,p in ipairs(a.ps) do
      local t=tilde(p)
      -- (one unquoted literal: R.pat would return it as it is)
      if #t==1 and t[1].t=="lit" and not t[1].q then c[i]="R.case(S,w,"..Q(t[1].s)..")"
      else c[i]="R.case(S,w,R.pat(S,"..frags(t)..") )" end
    end
    -- ;& continues without testing the pattern, ;| and ;;& resume matching.
    -- An empty arm reached by fallthrough preserves the previous status.
    local body=#a.b>0 and gen(a.b) or "if not fall then S.st=0 end"
    local nextarm=a.fall and "fall=true" or a.retest and "fall=false" or "break"
    o[#o+1]="if fall or "..longlists.join(c,"or").." then matched=true "..body.." "..nextarm.." end "
  end
  o[#o+1]=" if not matched then S.st=0 end until true end"
  return "S.line="..n.line.." "..wrap(n,concat(o))
end
function G.func(n)
  -- Korn-style functions see their own name as $0. POSIX f() keeps
  -- the caller's script name.
  local prefix = n.keyword and "S.arg0="..Q(n.n).." " or ""
  return "R.defun(S,"..Q(n.n)..","..fn(prefix..one(n.b))..")"
end
function fe.gen(l) return "return function(S)\n"..gen(l).."\nend" end
function fe.units(src,o) o=o or {}
  -- A streamed command pending more input must not run a partial document
  -- at EOF. Complete source strings retain their implicit terminator.
  local p=parser(src,nil,o,o.line,o.strict or o.streamEnd)
  if o.strict and #(src:match("(\\*)\n$") or "")%2==1 then return function() error({k="syntax",m="line continues",eof=true},0) end end
  -- o.tail: the last command of the text is the last of its strand (sh -c)
  return function() local ok,l=pcall(p.one) if not ok then if type(l)=="table" and l.eof then l.outer=p.outer end error(l,0) end
    if l and o.tail and p.atend() then l=tailmark(l) end return l and fe.gen(l) end end
function fe.word(txt,o) return "return function(S) return R.str(S,"..frags(parser(txt,nil,o).heredoc())..") end" end
return fe
