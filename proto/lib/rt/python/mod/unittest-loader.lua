-- SPDX-License-Identifier: MIT
-- unittest installs test discovery and the default loader during import.
local M = {}

function M.install(P, G, H, bindOptions, methods, full)
  local B,N,nativeMethod=P.builtins,P.none,P.native_method
  local call,method=H.call,H.method
  methods.testMethodPrefix,methods.testNamePatterns,methods.suiteClass="test",N,G.TestSuite
  methods.sortTestMethodsUsing=P.native(function(a,k)
    local o=bindOptions(a,k,"x y",2)
    if o.x==o.y then return 0 end
    return o.x<o.y and -1 or 1
  end)
  local function abstract(c)
    return c.meta and c.meta~=B.type and method(P.import_module("inspect",0),"isabstract",c)
  end
  local function suite(loader,tests) return call(P.attr(loader,"suiteClass"),P.list(tests)) end
  local function failed(loader,key,e,context,importing)
    if not P.is_exception(e) or not P.matches(e,B.Exception) then error(e,0) end
    if not importing or not P.matches(e,G.SkipTest) then
      local msg=context.."\n"..P.show(e)
      method(P.attr(loader,"errors"),"append",msg)
      if importing then e=call(B.ImportError,msg) end
    end
    local ns={__module__="unittest.loader"}
    ns[key]=nativeMethod(function() P.raise(e) end)
    return suite(loader,{call(P.class("_FailedTest",{G.TestCase},ns),key)})
  end
  local function failed_import(loader,key,e)
    return failed(loader,key,e,"Failed to import test module: "..key,true)
  end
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
    local compare=P.attr(o.self,"sortTestMethodsUsing")
    if compare~=N then
      local key=method(P.import_module("functools",0),"cmp_to_key",compare)
      return P.call(B.sorted,{P.list(keys)},{{"key",key}})
    end
    return P.list(keys)
  end)
  methods.loadTestsFromTestCase=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self testCaseClass",2)
    local c,tests=o.testCaseClass,{}
    if P.issubclass(c,G.TestSuite) then P.fail("TypeError","Test cases must not derive from TestSuite") end
    if c==G.TestCase or c==G.FunctionTestCase or abstract(c) then return suite(o.self,tests) end
    for key in P.iter(method(a[1],"getTestCaseNames",c)) do tests[#tests+1]=call(c,key) end
    if #tests==0 and call(B.hasattr,c,"runTest") then tests[1]=call(c,"runTest") end
    return suite(a[1],tests)
  end)
  methods.loadTestsFromModule=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self module pattern",2,2)
    local tests={}
    for key in P.iter(call(B.dir,o.module)) do
      local c=P.attr(o.module,key)
      if P.kind(c)=="class" and c~=G.TestCase and c~=G.FunctionTestCase and P.issubclass(c,G.TestCase) and not abstract(c) then
        tests[#tests+1]=method(a[1],"loadTestsFromTestCase",c)
      end
    end
    local out=suite(a[1],tests)
    local hook=H.get(o.module,"load_tests")
    if hook~=N then
      local ok,result=pcall(call,hook,a[1],out,H.optional(o.pattern,N))
      if ok then return result end
      return failed(a[1],P.attr(o.module,"__name__"),result,"Failed to call load_tests:")
    end
    return out
  end)
  methods.loadTestsFromName=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self name module",2)
    local obj,owner=o.module
    local parts=H.array(method(o.name,"split","."))
    local importError
    local i=1
    if obj==nil or obj==N then
      if o.name=="" then P.fail("ValueError","Empty module name") end
      i=#parts
      while i>0 do
        local candidate=table.concat(parts,".",1,i)
        local ok,value=pcall(P.import_module,candidate,0)
        if ok then
          obj=value
          break
        end
        if not P.is_exception(value) or not P.matches(value,B.ImportError) then error(value,0) end
        -- Preserve import errors from dependencies inside a module.
        local missing=H.get(value,"name")
        if type(missing)=="string" and (candidate.."."):sub(1,#missing+1)~=missing.."." then error(value,0) end
        if i==1 then return failed_import(a[1],parts[i],value) end
        importError=value
        i=i-1
      end
      i=i+1
    end
    for j=i,#parts do
      local key=parts[j]
      local ok,value=pcall(P.attr,obj,key)
      if not ok then
        if not P.is_exception(value) or not P.matches(value,B.AttributeError) then error(value,0) end
        if importError and call(B.hasattr,obj,"__path__") then return failed_import(a[1],key,importError) end
        return failed(a[1],key,value,"Failed to access attribute:")
      end
      owner,obj=obj,value
      importError=nil
    end
    if P.kind(obj)=="class" and P.issubclass(obj,G.TestCase) then return method(a[1],"loadTestsFromTestCase",obj) end
    if P.kind(obj)=="instance" and obj.module_name then return method(o.self,"loadTestsFromModule",obj) end
    if P.kind(owner)=="class" and P.issubclass(owner,G.TestCase) and P.kind(obj)=="function" then
      local key=parts[#parts]
      local raw=method(P.import_module("inspect",0),"getattr_static",owner,key)
      if not P.isinstance(raw,B.staticmethod) then
        if abstract(owner) then P.fail("TypeError","Cannot instantiate abstract test case "..owner.name) end
        return suite(o.self,{call(owner,key)})
      end
    end
    if P.isinstance(obj,G.TestSuite) then return obj end
    if call(B.callable,obj) then
      local v=call(obj)
      if P.isinstance(v,G.TestSuite) then return v end
      if P.isinstance(v,G.TestCase) then return suite(o.self,{v}) end
    end
    P.fail("TypeError","Cannot make a test from: "..P.repr(obj))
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
            tests[#tests+1]=failed_import(a[1],prefix..leaf,module)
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
