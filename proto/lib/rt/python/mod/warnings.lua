-- SPDX-License-Identifier: MIT
-- Python imports warnings for warning filters and reporting.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local sys = P.import_module("sys",0)
  local filters,seen,log = P.list({}),{},nil
  G.filters=filters
  local nativeMethod = P.native_method
  G.WarningMessage = H.class("WarningMessage",{})
  local function add(action,category,line,append,message,module)
    if action == "all" then action = "always" end
    local entry = {action=action,category=category or B.Warning,line=line or 0}
    if message and message ~= "" or module and module ~= "" then
      local re = P.import_module("re",0)
      if message and message ~= "" then entry.message = H.method(re,"compile",message,P.attr(re,"I")) end
      if module and module ~= "" then entry.module = H.method(re,"compile",module) end
    end
    local rule=P.tuple({entry.action,entry.message or N,entry.category,entry.module or N,entry.line})
    H.method(filters,"insert",P.truth(H.optional(append,false)) and P.length(filters) or 0,rule)
    seen = {}
    return N
  end
  add("ignore",B.ResourceWarning)
  G.simplefilter = P.native(function(a,k)
    local o = H.options(k)
    return add(a[1] or o.action,a[2] or o.category,a[3] or o.lineno,a[4] or o.append)
  end)
  G.filterwarnings = P.native(function(a,k)
    local o = H.options(k)
    return add(a[1] or o.action,a[3] or o.category,a[5] or o.lineno,a[6] or o.append,a[2] or o.message,a[4] or o.module)
  end)
  G.resetwarnings = P.native(function()
    H.method(filters,"clear")
    seen={}
    return N
  end)
  G.catch_warnings = H.class("catch_warnings",{
    __init__=nativeMethod(function(a,k)
      a[1].opts = H.options(k)
      return N
    end),
    __enter__=nativeMethod(function(a)
      P.flush_gc_warnings()
      local ctx,o = a[1],a[1].opts
      ctx.restore = function() filters,G.filters,log = ctx.filters,ctx.filters,ctx.log end
      ctx.filters,ctx.log = filters,log
      filters,seen = H.call(B.list,filters),{}
      G.filters=filters
      if o.action and o.action ~= N then add(o.action,o.category,o.lineno,o.append) end
      if not P.truth(H.optional(o.record,false)) then return N end
      log = P.list({})
      return log
    end),
    __exit__=nativeMethod(function(a)
      P.flush_gc_warnings()
      a[1].restore()
      seen = {}
      return N
    end)
  })
  local function emit(msg,cat,file,line,module,source,code)
    if P.isinstance(msg,B.Warning) then cat = P.typeof(msg)
    else
      if not cat or cat == N then cat = B.UserWarning end
      if not P.issubclass(cat,B.Warning) then
        P.fail("TypeError",
          "category must be a Warning subclass, not "..P.repr(P.kind(cat)=="class" and cat.name or P.type_name(cat)))
      end
      msg = H.call(cat,msg)
    end
    local text = P.show(msg)
    local action = "default"
    for item in P.iter(filters) do
      if P.kind(item)~="tuple" or item.n~=5 then P.fail("ValueError","invalid warning filter") end
      local act,message,category,mod,number=table.unpack(item.data)
      local rule={action=act,message=message~=N and message,category=category,module=mod~=N and mod,line=number}
      if P.issubclass(cat,rule.category) and (rule.line == 0 or line == rule.line)
        and (not rule.message or H.method(rule.message,"match",text) ~= N)
        and (not rule.module or H.method(rule.module,"match",module) ~= N) then
        action = rule.action
        break
      end
    end
    if action == "error" then P.raise(msg) end
    if action == "ignore" then return N end
    local id = cat.name.."\0"..text
    if action ~= "once" then id = id.."\0"..file end
    if action == "default" then id = id.."\0"..line end
    if action ~= "always" and seen[id] then return N end
    seen[id] = true
    if log then
      local item = P.instance(G.WarningMessage)
      item.attrs.message,item.attrs.category = msg,cat
      item.attrs.filename,item.attrs.lineno = file,line
      item.attrs.file,item.attrs.line,item.attrs.source = N,N,source or N
      H.method(log,"append",item)
    else
      local source = code and file:sub(1,1) ~= "<" and P.source_line(code,line)
      local output = file..":"..line..": "..cat.name..": "..text.."\n"
      if source and source ~= "" then output = output.."  "..source.."\n" end
      local capture=P.logging_capture
      if capture and capture~=N then return H.call(capture,output) end
      H.method(P.attr(sys,"stderr"),"write",output)
    end
    return N
  end
  G.warn = P.native(function(a,k)
    local o = H.options(k)
    local f = P.current_frame()
    for i=2,a[3] or o.stacklevel or 1 do f = f.parent or f end
    local module = P.lookup(f.context.globals,"__name__") or "__main__"
    return emit(a[1] or o.message,a[2] or o.category,f.code.filename,f.line,module,o.source,f.code)
  end)
  G.warn_explicit = P.native(function(a,k)
    local o = H.options(k)
    for i,key in ipairs({"message","category","filename","lineno","module","registry","module_globals","source"}) do
      if a[i] ~= nil then
        if o[key] ~= nil then P.bad_keyword(key,true) end
        o[key] = a[i]
      elseif i <= 4 and o[key] == nil then
        P.missing_arguments(o,{"message","category","filename","lineno"},4)
      end
    end
    local module = o.module
    if not module or module == N then module = o.filename:gsub("%.py$","") end
    return emit(o.message,o.category,o.filename,o.lineno,module,o.source)
  end)
  for _,cat in ipairs({B.PendingDeprecationWarning,B.ImportWarning,B.ResourceWarning}) do add("ignore",cat) end
end
return M
