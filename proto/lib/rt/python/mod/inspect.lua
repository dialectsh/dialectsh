-- SPDX-License-Identifier: MIT
-- Python imports inspect for object introspection and callable signatures.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local fn,_,get = R.need("python/nativeargs")(P)
  local B,N,k = P.builtins,P.none,P.kind
  local factory = P.attr(P.import_module("collections",0),"namedtuple")
  local named = P.native(function(a) return P.call(factory,a,{{"module","inspect"}}) end)
  local function predicate(name,test)
    G[name] = fn({"object"},1,test)
    G[name].function_name,G[name].function_module = name,"inspect"
  end
  local function method(x) return k(x) == "bound" and k(x.fn) ~= "native" end
  local function builtin(x)
    return k(x)=="native" and not x.name and not x.descriptor
      or k(x)=="bound" and k(x.fn)=="native" and not x.fn.slot_name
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
    return k(x)=="bound" and k(x.fn)=="native" and x.fn.slot_name~=nil
  end)
  local function descriptor(x,data)
    if k(x)=="instance" and x.is_partial then return false end
    if k(x)=="native" then return not data and x.descriptor==true end
    if P.is_type(x) or method(x) or k(x)=="function" then return false end
    local cls=P.typeof(x)
    if not data and not H.call(B.hasattr,cls,"__get__") then return false end
    local writable=H.call(B.hasattr,cls,"__set__") or H.call(B.hasattr,cls,"__delete__")
    return writable==data
  end
  predicate("isgetsetdescriptor",function(x) return P.typeof(x)==P.getset_type end)
  predicate("ismemberdescriptor",function(x) return P.typeof(x)==P.member_type end)
  predicate("isdatadescriptor",function(x) return descriptor(x,true) end)
  predicate("ismethoddescriptor",function(x) return descriptor(x,false) end)
  predicate("isbuiltin",builtin)
  predicate("isroutine",function(x) return builtin(x) or k(x)=="bound" or k(x)=="function" or descriptor(x,false) end)
  local coroutine_marker=P.instance(B.object)
  G.markcoroutinefunction=fn({"func"},1,function(x)
    if method(x) then x=x.fn end
    if k(x)=="instance" and (x.cls==B.classmethod or x.cls==B.staticmethod) then x=x.callable end
    P.setattr(x,"_is_coroutine_marker",coroutine_marker)
    return x
  end)
  for name,test in pairs({
    iscoroutinefunction=function(x) return x.is_async and not x.generator end,
    isgeneratorfunction=function(x) return x.generator and not x.is_async end,
    isasyncgenfunction=function(x) return x.is_async and x.generator end,
  }) do
    predicate(name,function(x)
      if name=="iscoroutinefunction" and k(x)=="instance" and (x.async_mock or x.async_wrapper) then return true end
      if k(x)=="native" and x.partial_method then x=x.partial_method.func end
      while k(x)=="instance" and x.is_partial do x=x.func end
      if method(x) then x = x.fn end
      if name=="iscoroutinefunction" and get(x,"_is_coroutine_marker",false)==coroutine_marker then return true end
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
  local function members(static)
    return fn({"object","predicate"},1,function(obj,test)
      local result,seen,missing={},{},{}
      for key in P.iter(H.call(B.dir,obj)) do
        if not seen[key] then
          seen[key]=true
          local v
          if static then
            v=H.call(G.getattr_static,obj,key,missing)
          else
            v=get(obj,key,missing)
            if v==missing and k(obj)=="class" then
              for _,base in ipairs(obj.mro) do
                if base.namespace[key]~=nil then
                  v=base.namespace[key]
                  break
                end
              end
            end
          end
          if v~=missing and (test==nil or test==N or P.truth(H.call(test,v))) then
            result[#result+1]=P.tuple({key,v})
          end
        end
      end
      return P.list(result)
    end)
  end
  R.need("python/inspect_classes")(P,G,named)
  G.getmembers=members(false)
  G.getmembers_static=members(true)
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
  R.need("python/inspect_docs")(P,G,clean)
  local function unwrap(x,stop)
    local seen,missing,depth = {},{},0
    local original=x
    while not P.is_type(x) do
      local nextobj = get(x,"__wrapped__",missing)
      if nextobj == missing or (stop ~= nil and stop ~= N and P.truth(H.call(stop,x))) then return x end
      depth=depth+1
      if seen[x] or depth>=P.recursion_limit then
        P.fail("ValueError","wrapper loop when unwrapping "..P.repr(original))
      end
      seen[x],x = true,nextobj
    end
    return x
  end
  G.unwrap = fn({"func","stop"},1,unwrap,1)
  local function annotations(x,globals,locals,eval)
    local d = get(x,"__annotations__")
    if d == N then
      if not module(x) and not H.call(B.callable,x) then
        P.fail("TypeError", P.repr(x).." is not a module, class, or callable.")
      end
      return P.dict()
    end
    if k(P.payload(d)) ~= "dict" then
      P.fail("ValueError", P.repr(x)..".__annotations__ is neither a dict nor None")
    end
    local result = P.dict_copy(P.payload(d))
    if eval ~= nil and P.truth(eval) then
      if globals == nil or globals == N then
        local source = unwrap(x)
        local mod = P.lookup(P.modules,get(source,"__module__"))
        globals = get(source,"__globals__",module(x) and x.attributes or mod and mod.attributes or N)
      end
      if locals == nil or locals == N then locals = P.is_type(x) and P.attr(x,"__dict__") or N end
      locals = R.need("python/annotation_scope")(P,H,x,locals)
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
    if k(obj) == "traceback" then return obj.frame.code end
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
      local ok,path=pcall(H.call,G.getabsfile,obj,file)
      if not ok then
        if P.is_exception(path) and P.matches(path,B.OSError) then return N end
        error(path,0)
      end
      for key in P.iter(P.modules) do
        local m = P.get(P.modules,key)
        local candidate=module(m) and get(m,"__file__")
        if candidate==file or candidate==path then return m end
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
      P.fail("TypeError",P.repr(obj).." is a built-in "..(module(obj) and "module" or "class"))
    end
    P.fail("TypeError","module, class, method, function, traceback, frame, or code object was expected, got "..P.typeof(obj).name)
  end
  G.getabsfile = fn({"object","_filename"},1,function(obj,file)
    if file==nil or file==N then file=filename(obj) end
    local path=P.attr(P.import_module("os",0),"path")
    return H.method(path,"normcase",H.method(path,"abspath",file))
  end)
  G.getfile = fn({"object"},1,filename)
  G.getsourcefile = fn({"object"},1,function(obj)
    local file=filename(obj)
    local cache=P.attr(P.import_module("linecache",0),"cache")
    if P.has(cache,file) or H.method(P.attr(P.import_module("os",0),"path"),"exists",file) then return file end
    local mod=owner(obj,file)
    if mod~=N and get(mod,"__loader__")~=N then return file end
    return N
  end)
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
  local function source(obj)
    local file=filename(obj)
    local cache=P.import_module("linecache",0)
    local src=H.method(cache,"getlines",file)
    local a,c=H.array(src),code(obj)
    if #a==0 then P.fail("OSError","could not get source code") end
    if module(obj) then return a,1 end
    local start = c and c.firstline or obj.namespace and obj.namespace.__firstlineno__
    if not start or start==N then P.fail("OSError","could not find class definition") end
    if not a[start] then P.fail("OSError","lineno is out of bounds") end
    while start > 1 and a[start-1]:match("^%s*@") do start = start-1 end
    return a,start
  end
  G.findsource=fn({"object"},1,function(obj)
    local a,start=source(obj)
    return P.tuple({P.list(a),start-1})
  end)
  G.getcomments=fn({"object"},1,function(obj)
    local ok,a,start=pcall(source,obj)
    if not ok then
      if P.matches(a,B.OSError) or P.matches(a,B.TypeError) then return N end
      error(a,0)
    end
    local first,last
    if module(obj) then
      first=a[1]:match("^#!") and 2 or 1
      while a[first] and a[first]:match("^%s*$") do first=first+1 end
      last=first-1
      while a[last+1] and a[last+1]:match("^#") do last=last+1 end
    else
      local indent=a[start]:match("^%s*")
      first,last=start,start-1
      while a[first-1] and a[first-1]:match("^(%s*)#")==indent do first=first-1 end
    end
    local comments={}
    for i=first,last do comments[#comments+1]=a[i]:gsub("^%s*","") end
    if #comments==0 then return N end
    return table.concat(comments)
  end)
  local function lines(obj)
    obj=unwrap(obj)
    if k(obj)=="traceback" then obj=obj.frame end
    local a,start=source(obj)
    local c=code(obj)
    if module(obj) or k(obj)=="frame" and c.name=="<module>" then return P.tuple({P.list(a),0}) end
    local last=block_end(a,start,c)
    return P.tuple({P.list(table.move(a,start,last,1,{})),start})
  end
  G.getsourcelines = fn({"object"},1,lines)
  G.getsource = fn({"object"},1,function(obj) return table.concat(lines(obj).data[1].data) end)
  G.Arguments=H.call(named,"Arguments","args varargs varkw")
  G.ArgInfo=H.call(named,"ArgInfo","args varargs keywords locals")
  local function argnames(code)
    if k(code)~="code" then P.fail("TypeError","expected a code object") end
    local names=P.attr(code,"co_varnames")
    local flags=P.attr(code,"co_flags")
    local count=P.attr(code,"co_argcount")+P.attr(code,"co_kwonlyargcount")
    local args,varargs,keywords={},N,N
    for i=1,count do args[i]=P.get(names,i-1) end
    if flags & 4~=0 then
      varargs=P.get(names,count)
      count=count+1
    end
    if flags & 8~=0 then keywords=P.get(names,count) end
    return P.list(args),varargs,keywords
  end
  G.getargs=fn({"co"},1,function(code)
    return H.call(G.Arguments,argnames(code))
  end)
  G.getargvalues=fn({"frame"},1,function(frame)
    local args,varargs,keywords=argnames(P.attr(frame,"f_code"))
    return H.call(G.ArgInfo,args,varargs,keywords,P.attr(frame,"f_locals"))
  end)
  local formatNames={"args","varargs","varkw","locals","formatarg","formatvarargs","formatvarkw","formatvalue"}
  G.formatargvalues=fn(formatNames,4,function(args,varargs,varkw,locals,arg,star,double,value)
    local parts={}
    local function add(name,formatter,prefix)
      local text
      if formatter~=nil then text=H.call(formatter,name) else text=prefix..P.show(name) end
      local item=P.get(locals,name)
      local suffix
      if value~=nil then suffix=H.call(value,item) else suffix="="..P.repr(item) end
      if type(text)~="string" or type(suffix)~="string" then
        P.fail("TypeError",
          "sequence item 0: expected str instance, "..P.type_name(type(text)~="string" and text or suffix).." found")
      end
      parts[#parts+1]=text..suffix
    end
    for name in P.iter(args) do add(name,arg,"") end
    if varargs~=N then add(varargs,star,"*") end
    if varkw~=N then add(varkw,double,"**") end
    return "("..table.concat(parts,", ")..")"
  end)
  G.currentframe = fn({},0,P.current_frame)
  local absent = {}
  local function search(cls,name)
    for _,base in ipairs(cls.mro or {}) do
      local value=base.namespace[name]
      if value~=nil then
        local shadowed=false
        for _,meta in ipairs(base.meta and base.meta.mro or {}) do
          if meta==B.type then break end
          if meta.namespace.__dict__~=nil then shadowed=true break end
        end
        if not shadowed then return P.named_descriptor(value,name) end
      end
    end
    return absent
  end
  local function_call=P.native_method(function(a,kw)
    if k(a[1])~="function" then P.fail("TypeError", P.wrong_receiver("__call__","function",a[1])) end
    return P.call(a[1],{table.unpack(a,2)},kw)
  end)
  G.getattr_static = fn({"obj","attr","default"},2,function(obj,name,default)
    if type(name) ~= "string" then P.fail("TypeError","attribute name must be string") end
    local meta=P.typeof(obj)
    local found=search(meta,name)
    if k(obj)=="class" then
      local own=search(obj,name)
      if own~=absent then return own end
    elseif k(obj)=="function" and name=="__call__" then
      return function_call
    elseif type(obj)=="table" and obj.attributes then
      local dict=search(meta,"__dict__")
      local visible=module(obj) or dict==absent or k(dict)=="instance" and dict.field=="__dict__"
      local data=found~=absent and (P.special_raw(found,"__set__") or P.special_raw(found,"__delete__"))
      if visible and not data then
        local own=P.read_attribute(obj,name)
        if own~=nil then return own end
      end
    end
    if found~=absent then return found end
    if default~=nil then return default end
    P.fail("AttributeError",name)
  end)
  R.need("python/inspect_frames")(P,G,named)
  for key,value in pairs(R.need("python/codeflags")) do
    if key:match("^CO_") then G[key]=value end
  end
  G.CO_NOFREE=64
  local public={}
  for key in P.iter(P.attr(P.lookup(P.modules,"inspect"),"__dict__")) do
    if key:sub(1,1)~="_" then public[#public+1]=key end
  end
  table.sort(public)
  G.__all__=P.list(public)
end
return M
