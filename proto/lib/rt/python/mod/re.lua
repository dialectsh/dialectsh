-- SPDX-License-Identifier: MIT
-- Python imports re for patterns and matches backed by re_compile and re_vm.
local compiler=R.need("python/re_compile")
local vm=R.need("python/re_vm")
local C=R.need("python/re_chars")
local M = {}

local CACHE_LIMIT = 512
local ASCII = 256
local IGNORECASE = 2
local LOCALE = 4
local UNICODE = 32
local MULTILINE = 8
local DOTALL = 16
local VERBOSE = 64
local DEBUG = 128
local DISPLAYED_FLAGS = 510
local INVERSION_MASK = 511
local flags={
  {ASCII,"ASCII","A"},
  {IGNORECASE,"IGNORECASE","I"},
  {LOCALE,"LOCALE","L"},
  {UNICODE,"UNICODE","U"},
  {MULTILINE,"MULTILINE","M"},
  {DOTALL,"DOTALL","S"},
  {VERBOSE,"VERBOSE","X"},
  {DEBUG,"DEBUG"}
}
local function describe(n,prefix)
  if n==0 then return prefix.."NOFLAG" end
  local out={}
  for _,item in ipairs(flags) do
    if n & item[1]~=0 then out[#out+1]=prefix..item[2] end
  end
  if n & ~DISPLAYED_FLAGS~=0 then out[#out+1]=string.format("0x%x",n & ~DISPLAYED_FLAGS) end
  return table.concat(out,"|")
end
local function install_flags(P,G)
  local ns,values={__module__="re"},{}
  local cls=P.class("RegexFlag",{P.builtins.int},ns)
  G.RegexFlag=cls
  local function value(n)
    if not values[n] then
      local obj=P.instance(cls)
      obj.storage=n
      obj.attrs.value,obj.attrs.name=n,describe(n,"")
      values[n]=obj
    end
    return values[n]
  end
  ns.__repr__=P.native_method(function(a) return describe(a[1].storage,"re.") end)
  ns.__str__=ns.__repr__
  ns.__invert__=P.native_method(function(a)
    local bits,mask=a[1].storage,INVERSION_MASK
    while bits>mask and mask<math.maxinteger do mask=(mask<<1)|1 end
    return value(~bits & mask)
  end)
  for name,fn in pairs({bor=function(x,y) return x|y end,band=function(x,y) return x&y end,bxor=function(x,y) return x~y end}) do
    local op=P.native_method(function(a) return value(fn(P.index(a[1]),P.index(a[2]))) end)
    local key=name:sub(2)
    ns["__"..key.."__"],ns["__r"..key.."__"]=op,op
  end
  cls.constructor=P.native(function(a) return value(P.index(a[#a])) end)
  G.NOFLAG=value(0)
  ns.NOFLAG=G.NOFLAG
  for _,item in ipairs(flags) do
    for i=2,#item do
      ns[item[i]]=value(item[1])
      G[item[i]]=ns[item[i]]
    end
  end
end

function M.init(P, G)
  local B,N,fail=P.builtins,P.none,P.fail
  install_flags(P,G)
  local patternMethods,matchMethods={__module__="re"},{__module__="re"}
  local Pattern=P.class("Pattern",{},patternMethods)
  local Match=P.class("Match",{},matchMethods)
  Pattern.final,Match.final=true,true
  local Error=P.class("PatternError",{B.Exception},{__module__="re"})
  G.Pattern,G.Match,G.PatternError,G.error=Pattern,Match,Error,Error
  local function forbidden() fail("TypeError", "cannot create this 're' object") end
  Pattern.constructor,Match.constructor=P.native(forbidden),P.native(forbidden)
  patternMethods.__new__,matchMethods.__new__=Pattern.constructor,Match.constructor
  local _,bindArgs = R.need("python/nativeargs")(P)
  local function raw(v,bytes)
    local s=P.payload(v)
    if type(s)=="string" then
      if bytes then fail("TypeError","cannot use a bytes pattern on a string-like object") end
      return s,false
    end
    if not P.byte_kind(P.kind(s)) and not P.is_memoryview(v) and not (P.pickle_buffer and P.typeof(v)==P.pickle_buffer) then
      fail("TypeError","expected string or bytes-like object, got '"..P.typeof(v).name.."'")
    end
    local b=P.buffer(v)
    if bytes==false then fail("TypeError","cannot use a string pattern on a bytes-like object") end
    return b,true
  end
  local function result(bytes,s) return bytes and P.bytes(s) or s end
  local function errors(pattern,s,bytes)
    return function(msg,i)
      local detail,line,col=msg,N,N
      if i then
        local prefix=s:sub(1,(bytes and i or utf8.offset(s,i) or #s+1)-1)
        local _,lines=prefix:gsub("\n","")
        local tail=prefix:match("^.*\n(.*)$") or prefix
        line,col=lines+1,(bytes and #tail or utf8.len(tail,1,-1,true))+1
        detail=msg.." at position "..(i-1)
        if s:find("\n") then detail=detail.." (line "..line..", column "..col..")" end
      end
      local e=P.make_exception(Error,{detail})
      e.attrs.msg,e.attrs.pattern,e.attrs.pos=msg,i and pattern or N,i and i-1 or N
      e.attrs.lineno,e.attrs.colno=line,col
      P.raise(e)
    end
  end

  -- Keep the presentation of a group index local to re. The runtime's
  -- class dictionary proxy otherwise prints an opaque object address.
  local methods={}
  local GroupIndex=P.class("mappingproxy",{},methods)
  methods.__str__=P.native_method(function(a) return P.repr(a[1].index) end)
  methods.__repr__=P.native_method(function(a) return "mappingproxy("..P.repr(a[1].index)..")" end)
  for _,key in ipairs({"__len__","__iter__","__reversed__","__getitem__","__contains__","__eq__",
      "__or__","__ror__","get","keys","items","values","copy"}) do
    methods[key]=P.native_method(function(a,kw)
      local m=table.remove(a,1)
      if P.isinstance(a[1],GroupIndex) then a[1]=a[1].index end
      return P.call(P.attr(m.proxy,key),a,kw)
    end)
  end
  local function groupindex(p)
    local index=P.dict()
    if not next(p.index) then return index end
    for j=1,p.groups do
      if p.names[j] then P.set(index,p.names[j],j) end
    end
    local m=P.instance(GroupIndex)
    m.index,m.proxy=index,P.mapping_proxy(index)
    return m
  end

  local cache,order=P.dict(),{}
  G._cache,G._MAXCACHE=cache,CACHE_LIMIT
  G.purge=P.native(function(a,kw)
    bindArgs(a,kw,{},0)
    P.call(P.attr(cache,"clear"),{},{})
    order={}
    return N
  end)
  local function compile(pattern,flagsArg)
    local f=P.index(flagsArg or 0)
    if P.isinstance(pattern,Pattern) then
      if f~=0 then fail("ValueError","cannot process flags argument with a compiled pattern") end
      return pattern
    end
    if type(P.payload(pattern))~="string" and P.kind(P.payload(pattern))~="bytes" then
      fail("TypeError","first argument must be string or compiled pattern")
    end
    local s,bytes=raw(pattern)
    local key=P.tuple({bytes and B.bytes or B.str,pattern,f})
    local hit=P.lookup(cache,key)
    if hit then
      if #order>256 then
        for i=1,#order-256 do
          if P.eq(key,order[i]) then
            table.remove(order,i)
            order[#order+1]=key
            break
          end
        end
      end
      return hit
    end
    local p=compiler.compile(s,bytes,f,errors(pattern,s,bytes),function()
      fail("OverflowError","the repetition number is too large")
    end,function(kind,pos)
      local warn=P.attr(P.import_module("warnings",0),"warn")
      P.call(warn,{"Possible "..kind.." at position "..pos,B.FutureWarning},{})
    end)
    f=p.flags
    if bytes then
      if f & UNICODE~=0 then fail("ValueError","cannot use UNICODE flag with a bytes pattern") end
      if f & (ASCII | LOCALE)==(ASCII | LOCALE) then fail("ValueError","ASCII and LOCALE flags are incompatible") end
    else
      if f & LOCALE~=0 then fail("ValueError","cannot use LOCALE flag with a str pattern") end
      if f & (ASCII | UNICODE)==(ASCII | UNICODE) then fail("ValueError","ASCII and UNICODE flags are incompatible") end
      if f & ASCII==0 then f=f|UNICODE end
    end
    local obj=P.instance(Pattern)
    obj.program=p
    obj.attrs={pattern=pattern,flags=f,groups=p.groups,groupindex=groupindex(p)}
    if f & DEBUG==0 then
      if #order>=CACHE_LIMIT then
        local old=table.remove(order,1)
        if P.has(cache,old) then P.delete(cache,old) end
      end
      order[#order+1]=key
      P.set(cache,key,obj)
    end
    return obj
  end
  G.compile=P.native(function(a,kw)
    bindArgs(a,kw,{"pattern","flags"},1)
    return compile(a[1],a[2])
  end)
  G._compile=P.native(function(a,k)
    bindArgs(a,k,{"pattern","flags"},2)
    return compile(a[1],a[2])
  end)
  patternMethods.__reduce__=P.checked_method(1,function(obj)
    return P.tuple({G._compile,P.tuple({obj.attrs.pattern,obj.attrs.flags})})
  end)
  for _,ns in ipairs({patternMethods,matchMethods}) do
    ns.__copy__=P.native_method(function(a) return a[1] end)
    ns.__deepcopy__=ns.__copy__
  end
  patternMethods.__eq__=P.native_method(function(a)
    if not P.isinstance(a[2],Pattern) then return P.notimpl end
    local x,y=a[1].attrs,a[2].attrs
    return x.flags==y.flags and P.eq(x.pattern,y.pattern)
  end)
  patternMethods.__hash__=P.native_method(function(a)
    local x=a[1].attrs
    return P.call(B.hash,{P.tuple({x.pattern,x.flags})},{})
  end)
  patternMethods.__repr__=P.native_method(function(a)
    local attrs=a[1].attrs
    if not attrs.flags then fail("TypeError","uninitialized pattern") end
    local f=attrs.flags & ~32
    local text=P.repr(attrs.pattern)
    local stop=utf8.offset(text,201)
    if stop then text=text:sub(1,stop-1) end
    return "re.compile("..text..(f~=0 and ", "..describe(f,"re.") or "")..")"
  end)
  G.escape=P.native(function(a,kw)
    bindArgs(a,kw,{"pattern"},1)
    local s,bytes=raw(a[1])
    return result(bytes,s:gsub("[][(){}.*+?%^$|\\%-%&#~%s]","\\%0"))
  end)

  local function template(p,v)
    local s=raw(v,p.bytes)
    local err=errors(v,s,p.bytes)
    local t=C.reader(s,p.bytes,err)
    local parts={}
    while t[t.i] do
      local item=t:take()
      if item=="\\" then
        local i=t.i
        if t:eat("g") then
          if not t:eat("<") then err("missing <",t.i) end
          i=t.i
          item=t:name(">",true)
          if type(item)=="string" then item=p.index[item] or fail("IndexError","unknown group name '"..item.."'") end
        else
          local e=C.escape(t,"template")
          item=e.ref or e.literal or (p.bytes and string.char(e.lo) or utf8.char(e.lo))
        end
        if type(item)=="number" and item>p.groups then err("invalid group reference "..item,i) end
      end
      parts[#parts+1]=item
    end
    return function(cap,x)
      local out={}
      for j,item in ipairs(parts) do
        if type(item)=="string" then out[j]=item
        else
          local pair=cap[item]
          out[j]=pair and x.slice(pair[1],pair[2]) or ""
        end
      end
      return table.concat(out)
    end
  end

  local function pair(m,k)
    k=P.payload(k)
    if k==nil then k=0 end
    if type(k)=="string" then k=m.p.index[k] end
    if k~=nil and P.special_raw(k,"__index__") then k=P.wide_index(k) end
    if type(k)=="boolean" then k=k and 1 or 0 end
    if math.type(k)~="integer" or k<0 or k>m.p.groups then fail("IndexError","no such group") end
    return m.cap[k]
  end
  local function group(m,k,default)
    local b=pair(m,k)
    if b and m.p.bytes then return P.bytes(P.buffer(m.attrs.string):sub(b[1]+1,b[2])) end
    if b then return result(m.p.bytes,m.x.slice(b[1],b[2])) end
    if default~=nil then return default end
    return N
  end
  matchMethods.regs=P.call(B.property,{P.native(function(a)
    local m,out=a[1],{}
    for i=0,m.p.groups do
      local b=m.cap[i] or {-1,-1}
      out[i+1]=P.tuple({b[1],b[2]})
    end
    return P.tuple(out)
  end)},{})
  matchMethods.group=P.native_method(function(a,kw)
    if #kw>0 then P.bad_call(a, kw, 0) end
    if #a<=2 then return group(a[1],a[2]) end
    local out={}
    for i=2,#a do out[i-1]=group(a[1],a[i]) end
    return P.tuple(out)
  end)
  matchMethods.__getitem__=P.native_method(function(a) return group(a[1],a[2]) end)
  for _,name in ipairs({"start","end","span"}) do
    matchMethods[name]=P.native_method(function(a,kw)
      bindArgs(a,kw,{false,false},1)
      local b=pair(a[1],a[2]) or {-1,-1}
      if name=="span" then return P.tuple({b[1],b[2]}) end
      return b[name=="start" and 1 or 2]
    end)
  end
  for _,name in ipairs({"groups","groupdict"}) do
    matchMethods[name]=P.native_method(function(a,kw)
      bindArgs(a,kw,{false,"default"},1)
      local m=a[1]
      local out=name=="groups" and {} or P.dict()
      for j=1,m.p.groups do
        if name=="groups" then out[j]=group(m,j,a[2])
        elseif m.p.names[j] then P.set(out,m.p.names[j],group(m,j,a[2])) end
      end
      return name=="groups" and P.tuple(out) or out
    end)
  end
  matchMethods.expand=P.native_method(function(a,kw)
    bindArgs(a,kw,{false,"template"},2)
    local m=a[1]
    return result(m.p.bytes,template(m.p,a[2])(m.cap,m.x))
  end)
  matchMethods.__repr__=P.native_method(function(a)
    local m=a[1]
    local b=m.cap[0]
    return "<re.Match object; span=("..b[1]..", "..b[2].."), match="..P.repr(group(m))..">"
  end)

  local function collectMatches(program,step)
    local out={}
    local empty=result(program.bytes,"")
    for match in step do
      if program.groups<2 then out[#out+1]=group(match,program.groups,empty)
      else
        local fields={}
        for j=1,program.groups do fields[j]=group(match,j,empty) end
        out[#out+1]=P.tuple(fields)
      end
    end
    return P.list(out)
  end
  local function splitOrSubstitute(name,program,subject,step,count,repl)
    local out={}
    local expand
    if name~="split" and not P.call(B.callable,{repl},{}) then expand=template(program,repl) end
    local n,prev=0,0
    count=P.index(count or 0)
    while count==0 or n<count do
      local match=step()
      if not match then break end
      local span=match.cap[0]
      local s=subject.slice(prev,span[1])
      if name=="split" then
        out[#out+1]=result(program.bytes,s)
        for j=1,program.groups do out[#out+1]=group(match,j) end
      else
        out[#out+1]=s
        if expand then out[#out+1]=expand(match.cap,subject)
        else
          local r=P.call(repl,{match},{})
          if r~=N then out[#out+1]=raw(r,program.bytes) end
        end
      end
      prev,n=span[2],n+1
    end
    local tail=subject.slice(prev,subject.n)
    if name=="split" then
      out[#out+1]=result(program.bytes,tail)
      return P.list(out)
    end
    out[#out+1]=tail
    local value=result(program.bytes,table.concat(out))
    return name=="subn" and P.tuple({value,n}) or value
  end
  local function execute(name,obj,v,pos,endpos,count,repl)
    local program=obj.program
    local subject=vm.subject(raw(v,program.bytes),program.bytes)
    pos=math.min(subject.n,math.max(0,P.index(pos or 0)))
    endpos=math.min(subject.n,math.max(0,P.index(endpos or subject.n)))
    local start,advance=pos,nil
    local view
    if name=="finditer" and program.bytes and P.kind(P.payload(v))~="bytes" then
      view=P.call(B.memoryview,{v},{})
    end
    local function step()
      if not start then return end
      if view then
        local data=P.buffer(view)
        if data~=subject.s then subject=vm.subject(data,true) end
      end
      local cap,last=vm.match(program,subject,start,endpos,name~="match" and name~="fullmatch",name=="fullmatch",advance)
      if not cap then
        if view then
          P.call(P.attr(view,"release"),{},{})
          view=nil
        end
        start=nil
        return
      end
      local span=cap[0]
      start=span[2]
      -- After an empty match only a nonempty match may start here.
      advance=span[1]==start and start or nil
      local match=P.instance(Match)
      match.cap,match.x,match.p=cap,subject,program
      match.attrs={re=obj,string=v,pos=pos,endpos=endpos,lastindex=last or N,lastgroup=program.names[last] or N}
      return match
    end
    if name=="finditer" then return P.iterator(step) end
    if name=="match" or name=="fullmatch" or name=="search" then return step() or N end
    if name=="findall" then return collectMatches(program,step) end
    return splitOrSubstitute(name,program,subject,step,count,repl)
  end
  R.need("python/re_scanner")(P,G,patternMethods,compile,execute)
  for _,name in ipairs({"match","fullmatch","search","findall","finditer","split","sub","subn"}) do
    local sub=name=="sub" or name=="subn"
    -- False reserves the method receiver slot without accepting a keyword.
    local methodParams,moduleParams,required
    if sub then
      methodParams={false,"repl","string","count"}
      moduleParams={"pattern","repl","string","count","flags"}
      required=3
    elseif name=="split" then
      methodParams={false,"string","maxsplit"}
      moduleParams={"pattern","string","maxsplit","flags"}
      required=2
    else
      methodParams={false,"string","pos","endpos"}
      moduleParams={"pattern","string","flags"}
      required=2
    end
    local function run(a,obj)
      if sub then return execute(name,obj,a[3],nil,nil,a[4],a[2]) end
      if name=="split" then return execute(name,obj,a[2],nil,nil,a[3]) end
      return execute(name,obj,a[2],a[3],a[4])
    end
    patternMethods[name]=P.native_method(function(a,kw)
      bindArgs(a,kw,methodParams,required)
      return run(a,a[1])
    end)
    G[name]=P.native(function(a,kw)
      local positional=(sub or name=="split") and #a>required
      if positional then
        if #a>#moduleParams then
          fail("TypeError",name.."() takes from "..required.." to "..#moduleParams.." positional arguments but "..#a.." were given")
        end
        for _,pair in ipairs(kw) do
          for i=1,#a do
            if pair[1]==moduleParams[i] then fail("TypeError",name.."() got multiple values for argument '"..pair[1].."'") end
          end
        end
      end
      bindArgs(a,kw,moduleParams,required)
      if positional then
        local warning="'"..moduleParams[required+1].."' is passed as positional argument"
        R.need("python/stdlib")(P).method(P.import_module("warnings",0),"warn",warning,B.DeprecationWarning)
      end
      local obj=compile(a[1],a[#moduleParams])
      -- Flags belong to compilation and would occupy the method position slot.
      a[#moduleParams]=nil
      return run(a,obj)
    end)
  end
end
return M
