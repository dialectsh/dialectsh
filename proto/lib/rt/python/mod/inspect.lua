-- SPDX-License-Identifier: MIT
-- Python imports inspect for object introspection and callable signatures.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local fn,_,get = R.need("python/nativeargs")(P)
  local B,N,k = P.builtins,P.none,P.kind
  local named = P.attr(P.import_module("collections",0),"namedtuple")
  local function predicate(name,test)
    G[name] = fn({"object"},1,test)
  end
  local function method(x) return k(x) == "bound" and k(x.fn) == "function" end
  local function builtin(x)
    return (k(x) == "native" and not x.name) or (k(x) == "bound" and k(x.fn) == "native")
  end
  local function module(x) return k(x) == "instance" and x.module_name ~= nil end
  predicate("isfunction",function(x) return k(x) == "function" end)
  predicate("ismethod",method)
  predicate("isclass",P.is_type)
  predicate("ismodule",module)
  predicate("isgenerator",function(x) return k(x) == "generator" end)
  for _,tag in ipairs({"frame","code","traceback"}) do
    predicate("is"..tag,function(x) return k(x)==tag end)
  end
  for name,flavor in pairs({iscoroutine="coroutine",isasyncgen="async generator"}) do
    predicate(name,function(x) return k(x)=="instance" and x.driver~=nil and x.driver.flavor==flavor end)
  end
  local function state_accessors(kind,arg,prefix,label)
    for _,state in ipairs({"CREATED","RUNNING","SUSPENDED","CLOSED"}) do
      local name=label.."_"..state
      G[name]=name
    end
    G["get"..kind.."state"]=fn({arg},1,function(obj)
      if P.truth(P.attr(obj,prefix.."running")) then return label.."_RUNNING" end
      if P.truth(P.attr(obj,prefix.."suspended")) then return label.."_SUSPENDED" end
      if P.attr(obj,prefix.."frame")==N then return label.."_CLOSED" end
      return label.."_CREATED"
    end)
    G["get"..kind.."locals"]=fn({arg},1,function(obj)
      if not H.call(G["is"..kind],obj) then P.fail("TypeError",arg.." required") end
      local frame=P.attr(obj,prefix.."frame")
      if frame==N then return P.dict() end
      return H.call(B.dict,P.attr(frame,"f_locals"))
    end)
  end
  state_accessors("generator","generator","gi_","GEN")
  state_accessors("coroutine","coroutine","cr_","CORO")
  state_accessors("asyncgen","agen","ag_","AGEN")
  predicate("isawaitable",function(x)
    if k(x)=="generator" then return x.code~=nil and ((x.code.flags or 0) & 256)~=0 end
    return H.call(B.isinstance,x,P.attr(P.import_module("collections.abc",0),"Awaitable"))
  end)
  predicate("ismethodwrapper",function(x)
    return k(x)=="bound" and k(x.fn)=="native" and x.fn.descriptor==true
  end)
  local function descriptor(x,data)
    if k(x)=="native" then return not data and x.descriptor==true end
    if P.is_type(x) or method(x) or k(x)=="function" then return false end
    local cls=P.typeof(x)
    if not data and not H.call(B.hasattr,cls,"__get__") then return false end
    local writable=H.call(B.hasattr,cls,"__set__") or H.call(B.hasattr,cls,"__delete__")
    return writable==data
  end
  predicate("isdatadescriptor",function(x) return descriptor(x,true) end)
  predicate("ismethoddescriptor",function(x) return descriptor(x,false) end)
  predicate("isbuiltin",builtin)
  predicate("isroutine",function(x) return builtin(x) or method(x) or k(x) == "function" or descriptor(x,false) end)
  for name,test in pairs({
    iscoroutinefunction=function(x) return x.is_async and not x.generator end,
    isgeneratorfunction=function(x) return x.generator and not x.is_async end,
    isasyncgenfunction=function(x) return x.is_async and x.generator end,
  }) do
    predicate(name,function(x)
      if name=="iscoroutinefunction" and k(x)=="instance" and (x.async_mock or x.async_wrapper) then return true end
      if method(x) then x = x.fn end
      return k(x) == "function" and not not test(x)
    end)
  end
  predicate("isabstract",function(x)
    if k(x) ~= "class" then return false end
    local seen = {}
    for _,base in ipairs(x.mro) do
      for key,v in pairs(base.namespace) do
        if not seen[key] and (k(v) == "function" or k(v) == "instance") then
          local f = get(v,"__func__",get(v,"fget",v))
          if P.truth(get(f,"__isabstractmethod__",false)) then return true end
        end
        seen[key] = true
      end
    end
    return false
  end)
  G.getmembers = fn({"object","predicate"},1,function(obj,test)
    local result,missing = {},{}
    for key in P.iter(H.call(B.dir,obj)) do
      local v = get(obj,key,missing)
      if v ~= missing and (test == nil or test == N or P.truth(H.call(test,v))) then
        result[#result+1] = P.tuple({key,v})
      end
    end
    return P.list(result)
  end)
  G.ClosureVars=H.call(named,"ClosureVars","nonlocals globals builtins unbound")
  G.getclosurevars=fn({"func"},1,function(func)
    if method(func) then func=func.fn end
    if k(func)~="function" then P.fail("TypeError",P.repr(func).." is not a Python function") end
    local code=func.code
    local cells,globals,builtins=P.dict(),P.dict(),P.dict()
    for i,name in ipairs(code.free.data) do
      P.set(cells,name,P.attr(func.closure.data[i],"cell_contents"))
    end
    local env=func.context.globals
    local namespace=P.lookup(env,"__builtins__")
    if namespace==nil then namespace=P.import_module("builtins",0) end
    if module(namespace) then namespace=P.attr(namespace,"__dict__") end
    local unbound=P.setof(code.attribute_reads or {})
    for _,name in ipairs(code.global_reads or {}) do
      local value=P.lookup(env,name)
      if value~=nil then
        P.set(globals,name,value)
      else
        local ok,entry=pcall(P.get,namespace,name)
        if ok then
          P.set(builtins,name,entry)
        elseif P.is_exception(entry) and P.matches(entry,B.KeyError) then
          P.push(unbound,name)
        else
          error(entry,0)
        end
      end
    end
    return H.call(G.ClosureVars,cells,globals,builtins,unbound)
  end)
  G.getmro = fn({"cls"},1,function(x) return P.attr(x,"__mro__") end)
  local function clean(text)
    local lines,margin = {},math.huge
    for line in (H.method(text,"expandtabs").."\n"):gmatch("([^\n]*)\n") do
      if #lines == 0 then line = line:gsub("^%s+","")
      elseif line:find("%S") then margin = math.min(margin,#line:match("^%s*")) end
      lines[#lines+1] = line
    end
    if margin < math.huge then
      for i = 2,#lines do lines[i] = lines[i]:sub(margin+1) end
    end
    local first,last = 1,#lines
    while lines[first] == "" do first = first+1 end
    while lines[last] == "" do last = last-1 end
    return table.concat(lines,"\n",first,last)
  end
  G.cleandoc = fn({"doc"},1,clean)
  G.getdoc = fn({"object"},1,function(x)
    local doc = get(x,"__doc__")
    return type(doc) == "string" and clean(doc) or N
  end)
  local function unwrap(x,stop)
    local seen = {}
    while not P.is_type(x) do
      local nextobj = get(x,"__wrapped__")
      if nextobj == N or (stop ~= nil and stop ~= N and P.truth(H.call(stop,x))) then return x end
      if seen[x] then P.fail("ValueError","wrapper loop when unwrapping "..P.repr(x)) end
      seen[x],x = true,nextobj
    end
    return x
  end
  G.unwrap = fn({"func","stop"},1,unwrap,1)
  local function annotations(x,globals,locals,eval)
    local d = get(x,"__annotations__")
    if d == N then
      if not module(x) and not H.call(B.callable,x) then P.fail("TypeError") end
      return P.dict()
    end
    if k(P.payload(d)) ~= "dict" then P.fail("ValueError") end
    local result = P.dict_copy(P.payload(d))
    if eval ~= nil and P.truth(eval) then
      if globals == nil or globals == N then
        local mod = P.lookup(P.modules,get(x,"__module__"))
        globals = get(x,"__globals__",module(x) and x.attributes or mod and mod.attributes or N)
      end
      if locals == nil or locals == N then locals = P.is_type(x) and P.attr(x,"__dict__") or globals end
      for key in P.iter(result) do
        local v = P.get(result,key)
        if type(v) == "string" then P.set(result,key,H.call(B.eval,v,globals,locals)) end
      end
    end
    return result
  end
  G.get_annotations = fn({"obj","globals","locals","eval_str"},1,annotations,1)
  R.need("python/signature")(P,G,named,unwrap,annotations)

  local function code(obj)
    if k(obj) == "code" then return obj end
    if k(obj) == "frame" then return obj.code end
    if method(obj) then obj = obj.fn end
    if k(obj) == "function" then return obj.code end
  end
  local function owner(obj,file)
    if module(obj) then return obj end
    if builtin(obj) or P.is_type(obj) then
      for _,v in pairs(B) do
        if v == obj then return P.lookup(P.modules,"builtins") end
      end
    end
    local name = get(obj,"__module__")
    if name ~= N then return P.lookup(P.modules,name) or N end
    local c = code(obj)
    if c then file = c.filename end
    if type(file) == "string" then
      for key in P.iter(P.modules) do
        local m = P.get(P.modules,key)
        if module(m) and get(m,"__file__") == file then return m end
      end
    end
    return N
  end
  G.getmodule = fn({"object","_filename"},1,owner)
  local function filename(obj)
    local c = code(obj)
    if c then return c.filename end
    if module(obj) or P.is_type(obj) then
      local file = get(owner(obj),"__file__")
      if file ~= N then return file end
    end
    P.fail("TypeError")
  end
  G.getfile = fn({"object"},1,filename)
  G.getsourcefile = G.getfile
  -- Follow logical lines so parentheses, strings and continuations cannot
  -- end a definition early. The first suite indent governs trailing comments.
  local function block_end(a,start,c)
    local lex=R.frontend("python").tokens
    if c and c.name=="<lambda>" then
      local ok,statement=pcall(lex,table.concat(a,"",start),true)
      if ok then return start+statement[#statement].line-1 end
    end
    local ok,tokens=pcall(lex,table.concat(a))
    if not ok then P.fail("OSError","could not tokenize source") end
    local depth,last,indent,first=0,start
    for i,token in ipairs(tokens) do
      if token.line>=start then
        if depth==0 then
          if token.kind=="NEWLINE" then
            last=token.line
            if not a[start]:match("^%s*@") then
              local body=tokens[i+1]
              if body.kind~="INDENT" then return last end
              indent,first=#body.value,i+1
              depth=1
            else
              start=last+1
            end
          end
        elseif token.kind=="DEDENT" then
          depth=depth-1
          if depth==0 then
            for j=last+1,math.min(#a,token.line-1) do
              local spaces=a[j]:match("^(%s*)#")
              if spaces and #spaces>=indent then last=j end
            end
            return last
          end
        elseif token.kind=="NEWLINE" then
          last=token.line
        elseif token.kind=="INDENT" and i~=first then
          depth=depth+1
        end
      end
    end
    return last
  end
  local function lines(obj)
    obj = unwrap(obj)
    local file = H.call(B.open,filename(obj))
    local ok,src = pcall(H.method,file,"readlines")
    H.method(file,"close")
    if not ok then error(src,0) end
    local a,c = H.array(src),code(obj)
    if #a>0 and a[#a]:sub(-1)~="\n" then a[#a]=a[#a].."\n" end
    if module(obj) or k(obj)=="frame" and c.name=="<module>" then return P.tuple({P.list(a),0}) end
    local start = c and c.firstline or get(obj,"__firstlineno__")
    if start == N then
      for i,line in ipairs(a) do
        if line:match("^%s*class%s+"..obj.name.."%f[^%w_]") then
          start = i
          break
        end
      end
    end
    if not a[start] then P.fail("OSError","could not get source code") end
    while start > 1 and a[start-1]:match("^%s*@") do start = start-1 end
    local last=block_end(a,start,c)
    return P.tuple({P.list(table.move(a,start,last,1,{})),start})
  end
  G.getsourcelines = fn({"object"},1,lines)
  G.getsource = fn({"object"},1,function(obj) return table.concat(lines(obj).data[1].data) end)
  G.currentframe = fn({},0,P.current_frame)
  G.FrameInfo = H.call(named,"FrameInfo","frame filename lineno function code_context index")
  local absent = {}
  local function search(mro,name)
    for cls in P.iter(mro) do
      local v = H.method(P.attr(cls,"__dict__"),"get",name,absent)
      if v ~= absent then return v end
    end
    return absent
  end
  G.getattr_static = fn({"obj","attr","default"},2,function(obj,name,default)
    if type(name) ~= "string" then P.fail("TypeError","attribute name must be string") end
    local meta = H.call(B.type,obj)
    local found = absent
    if P.isinstance(obj,B.type) then found = search(P.attr(obj,"__mro__"),name) end
    if found == absent then
      local v = search(P.attr(meta,"__mro__"),name)
      local data = v ~= absent and (H.get(H.call(B.type,v),"__set__") ~= N or H.get(H.call(B.type,v),"__delete__") ~= N)
      if not data and type(obj)=="table" and obj.attributes then
        local own = P.lookup(P.payload(obj.attributes),name)
        if own ~= nil then return own end
      end
      found = v
    end
    if found ~= absent then return found end
    if default ~= nil then return default end
    P.fail("AttributeError",name)
  end)
  G.trace = fn({"context"},0,function(context)
    if context~=nil then P.index(context) end
    local result,e={},P.active()
    local tb=e and e.trace
    while tb and tb~=N do
      local f=tb.frame
      result[#result+1]=H.call(G.FrameInfo,f,f.code.filename,tb.line,f.code.name,N,N)
      tb=tb.next
    end
    return P.list(result)
  end)
  G.stack = fn({"context"},0,function(context)
    if context ~= nil then P.index(context) end
    local result,f = {},P.current_frame()
    while f do
      result[#result+1] = H.call(G.FrameInfo,f,f.code.filename,f.line,f.code.name,N,N)
      f = f.parent or f.caller
    end
    return P.list(result)
  end)
end
return M
