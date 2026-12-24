-- SPDX-License-Identifier: MIT
-- Python imports logging.config for configuring loggers and handlers from dictionaries.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N = P.none
  local log=P.import_module("logging",0)
  local function opts(d)
    local o={}
    P.merge_mapping(d,function(key,v) o[key]=v end)
    return o
  end
  local function level(v)
    if math.type(v)=="integer" then return v end
    local n=H.method(log,"getLevelName",v)
    if math.type(n)~="integer" then P.fail("ValueError","Unknown level: "..P.repr(v)) end
    return n
  end
  G.dictConfig=P.native(function(a,k)
    local c=opts(H.bind(a,k,{"config"}).config or P.fail("TypeError", "dictConfig() missing 1 required positional argument: 'config'"))
    if c.version~=1 then P.fail("ValueError","Unsupported configuration version") end
    local disable=H.enabled(c.disable_existing_loggers)
    if P.truth(H.optional(c.incremental,false)) then P.fail("NotImplementedError","incremental logging configuration") end
    local formats,handlers,plans={},{},{}
    for name in P.iter(c.formatters or P.dict()) do
      local o=opts(P.get(c.formatters,name))
      formats[name]=H.method(log,"Formatter",o.format or N,o.datefmt or N,o.style or "%",H.optional(o.validate,true))
    end
    for name in P.iter(c.handlers or P.dict()) do
      local o=opts(P.get(c.handlers,name))
      local cls=o.class
      if type(cls)~="string" then P.fail("ValueError","missing handler class") end
      local module,key=cls:match("^(logging.*)%.(%w+)$")
      if (module~="logging" and module~="logging.handlers") or not key:match("Handler$") then P.fail("ValueError","unknown handler") end
      local def={cls=P.attr(P.import_module(module,0),key),kw={},level=level(H.optional(o.level,0)),fmt=formats[o.formatter]}
      if o.formatter and not def.fmt then P.fail("ValueError","unknown formatter") end
      if o.stream=="ext://sys.stdout" or o.stream=="ext://sys.stderr" then
        o.stream=P.attr(P.import_module("sys",0),o.stream:sub(11))
      end
      if key:match("FileHandler$") then
        def.delay=P.truth(H.optional(o.delay,false))
        o.delay=true
        H.method(P.import_module("os",0),"fspath",o.filename)
        if o.mode and o.mode~="a" and o.mode~="w" and o.mode~="x" then
          P.fail("ValueError", "the mode of a log file must be 'a', 'w' or 'x', not "..P.repr(o.mode))
        end
      end
      o.class,o.formatter,o.level=nil,nil,nil
      for k,v in pairs(o) do def.kw[#def.kw+1]={k,v} end
      handlers[name]=def
    end
    local function plan(name,d)
      if type(name)~="string" then P.fail("TypeError", P.must_be("the name of a logger","str",name)) end
      local o=opts(d)
      local p={name=name,handlers=H.array(o.handlers or P.list({})),propagate=H.enabled(o.propagate)}
      if o.level~=nil then p.level=level(o.level) end
      for _,key in ipairs(p.handlers) do
        if not handlers[key] then P.fail("ValueError","unknown handler") end
      end
      plans[#plans+1]=p
    end
    for name in P.iter(c.loggers or P.dict()) do plan(name,P.get(c.loggers,name)) end
    if c.root then plan("root",c.root) end
    P.logging_reset()
    for name,def in pairs(handlers) do
      def.obj=P.call(def.cls,{},def.kw)
      P.setattr(def.obj,"name",name)
      H.method(def.obj,"setLevel",def.level)
      if def.fmt then H.method(def.obj,"setFormatter",def.fmt) end
    end
    for _,def in pairs(handlers) do
      if def.delay==false then
        def.obj.attrs.delay=false
        def.obj.attrs.stream=H.method(def.obj,"_open")
      end
    end
    for name in P.iter(P.logging_loggers) do
      local l=P.get(P.logging_loggers,name)
      local child=false
      for _,p in ipairs(plans) do
        if name:sub(1,#p.name+1)==p.name.."." then child=true end
      end
      if child then
        H.method(l,"setLevel",0)
        H.method(P.attr(l,"handlers"),"clear")
        P.setattr(l,"propagate",true)
      else P.setattr(l,"disabled",disable) end
    end
    for _,p in ipairs(plans) do
      local l=H.method(log,"getLogger",p.name)
      P.setattr(l,"disabled",false)
      P.setattr(l,"propagate",p.propagate)
      if p.level then H.method(l,"setLevel",p.level) end
      for _,h in ipairs(H.array(P.attr(l,"handlers"))) do H.method(l,"removeHandler",h) end
      for _,key in ipairs(p.handlers) do H.method(l,"addHandler",handlers[key].obj) end
    end
    return N
  end)
end
return M
