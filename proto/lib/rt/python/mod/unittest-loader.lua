-- SPDX-License-Identifier: MIT
-- unittest installs test discovery and the default loader during import.
local M = {}

function M.install(P, G, H, bindOptions, methods, full)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local call,method=H.call,H.method
  methods.testMethodPrefix,methods.testNamePatterns,methods.suiteClass="test",N,G.TestSuite
  local function suite(loader,tests) return call(P.attr(loader,"suiteClass"),P.list(tests)) end
  local function matches(id,patterns)
    if patterns==N then return true end
    for pattern in P.iter(patterns) do
      if method(P.import_module("fnmatch",0),"fnmatchcase",id,pattern) then return true end
    end
    return false
  end
  methods.getTestCaseNames=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self testCaseClass",2)
    local c,keys=o.testCaseClass,{}
    local prefix,patterns=P.attr(a[1],"testMethodPrefix"),P.attr(a[1],"testNamePatterns")
    for key in P.iter(call(B.dir,c)) do
      if method(key,"startswith",prefix) and call(B.callable,P.attr(c,key)) and matches(full(c).."."..key,patterns) then
        keys[#keys+1]=key
      end
    end
    table.sort(keys)
    return P.list(keys)
  end)
  methods.loadTestsFromTestCase=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self testCaseClass",2)
    local c,tests=o.testCaseClass,{}
    for key in P.iter(method(a[1],"getTestCaseNames",c)) do tests[#tests+1]=call(c,key) end
    if #tests==0 and call(B.hasattr,c,"runTest") then tests[1]=call(c,"runTest") end
    return suite(a[1],tests)
  end)
  methods.loadTestsFromModule=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self module pattern",2,2)
    local tests={}
    for key in P.iter(call(B.dir,o.module)) do
      local c=P.attr(o.module,key)
      if P.kind(c)=="class" and c~=G.TestCase and P.issubclass(c,G.TestCase) then
        tests[#tests+1]=method(a[1],"loadTestsFromTestCase",c)
      end
    end
    local out=suite(a[1],tests)
    local hook=H.get(o.module,"load_tests")
    if hook~=N then return call(hook,a[1],out,H.optional(o.pattern,N)) end
    return out
  end)
  methods.loadTestsFromName=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self name module",2)
    local obj,owner=o.module
    local parts={}
    for part in o.name:gmatch("[^.]+") do parts[#parts+1]=part end
    local i=1
    if obj==nil or obj==N then
      i=#parts
      while i>0 do
        local ok,value=pcall(P.import_module,table.concat(parts,".",1,i),0)
        if ok then
          obj=value
          break
        end
        if i==1 or not P.is_exception(value) or not P.matches(value,B.ModuleNotFoundError) then error(value,0) end
        i=i-1
      end
      i=i+1
    end
    for j=i,#parts do owner,obj=obj,P.attr(obj,parts[j]) end
    if P.kind(obj)=="class" and P.issubclass(obj,G.TestCase) then return method(a[1],"loadTestsFromTestCase",obj) end
    if P.kind(owner)=="class" and P.issubclass(owner,G.TestCase) then return suite(a[1],{call(owner,parts[#parts])}) end
    if P.isinstance(obj,G.TestSuite) then return obj end
    if call(B.callable,obj) then
      local v=call(obj)
      if P.isinstance(v,G.TestSuite) then return v end
      return suite(a[1],{v})
    end
    return method(a[1],"loadTestsFromModule",obj)
  end)
  methods.loadTestsFromNames=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self names module",2)
    local tests={}
    for key in P.iter(o.names) do tests[#tests+1]=method(a[1],"loadTestsFromName",key,H.optional(o.module,N)) end
    return suite(a[1],tests)
  end)
  methods.__init__=nativeMethod(function(a,k)
    bindOptions(a,k,"self",1)
    a[1].attrs.errors=P.list({})
    return N
  end)
  local function failed_import(loader,key,e)
    if not P.is_exception(e) or P.matches(e,B.KeyboardInterrupt) then error(e,0) end
    if not P.matches(e,G.SkipTest) then
      local msg="Failed to import test module: "..key.."\n"..P.show(e)
      method(P.attr(loader,"errors"),"append",msg)
      e=call(B.ImportError,msg)
    end
    local ns={__module__="unittest.loader"}
    ns[key]=nativeMethod(function() P.raise(e) end)
    return call(P.class("_FailedTest",{G.TestCase},ns),key)
  end
  methods.discover=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self start_dir pattern top_level_dir",2)
    local os=P.import_module("os",0)
    local path=P.attr(os,"path")
    local pattern=H.optional(o.pattern,"test*.py")
    if type(pattern)~="string" then P.fail("TypeError") end
    local start=method(path,"abspath",o.start_dir)
    local top=o.top_level_dir
    top=(top==nil or top==N) and start or method(path,"abspath",top)
    if not method(path,"isdir",start) then P.fail("ImportError","Start directory is not importable: "..start) end
    local tests={}
    local function scan(dir,prefix)
      local files=H.array(method(os,"listdir",dir))
      table.sort(files)
      for _,f in ipairs(files) do
        local leaf=f:match("^([%a_][%w_]*)%.py$")
        local file=method(path,"join",dir,f)
        if leaf and method(P.import_module("fnmatch",0),"fnmatch",f,pattern) then
          local ok,module=pcall(P.import_module,prefix..leaf,0)
          if ok then
            tests[#tests+1]=P.call(P.attr(a[1],"loadTestsFromModule"),{module},{{"pattern",pattern}})
          else
            tests[#tests+1]=suite(a[1],{failed_import(a[1],prefix..leaf,module)})
          end
        elseif f:match("^[%a_][%w_]*$") and method(path,"isfile",file.."/__init__.py") then
          scan(file,prefix..f..".")
        end
      end
    end
    if not P.contains(P.path,top) then method(P.path,"insert",0,top) end
    scan(start,start==top and "" or start:sub(#top+2):gsub("/",".")..".")
    return suite(a[1],tests)
  end)
  G.defaultTestLoader=call(G.TestLoader)
end
return M
