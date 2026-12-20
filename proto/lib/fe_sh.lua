-- fe_sh.lua - POSIX sh frontend: source -> AST -> Lua text. SPDX-License-Identifier: MIT
local fe={} local concat=table.concat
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
local function parser(src,pos,O,line,strict)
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
    end tok=save P.here=h
    return l
  end
  local function dollar(parts,q) -- at "$"
    join(P.i+1)
    local c=ch(1)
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
      while b<=#body do local k=body:sub(b,b)
        if k~="\\" then
          o[#o+1]=k b=b+1
        else
          local d=body:sub(b+1,b+1)
          local m={n="\n",t="\t",r="\r",a="\a",b="\b",f="\f",v="\v",e="\27",["\\"]="\\",["'"]="'",['"']='"'}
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
      if ch(2)=="(" then -- try arithmetic
        local st=P.i P.i=P.i+3 local d,sp=0,{} local buf={} local lit={}
        local ok=pcall(function()
          while true do local k=ch() if k=="" then error("x",0) end
            if k=="$" then if #lit>0 then sp[#sp+1]={t="lit",s=concat(lit),q=true} lit={} end dollar(sp,true)
            elseif k=="`" then if #lit>0 then sp[#sp+1]={t="lit",s=concat(lit),q=true} lit={} end P.bq(sp,true)
            elseif k==")" and d==0 then
              join(P.i+1)
              if ch(1)~=")" then error("x",0) end
              P.i=P.i+2
              break
          else
            if k=="(" then
              d=d+1
            elseif k==")" then
              d=d-1
            end
            if k=="\\" and ch(1)=="\n" then
              P.i=P.i+1
            elseif k~='"' then
              lit[#lit+1]=k
            end P.i=P.i+1
          end
        end
      end)
        if ok then if #lit>0 then sp[#sp+1]={t="lit",s=concat(lit),q=true} end parts[#parts+1]={t="arith",parts=sp,q=q} return end
        P.i=st
      end
      P.i=P.i+2 local l=sub_parse() parts[#parts+1]={t="csub",body=l,q=q} return
    elseif c=="{" then
      local st=P.i P.i=P.i+2 join(P.i) if ch()=="#" then join(P.i+1) end
      local n,len
      if ch()=="#" and ch(1)~="}" and not (ch(1):match("[%-%?%+=:%%#]") and not (ch(1):match("[%-%?#]") and ch(2)=="}")) then len=true P.i=P.i+1 end
      n=name_at(P.i) or mt("^%d+",P.i) or src:match("^[@%*#%?%-%$!]",P.i)
      if not n then
        local e=src:find("}",P.i,true)
        if not e then
          error({k="syntax",m="Missing '}'",eof=true,line=P.line},0)
        end P.i=e+1 parts[#parts+1]={t="bad",q=q,s=src:sub(st,P.i-1)}
        return
      end P.i=P.i+#n
      if len then
        join(P.i)
        if ch()~="}" then
          error({k="syntax",m="Bad substitution",line=P.line},0)
        end P.i=P.i+1 parts[#parts+1]={t="var",n=n,op="len",q=q}
        return
      end
      join(P.i) if ch()=="}" then P.i=P.i+1 parts[#parts+1]={t="var",n=n,q=q} return end
      join(P.i) local colon=false if ch()==":" then colon=true P.i=P.i+1 join(P.i) end
      local op=ch()
      if colon and not op:match("[%-=%?%+]") and n~="@" and n~="*" then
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
      if op=="/" and not colon then
        P.i=P.i+1
        if ch()=="/" or ch()=="#" or ch()=="%" then
          op=op..ch()
          P.i=P.i+1
        end
        local pat=word_until("}",false,"/")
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
        b[#b+1]=c P.i=P.i+1
      end
    end -- (a line joined: before the text inside is read, as any line)
    local p=parser(concat(b),nil,O) parts[#parts+1]={t="csub",body=p.whole(),q=q} end
  local function dquote(parts,term) -- after opening quote; stops at term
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
      elseif c=="$" then fl() dollar(parts,true) elseif c=="`" then fl() P.bq(parts,true)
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
  function word_until(term,inq,sep)
    local parts,lit={},{}
    local function fl()
      if #lit>0 then
        parts[#parts+1]={t="lit",s=concat(lit),q=inq or false,sp=true} lit={}
      end
    end
    local start=P.i
    while true do local c=ch() if c=="" then error({k="syntax",m="Missing '}'",eof=true,line=P.line},0) end if c==term then break end
      if c==sep and (sep==":" or P.i>start) then break end
      if c=="\\" then
        local d=ch(1)
        if d=="\n" then
        elseif inq and not d:match("[%$`\"\\}]") then
          lit[#lit+1]="\\"..d
        else
          fl() parts[#parts+1]={t="lit",s=d,q=true}
        end P.i=P.i+2
      elseif c=="'" and not inq then fl() squote(parts) elseif c=='"' then fl() P.i=P.i+1 if inq then -- nested quotes toggle
          local n0=#parts dquote(parts,'"') else dquote(parts,'"') end
      elseif c=="$" then fl() dollar(parts,inq) elseif c=="`" then fl() P.bq(parts,inq)
      else if c=="\n" then P.line=P.line+1 end lit[#lit+1]=c P.i=P.i+1 end end
    fl() return parts end
  local function readword()
    local parts,lit={},{} local function fl() if #lit>0 then parts[#parts+1]={t="lit",s=concat(lit)} lit={} end end
    while true do local c=ch()
      if c=="" or c:match("[ \t\n;&|<>()]") then break end
      if c=="\\" then
        local d=ch(1)
        if d=="\n" then
          P.i=P.i+2 P.line=P.line+1
        elseif d=="" then
          lit[#lit+1]="\\" P.i=P.i+1
        else
          fl() parts[#parts+1]={t="lit",s=d,q=true} P.i=P.i+2
        end
      elseif c=="'" then fl() squote(parts) elseif c=='"' then fl() P.i=P.i+1 dquote(parts,'"')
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
          if strict then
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
  local function lex()
    while true do local c=ch()
      if c==" " or c=="\t" or c=="\r" and ch(1)=="\n" then P.i=P.i+1 elseif c=="\\" and ch(1)=="\n" then P.i=P.i+2 P.line=P.line+1
      elseif c=="#" then local e=src:find("\n",P.i,true) P.i=e or #src+1
      else break end end
    P.ts=P.i
    if ch():match("[;&|<>]") then join(P.i+1) if ch(1):match("[<>&|%-]") then join(P.i+2) end end
    local c,c2=ch(),src:sub(P.i,P.i+1)
    if c=="" then return {t="eof"} end
    if c=="\n" then local l=P.line P.i=P.i+1 P.line=P.line+1 if #P.here>0 then readhere() end return {t="nl",line=l} end
    if c2=="&&" or c2=="||" or c2==";;" or c2==";&" then P.i=P.i+2 return {t=c2} end
    if c==";" or c=="&" or c=="|" or c=="(" or c==")" then P.i=P.i+1 return {t=c} end
    local n,op=src:match("^(%d*)([<>][<>&|%-]*)",P.i)
    if op then
      if op:sub(1,3)=="<<-" then
        op="<<-"
      else
        op=op:sub(1,2)
        if not ({["<<"]=1,[">>"]=1,["<&"]=1,[">&"]=1,[">|"]=1,["<>"]=1})[op] then
          op=op:sub(1,1)
        end
      end
      P.i=P.i+#n+#op return {t="redir",op=op,fd=n~="" and tonumber(n) or (op:sub(1,1)=="<" and 0 or 1)} end
    local a=P.i local w=readword() if P.i==a then P.i=P.i+1 err("unexpected "..c) end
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
  local function nextt() local t=peek() tok=nil return t end
  local function skipnl() while peek().t=="nl" do tok=nil end end
  local function kw(k) local t=peek() return t.t=="word" and t.v==k end
  local function expect(k)
    if not kw(k) then
      if peek().t=="eof" then
        error({k="syntax",m="syntax error: end of file unexpected (expecting \""..k.."\")",eof=true,line=P.line},0)
      end err('syntax error: expecting "'..k..'"')
    end tok=nil
  end
  -- a here-document's delimiter is its word with the quotes taken away, nothing expanded (<<"E$x" ends at E$x)
  local function unquote(r) local o,i={},1 while i<=#r do local c=r:sub(i,i)
      if c=="'" then local j=r:find("'",i+1,true) or #r+1 o[#o+1]=r:sub(i+1,j-1) i=j+1
    elseif c=='"' then
      i=i+1
      while i<=#r and r:sub(i,i)~='"' do
        local d=r:sub(i,i)
        if d=="\\" and r:sub(i+1,i+1):match('^[\\"$`]') then
          i=i+1 d=r:sub(i,i)
        end o[#o+1]=d i=i+1
      end i=i+1
      elseif c=="\\" then o[#o+1]=r:sub(i+1,i+1) i=i+2 else o[#o+1]=c i=i+1 end end return table.concat(o) end
  local function redir() local r=nextt() local t=nextt() if t.t~="word" then tok=t err() end
    local x={fd=r.fd,op=r.op,w=t.w}
    if r.op=="<<" or r.op=="<<-" then
      x.op="<<" x.strip=r.op=="<<-"
      local q=false
      local d={}
      for i,p in ipairs(t.w) do
        if p.q then
          q=true
        end d[i]=p.t=="lit" and p.s or ""
      end x.delim=literalname(t.w) or unquote(t.raw) x.quoted=q P.here[#P.here+1]=x
    end
    return x end
  local function redirs() local l while peek().t=="redir" do l=l or {} l[#l+1]=redir() end return l end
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
    return {t="func",n=name,b=body}
  end
  function command0()
    local t=peek()
    while t.t=="word" and not RES[t.v] and expand(t) do t=peek() end
    if t.t=="(" then
      tok=nil
      parens=parens+1
      local l=group({[")"]=1})
      parens=parens-1
      if peek().t~=")" then
        if peek().t=="eof" then
          error({k="syntax",m="syntax error: end of file unexpected",eof=true,line=P.line},0)
        end err()
      end tok=nil
      return {t="subshell",body=l,rd=redirs()}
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
    if k=="{" then tok=nil local l=group({["}"]=1}) expect("}") return {t="group",body=l,rd=redirs()} end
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
      skipnl() expect("do") local b=group({done=1}) expect("done") return {t="for",n=n.v,ws=ws,b=b,rd=redirs()} end
    if k=="case" then
      tok=nil
      following()
      local w=nextt()
      if w.t~="word" then err() end
      skipnl()
      expect("in")
      skipnl()
      local n={t="case",w=w.w,arms={}}
      while not kw("esac") do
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
        local b=list({[";;"]=1,[";&"]=1,esac=1})
        local a={ps=ps,b=b} n.arms[#n.arms+1]=a
        if peek().t==";;" then
          tok=nil skipnl()
        elseif peek().t==";&" then
          tok=nil a.fall=true skipnl()
        else
          break
        end
      end
      if peek().t=="eof" then error({k="syntax",m="syntax error: end of file unexpected",eof=true,line=P.line},0) end expect("esac") n.rd=redirs() return n end
    if k and RES[k] and k~="in" then err() end
    -- simple or function
    local n={t="simple",as={},ws={},rd=nil,line=line}
    while true do t=peek()
      if t.t=="word" and #n.ws==0 and (#n.as>0 or n.rd) then while t.t=="word" and expand(t) do t=peek() end end
      if #n.ws>0 and #aliasnext>0 then t=following() end
      if t.t=="redir" then n.rd=n.rd or {} n.rd[#n.rd+1]=redir()
      elseif t.t=="word" then
        local f=t.w[1]
        local an=#n.ws==0 and f and f.t=="lit" and not f.q and f.s:match("^([%a_][%w_]*)=")
        if an then
          tok=nil
          local w={}
          for i,p in ipairs(t.w) do
            w[i]=p
          end
          local rest=f.s:sub(#an+2)
          if rest=="" then
            table.remove(w,1)
          else
            w[1]={t="lit",s=rest}
          end n.as[#n.as+1]={an,w}
        else tok=nil n.ws[#n.ws+1]=t.w
          if #n.ws==1 and #n.as==0 and t.v and peek().t=="(" then
            return definition(t.v)
          end
        end
      elseif t.t=="(" then err() else break end end
    if #aliasnext>0 then aliasnext={} end
    return n
  end
  -- a job's text, as typed (jobs, fg)
  local function bgtext(s0) local e0=peek().s return s0 and e0 and (src:sub(s0,e0-1):gsub("%s+$","")) or nil end
  -- P.outer: the shallowest compound command still open, at depth P.od (P.cd: how deep the command being parsed is).
  -- A reader that adds a line at a time (R.stdin) parses again only when a line holds its closer
  function command() local d=(P.cd or 0)+1 P.cd=d local t=peek() local k=t.t=="(" and "(" or t.t=="word" and t.v
    if (k=="(" or k=="{" or k=="if" or k=="while" or k=="until" or k=="for" or k=="case") and (not P.outer or d<=P.od) then P.outer,P.od=k,d end
    local r=command0()
    if O and O.name=="line" and r.t=="simple" and r.rd then r.rd.jobtext=bgtext(t.s) end
    if P.od==d then P.outer,P.od=nil,nil end P.cd=d-1 return r end
  local function pipeline()
    local neg=false
    while kw("!") do
      tok=nil neg=not neg
    end
    local s={command()}
    while peek().t=="|" do
      tok=nil skipnl() s[#s+1]=command()
    end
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
      local t=peek()
      while t.t=="word" and not RES[t.v] and expand(t) do t=peek() end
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
    skipnl() if peek().t=="eof" then return nil end local l={}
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
  function P.heredoc() local parts={} dquote(parts,nil) return parts end
  return P
end
fe.parser=parser
-- codegen -----------------------------------------------------------------------
local gen local function tailmark_(l) return fe.tailmark(l) end
local function q(s) return string.format("%q",s):gsub("\\\n","\\n"):gsub("\r","\\r"):gsub("%z","\\0") end
local Q=function(s) return (q(s)) end
local frags
local function fn(b) return "function(S) "..b.." end" end
local function frag(p,ctx) -- one table constructor
  local tag=p.q and 3 or 2
  if p.t=="lit" then return "{"..(p.q and 3 or (ctx=="w" and 2 or 1))..","..Q(p.s).."}" end
  if p.t=="arith" then
    local l=#p.parts==1 and p.parts[1].t=="lit" and Q(p.parts[1].s) or (#p.parts==0 and '""') or "R.str(S,"..frags(p.parts)..")"
    return "{"..tag..",tostring(R.arith(S,"..l.."))}"
  end
  if p.t=="csub" then return "{"..tag..",R.csub(S,"..fn(gen(tailmark_(p.body))).."  )}" end
  if p.t=="slice" then
    local function number(parts)
      return fn("return R.arith(S,R.str(S,"..frags(parts).."))")
    end
    local size=p.size and number(p.size) or "nil"
    return "{"..tag..",R.param(S,"..Q(p.n)..",'slice',false,"..number(p.off)..","..size..")}"
  end
  if p.t=="replace" then
    local apply="function(S,v) return R.bx.replace(S,v,"..Q(p.op)..",R.pat(S,"..frags(p.pat).."),R.rep(S,"..frags(p.rep)..")) end"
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
  if p.op=="len" then return "{"..tag..",R.param(S,"..Q(p.n)..",'len')}" end
  if p.op:match("[#%%]") and (p.n=="@" or p.n=="*") then
    return "R.ptrim(S,"..Q(p.n)..","..Q(p.op)..","..fn("return R.pat(S,"..frags(fe.tilde(p.w))..")")..","..tostring(p.q or false)..")"
  end
  if p.op:match("[#%%]") then return "{"..tag..",R.param(S,"..Q(p.n)..","..Q(p.op)..",false,"..fn("return R.pat(S,"..frags(fe.tilde(p.w))..")")..")}" end
  return "{6,R.pword(S,"..Q(p.n)..","..Q(p.op)..","..tostring(p.colon or false)..","..fn("return "..frags(p.q and p.w
      or fe.tilde(p.w),"w"))..","..tostring(p.q or false)..")}"
end
function frags(parts,ctx) local o={} for i,p in ipairs(parts) do o[i]=frag(p,ctx) end return "{"..concat(o,",").."}" end
local function tilde(w,assign)
  local out={} local changed=false
  local function piece(txt,first,last) -- txt starts at a tilde position
    local u,rest=txt:match("^~([%w_%-%.]*)(.*)$")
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
function fe.tilde(w) return tilde(w) end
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
  return "R.str(S,"..frags(w)..")"
end
function fe.wone(w)
  if #w==1 and w[1].t=="lit" and (w[1].q or w[1].s=="[" or not w[1].s:find("[%*%?%[~]")) then
    return "a[#a+1]="..Q(w[1].s)
  end
  return "R.fields(S,a,"..frags(tilde(w))..")"
end
local DECLS={export=1,readonly=1,["local"]=1}
local argv0
local function argv(ws)
  local h=literalname(ws[1])
  local i=1
  while h=="command" do
    i=i+1
    h=literalname(ws[i])
  end
  if DECLS[h] then local o={} for _,w in ipairs(ws) do local f=w[1] local nm=f and f.t=="lit" and not f.q and f.s:match("^([%a_][%w_]*)=")
      if nm then
        local w2={}
        for i,p in ipairs(w) do
          w2[i]=p
        end
        local rest=f.s:sub(#nm+2)
        if rest=="" then
          table.remove(w2,1)
        else
          w2[1]={t="lit",s=rest}
        end o[#o+1]="a[#a+1]="..Q(nm.."=").."..("..fe.strx(w2)..")"
      else
        o[#o+1]=fe.wone(w)
      end
    end
    return concat(o," "),false
  end
  return argv0(ws) end
argv0=function(ws,head)
  local simple=true
  for _,w in ipairs(ws) do
    for _,p in ipairs(w) do
      if p.t~="lit" or (not p.q and p.s:find("[%*%?%[~]") and not (p.s=="[" and #w==1)) then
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
    else
      o[i]="{"..r.fd..","..Q(r.op)..","..lazy(strx(r.w,true),#r.w==1 and r.w[1].t=="lit").."}"
    end
  end
  if rd.jobtext then o[#o+1]="jobtext="..Q(rd.jobtext) end
  return "{"..concat(o,",").."}" end
local function wrap(n,body) if n.rd then return "R.with(S,"..rdl(n.rd)..","..fn(body)..")" end return body end
local G={} local strandbody
local function one(n) return G[n.t](n) end
function gen(l) local o={} for i,n in ipairs(l) do o[i]=one(n) end if #o==0 then return "S.st=0" end return concat(o,"\n") end
local DECL={export=1,readonly=1,["local"]=1}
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
      o[i]="{"..Q(a[1])..","..lazy(strx(a[2]),#a[2]==0 or (#a[2]==1 and a[2][1].t=="lit")).."}"
    end
    if #n.ws==0 then
      if not n.rd then
        local s={"S.csubst=nil"}
        for i,a in ipairs(n.as) do
          s[#s+1]="R.set(S,"..Q(a[1])..","..strx(a[2])..")"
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
function G.andor(n) local c="R.cond(S,"..fn(one(n.l))..")" return "if "..(n.op=="&&" and "" or "not ")..c.." then "..one(n.r).." end" end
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
function G.subshell(n) return wrap(n,"R.subshell(S,"..fn(gen(tailmark_(n.body)))..")") end
G["if"]=function(n)
  local o={}
  for i,a in ipairs(n.arms) do
    o[#o+1]=(i>1 and "elseif " or "if ").."R.cond(S,"..fn(gen(a.c))..") then "..gen(a.b)
  end o[#o+1]="else "..(n.els and gen(n.els) or "S.st=0").." end"
  return wrap(n,concat(o," "))
end
-- (continue in the condition: the condition again, dash)
G["while"]=function(n)
  return wrap(n,"do local st=0 while true do local go=false S.go=nil if R.loop(S,"..fn("S.go="..(n.neg and "not "
      or "").."R.cond(S,"..fn(gen(n.c))..")")..") then st=0 break end go=S.go S.go=nil if go~=nil then if not go then break end if R.loop(S,"..fn(gen(n.b))..") then st=S.st break end st=S.st end end S.st=st end")
end
G["for"]=function(n) local ws if n.ws then local a,s=argv(n.ws) ws=s and "local a="..a or "local a={} "..a else ws="local a=table.move(S.pos,1,#S.pos,1,{})" end
  return wrap(n,"do "..ws.." if #a==0 then S.st=0 end for i=1,#a do R.set(S,"..Q(n.n)..",a[i]) if R.loop(S,"..fn(gen(n.b))..") then break end end end") end
function G.case(n)
  local o={"do S.csubst=nil local w="..strx(n.w,true).." local f=false repeat "}
  for _,a in ipairs(n.arms) do
    local c={}
    for i,p in ipairs(a.ps) do
      c[i]="R.case(S,w,R.pat(S,"..frags(tilde(p))..") )"
    end o[#o+1]="if f or "..concat(c," or ").." then "..gen(a.b).." "..(a.fall and "f=true" or "break").." end "
  end o[#o+1]=" if not f then S.st=0 end until true end"
  return wrap(n,concat(o))
end
function G.func(n) return "R.defun(S,"..Q(n.n)..","..fn(one(n.b))..")" end
function fe.gen(l) return "return function(S)\n"..gen(l).."\nend" end
function fe.units(src,o) o=o or {}
  local p=parser(src,nil,o,o.line,o.strict)
  if o.strict and #(src:match("(\\*)\n$") or "")%2==1 then return function() error({k="syntax",m="line continues",eof=true},0) end end
  -- o.tail: the last command of the text is the last of its strand (sh -c)
  return function() local ok,l=pcall(p.one) if not ok then if type(l)=="table" and l.eof then l.outer=p.outer end error(l,0) end
    if l and o.tail and p.atend() then l=tailmark(l) end return l and fe.gen(l) end end
function fe.word(txt,o) return "return function(S) return R.str(S,"..frags(parser(txt,nil,o).heredoc())..") end" end
return fe
