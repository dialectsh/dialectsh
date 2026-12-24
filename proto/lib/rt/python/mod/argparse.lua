-- SPDX-License-Identifier: MIT
-- Python imports argparse to register command-line arguments, parse them and format help.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {}

function M.init(P, G)
  local bindOptions = R.need("python/testargs")(P)
  local H = R.need("python/stdlib")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local put,get = P.write_attribute,P.read_attribute
  local sys = P.import_name("sys",nil,0)
  G._sys=sys
  local function stream(name) return P.attr(sys,name) end
  local function defineClass(name,methods)
    G[name] = P.class(name,{},methods or {},{})
    return G[name]
  end
  G.__all__ = P.list({
    "ArgumentParser","ArgumentError","ArgumentTypeError","BooleanOptionalAction","FileType","HelpFormatter",
    "ArgumentDefaultsHelpFormatter","RawDescriptionHelpFormatter","RawTextHelpFormatter","MetavarTypeHelpFormatter",
    "Namespace","Action","ONE_OR_MORE","OPTIONAL","PARSER","REMAINDER","SUPPRESS","ZERO_OR_MORE",
  })
  G.PARSER = "A..."
  G.SUPPRESS,G.REMAINDER,G.OPTIONAL,G.ZERO_OR_MORE,G.ONE_OR_MORE = "==SUPPRESS==","...","?","*","+"
  local function label(d)
    if P.kind(d.label)=="tuple" then return H.method(", ","join",d.label) end
    if d.label then return d.label end
    if d.metavar then return d.metavar end
    if d.dest ~= G.SUPPRESS then return d.dest end
    return "{"..table.concat(H.array(d.choices),",").."}"
  end
  G.ArgumentError = P.class("ArgumentError",{B.Exception},{
    __init__=nativeMethod(function(a)
      put(a[1],"argument_name",a[2] ~= N and label(a[2].data) or N)
      return put(a[1],"message",a[3])
    end),
    __str__=nativeMethod(function(a)
      local name,msg = get(a[1],"argument_name"),get(a[1],"message")
      if name == N then return msg end
      return "argument "..P.show(name)..": "..P.show(msg)
    end)
  })
  G.ArgumentTypeError = P.class("ArgumentTypeError",{B.Exception},{})
  local exports = {
    "BooleanOptionalAction",
    "HelpFormatter",
    "RawDescriptionHelpFormatter",
    "RawTextHelpFormatter",
    "MetavarTypeHelpFormatter",
    "ArgumentDefaultsHelpFormatter",
  }
  for _,name in ipairs(exports) do
    defineClass(name)
  end
  local function update(obj,kw)
    for _,pair in ipairs(kw) do put(obj,pair[1],pair[2]) end
    return N
  end
  defineClass("Namespace",{
    __init__=nativeMethod(function(a,kw) return update(a[1],kw) end),
    __repr__=nativeMethod(function(a)
      local d,items,other = P.attribute_dict(a[1]),{},{}
      for k in P.iter(d) do
        local v = P.repr(P.get(d,k))
        if H.method(k,"isidentifier") then items[#items+1] = k.."="..v
        else other[#other+1] = P.repr(k)..": "..v end
      end
      if #other > 0 then items[#items+1] = "**{"..table.concat(other,", ").."}" end
      return "Namespace("..table.concat(items,", ")..")"
    end),
    __contains__=nativeMethod(function(a) return get(a[1],a[2]) ~= nil end),
    __eq__=nativeMethod(function(a)
      if not P.isinstance(a[2],G.Namespace) then return P.notimpl end
      return P.eq(P.attribute_dict(a[1]),P.attribute_dict(a[2]))
    end)
  })
  defineClass("FileType",{
    __init__=nativeMethod(function(a,kw)
      local o = H.options(kw)
      if #a > 5 then P.bad_call(a, nil, 0, 5) end
      local fields = {mode=2,bufsize=3,encoding=4,errors=5}
      for key,v in pairs(o) do
        local index = fields[key]
        if not index or a[index] ~= nil then P.bad_keyword(key,index~=nil) end
        a[index] = v
      end
      a[1].mode = H.optional(a[2],"r")
      a[1].bufsize = H.optional(a[3],-1)
      a[1].encoding = H.optional(a[4],N)
      a[1].errors = H.optional(a[5],N)
      return N
    end),
    __repr__=nativeMethod(function(a)
      local f=a[1]
      local args={P.repr(f.mode)}
      if not P.truth(P.eq(f.bufsize,-1)) then args[#args+1]=P.repr(f.bufsize) end
      if f.encoding~=N then args[#args+1]="encoding="..P.repr(f.encoding) end
      if f.errors~=N then args[#args+1]="errors="..P.repr(f.errors) end
      return P.attr(P.typeof(f),"__name__").."("..table.concat(args,", ")..")"
    end),
    __call__=nativeMethod(function(a,k)
      local o=H.bind(a,k,{"self","string"})
      local file,path=a[1],o.string
      if path==nil then P.missing_arguments(o,{"self","string"},2) end
      if path=="-" then
        local mode=P.payload(file.mode)
        if type(mode)~="string" then
          P.fail("TypeError", "argument of type '"..P.type_name(mode).."' is not iterable")
        end
        local name=mode:find("r") and "stdin" or mode:find("[wax]") and "stdout"
        if not name then P.fail("ValueError","argument '-' with mode "..P.repr(mode)) end
        local io=stream(name)
        if mode:find("b") then return P.attr(io,"buffer") end
        return io
      end
      local ok,value = pcall(P.call,P.attr(P.import_module("builtins",0),"open"),{path,file.mode,file.bufsize,file.encoding,file.errors},{})
      if ok then return value end
      if P.is_exception(value) and P.matches(value,B.OSError) then
        raiseConstructed(P,H,G.ArgumentTypeError,"can't open "..P.repr(path)..": "..P.str_object(value))
      end
      error(value,0)
    end)
  })
  local parser,group,sub = {},{},{}
  defineClass("ArgumentParser",parser)
  local Group = H.class("_ArgumentGroup",group)
  local Sub = H.class("_SubParsersAction",sub)
  local fields={"self","option_strings","dest","nargs","const","default","type","choices","required","help","metavar","deprecated"}
  local Action = defineClass("Action",{
    __init__=nativeMethod(function(a,k)
      local opts=H.bind(a,k,fields)
      if opts.option_strings==nil or opts.dest==nil then P.missing_arguments(opts, {"option_strings", "dest"}, 2) end
      for i=2,#fields do
        local key=fields[i]
        local value=opts[key]
        if value==nil then value=key~="required" and key~="deprecated" and N or false end
        put(a[1],key,value)
      end
      return N
    end),
    __repr__=nativeMethod(function(a)
      local parts={}
      for i=2,#fields do
        local key=fields[i]
        parts[#parts+1]=key.."="..P.repr(P.attr(a[1],key))
      end
      return P.typeof(a[1]).name.."("..table.concat(parts,", ")..")"
    end),
    __call__=nativeMethod(function() P.fail("NotImplementedError", ".__call__() not defined") end)
  })
  local format = R.need("python/arghelp")(P,G,H)
  local function section(p,title,description)
    local s = {title=title,description=description}
    p.sections[#p.sections+1] = s
    return s
  end
  local function prefix(p,s)
    return #s > 0 and p.prefix:find(s:sub(1,1),1,true)
  end
  local function remove(items,value)
    for i,item in ipairs(items) do
      if item==value then
        table.remove(items,i)
        return
      end
    end
  end
  local function resolveConflict(p,name,old)
    remove(p.keys,name)
    remove(old.names,name)
    put(old.object,"option_strings",P.list(old.names))
    old.label=table.concat(old.names,"/")
    if #old.names==0 then
      remove(p.actions,old)
      for _,section in ipairs(p.sections) do remove(section,old) end
      if old.mutex then remove(old.mutex,old) end
    end
  end
  local function register(p,d,s)
    local obj = d.custom or P.instance(d.children and Sub or Action)
    obj.data,d.object = d,obj
    for _,name in ipairs(d.names) do
      if p.options[name] and p.conflict=="resolve" then
        resolveConflict(p,name,p.options[name])
      elseif p.options[name] then
        raiseConstructed(P,H,G.ArgumentError,obj,"conflicting option string: "..name)
      end
    end
    p.actions[#p.actions+1] = d
    s[#s+1] = d
    if d.pos then p.pos[#p.pos+1] = d end
    for _,name in ipairs(d.names) do
      p.options[name] = d
      p.keys[#p.keys+1] = name
      if name:match("^%-%d+$") then p.numeric = true end
    end
    if d.custom then return obj end
    put(obj,"option_strings",P.list(d.names))
    put(obj,"deprecated",H.optional(d.deprecated,false))
    for k in ("dest default required nargs help type choices const metavar"):gmatch("%S+") do
      local v = d[k]
      if v == nil then v = N end
      put(obj,k,v)
    end
    return obj
  end
  local flags = {store_true=true,store_false=true,count=true,store_const=true,append_const=true,help=true,version=true}
  local common={action=true,default=true,help=true,dest=true,deprecated=true}
  local function check_options(action,d)
    local constant=action=="store_const" or action=="append_const"
    local takes=not flags[action] and action~=G.BooleanOptionalAction
    for key in pairs(d) do
      local allowed=common[key] or key=="version" and action=="version"
        or key=="required" and action~="help" and action~="version"
        or (key=="type" or key=="nargs" or key=="choices") and takes
        or action==G.BooleanOptionalAction and (key=="type" or key=="choices")
        or key=="const" and (constant or takes)
        or key=="metavar" and (constant or takes or action==G.BooleanOptionalAction)
      if not allowed then P.fail("TypeError","got an unexpected keyword argument "..P.repr(key)) end
    end
    if takes and d.const~=nil and d.const~=N and d.nargs~="?" then
      P.fail("ValueError","nargs must be '?' to supply const")
    end
  end
  local function resolveDestination(p,names,d,pos)
    if pos then
      if names[1] and d.dest then P.fail("ValueError","dest supplied twice for positional argument") end
      if d.required ~= nil then P.fail("TypeError","'required' is an invalid argument for positionals") end
      d.dest = names[1] or d.dest
      if not d.dest then P.fail("TypeError","missing required argument: 'dest'") end
      names = {}
    else
      local preferred
      for _,name in ipairs(names) do
        if not prefix(p,name) then P.fail("ValueError","invalid option string "..P.repr(name)) end
        if prefix(p,name:sub(2)) then preferred = preferred or name end
      end
      local dest = preferred or names[1]
      while prefix(p,dest) do dest = dest:sub(2) end
      d.dest = d.dest or dest:gsub("-","_")
    end
    return names
  end
  local function applyDefaults(p,d,action,pos)
    if d.default == nil then d.default = p.defaults[d.dest] end
    if d.default == nil then d.default = p.argument_default end
    if d.default == nil then
      d.default = (action=="version" or action=="help") and G.SUPPRESS or N
      if action == "store_true" or action == "store_false" then d.default = action == "store_false" end
    end
    if d.const == nil then d.const = N end
    if pos then d.required = d.nargs ~= "?" and d.nargs ~= "*" end
    d.required = d.required~=nil and P.truth(d.required)
  end
  parser.register=nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self registry_name value object",4)
    local registries=(o.self.parent or o.self).registries
    local registry=P.lookup(registries,o.registry_name)
    if not registry then
      registry=P.dict()
      P.set(registry,o.value,o.object)
      P.set(registries,o.registry_name,registry)
    else
      P.set(registry,o.value,o.object)
    end
    return N
  end)
  group.register=parser.register
  local function resolve(p,name,value)
    local registry=P.lookup(p.registries,name)
    if registry then return H.optional(P.lookup(registry,value),value) end
    return value
  end
  local function add(owner,names,d)
    local p = owner.parent or owner
    local pos = #names == 0 or (#names == 1 and not prefix(p,names[1]))
    if d.type==G.FileType then
      P.fail("ValueError",P.repr(d.type).." is a FileType class object, instance of it must be passed")
    end
    local action = resolve(p,"action",H.optional(d.action,"store"))
    local boolean = action == G.BooleanOptionalAction
    local custom=not boolean and H.call(B.callable,action)
    if not custom and not flags[action] and not boolean and action ~= "store" and action ~= "append" and action ~= "extend" then
      P.fail("ValueError",'unknown action "'..P.str_object(action)..'"')
    end
    if not custom then check_options(action,d) end
    d.boolean,d.action,d.pos = boolean,action,pos
    names = resolveDestination(p,names,d,pos)
    if d.boolean then
      local both = {}
      for _,name in ipairs(names) do
        both[#both+1] = name
        if name:sub(1,2) == "--" then both[#both+1] = "--no-"..name:sub(3) end
      end
      names = both
    end
    if custom then
      local kw={{"option_strings",P.list(names)}}
      if pos then d.required=d.nargs~="?" and d.nargs~="*" end
      if d.default==nil then d.default=H.optional(p.defaults[d.dest],p.argument_default) end
      for key,v in pairs(d) do
        if key~="action" and key~="pos" and key~="boolean" then kw[#kw+1]={key,v} end
      end
      d.custom=P.call(action,{},kw)
      for i=3,#fields do
        local key=fields[i]
        d[key]=P.attr(d.custom,key)
      end
    end
    d.names = names
    if flags[action] or d.boolean then d.nargs = 0 end
    if d.nargs == N then d.nargs = nil end
    if d.type == N then d.type = nil end
    if d.type~=nil and not H.call(B.callable,resolve(p,"type",d.type)) then P.fail("ValueError",P.repr(d.type).." is not callable") end
    if d.nargs and d.nargs ~= "*" and d.nargs ~= "?" and d.nargs ~= "+" and d.nargs ~= "..." and d.nargs ~= G.PARSER then
      if math.type(d.nargs) ~= "integer" or d.nargs < 0 then P.fail("ValueError","invalid nargs value") end
      if d.nargs == 0 and not custom and not flags[action] and not d.boolean then
        P.fail("ValueError","nargs for "..action.." actions must be != 0; if you have nothing to store, "..
          "actions such as store true or store const may be more appropriate")
      end
    end
    if d.choices == N then d.choices = nil end
    if d.metavar == N then d.metavar = nil end
    if P.kind(d.metavar)=="tuple" and d.nargs~="..." and d.nargs~=0 then
      local n=d.nargs
      local count=math.type(n)=="integer" and n or n=="+" and 2 or 1
      if d.metavar.n~=count and not (n=="*" and d.metavar.n==2) then
        P.fail("ValueError","length of metavar tuple does not match nargs")
      end
    end
    if d.help == N then d.help = nil end
    if action == "version" then d.help = d.help or "show program's version number and exit" end
    applyDefaults(p,d,action,pos)
    d.label = pos and (d.metavar or d.dest) or table.concat(names,"/")
    if owner.mutex then
      if d.required then P.fail("ValueError","mutually exclusive arguments must be optional") end
      d.mutex = owner.mutex
      table.insert(d.mutex,d)
    end
    return register(p,d,owner.section or p.sections[pos and 1 or 2])
  end
  local function inherit(p,parent)
    if not P.isinstance(parent,G.ArgumentParser) then P.fail("TypeError","parents must be ArgumentParser instances") end
    local owners,groups={},{}
    for _,src in ipairs(parent.sections) do
      local dest
      for _,candidate in ipairs(p.sections) do
        if candidate.title==src.title then
          dest=candidate
          break
        end
      end
      dest=dest or section(p,src.title,src.description)
      for _,d in ipairs(src) do owners[d]=dest end
    end
    for _,g in ipairs(parent.groups) do
      groups[g]={required=g.required}
      table.insert(p.groups,groups[g])
    end
    for _,action in ipairs(parent.actions) do
      local d={}
      for key,v in pairs(action) do d[key]=v end
      d.names={table.unpack(action.names)}
      if d.mutex then
        d.mutex=groups[d.mutex]
        table.insert(d.mutex,d)
      end
      register(p,d,owners[action])
    end
    for key,v in pairs(parent.defaults) do p.defaults[key]=v end
    p.extra=p.extra or {}
    for _,key in ipairs(parent.extra or {}) do table.insert(p.extra,key) end
  end
  parser.__init__ = nativeMethod(function(a,kw)
    local keys="self prog usage description epilog parents formatter_class prefix_chars fromfile_prefix_chars "
      .."argument_default conflict_handler add_help allow_abbrev exit_on_error"
    local p,o = a[1],bindOptions(a,kw,keys,1)
    if o.fromfile_prefix_chars~=nil and o.fromfile_prefix_chars~=N and type(o.fromfile_prefix_chars)~="string" then
      P.fail("TypeError", P.must_be("fromfile_prefix_chars","str or None",o.fromfile_prefix_chars))
    end
    put(p,"fromfile_prefix_chars",H.optional(o.fromfile_prefix_chars,N))
    local conflict=H.optional(o.conflict_handler,"error")
    if conflict~="resolve" and conflict~="error" then P.fail("ValueError","invalid conflict_resolution value: "..P.repr(conflict)) end
    p.conflict=conflict
    put(p,"conflict_handler",conflict)
    p.registries=P.dict()
    p.actions,p.pos,p.options,p.keys,p.sections,p.groups,p.defaults = {},{},{},{},{},{},{}
    p.prefix,p.abbrev,p.exit_on_error = o.prefix_chars or "-",H.enabled(o.allow_abbrev),H.enabled(o.exit_on_error)
    p.argument_default = o.argument_default
    if p.argument_default == N then p.argument_default = nil end
    local prog = a[2] or o.prog
    if not prog or prog == N then prog = P.get(stream("argv"),0):match("[^/]*$") end
    put(p,"prog",prog)
    put(p,"prefix_chars",p.prefix)
    put(p,"allow_abbrev",p.abbrev)
    put(p,"exit_on_error",p.exit_on_error)
    put(p,"add_help",H.enabled(o.add_help))
    put(p,"usage",a[3] or o.usage or N)
    put(p,"description",a[4] or o.description or N)
    put(p,"epilog",a[5] or o.epilog or N)
    put(p,"formatter_class",o.formatter_class or G.HelpFormatter)
    section(p,"positional arguments")
    section(p,"options")
    if H.enabled(o.add_help) then
      local c = prefix(p,"-") and "-" or p.prefix:sub(1,1)
      add(p,{c.."h",c..c.."help"},{action="help",default=G.SUPPRESS,help="show this help message and exit"})
    end
    if o.parents~=nil then
      for parent in P.iter(o.parents) do inherit(p,parent) end
    end
    return N
  end)
  parser.add_argument = nativeMethod(function(a,kw) return add(a[1],{table.unpack(a,2)},H.options(kw)) end)
  parser.add_argument_group = nativeMethod(function(a,kw)
    local obj,o = P.instance(Group),H.options(kw)
    obj.parent = a[1]
    obj.section = section(a[1],a[2] or o.title,a[3] or o.description)
    return obj
  end)
  parser.add_mutually_exclusive_group = nativeMethod(function(a,kw)
    local obj,owner = P.instance(Group),a[1]
    obj.parent,obj.section = owner.parent or owner,owner.section
    local required=bindOptions(a,kw,"self required",1).required
    obj.mutex = {required=required~=nil and P.truth(required)}
    put(obj,"required",obj.mutex.required)
    table.insert(obj.parent.groups,obj.mutex)
    return obj
  end)
  parser.set_defaults = nativeMethod(function(a,kw)
    local p = a[1].parent or a[1]
    for _,pair in ipairs(kw) do
      p.defaults[pair[1]] = pair[2]
      for _,d in ipairs(p.actions) do
        if d.dest == pair[1] then
          d.default = pair[2]
          put(d.object,"default",d.default)
        end
      end
    end
    p.extra = p.extra or {}
    for _,pair in ipairs(kw) do table.insert(p.extra,pair[1]) end
    return N
  end)
  parser.get_default = nativeMethod(function(a)
    for _,d in ipairs(a[1].actions) do
      if d.dest == a[2] then return d.default end
    end
    local v = a[1].defaults[a[2]]
    if v == nil then return N end
    return v
  end)
  group.add_argument,group.add_mutually_exclusive_group,group.set_defaults = parser.add_argument,parser.add_mutually_exclusive_group,parser.set_defaults
  parser.add_subparsers = nativeMethod(function(a,kw)
    local p,d = a[1],H.options(kw)
    for _,action in ipairs(p.pos) do
      if action.children then raiseConstructed(P,H,G.ArgumentError,N,"cannot have multiple subparser arguments") end
    end
    local s = p.sections[1]
    if d.title or d.description then s = section(p,d.title or "subcommands",d.description) end
    d.names,d.pos,d.children,d.rows,d.choices = {},true,{},{},P.list({})
    d.dest,d.default,d.required = d.dest or G.SUPPRESS,N,d.required~=nil and P.truth(d.required)
    d.prog = d.prog or format(p,"prefix")
    return register(p,d,s)
  end)
  sub.add_parser = nativeMethod(function(a,kw)
    local d,name,o = a[1].data,a[2],H.options(kw)
    if #a>2 or (name~=nil and o.name~=nil) then
      P.fail("TypeError",
        #a>2 and "add_parser() takes 2 positional arguments but "..#a.." were given" or "add_parser() got multiple values for argument 'name'")
    end
    name=name or o.name
    if type(name)~="string" then
      P.fail("TypeError",
        name==nil and "add_parser() missing 1 required positional argument: 'name'" or P.must_be("the name of a parser","str",name))
    end
    local options={}
    for _,pair in ipairs(kw) do
      local key=pair[1]
      if key~="name" and key~="aliases" and key~="help" and key~="deprecated" then table.insert(options,pair) end
    end
    local aliases=o.aliases~=nil and H.array(o.aliases) or {}
    if d.children[name] then raiseConstructed(P,H,G.ArgumentError,a[1],"conflicting subparser: "..name) end
    for _,alias in ipairs(aliases) do
      if type(alias)~="string" then P.fail("TypeError", P.must_be("an alias","str",alias)) end
      if d.children[alias] then raiseConstructed(P,H,G.ArgumentError,a[1],"conflicting subparser alias: "..alias) end
    end
    if not o.prog then table.insert(options,{"prog",d.prog.." "..name}) end
    local deprecated = o.deprecated ~= nil and P.truth(o.deprecated)
    local child = P.call(G.ArgumentParser,{},options)
    local label = name
    if #aliases > 0 then label = label.." ("..table.concat(aliases,", ")..")" end
    if o.help then table.insert(d.rows,{label,o.help}) end
    d.deprecated_commands = d.deprecated_commands or {}
    table.insert(aliases,1,name)
    for _,k in ipairs(aliases) do
      d.deprecated_commands[k] = deprecated
      d.children[k] = child
      H.method(d.choices,"append",k)
    end
    return child
  end)
  parser._print_message=nativeMethod(function(a,kw)
    local o=R.need("python/testargs")(P)(a,kw,"self message file",2)
    if not P.truth(o.message) then return N end
    local file=o.file
    if file==nil or file==N then file=stream("stderr") end
    local ok,err=pcall(H.method,file,"write",o.message)
    if not ok and not (P.is_exception(err) and (P.matches(err,B.AttributeError) or P.matches(err,B.OSError))) then
      error(err,0)
    end
    return N
  end)
  for _,what in ipairs({"help","usage"}) do
    parser["format_"..what] = nativeMethod(function(a) return format(a[1],what) end)
    parser["print_"..what] = nativeMethod(function(a,kw)
      local file = a[2] or H.options(kw).file
      if not file or file == N then file = stream("stdout") end
      H.method(a[1],"_print_message",format(a[1],what),file)
      return N
    end)
  end
  parser.exit = nativeMethod(function(a,kw)
    local o = H.options(kw)
    local msg = a[3] or o.message
    if msg and msg ~= N then H.method(a[1],"_print_message",msg,stream("stderr")) end
    return H.method(sys,"exit",H.optional(a[2],H.optional(o.status,0)))
  end)
  parser.error = nativeMethod(function(a)
    H.method(a[1],"print_usage",stream("stderr"))
    return H.method(a[1],"exit",2,get(a[1],"prog")..": error: "..a[2].."\n")
  end)
  R.need("python/argparse")(P,G,H,parser,stream,prefix,label)
end
return M
