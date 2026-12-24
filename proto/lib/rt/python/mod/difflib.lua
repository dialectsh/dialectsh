-- SPDX-License-Identifier: MIT
-- Python imports difflib for sequence comparison and difference formatting.
local trim = R.need("trim")
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local bindOptions=R.need("python/testargs")(P)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local Match=H.method(P.import_module("collections",0),"namedtuple","Match","a b size")
  G.Match=Match
  R.need("python/diff_helpers")(P,G,H,bindOptions)
  local function matcher(a,b,junk,auto)
    local x,y=H.array(a),H.array(b)
    local index,ignore=P.dict(),P.dict()
    local popular=P.dict()
    for j,v in ipairs(y) do
      local rows=P.lookup(index,v)
      if not rows then
        rows=P.list({})
        P.set(index,v,rows)
      end
      H.method(rows,"append",j)
    end
    for v in P.iter(index) do
      local rows=P.get(index,v)
      if junk and junk~=N and P.truth(H.call(junk,v)) then
        P.set(ignore,v,true)
        P.set(index,v,N)
      elseif auto and #y>=200 and #rows.data>1+#y//100 then
        P.set(popular,v,true)
        P.set(index,v,N)
      end
    end
    local function longest(lo,hi,start,stop)
      local prev,i,j,n={},lo,start,0
      for l=lo+1,hi do
        local row={}
        local positions=P.lookup(index,x[l])
        if positions and positions~=N then
          for _,r in ipairs(positions.data) do
            if r>stop then break end
            if r>start then
              local len=(prev[r-1] or 0)+1
              row[r]=len
              if len>n then i,j,n=l-len,r-len,len end
            end
          end
        end
        prev=row
      end
      for _,skip in ipairs({false,true}) do
        local function same(l,r)
          return P.has(ignore,y[r])==skip and P.truth(P.eq(x[l],y[r]))
        end
        while i>lo and j>start and same(i,j) do i,j,n=i-1,j-1,n+1 end
        while i+n<hi and j+n<stop and same(i+n+1,j+n+1) do n=n+1 end
      end
      return i,j,n
    end
    local function blocks()
      local out={}
      local function visit(l,h,r,s)
        if l>=h or r>=s then return end
        local i,j,n=longest(l,h,r,s)
        if n==0 then return end
        visit(l,i,r,j)
        out[#out+1]={i,j,n}
        visit(i+n,h,j+n,s)
      end
      visit(0,#x,0,#y)
      out[#out+1]={#x,#y,0}
      return out
    end
    local function codes()
      local out,l,r={},0,0
      for _,v in ipairs(blocks()) do
        local i,j,n=table.unpack(v)
        if i>l or j>r then
          out[#out+1]={i==l and "insert" or j==r and "delete" or "replace",l,i,r,j}
        end
        if n>0 then out[#out+1]={"equal",i,i+n,j,j+n} end
        l,r=i+n,j+n
      end
      return out
    end
    local function ratio(mode)
      local count=0
      if mode=="real_quick_ratio" then count=math.min(#x,#y)
      elseif mode=="quick_ratio" then
        local freq=P.dict()
        for _,v in ipairs(y) do P.set(freq,v,(P.lookup(freq,v) or 0)+1) end
        for _,v in ipairs(x) do
          local n=P.lookup(freq,v) or 0
          if n>0 then
            count=count+1
            P.set(freq,v,n-1)
          end
        end
      else
        for _,v in ipairs(blocks()) do count=count+v[3] end
      end
      return #x+#y==0 and 1.0 or 2*count/(#x+#y)
    end
    return {popular=popular,junk=ignore,x=x,y=y,longest=longest,blocks=blocks,codes=codes,ratio=ratio}
  end
  local function groups(c,n)
    local out,g={},{}
    local function flush()
      if #g>1 or g[1] and g[1][1]~="equal" then out[#out+1]=g end
      g={}
    end
    for i,v in ipairs(c) do
      local tag,l,h,r,s=table.unpack(v)
      if tag=="equal" then
        if i==1 then l,r=math.max(l,h-n),math.max(r,s-n) end
        if i==#c then h,s=math.min(h,l+n),math.min(s,r+n) end
        if h-l>2*n then
          g[#g+1]={tag,l,l+n,r,r+n}
          flush()
          l,r=h-n,s-n
        end
      end
      g[#g+1]={tag,l,h,r,s}
    end
    flush()
    return out
  end
  R.need("python/html_diff")(P,G,H,matcher,groups)
  R.need("python/diff_markers")(P,G,H,bindOptions)
  local function tuples(c)
    local out={}
    for i,v in ipairs(c) do out[i]=P.tuple(v) end
    return P.list(out)
  end
  local ns={}
  G.SequenceMatcher=H.class("SequenceMatcher",ns)
  local function reset(s,x,y)
    if s.attrs.a==x and s.attrs.b==y then return N end
    s.match=matcher(x,y,s.attrs.isjunk,P.truth(s.attrs.autojunk))
    s.attrs.bpopular=H.call(B.set,s.match.popular)
    s.attrs.bjunk=H.call(B.set,s.match.junk)
    s.attrs.a,s.attrs.b=x,y
    return N
  end
  ns.__init__=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self isjunk a b autojunk",1)
    o.self.attrs.isjunk=H.optional(o.isjunk,N)
    o.self.attrs.autojunk=H.optional(o.autojunk,true)
    return reset(o.self,H.optional(o.a,""),H.optional(o.b,""))
  end)
  for _,key in ipairs({"ratio","quick_ratio","real_quick_ratio"}) do
    ns[key]=nativeMethod(function(a,k) return bindOptions(a,k,"self",1).self.match.ratio(key) end)
  end
  for key,args in pairs({set_seq1="a",set_seq2="b",set_seqs="a b"}) do
    ns[key]=nativeMethod(function(a,k)
      local o=bindOptions(a,k,"self "..args,#args==1 and 2 or 3)
      return reset(o.self,H.optional(o.a,o.self.attrs.a),H.optional(o.b,o.self.attrs.b))
    end)
  end
  ns.find_longest_match=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self alo ahi blo bhi",1)
    local t=o.self.match
    local function bound(v,d)
      if v==nil or v==N then return d end
      return P.index(v)
    end
    return H.call(Match,t.longest(bound(o.alo,0),bound(o.ahi,#t.x),bound(o.blo,0),bound(o.bhi,#t.y)))
  end)
  ns.get_matching_blocks=nativeMethod(function(a,k)
    local t=bindOptions(a,k,"self",1).self.match
    if not t.matches then
      local out={}
      for i,v in ipairs(t.blocks()) do out[i]=H.call(Match,table.unpack(v)) end
      t.matches=P.list(out)
    end
    return t.matches
  end)
  ns.get_opcodes=nativeMethod(function(a,k)
    local t=bindOptions(a,k,"self",1).self.match
    if not t.opcodes then t.opcodes=tuples(t.codes()) end
    return t.opcodes
  end)
  ns.get_grouped_opcodes=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self n",1)
    local out={}
    for i,g in ipairs(groups(o.self.match.codes(),P.index(H.optional(o.n,3)))) do out[i]=tuples(g) end
    return H.call(B.iter,P.list(out))
  end)
  G.get_close_matches=P.native(function(a,k)
    local o=bindOptions(a,k,"word possibilities n cutoff",2)
    local n,cut=P.index(H.optional(o.n,3)),H.optional(o.cutoff,0.6)
    if type(cut)~="number" then
      P.fail("TypeError", "'<=' not supported between instances of 'float' and '"..P.type_name(cut).."'")
    end
    if n<=0 or not (cut>=0 and cut<=1) then
      P.fail("ValueError", n<=0 and "n must be > 0: "..P.repr(n) or "cutoff must be in [0.0, 1.0]: "..P.repr(cut))
    end
    local scores={}
    for v in P.iter(o.possibilities) do
      local score=matcher(v,o.word,nil,true).ratio()
      if score>=cut then scores[#scores+1]={score,v} end
    end
    table.sort(scores,function(x,y)
      if x[1]==y[1] then return P.truth(P.compare("Gt",x[2],y[2])) end
      return x[1]>y[1]
    end)
    local out={}
    for i=1,math.min(n,#scores) do out[i]=scores[i][2] end
    return P.list(out)
  end)
  local function format_range(l,h,unified)
    local pos=h==l and l or l+1
    if h-l<=1 and (not unified or h>l) then return tostring(pos) end
    return pos..","..(unified and h-l or h)
  end
  for _,style in ipairs({"unified","context"}) do
    G["_format_range_"..style]=P.native(function(a,k)
      local o=bindOptions(a,k,"start stop",2)
      return format_range(P.index(o.start),P.index(o.stop),style=="unified")
    end)
  end
  G.restore=P.native(function(a,k)
    local o=bindOptions(a,k,"delta which",2)
    local step,prefix
    return P.iterator(function()
      if not step then
        local side=H.call(B.int,o.which)
        if side~=1 and side~=2 then P.fail("ValueError","which must be 1 or 2") end
        prefix=side==1 and "- " or "+ "
        step=P.iter(o.delta)
      end
      for line in step do
        if type(line)~="string" then
          P.fail("TypeError", "'"..P.type_name(line).."' object is not a line of text")
        end
        local mark=line:sub(1,2)
        if mark=="  " or mark==prefix then return line:sub(3) end
      end
    end)
  end)
  for _,kind in ipairs({"unified_diff","context_diff","ndiff"}) do
    G[kind]=P.native(function(a,k)
      local nd,unified=kind=="ndiff",kind=="unified_diff"
      local o=bindOptions(a,k,nd and "a b linejunk charjunk" or "a b fromfile tofile fromfiledate tofiledate n lineterm",2)
      local function str(s,d)
        if s==nil then return d end
        if type(s)~="string" then P.fail("TypeError","all arguments must be str, not: "..P.repr(s)) end
        return s
      end
      local function file(f,date)
        date=str(date,"")
        return str(f,"")..(date=="" and "" or "\t"..date)
      end
      local first,last=file(o.fromfile,o.fromfiledate),file(o.tofile,o.tofiledate)
      local term,n=str(o.lineterm,"\n"),P.index(H.optional(o.n,3))
      local t=matcher(o.a,o.b,o.linejunk,true)
      if not nd then
        for _,seq in ipairs({t.x,t.y}) do
          local line=seq[1]
          if line~=nil and type(line)~="string" then
            P.fail("TypeError","lines to compare must be str, not "..P.typeof(line).name.." ("..P.repr(line)..")")
          end
        end
      end
      local out={}
      local function emit(line) out[#out+1]=line end
      local function lines(seq,l,h,prefix)
        for i=l+1,h do emit(prefix..str(seq[i])) end
      end
      local function range(l,h) return format_range(l,h,unified) end
      local function side(g,left)
        local change=false
        for _,v in ipairs(g) do
          if v[1]=="replace" or v[1]==(left and "delete" or "insert") then change=true end
        end
        if change then
          for _,v in ipairs(g) do
            local tag,l,h,r,s=table.unpack(v)
            local p=tag=="equal" and "  " or tag=="replace" and "! " or left and "- " or "+ "
            if left then lines(t.x,l,h,p) else lines(t.y,r,s,p) end
          end
        end
      end
      local function replace(l,h,r,s)
        local best,i,j,chars=0.74999
        for b=r+1,s do
          for x=l+1,h do
            local c=matcher(t.x[x],t.y[b],o.charjunk,true)
            local score=c.ratio()
            if score>best then best,i,j,chars=score,x,b,c end
          end
        end
        if not i then
          if s-r<h-l then lines(t.y,r,s,"+ ") end
          lines(t.x,l,h,"- ")
          if s-r>=h-l then lines(t.y,r,s,"+ ") end
          return
        end
        replace(l,i-1,r,j-1)
        local left,right="",""
        for _,v in ipairs(chars.codes()) do
          local tag,x,y,b,e=table.unpack(v)
          local p=tag=="equal" and " " or tag=="replace" and "^"
          left=left..(p or "-"):rep(y-x)
          right=right..(p or "+"):rep(e-b)
        end
        local function mark(prefix,line,marks)
          emit(prefix..line)
          local pos=0
          local aligned={}
          for ch in P.iter(line) do
            pos=pos+1
            local mark=marks:sub(pos,pos)
            aligned[pos]=mark==" " and ch:match("%s") or mark
          end
          marks=trim.right(table.concat(aligned))
          if marks~="" then emit("? "..marks.."\n") end
        end
        mark("- ",t.x[i],left)
        mark("+ ",t.y[j],right)
        replace(i,h,j,s)
      end
      if nd then
        for _,v in ipairs(t.codes()) do
          local tag,l,h,r,s=table.unpack(v)
          if tag=="equal" then lines(t.x,l,h,"  ") else replace(l,h,r,s) end
        end
      else
        for i,g in ipairs(groups(t.codes(),n)) do
          if i==1 then
            emit((unified and "--- " or "*** ")..first..term)
            emit((unified and "+++ " or "--- ")..last..term)
          end
          local from,to=range(g[1][2],g[#g][3]),range(g[1][4],g[#g][5])
          if unified then
            emit("@@ -"..from.." +"..to.." @@"..term)
            for _,v in ipairs(g) do
              local tag,l,h,r,s=table.unpack(v)
              lines(t.x,l,h,tag=="equal" and " " or "-")
              if tag~="equal" then lines(t.y,r,s,"+") end
            end
          else
            emit("***************"..term)
            emit("*** "..from.." ****"..term)
            side(g,true)
            emit("--- "..to.." ----"..term)
            side(g,false)
          end
        end
      end
      return H.call(B.iter,P.list(out))
    end)
  end
end
return M
