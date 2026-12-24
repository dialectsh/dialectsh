-- SPDX-License-Identifier: MIT
-- Install argument parsing and subcommand dispatch for argparse.ArgumentParser.
local function install(P,G,H,parser,stream,prefix,label)
  local N,B,get,put = P.none,P.builtins,P.optional_attr,P.setattr
  local function fail(p,d,msg)
    local err = H.call(G.ArgumentError,d and d.object or N,msg)
    if P.truth(get(p,"exit_on_error")) then return H.method(p,"error",P.str_object(err)) end
    P.raise(err)
  end
  local function convert(p,d,s,skip)
    local v = s
    local registry=P.lookup(p.registries,"type")
    local declared=P.attr(d.object,"type")
    local converter=declared
    if registry then converter=H.optional(P.lookup(registry,declared),declared) end
    if converter~=N then
      if not H.call(B.callable,converter) then fail(p,d,P.repr(converter).." is not callable") end
      local ok,result = pcall(H.call,converter,s)
      if not ok then
        if P.is_exception(result) then
          if P.matches(result,G.ArgumentTypeError) then fail(p,d,P.str_object(result)) end
          if P.matches(result,B.TypeError) or P.matches(result,B.ValueError) then
            local name = H.get(declared,"__name__")
            if name == N then name = P.repr(declared) end
            fail(p,d,"invalid "..name.." value: "..P.repr(s))
          end
        end
        error(result,0)
      end
      v = result
    end
    if d.choices and not skip then
      local choices = {}
      for choice in P.iter(d.choices) do
        if P.truth(P.eq(choice,v)) then return v end
        choices[#choices+1] = P.repr(P.str_object(choice))
      end
      fail(p,d,"invalid choice: "..P.repr(P.str_object(v)).." (choose from "..table.concat(choices,", ")..")")
    end
    return v
  end
  local function bounds(d)
    local n = d.nargs
    if d.children or n == G.PARSER or n == "+" then return 1,math.huge end
    if n == "*" or n == "..." then return 0,math.huge end
    if n == "?" then return 0,1 end
    return n or 1,n or 1
  end
  local function option(p,s)
    if #s < 2 or not prefix(p,s) or p.options[s] then return p.options[s] end
    if not p.numeric and (s:match("^%-%d+$") or s:match("^%-%d*%.%d+$")) then return false end
    return not s:find(" ",1,true) or p.options[s:match("^([^=]+)=")]
  end
  local function resolve(p,s)
    if p.options[s] then return s end
    local name,value = s:match("^([^=]+)=(.*)$")
    name = name or s
    if p.options[name] then return name,value end
    local short = not prefix(p,s:sub(2)) and s:sub(1,2)
    local matches = {}
    local abbreviate = P.truth(get(p,"allow_abbrev"))
    for _,k in ipairs(p.keys) do
      if k == short or abbreviate and k:sub(1,#name) == name then
        matches[#matches+1] = k
      end
    end
    if #matches > 1 then fail(p,nil,"ambiguous option: "..s.." could match "..table.concat(matches,", ")) end
    if matches[1] == short then return short,s:sub(3),true end
    return matches[1],value
  end
  local function values(p,d,raw)
    if d.nargs == "?" and #raw == 0 then
      local v = d.const
      if d.pos then v = d.default end
      if type(v) == "string" and v ~= G.SUPPRESS then return convert(p,d,v) end
      return v
    end
    if d.pos and d.nargs == "*" and #raw == 0 and d.default ~= N then return d.default end
    if not d.nargs or d.nargs == "?" then return convert(p,d,raw[1]) end
    local out = {}
    for i,s in ipairs(raw) do out[i] = convert(p,d,s,d.nargs == "..." or d.nargs == G.PARSER and i > 1) end
    return P.list(out)
  end
  local function apply(p,ns,d,key,raw)
    local act,v = d.action
    if act == "help" or act == "version" then
      if act == "help" then H.method(p,"print_help")
      else
        local version = d.version or get(p,"version")
        H.method(stream("stdout"),"write",version:gsub("%%%(prog%)s",get(p,"prog")).."\n")
      end
      return H.method(p,"exit")
    elseif act == "store_true" or act == "store_false" then v = act == "store_true"
    elseif d.boolean then v = key:sub(1,5) ~= "--no-"
    elseif act == "count" then
      v = get(ns,d.dest)
      v = (v and v ~= N and v or 0)+1
    elseif act == "store_const" or act == "append_const" then v = d.const
    else v = values(p,d,raw) end
    if v == G.SUPPRESS then return end
    if d.custom then return H.call(d.custom,p,ns,v,key or N) end
    if act == "append" or act == "append_const" or act == "extend" then
      local prior = get(ns,d.dest)
      local list = prior and prior ~= N and H.array(prior) or {}
      if act == "extend" then P.extend(list,v) else table.insert(list,v) end
      v = P.list(list)
    end
    put(ns,d.dest,v)
  end
  parser.convert_arg_line_to_args=P.native_method(function(a,k)
    local bind_named = R.need("python/testargs")(P)
    local o = bind_named(a,k,"self arg_line",2)
    return P.list({o.arg_line})
  end)
  local function expand_files(p,args,prefixes,out,depth)
    if depth>P.recursion_limit then P.fail("RecursionError","maximum recursion depth exceeded") end
    for _,arg in ipairs(args) do
      if type(arg)~="string" then P.fail("TypeError", P.must_be("arguments","str",arg)) end
      if arg~="" and prefixes:find(arg:match(utf8.charpattern),1,true) then
        local path=arg:sub((utf8.offset(arg,2) or #arg+1))
        local ok,file=pcall(P.call,B.open,{path},{{"encoding","utf-8"},{"errors","surrogateescape"}})
        if not ok then
          if P.is_exception(file) and P.matches(file,B.OSError) then fail(p,nil,P.show(file)) end
          error(file,0)
        end
        local read,text=pcall(H.method,file,"read")
        H.method(file,"close")
        if not read then error(text,0) end
        local expanded={}
        for line in P.iter(H.method(text,"splitlines")) do
          for item in P.iter(H.method(p,"convert_arg_line_to_args",line)) do table.insert(expanded,item) end
        end
        expand_files(p,expanded,prefixes,out,depth+1)
      else table.insert(out,arg) end
    end
    return out
  end

  local function seed_defaults(p, ns)
    for _,d in ipairs(p.actions) do
      if d.dest ~= G.SUPPRESS and d.default ~= G.SUPPRESS and get(ns,d.dest) == nil then put(ns,d.dest,d.default) end
    end
    for _,k in ipairs(p.extra or {}) do
      if get(ns,k) == nil then put(ns,k,p.defaults[k]) end
    end
  end

  -- Reserve the minimum for each following positional that fits this run.
  local function positional_budget(p, positional_index, count)
    local required,finish = 0,positional_index-1
    for k=positional_index,#p.pos do
      local low = bounds(p.pos[k])
      if required+low > count then break end
      required,finish = required+low,k
      if p.pos[k].children or p.pos[k].nargs == G.PARSER or p.pos[k].nargs == "..." then break end
    end
    return required, finish
  end

  local function check_required(p, ns, seen, chosen, take)
    local missing = {}
    for _,d in ipairs(p.actions) do
      if not seen[d] then
        if d.pos and (d.nargs == "*" or d.nargs == "..." or d.nargs == "?") then take(d,nil,{})
        elseif P.truth(P.attr(d.object,"required")) then table.insert(missing,label(d))
        elseif type(d.default) == "string" and get(ns,d.dest) == d.default then
          put(ns,d.dest,convert(p,d,d.default,true))
        end
      end
    end
    if #missing > 0 then fail(p,nil,"the following arguments are required: "..table.concat(missing,", ")) end
    for _,g in ipairs(p.groups) do
      if g.required and not chosen[g] then
        local names = {}
        for _, d in ipairs(g) do
          if d.help ~= G.SUPPRESS then table.insert(names, label(d)) end
        end
        fail(p,nil,"one of the arguments "..table.concat(names," ").." is required")
      end
    end
  end

  local function parse(p,args,ns,known,mixed)
    if mixed then
      for _,d in ipairs(p.pos) do
        if d.children or d.nargs=="..." or d.nargs=="A..." then
          P.fail("TypeError","parse_intermixed_args: positional arg with nargs="..(d.children and "A..." or d.nargs))
        end
      end
    end
    local prefixes=get(p,"fromfile_prefix_chars")
    if prefixes and prefixes~=N then args=expand_files(p,args,prefixes,{},0) end
    local seen,chosen,rest = {},{},{}
    local warned = {}
    local function warn(kind,name)
      if warned[name] then return end
      warned[name] = true
      H.method(p,"_print_message",get(p,"prog")..": warning: "..kind.." '"..name.."' is deprecated\n")
    end
    seed_defaults(p, ns)
    local function take(d,key,raw)
      if (key or #raw > 0) and P.truth(H.get(d.object,"deprecated")) then
        warn(key and "option" or "argument", key or d.dest)
      end
      seen[d] = true
      if d.mutex and (key or #raw > 0) then
        local old = chosen[d.mutex]
        if old and old ~= d then fail(p,d,"not allowed with argument "..label(old)) end
        chosen[d.mutex] = d
      end
      if not d.children then return apply(p,ns,d,key,raw) end
      local cmd = convert(p,d,raw[1])
      if d.deprecated_commands and d.deprecated_commands[cmd] then warn("command",cmd) end
      if d.dest ~= G.SUPPRESS then put(ns,d.dest,cmd) end
      local child = H.call(G.Namespace)
      local unused = parse(d.children[cmd],{table.unpack(raw,2)},child,true)
      for k in P.iter(P.attribute_dict(child)) do put(ns,k,get(child,k)) end
      for _,s in ipairs(unused) do table.insert(rest,s) end
    end
    local arg_index,positional_index,stop = 1,1,false
    local function consume_option(s)
      local key,value,cluster = resolve(p,s)
      arg_index = arg_index+1
      if not key then
        table.insert(rest, s)
        return
      end
      while key do
        local d,raw = p.options[key],{}
        local low,high = bounds(d)
        if value and high == 0 then
          if not cluster then fail(p,d,"ignored explicit argument "..P.repr(value)) end
          take(d,key,raw)
          key = key:sub(1,1)..value:sub(1,1)
          if not p.options[key] then
            table.insert(rest, key..value:sub(2))
            return
          end
          value = value:sub(2)
          if value == "" then value = nil
          elseif value:sub(1,1) == "=" then value,cluster = value:sub(2),false end
        else
          if value then raw[1] = value
          else
            while arg_index <= #args and #raw < high do
              if d.nargs ~= "..." and (d.nargs ~= G.PARSER or #raw == 0) and (args[arg_index] == "--" or option(p,args[arg_index])) then break end
              table.insert(raw,args[arg_index])
              arg_index = arg_index+1
            end
          end
          if #raw < low then
            local msg = low == 1 and "one argument" or low.." arguments"
            if d.nargs == "+" then msg = "at least one argument" end
            fail(p,d,"expected "..msg)
          end
          return take(d,key,raw)
        end
      end
    end
    local function positional()
      if not p.pos[positional_index] and args[arg_index] == "--" then
        for k=arg_index,#args do table.insert(rest,args[k]) end
        arg_index = #args+1
        return
      end
      local last = arg_index
      while last <= #args and (stop or args[last] ~= "--" and not option(p,args[last])) do last = last+1 end
      local marker
      if not stop and args[last] == "--" then
        marker = last
        table.remove(args,last)
        stop,last = true,#args+1
      end
      local required, finish = positional_budget(p, positional_index, last - arg_index)
      while positional_index <= finish do
        local d = p.pos[positional_index]
        local low,high = bounds(d)
        required = required-low
        if d.children or d.nargs == G.PARSER or d.nargs == "..." then
          if marker and (marker > arg_index or d.nargs == "..." and positional_index == 1) then table.insert(args,marker,"--") end
          last = #args+1
        end
        local n = math.min(high,last-arg_index-required)
        if n == 0 and required == 0 and last <= #args and d.nargs ~= "..." then break end
        take(d,nil,{table.unpack(args,arg_index,arg_index+n-1)})
        arg_index = arg_index + n
        positional_index = positional_index + 1
      end
      while arg_index < last do
        table.insert(rest, args[arg_index])
        arg_index = arg_index + 1
      end
    end
    local pending={}
    while arg_index <= #args do
      local s = args[arg_index]
      if not stop and s ~= "--" and option(p,s) then consume_option(s)
      elseif not mixed then positional()
      else
        if s=="--" and not stop then stop=true
        else pending[#pending+1]=s end
        arg_index=arg_index+1
      end
    end
    if #pending>0 then
      args,arg_index,stop=pending,1,true
      positional()
    end
    check_required(p, ns, seen, chosen, take)
    if not known and #rest > 0 then fail(p,nil,"unrecognized arguments: "..table.concat(rest," ")) end
    return rest
  end
  local function entry(known,mixed)
    return P.native_method(function(a,kw)
      local bind_named = R.need("python/testargs")(P)
      local o = bind_named(a,kw,"self args namespace",1)
      local argv,ns = o.args,o.namespace
      if not ns or ns == N then ns = H.call(G.Namespace) end
      local args
      if not argv or argv == N then
        args = H.array(stream("argv"))
        table.remove(args,1)
      else args = H.array(argv) end
      local rest = parse(a[1],args,ns,known,mixed)
      if known then return P.tuple({ns,P.list(rest)}) end
      return ns
    end)
  end
  parser.parse_args=entry(false,false)
  parser.parse_known_args=entry(true,false)
  parser.parse_intermixed_args=entry(false,true)
  parser.parse_known_intermixed_args=entry(true,true)
end
return install
