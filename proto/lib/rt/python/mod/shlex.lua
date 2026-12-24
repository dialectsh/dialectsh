-- SPDX-License-Identifier: MIT
-- Python imports shlex for shell tokenization and quoting.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,nativeMethod = P.none,P.native_method
  local function quote(s)
    if type(s) ~= "string" then
      P.fail("TypeError", "expected string or bytes-like object, got '"..P.type_name(s).."'")
    end
    if s == "" then return "''" end
    if not s:find("[^a-zA-Z0-9_@%%+=:,./%-]") then return s end
    return "'"..s:gsub("'","'\"'\"'").."'"
  end
  G.quote = P.native(function(a,k) return quote(a[1] or H.options(k).s) end)
  G.join = P.native(function(a,k)
    local words = {}
    for s in P.iter(a[1] or H.options(k).split_command) do words[#words+1] = quote(s) end
    return table.concat(words," ")
  end)
  local function contains(chars,c)
    return c ~= "" and chars:find(c,1,true)
  end
  local function state(self)
    return setmetatable({},{
      __index=function(_,key) return P.attr(self,key) end,
      __newindex=function(_,key,value) P.write_attribute(self,key,value) end,
    })
  end
  local function trace(t,level,msg)
    if P.index(t.debug)>=level then H.method(P.import_module("builtins",0),"print","shlex: "..msg) end
  end
  local function nextword(self)
    local t,s = state(self),self.input
    if #self.stack > 0 then
      local token=table.remove(self.stack)
      trace(t,1,"popping token "..P.repr(token))
      return token
    end
    local function take()
      local j = utf8.offset(s,2,self.at) or #s+1
      local c = s:sub(self.at,j-1)
      self.at = j
      if c == "\n" then t.lineno = t.lineno+1 end
      return c
    end
    local out,q,started = {}
    while true do
      local c = take()
      if P.index(t.debug)>=3 then
        trace(t,3,"in state "..P.repr(q or (started and "a" or " ")).." I see character: "..P.repr(c))
      end
      if c == "" then
        if q then
          trace(t,2,"I see EOF in quotes state")
          P.fail("ValueError","No closing quotation") end
        if not started then return t.eof end
        break
      elseif q and c == q then
        q = nil
        if not t.posix then
          out[#out+1] = c
          break
        end
      elseif t.posix and contains(t.escape,c) and (not q or contains(t.escapedquotes,q)) then
        local d = take()
        if d == "" then trace(t,2,"I see EOF in escape state") P.fail("ValueError","No escaped character") end
        if q and d ~= q and d ~= c then out[#out+1] = c end
        out[#out+1],started = d,true
      elseif q then
        out[#out+1] = c
      elseif contains(t.whitespace,c) then
        trace(t,2,"I see whitespace in "..(started and "word" or "whitespace").." state")
        if started then break end
      elseif contains(t.commenters,c) then
        while c ~= "" and c ~= "\n" do c = take() end
        if c=="" then t.lineno=t.lineno+1 end
        if started and t.posix then break end
      elseif contains(t.quotes,c) and (t.posix or not started) then
        q,started = c,true
        if not t.posix then out[#out+1] = c end
      elseif contains(self.punctuation,c) then
        self.at = self.at-#c
        if started then break end
        local first = self.at
        while self.at<=#s do
          local j=utf8.offset(s,2,self.at) or #s+1
          if not contains(self.punctuation,s:sub(self.at,j-1)) then break end
          self.at=j
        end
        return s:sub(first,self.at-1)
      elseif P.truth(t.whitespace_split) or contains(t.wordchars,c) or not t.posix and started and contains(t.quotes,c) then
        out[#out+1],started = c,true
      elseif started then
        trace(t,2,"I see punctuation in word state")
        self.at = self.at-#c
        break
      else
        return c
      end
    end
    local token=table.concat(out)
    trace(t,2,"raw token="..P.repr(token))
    return token
  end
  local ns = {}
  G.shlex = H.class("shlex",ns)
  ns.__init__ = nativeMethod(function(a,k)
    local self=a[1]
    local v=P.bind_slots(a,k,5,{instream=2,infile=3,posix=4,punctuation_chars=5})
    local posix=P.truth(H.optional(v[4],false))
    local p=H.optional(v[5],"")
    if not P.truth(p) then p="" end
    if p==true then p="();<>|&" end
    if type(p)~="string" then P.fail("TypeError", P.must_be("punctuation_chars","a str or a flag",p)) end
    local t,s=state(self),H.optional(v[2],N)
    if s == N then
      R.need("python/streams").install(P)
      s = P.stdin
    end
    if type(s)=="string" then s=H.method(P.import_module("io",0),"StringIO",s) end
    self.sources={}
    t.source,t.debug=N,0
    t.instream,t.infile = s,H.optional(v[3],N)
    if type(s) ~= "string" then s = H.method(s,"read") end
    self.input,self.at,self.stack = s,1,{}
    t.posix,t.lineno = posix,1
    t.eof = t.posix and N or ""
    t.commenters,t.whitespace,t.whitespace_split = "#"," \t\r\n",false
    t.quotes,t.escape,t.escapedquotes = "'\"","\\",'"'
    self.punctuation=p
    t.wordchars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
    if t.posix then
      for i=192,255 do
        if i~=215 and i~=247 then t.wordchars=t.wordchars..utf8.char(i) end
      end
    end
    if p ~= "" then
      t.wordchars=(t.wordchars.."~-./*?="):gsub(utf8.charpattern,function(c)
        if contains(self.punctuation,c) then return "" end
      end)
    end
    return N
  end)
  ns.punctuation_chars=H.call(P.builtins.property,P.native(function(a) return a[1].punctuation end))
  ns.error_leader=nativeMethod(function(a,k)
    local o,t=H.options(k),state(a[1])
    local file,line=a[2] or o.infile,a[3] or o.lineno
    return '"'..H.call(P.builtins.str,file and file~=N and file or t.infile)..'", line '..H.call(P.builtins.str,line and line~=N and line or t.lineno)..": "
  end)
  ns.sourcehook=nativeMethod(function(a)
    local path=a[2]
    if path:sub(1,1)=='"' then path=path:sub(2,-2) end
    local parent=state(a[1]).infile
    if type(parent)=="string" and path:sub(1,1)~="/" then path=(parent:match("^.*/") or "")..path end
    return P.tuple({path,H.call(P.builtins.open,path)})
  end)
  ns.push_source=nativeMethod(function(a,k)
    local v=P.bind_slots(a,k,3,{newstream=2,newfile=3})
    if v[2]==nil then P.bad_call(v, nil, 2) end
    local self,stream,file=a[1],v[2],H.optional(v[3],N)
    if type(stream)=="string" then stream=H.method(P.import_module("io",0),"StringIO",stream) end
    local input=H.method(stream,"read")
    local t=state(self)
    table.insert(self.sources,{self.input,self.at,t.instream,t.infile,t.lineno})
    self.input,self.at,t.instream,t.infile,t.lineno=input,1,stream,file,1
    if P.truth(t.debug) then
      trace(t,1,"pushing to "..(file==N and "stream "..H.call(P.builtins.str,stream) or "file "..H.call(P.builtins.str,file)))
    end
    return N
  end)
  ns.pop_source=nativeMethod(function(a)
    local self,t=a[1],state(a[1])
    if #self.sources==0 then P.fail("IndexError", "pop from an empty deque") end
    H.method(t.instream,"close")
    self.input,self.at,t.instream,t.infile,t.lineno=table.unpack(table.remove(self.sources))
    if P.truth(t.debug) then trace(t,1,"popping to "..H.call(P.builtins.str,t.instream)..", line "..t.lineno) end
    return N
  end)
  ns.read_token=nativeMethod(function(a) return nextword(a[1]) end)
  ns.get_token=nativeMethod(function(a)
    local self,t=a[1],state(a[1])
    while true do
      local word=H.method(self,"read_token")
      if word==t.eof then
        if #self.sources==0 then return word end
        H.method(self,"pop_source")
      elseif t.source~=N and word==t.source then
        local pair=H.method(self,"sourcehook",H.method(self,"read_token"))
        if pair~=N then H.method(self,"push_source",P.get(pair,1),P.get(pair,0)) end
      else return word end
    end
  end)
  ns.push_token = nativeMethod(function(a)
    trace(state(a[1]),1,"pushing token "..P.repr(a[2]))
    table.insert(a[1].stack,a[2])
    return N
  end)
  ns.__iter__ = nativeMethod(function(a) return a[1] end)
  ns.__next__ = nativeMethod(function(a)
    local word = H.method(a[1],"get_token")
    if word == state(a[1]).eof then P.fail("StopIteration") end
    return word
  end)
  G.split = P.native(function(a,k)
    local o = H.options(k)
    local s,posix = a[1] or o.s,a[3]
    if s == N then P.fail("ValueError","s argument must not be None") end
    if posix == nil then posix = o.posix end
    local lexer = H.call(G.shlex,s,N,H.enabled(posix))
    state(lexer).whitespace_split = true
    if not P.truth(a[2] or o.comments or false) then state(lexer).commenters = "" end
    return P.list(H.array(lexer))
  end)
end
return M
