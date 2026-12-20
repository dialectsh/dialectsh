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
    x.descriptions=H.enabled(o.descriptions)
    x.verbosity=P.index(H.optional(o.verbosity,1))
    x.failfast=o.failfast~=nil and P.truth(o.failfast)
    x.resultclass=H.optional(o.resultclass,N)
    if x.resultclass==N then x.resultclass=G.TextTestResult end
    return N
  end)
  methods.run=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self test",2)
    local x=a[1].attrs
    local r=call(x.resultclass,x.stream,x.descriptions,x.verbosity)
    r.attrs.failfast=x.failfast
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
  local program={}
  G.TestProgram=H.class("TestProgram",program)
  G.main=G.TestProgram
  program.__init__=nativeMethod(function(a,k)
    local args="self module defaultTest argv testRunner testLoader exit verbosity failfast catchbreak buffer warnings tb_locals durations"
    local o=bindOptions(a,k,args,1)
    local loader=H.optional(o.testLoader,G.defaultTestLoader)
    local mod=H.optional(o.module,"__main__")
    local exit=H.enabled(o.exit)
    local argv=o.argv
    if argv==nil or argv==N then argv=P.attr(sys,"argv") end
    local v=P.index(H.optional(o.verbosity,1))
    local ff=o.failfast~=nil and P.truth(o.failfast)
    local names,patterns,options={},{},{}
    local discover=false
    local flags={["-s"]="start",["-p"]="pattern",["-t"]="top"}
    local tokens=H.array(argv)
    local i=2
    local function invalid() raiseConstructed(P,H,B.SystemExit,2) end
    while i<=#tokens do
      local arg=tokens[i]
      if type(arg)~="string" then P.fail("TypeError") end
      if arg=="-v" or arg=="--verbose" then v=2
      elseif arg=="-q" or arg=="--quiet" then v=0
      elseif arg=="-f" or arg=="--failfast" then ff=true
      elseif arg=="discover" and mod==N and #names==0 then discover=true
      elseif arg:sub(1,2)=="-k" then
        local pat=arg:sub(3)
        if pat=="" then
          i=i+1
          pat=tokens[i]
        end
        if not pat then invalid() end
        patterns[#patterns+1]=pat:find("*",1,true) and pat or "*"..pat.."*"
      elseif discover and flags[arg] then
        i=i+1
        if not tokens[i] then invalid() end
        options[flags[arg]]=tokens[i]
      elseif arg:sub(1,1)=="-" then invalid()
      else names[#names+1]=arg:gsub("%.py$",""):gsub("^%./",""):gsub("/",".") end
      i=i+1
    end
    if type(mod)=="string" then mod=P.import_module(mod,0) end
    if #patterns>0 then P.setattr(loader,"testNamePatterns",P.list(patterns)) end
    local test
    if discover or mod==N and #names==0 then
      test=method(loader,"discover",options.start or names[1] or ".",options.pattern or names[2] or "test*.py",options.top or names[3] or N)
    elseif #names>0 then test=method(loader,"loadTestsFromNames",P.list(names),mod)
    elseif o.defaultTest~=nil and o.defaultTest~=N then
      test=method(loader,type(o.defaultTest)=="string" and "loadTestsFromName" or "loadTestsFromNames",o.defaultTest,mod)
    else test=method(loader,"loadTestsFromModule",mod) end
    local runner=o.testRunner
    if runner==nil or runner==N then runner=G.TextTestRunner end
    if P.kind(runner)=="class" then runner=P.call(runner,{},{{"verbosity",v},{"failfast",ff}}) end
    local result=method(runner,"run",test)
    a[1].attrs.result,a[1].attrs.test=result,test
    if exit then
      if result.attrs.testsRun==0 and count(result,"skipped")==0 then raiseConstructed(P,H,B.SystemExit,5) end
      raiseConstructed(P,H,B.SystemExit,method(result,"wasSuccessful") and 0 or 1)
    end
    return N
  end)
end
return M
