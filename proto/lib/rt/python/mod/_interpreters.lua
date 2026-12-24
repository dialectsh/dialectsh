-- SPDX-License-Identifier: MIT
-- Synchronous child runtimes. Only immutable values cross the Python boundary.
local M = {}
function M.init(P,G)
  local H = R.need("python/stdlib")(P)
  local check = R.need("python/mod/native-helpers").checkPositional
  local B,N = P.builtins,P.none
  local group = P.interpreters or {last=0,[0]={running=true}}
  P.interpreters = group
  local current = P.interpreter_id or 0
  G.InterpreterError = P.class("InterpreterError",{B.Exception},{__module__="interpreters"})
  G.InterpreterNotFoundError = P.class("InterpreterNotFoundError",{G.InterpreterError},{__module__="interpreters"})
  G.NotShareableError = P.class("NotShareableError",{B.ValueError},{__module__="interpreters"})
  G.WHENCE_UNKNOWN,G.WHENCE_RUNTIME,G.WHENCE_LEGACY_CAPI = 0,1,2
  G.WHENCE_CAPI,G.WHENCE_XI,G.WHENCE_STDLIB = 3,4,5
  local function fail(cls,msg) P.raise(P.make_exception(cls,{msg})) end
  local function lookup(value)
    local id = P.index(value)
    if id<0 then P.fail("ValueError", "interpreter ID must be a non-negative int, got "..id) end
    if not group[id] then fail(G.InterpreterNotFoundError,"unrecognized interpreter ID "..id) end
    return group[id],id
  end
  local function info(id) return P.tuple({id,id==0 and 1 or 5}) end
  G.get_current = P.native(function(a,k) check(P,a,k,0); return info(current) end)
  G.get_main = P.native(function(a,k) check(P,a,k,0); return info(0) end)
  G.list_all = P.native(function(a,k)
    check(P,a,k,0)
    local result = {}
    for id=0,group.last do if group[id] then result[#result+1]=info(id) end end
    return P.list(result)
  end)
  G.is_running = P.native(function(a,k)
    check(P,a,k,1)
    return lookup(a[1]).running
  end)
  G.create = P.native(function(a,k)
    if #k>0 or #a>1 then P.bad_call(a, k, 0, 1) end
    if a[1]~=nil and a[1]~=N and a[1]~="isolated" then
      P.fail("NotImplementedError", "only isolated interpreters are supported")
    end
    if group.closing then fail(G.InterpreterError,"interpreter is shutting down") end
    local child,globals = R.need("python").new_state(P.shell,{},P)
    local id = group.last+1
    group.last = id
    child.interpreters,child.interpreter_id = group,id
    child.argv,child.filename = {""},"<string>"
    group[id] = {state=child,globals=globals,running=false}
    return id
  end)
  local function dispose(entry)
    local child = entry.state
    entry.running = true
    if child.run_exit then child.run_exit() end
    child.finish_generators()
    child.detach_generators()
    if child.restore_signals then child.restore_signals() end
    if child.close_files then child.close_files() end
  end
  if current==0 then
    function P.close_interpreters()
      group.closing=true
      for id=group.last,1,-1 do
        if group[id] then dispose(group[id]); group[id]=nil end
      end
    end
  end
  G.destroy = P.native(function(a,k)
    check(P,a,k,1)
    local entry,id = lookup(a[1])
    if entry.running then fail(G.InterpreterError,"interpreter already running") end
    dispose(entry)
    group[id]=nil
    return N
  end)
  local function copy(child,value)
    if value==N then return child.none end
    local kind = P.kind(value)
    if type(value)=="boolean" or type(value)=="number" or type(value)=="string" then return value end
    if kind=="bytes" then return child.bytes(value.raw) end
    if kind=="tuple" then
      local items = {}
      for i=1,value.n do items[i]=copy(child,value.data[i]) end
      return child.tuple(items)
    end
    if P.ints.isint(value) then P.fail("OverflowError","try sending as bytes") end
    fail(G.NotShareableError,P.repr(value).." does not support cross-interpreter data")
  end
  local function describe(child,err)
    local cls = child.typeof(err)
    local ns = P.attr(P.import_module("types",0),"SimpleNamespace")
    local name,msg = cls.name,child.show(err)
    local origin = child.attr(cls,"__module__")
    local ty = P.call(ns,{},{{"__name__",name},{"__qualname__",name},{"__module__",origin}})
    return P.call(ns,{},{{"type",ty},{"msg",msg},{"formatted",name..": "..msg},{"errdisplay",child.diagnostic(err)}})
  end
  G.run_string = P.native(function(a,k)
    local v=P.bind_slots(a,k,3,{id=1,script=2,shared=3})
    if type(v[2])~="string" or v[1]==nil then
      P.fail("TypeError",
        v[1]==nil and "run_string() missing required argument 'id' (pos 1)" or P.must_be("run_string() argument 2","a string",v[2]))
    end
    local entry = lookup(v[1])
    if entry.running then fail(G.InterpreterError,"interpreter already running") end
    local child,globals = entry.state,entry.globals
    local shared = v[3]
    if shared~=nil and shared~=N then
      if P.kind(shared)~="dict" then
        P.fail("TypeError", P.must_be("run_string() argument 'shared'","dict",shared))
      end
      local items = {}
      for key in P.iter(shared) do
        if type(key)~="string" then
          P.fail("TypeError", "a key of shared must be a string, not "..P.type_name(key))
        end
        items[#items+1]={key,copy(child,P.lookup(shared,key))}
      end
      for _,item in ipairs(items) do child.set(globals,item[1],item[2]) end
    end
    entry.running = true
    local guard <close> = setmetatable({},{__close=function() entry.running=false end})
    local ok,err = child.pcall(function()
      local code = child.compile_source(v[2],"<string>","exec",false,0)
      child.run_unit(code.init,globals,globals,"<string>",nil,code)
    end)
    if ok then return N end
    if not child.is_exception(err) then error(err,0) end
    return describe(child,err)
  end)
end
return M
