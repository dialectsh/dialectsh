-- SPDX-License-Identifier: MIT
-- unittest installs runner output and command-line handling during import.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}

function M.install(P, G, H, bindOptions, methods, deps)
  local sys, write, description = deps.sys, deps.write, deps.description
  local labels, count = deps.labels, deps.count
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local call,method=H.call,H.method
  methods.__init__=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self stream descriptions verbosity failfast buffer resultclass warnings tb_locals durations",1,8)
    local x=a[1].attrs
    x.stream=H.optional(o.stream,N)
    if x.stream==N then x.stream=P.attr(sys,"stderr") end
    x.stream=call(P.attr(G.runner,"_WritelnDecorator"),x.stream)
    x.descriptions=H.enabled(o.descriptions)
    x.verbosity=P.index(H.optional(o.verbosity,1))
    x.failfast=o.failfast~=nil and P.truth(o.failfast)
    x.buffer=o.buffer~=nil and P.truth(o.buffer)
    x.resultclass=H.optional(o.resultclass,N)
    if x.resultclass==N then x.resultclass=G.TextTestResult end
    return N
  end)
  methods.run=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self test",2)
    local x=a[1].attrs
    local r=call(x.resultclass,x.stream,x.descriptions,x.verbosity)
    r.attrs.failfast=x.failfast
    P.write_attribute(r,"buffer",x.buffer)
    local clock=P.attr(P.import_module("time",0),"perf_counter")
    local start=call(clock)
    call(o.test,r)
    local elapsed=call(clock)-start
    local bar=("-"):rep(70).."\n"
    if x.verbosity>0 then write(r,"\n") end
    for _,key in ipairs({"errors","failures","unexpectedSuccesses"}) do
      for item in P.iter(r.attrs[key]) do
        write(r,("="):rep(70).."\n")
        if key=="unexpectedSuccesses" then write(r,"UNEXPECTED SUCCESS: "..description(r,item).."\n")
        else
          write(r,labels[key][2]..": "..description(r,P.get(item,0)).."\n"..bar..P.get(item,1).."\n")
        end
      end
    end
    local n=r.attrs.testsRun
    write(r,bar..("Ran %d test%s in %.3fs\n\n"):format(n,n==1 and "" or "s",elapsed))
    local parts={}
    local names={expectedFailures="expected failures",unexpectedSuccesses="unexpected successes"}
    for _,key in ipairs({"failures","errors","skipped","expectedFailures","unexpectedSuccesses"}) do
      if count(r,key)>0 then parts[#parts+1]=(names[key] or key).."="..count(r,key) end
    end
    local status=not method(r,"wasSuccessful") and "FAILED" or n==0 and count(r,"skipped")==0 and "NO TESTS RAN" or "OK"
    write(r,status..(#parts>0 and " ("..table.concat(parts,", ")..")" or "").."\n")
    return r
  end)
  local program={failfast=N,catchbreak=N,buffer=N,warnings=N,durations=N,testNamePatterns=N,tb_locals=false}
  G.TestProgram=H.class("TestProgram",program)
  G.main=G.TestProgram
  local get,set=P.attr,P.setattr
  local function invalid()
    method(get(sys,"stderr"),"write","usage: unittest [options] [tests ...]\n")
    raiseConstructed(P,H,B.SystemExit,2)
  end
  local function converted(name)
    if not name:lower():match("%.py$") then return name end
    local path=P.attr(P.import_module("os",0),"path")
    if not P.truth(method(path,"isfile",name)) then return name end
    local file=method(path,"normpath",name)
    if P.truth(method(path,"isabs",file)) then
      file=method(path,"relpath",file)
      if file:sub(1,3)=="../" then return name end
    end
    return (file:sub(1,-4):gsub("[/\\]","."))
  end
  local switches={["-f"]="failfast",["--failfast"]="failfast",["-b"]="buffer",["--buffer"]="buffer",
                  ["-c"]="catchbreak",["--catch"]="catchbreak"}
  local discovery={["-s"]="start",["--start-directory"]="start",["-p"]="pattern",["--pattern"]="pattern",
                   ["-t"]="top",["--top-level-directory"]="top"}
  local function parse(self,tokens,discover)
    local names,patterns,options={},{},{}
    local i=1
    local function take()
      local arg=tokens[i]
      if type(arg)~="string" then invalid() end
      i=i+1
      return arg
    end
    while i<=#tokens do
      local arg=take()
      if arg=="-v" or arg=="--verbose" then options.verbosity=2
      elseif arg=="-q" or arg=="--quiet" then options.verbosity=0
      elseif arg=="--locals" then options.tb_locals=true
      elseif switches[arg] then
        local key=switches[arg]
        if get(self,key)~=N then invalid() end
        options[key]=true
      elseif arg:sub(1,2)=="-k" then
        local pat=#arg>2 and arg:sub(3) or take()
        patterns[#patterns+1]=pat:find("*",1,true) and pat or "*"..pat.."*"
      elseif discover and discovery[arg] then options[discovery[arg]]=take()
      elseif arg:sub(1,1)=="-" then invalid()
      else names[#names+1]=arg end
    end
    if discover and #names>3 then invalid() end
    for _,key in ipairs({"buffer","catchbreak","failfast"}) do
      if get(self,key)==N and not options[key] then options[key]=false end
    end
    if #patterns>0 then options.testNamePatterns=P.list(patterns) end
    for key,value in pairs(options) do set(self,key,value) end
    return names
  end
  program._do_discovery=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self argv Loader",2)
    local self=o.self
    set(self,"start",".")
    set(self,"pattern","test*.py")
    set(self,"top",N)
    local names=parse(self,H.array(o.argv),true)
    local loader=get(self,"testLoader")
    if o.Loader and o.Loader~=N then loader=call(o.Loader) end
    local patterns=get(self,"testNamePatterns")
    if patterns~=N then set(loader,"testNamePatterns",patterns) end
    local suite=method(loader,"discover",names[1] or get(self,"start"),names[2] or get(self,"pattern"),names[3] or get(self,"top"))
    set(self,"test",suite)
    return N
  end)
  program.parseArgs=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self argv",2)
    local self,tokens=o.self,H.array(o.argv)
    table.remove(tokens,1)
    if get(self,"module")==N and tokens[1]=="discover" then
      table.remove(tokens,1)
      return method(self,"_do_discovery",P.list(tokens))
    end
    local names=parse(self,tokens,false)
    if #names==0 and get(self,"module")==N then return method(self,"_do_discovery",P.list({})) end
    local selected=get(self,"defaultTest")
    if #names>0 then
      for i,name in ipairs(names) do names[i]=converted(name) end
      selected=P.list(names)
    elseif type(selected)=="string" then selected=P.tuple({selected}) end
    set(self,"testNames",selected)
    return method(self,"createTests")
  end)
  program.createTests=nativeMethod(function(a,k)
    local self=bindOptions(a,k,"self",1).self
    local loader,mod=get(self,"testLoader"),get(self,"module")
    local patterns,names=get(self,"testNamePatterns"),get(self,"testNames")
    if patterns~=N then set(loader,"testNamePatterns",patterns) end
    local test
    if names==N then test=method(loader,"loadTestsFromModule",mod)
    else test=method(loader,"loadTestsFromNames",names,mod) end
    set(self,"test",test)
    return N
  end)
  local function makeRunner(cls,self)
    local kw={}
    for key in ("verbosity failfast buffer warnings tb_locals durations"):gmatch("%S+") do
      kw[#kw+1]={key,get(self,key)}
    end
    for _,size in ipairs({6,4}) do
      local ok,result=pcall(P.call,cls,{},{table.unpack(kw,1,size)})
      if ok then return result end
      if not (type(result)=="table" and result.python and P.matches(result,B.TypeError)) then error(result,0) end
    end
    return call(cls)
  end
  program.runTests=nativeMethod(function(a,k)
    local self=bindOptions(a,k,"self",1).self
    local runner=get(self,"testRunner")
    if runner==N then runner=G.TextTestRunner end
    if P.kind(runner)=="class" then runner=makeRunner(runner,self) end
    local result=method(runner,"run",get(self,"test"))
    set(self,"result",result)
    if P.truth(get(self,"exit")) then
      if get(result,"testsRun")==0 and not P.truth(get(result,"skipped")) then raiseConstructed(P,H,B.SystemExit,5) end
      raiseConstructed(P,H,B.SystemExit,P.truth(method(result,"wasSuccessful")) and 0 or 1)
    end
    return N
  end)
  program.__init__=nativeMethod(function(a,k)
    local args="self module defaultTest argv testRunner testLoader exit verbosity failfast catchbreak buffer warnings tb_locals durations"
    local o=bindOptions(a,k,args,1)
    local self=o.self
    local argv=o.argv
    if argv==nil or argv==N then argv=get(sys,"argv") end
    local mod=H.optional(o.module,"__main__")
    if type(mod)=="string" then mod=P.import_module(mod,0) end
    set(self,"module",mod)
    set(self,"testLoader",H.optional(o.testLoader,G.defaultTestLoader))
    set(self,"exit",H.optional(o.exit,true))
    set(self,"verbosity",H.optional(o.verbosity,1))
    set(self,"tb_locals",H.optional(o.tb_locals,false))
    for key in ("defaultTest testRunner failfast catchbreak buffer warnings durations"):gmatch("%S+") do
      set(self,key,H.optional(o[key],N))
    end
    if get(self,"warnings")==N and not P.truth(get(sys,"warnoptions")) then set(self,"warnings","default") end
    method(self,"parseArgs",argv)
    method(self,"runTests")
    return N
  end)
end
return M
