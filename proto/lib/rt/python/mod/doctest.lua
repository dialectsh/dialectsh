-- SPDX-License-Identifier: MIT
-- Python imports doctest for example discovery and execution.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N,call,method = P.builtins,P.none,H.call,H.method
  local U = P.import_module("unittest",0)
  local named = P.attr(P.import_module("collections",0),"namedtuple")
  G.TestResults = call(named,"TestResults","failed attempted")
  G.IGNORE_EXCEPTION_DETAIL = 32
  G.ELLIPSIS,G.NORMALIZE_WHITESPACE,G.SKIP = 8,4,16
  local function matches(actual,want,flags)
    if flags & 4 ~= 0 then
      actual = method(" ","join",method(actual,"split"))
      want = method(" ","join",method(want,"split"))
    end
    if flags & 8 ~= 0 then
      local pattern = want:gsub("([^%w])","%%%1"):gsub("%%%.%%%.%%%.",".*")
      return actual:match("^"..pattern.."$") ~= nil
    end
    return actual == want
  end
  local function example(source,globals)
    local sys = P.import_module("sys",0)
    local out = call(P.attr(P.import_module("io",0),"StringIO"))
    local saved = P.attr(sys,"stdout")
    local restore <close> = setmetatable({},{__close=function() P.setattr(sys,"stdout",saved) end})
    P.setattr(sys,"stdout",out)
    local ok,unit = pcall(call,B.compile,source,"<doctest>","eval")
    if ok then
      local result = call(B.eval,unit,globals)
      if result ~= N then call(B.print,P.repr(result)) end
    elseif P.is_exception(unit) and P.matches(unit,B.SyntaxError) then
      call(B.exec,source,globals)
    else error(unit,0) end
    return method(out,"getvalue")
  end
  local function run(test,flags)
    if not P.isinstance(test,G.DocTest) then P.fail("TypeError", P.must_be("test","a DocTest",test)) end
    flags = P.index(flags)
    local globals = method(test.attrs.globs,"copy")
    local failed,total = 0,0
    local source,want,indent
    local function finish()
      if source and flags & G.SKIP==0 and not source:match("#%s*doctest:%s*%+SKIP") then
        total = total+1
        local ok,result = P.pcall(example,source,globals)
        if not ok and not P.is_exception(result) then error(result,0) end
        if not ok and want:match("^Traceback %(most recent call last%):") then
          want = want:match("([^\n]+)\n$") or want
          local message = P.show(result)
          result = P.typeof(result).name
          if flags & G.IGNORE_EXCEPTION_DETAIL ~= 0 then want = want:match("^[^:]+")
          elseif message~="" then result = result..": "..message end
          ok = true
        end
        if not ok or not matches(result,want,flags) then
          failed = failed+1
          call(B.print,"Failed example:",source,"Expected:",want,"Got:",ok and result or P.show(result))
        end
      end
      source = nil
    end
    for line in (test.attrs.docstring.."\n"):gmatch("([^\n]*)\n") do
      local space,cmd = line:match("^(%s*)>>> (.*)")
      if space then
        finish()
        source,want,indent = cmd,"",#space
      elseif line:match("^%s*$") then finish()
      elseif source then
        line = line:sub(indent+1)
        if (line=="..." or line:sub(1,4) == "... ") and want == "" then source = source.."\n"..line:sub(5)
        else want = want..(line=="<BLANKLINE>" and "" or line).."\n" end
      end
    end
    finish()
    return failed,total
  end
  G.DocTest = H.class("DocTest",{})
  local function record(doc,globals,name)
    local t = P.instance(G.DocTest)
    t.attrs.docstring,t.attrs.globs,t.attrs.name = doc,globals,name
    return t
  end
  local function find(obj,globals)
    local tests,seen = {},{}
    local function visit(x,name)
      if seen[x] or type(name)~="string" then return end
      seen[x] = true
      local doc = H.get(x,"__doc__")
      if type(doc)=="string" and doc:find(">>> ",1,true) then tests[#tests+1] = record(doc,globals,name) end
      if x == obj or P.kind(x)=="class" then
        local d = H.get(x,"__dict__")
        if d ~= N then
          for _,k in ipairs(H.array(d)) do
            local v = P.get(d,k)
            if type(k)=="string" and (P.kind(v)=="class" or P.kind(v)=="function") and H.get(v,"__module__")==P.lookup(globals,"__name__") then
              visit(v,name.."."..k)
            end
          end
        end
      end
    end
    visit(obj,H.get(obj,"__name__"))
    return P.list(tests)
  end
  G.DocTestFinder = H.class("DocTestFinder",{find=P.native_method(function(a)
    if #a<2 then P.bad_call(a, nil, 2) end
    return find(a[2],type(a[2])=="table" and a[2].attributes or P.current_context().globals)
  end)})
  local function discover(obj,o)
    if obj == nil or obj == N then obj = P.import_module(P.lookup(P.current_context().globals,"__name__"),0)
    elseif type(obj)=="string" then obj = P.import_module(obj,0) end
    if o.test_finder and o.test_finder~=N then return H.array(method(o.test_finder,"find",obj)) end
    local globals = o.globs
    if globals==nil or globals==N then globals = P.attr(obj,"__dict__") end
    if P.kind(globals)~="dict" then P.fail("TypeError", P.must_be("globs","a dict",globals)) end
    return H.array(find(obj,globals))
  end
  local function suite(tests,o)
    local result = call(P.attr(U,"TestSuite"))
    for _,test in ipairs(tests) do
      local cls = P.class("DocTestCase",{P.attr(U,"TestCase")},{__module__="doctest",runTest=P.native_method(function()
        if o.setUp and o.setUp~=N then call(o.setUp,test) end
        local cleanup <close> = setmetatable({},{__close=function()
          if o.tearDown and o.tearDown~=N then call(o.tearDown,test) end
        end})
        if run(test,H.optional(o.optionflags,0))>0 then P.fail("AssertionError",test.attrs.name) end
        return N
      end)})
      method(result,"addTest",call(cls))
    end
    return result
  end
  G.DocTestSuite = P.native(function(a,k)
    local o = H.options(k)
    if #a>1 or (#a==1 and o.module~=nil) then P.bad_keyword("module",true) end
    return suite(discover(H.optional(a[1],o.module),o),o)
  end)
  G.DocFileSuite = P.native(function(a,k)
    local o,tests = H.options(k),{}
    for _,path in ipairs(a) do
      if type(path)~="string" then P.fail("TypeError", P.must_be("a path","str",path)) end
    end
    local relative = H.enabled(o.module_relative)
    for _,path in ipairs(a) do
      if relative then
        local file = P.lookup(P.current_context().globals,"__file__") or ""
        if type(file)~="string" then P.fail("ValueError", "Can't resolve paths relative to the module") end
        path = (file:match("^.*/") or "")..path
      end
      local f = call(B.open,path)
      local close <close> = setmetatable({},{__close=function() method(f,"close") end})
      tests[#tests+1] = record(method(f,"read"),o.globs or P.dict(),path)
    end
    return suite(tests,o)
  end)
  G.testmod = P.native(function(a,k)
    local o,failed,total = H.options(k),0,0
    if #a>1 or (#a==1 and o.m~=nil) then P.bad_keyword("m",true) end
    for _,test in ipairs(discover(H.optional(a[1],o.m),o)) do
      local f,t = run(test,H.optional(o.optionflags,0))
      failed,total = failed+f,total+t
    end
    return call(G.TestResults,failed,total)
  end)
end
return M
