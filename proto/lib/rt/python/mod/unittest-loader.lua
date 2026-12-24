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
  methods._get_module_from_name=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self name",2)
    return P.import_module(o.name,0)
  end)
  methods._top_level_dir=N
  methods._get_name_from_path=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self path",2)
    local path=P.attr(P.import_module("os",0),"path")
    local rel=method(path,"relpath",o.path,P.attr(o.self,"_top_level_dir"))
    if rel==".." or rel:match("^%.%./") then P.fail("AssertionError","Path must be within the project") end
    return (rel:gsub("%.py$",""):gsub("/","."))
  end)
  methods._match_path=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self path full_path pattern",4)
    return method(P.import_module("fnmatch",0),"fnmatch",o.path,o.pattern)
  end)
  methods._find_tests=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self start_dir pattern",3)
    local os=P.import_module("os",0)
    local path=P.attr(os,"path")
    local loader,tests=o.self,{}
    loader.loading=loader.loading or {}
    local function load(file,package)
      local name=method(loader,"_get_name_from_path",file)
      if name=="." or loader.loading[name] then return true end
      local ok,module=pcall(method,loader,"_get_module_from_name",name)
      if not ok then
        tests[#tests+1]=failed_import(loader,name,module)
        return false
      end
      local hook=package and H.get(module,"load_tests")~=N
      local loadTests=P.attr(loader,"loadTestsFromModule")
      if package then loader.loading[name]=true end
      local success,result=pcall(P.call,loadTests,{module},{{"pattern",o.pattern}})
      loader.loading[name]=nil
      if not success then error(result,0) end
      tests[#tests+1]=result
      return not hook
    end
    local function scan(dir)
      if not load(dir,true) then return end
      local files=H.array(method(os,"listdir",dir))
      table.sort(files)
      for _,f in ipairs(files) do
        local file=method(path,"join",dir,f)
        if method(path,"isfile",file) then
          if f:match("^[%a_][%w_]*%.py$") and P.truth(method(loader,"_match_path",f,file,o.pattern)) then
            load(file,false)
          end
        elseif method(path,"isdir",file) and method(path,"isfile",file.."/__init__.py") then
          scan(file)
        end
      end
    end
    scan(o.start_dir)
    return call(B.iter,P.list(tests))
  end)
  methods.discover=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self start_dir pattern top_level_dir",2)
    local path=P.attr(P.import_module("os",0),"path")
    local pattern=H.optional(o.pattern,"test*.py")
    if type(pattern)~="string" then P.fail("TypeError", P.must_be("pattern","str",pattern)) end
    local start=method(path,"abspath",o.start_dir)
    local previous=P.attr(o.self,"_top_level_dir")
    local top=H.optional(o.top_level_dir,N)
    if top==N then top=previous end
    local implicit=top==N
    top=implicit and start or method(path,"abspath",top)
    local function set_top(dir)
      if not P.contains(P.path,dir) then method(P.path,"insert",0,dir) end
      P.write_attribute(o.self,"_top_level_dir",dir)
    end
    set_top(top)
    local function invalid() P.fail("ImportError","Start directory is not importable: "..P.repr(o.start_dir)) end
    if method(path,"isdir",start) then
      if start~=top and not method(path,"isfile",start.."/__init__.py") then invalid() end
    else
      local ok,module=pcall(P.import_module,o.start_dir,0)
      if not ok then
        if P.is_exception(module) and P.matches(module,B.ImportError) then invalid() end
        error(module,0)
      end
      local file=H.get(module,"__file__")
      if file==N then P.fail("TypeError","Can not use builtin modules as dotted module names") end
      start=method(path,"dirname",method(path,"abspath",file))
      if implicit then
        method(P.path,"remove",top)
        top=start
        if not file:match("/__init__%.py$") then top=method(path,"join",top,".") end
        for _ in o.start_dir:gmatch("[^.]+") do top=method(path,"dirname",top) end
        set_top(top)
      end
    end
    local tests=H.array(method(o.self,"_find_tests",start,pattern))
    P.write_attribute(o.self,"_top_level_dir",previous)
    return suite(o.self,tests)
  end)
  G.defaultTestLoader=call(G.TestLoader)
end
return M
