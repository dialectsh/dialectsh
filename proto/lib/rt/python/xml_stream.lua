-- SPDX-License-Identifier: MIT
-- Chunked reads for ElementTree.parse and iterparse.
return function(P,G,H)
  local N,B=P.none,P.builtins
  local _,bind=R.need("python/nativeargs")(P)
  local valid={start=true,["end"]=true,["start-ns"]=true,["end-ns"]=true,comment=true,pi=true}
  local function finish(it)
    if it.owned then
      it.owned=false
      H.method(it.source,"close")
    end
    it.source=nil
    it.parser.notify=nil
  end
  local function pump(it)
    local data=H.method(it.source,"read",16384)
    if P.truth(data) then
      H.method(it.parser,"feed",data)
    else
      it.root=H.method(it.parser,"close")
      finish(it)
    end
  end
  local ns={}
  local iterator=H.class("IterParseIterator",ns)
  ns.__iter__=P.native_method(function(a) return a[1] end)
  ns.__next__=P.native_method(function(a)
    local it=a[1]
    while not it.rows[it.n] and it.source do
      it.rows,it.n={},1
      local ok,err=pcall(pump,it)
      if not ok then
        finish(it)
        it.failure=err
      end
    end
    local item=it.rows[it.n]
    if item then
      it.rows[it.n]=false
      it.n=it.n+1
      return item
    end
    if it.failure then
      local err=it.failure
      it.failure=nil
      error(err,0)
    end
    it.attrs.root=it.root or N
    P.fail("StopIteration")
  end)
  ns.close=P.native_method(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    local it=a[1]
    finish(it)
    it.rows,it.failure={},nil
    return N
  end)
  local function open(source,parser)
    local it=P.instance(iterator)
    if not parser or parser==N then parser=H.call(G.XMLParser) end
    it.parser=parser
    it.owned=H.get(source,"read")==N
    it.source=it.owned and H.call(B.open,source,"rb") or source
    return it
  end
  G.iterparse=P.native(function(a,k)
    local source,requested,parser=bind(a,k,{"source","events","parser"},1)
    local wanted={}
    if requested==nil or requested==N then wanted["end"]=true
    else
      for key in P.iter(requested) do
        if not valid[key] then P.fail("ValueError","unknown event "..P.repr(key)) end
        wanted[key]=true
      end
    end
    local it=open(source,parser)
    it.rows,it.n,it.attrs.root={},1,N
    it.parser.notify=function(key,v)
      if not wanted[key] then return end
      if key=="end-ns" then v=N
      elseif key=="comment" then v=H.call(G.Comment,v)
      elseif key=="pi" then
        local name,text=v:match("^(%S+)%s*(.*)$")
        if name=="xml" then return end
        v=H.call(G.PI,name,text)
      elseif key=="start" or key=="end" then v=it.parser.attrs.target.last end
      it.rows[#it.rows+1]=P.tuple({key,v})
    end
    return it
  end)
  return function(source,parser)
    local it=open(source,parser)
    local guard <close> = setmetatable({},{__close=function() finish(it) end})
    while it.source do pump(it) end
    return it.root
  end
end
