-- SPDX-License-Identifier: MIT
-- Build and bind inspect signatures for Python functions and native callables.
return function(P, G, named, unwrap, annotations)
  local H = R.need("python/stdlib")(P)
  local fn, bind, get = R.need("python/nativeargs")(P)
  local B, N, native_method = P.builtins, P.none, P.native_method
  local empty = P.class("_empty", {}, {__module__ = "inspect"})
  G._empty = empty
  local parameter_ns, signature_ns, bound = {empty = empty}, {empty = empty}, {}
  parameter_ns.__module__, signature_ns.__module__, bound.__module__ = "inspect", "inspect", "inspect"
  local keyword = P.attr(P.import_module("keyword", 0), "iskeyword")
  G.Parameter = P.class("Parameter", {}, parameter_ns)
  G.Signature = P.class("Signature", {}, signature_ns)
  G.BoundArguments = P.class("BoundArguments", {}, bound)
  local function prop(ns, name, read)
    ns[name] = H.call(B.property, P.native(function(args) return read(args[1]) end))
  end
  local function fields(ns, names)
    for name in names:gmatch("%S+") do prop(ns, name, function(x) return x[name] end) end
  end
  fields(parameter_ns, "name kind default annotation")
  fields(signature_ns, "parameters return_annotation")
  fields(bound, "signature arguments")
  -- Numeric indices are zero-based. parameter_ns holds the corresponding Python objects.
  local POSITIONAL_ONLY, POSITIONAL_OR_KEYWORD = 0, 1
  local VAR_POSITIONAL, KEYWORD_ONLY, VAR_KEYWORD = 2, 3, 4
  local labels = {"POSITIONAL_ONLY", "POSITIONAL_OR_KEYWORD", "VAR_POSITIONAL", "KEYWORD_ONLY", "VAR_KEYWORD"}
  local desc = {"positional-only", "positional or keyword", "variadic positional", "keyword-only", "variadic keyword"}
  local kind = P.class("_ParameterKind", {B.int}, {
    __str__ = native_method(function(args) return args[1].name end),
    __repr__ = native_method(function(args) return "<_ParameterKind."..args[1].name..": "..args[1].storage..">" end)
  })
  fields(kind.namespace, "name value description")
  for i, key in ipairs(labels) do
    local x = P.instance(kind)
    x.storage, x.value, x.name, x.description = i-1, i-1, key, desc[i]
    parameter_ns[key], G["_"..key] = x, x
  end
  local function type_error(msg) P.fail("TypeError", msg or "") end
  local function value_error(msg) P.fail("ValueError", msg) end
  local function parameter(name, kind_value, default, annotation, obj)
    if name == empty then value_error("name is a required attribute for Parameter") end
    if type(name) ~= "string" then type_error("name must be a str, not a "..P.typeof(name).name) end
    local index = P.payload(kind_value)
    if type(index) ~= "number" or not labels[index + 1] then value_error("value "..P.repr(kind_value).." is not a valid Parameter.kind") end
    if not H.method(name, "isidentifier") or (index ~= POSITIONAL_ONLY and H.call(keyword, name)) then
      value_error(P.repr(name).." is not a valid parameter name")
    end
    if default ~= nil and default ~= empty and (index == VAR_POSITIONAL or index == VAR_KEYWORD) then
      value_error(desc[index + 1].." parameters cannot have default values")
    end
    obj = obj or P.instance(G.Parameter)
    obj.name, obj.index, obj.kind = name, index, parameter_ns[labels[index + 1]]
    obj.default, obj.annotation = H.optional(default, empty), H.optional(annotation, empty)
    return obj
  end
  G.Parameter.constructor = fn({"name", "kind", "default", "annotation"}, 2, parameter, 2)
  parameter_ns.__init__ = native_method(function(a,k)
    local self,name,kind,default,ann = bind(a,k,{"self","name","kind","default","annotation"},3,3,1)
    parameter(name,kind,default,ann,self)
    return N
  end)
  local function format(x, relative)
    if P.is_type(x) then
      local mod = get(x, "__module__", "builtins")
      return ((mod == "builtins" or mod == relative or mod == "typing") and "" or mod..".")..(x.qualname or x.name)
    end
    local text = P.repr(x)
    if P.kind(x) == "alias" or P.kind(x) == "union" then
      text = text:gsub("^typing%.", ""):gsub("%[typing%.", "["):gsub(", typing%.", ", ")
    end
    return text
  end
  G.formatannotation = fn({"annotation", "base_module"}, 1, format)
  G.formatannotationrelativeto = fn({"object"}, 1, function(obj)
    local relative = get(obj, "__module__")
    return fn({"annotation"}, 1, function(x) return format(x, relative) end)
  end)
  local function display(p)
    local text = (p.index == VAR_POSITIONAL and "*" or p.index == VAR_KEYWORD and "**" or "")..p.name
    if p.annotation ~= empty then text = text..": "..format(p.annotation) end
    if p.default ~= empty then text = text..(p.annotation == empty and "=" or " = ")..P.repr(p.default) end
    return text
  end
  parameter_ns.__str__ = native_method(function(args) return display(args[1]) end)
  parameter_ns.__repr__ = native_method(function(args) return '<Parameter "'..display(args[1])..'">' end)
  parameter_ns.__eq__ = native_method(function(args)
    local x, y = args[1], args[2]
    if not P.isinstance(y, G.Parameter) then return P.notimpl end
    return x.index == y.index and x.name == y.name
      and P.eq(x.annotation, y.annotation) and P.eq(x.default, y.default)
  end)
  parameter_ns.__hash__ = native_method(function(args)
    local p = args[1]
    return H.call(B.hash, P.tuple({p.name, p.index, p.default, p.annotation}))
  end)
  parameter_ns.replace = native_method(function(args, kw)
    local p, name, index, default, annotation = bind(args, kw, {"self", "name", "kind", "default", "annotation"}, 1, 1, 1)
    return parameter(H.optional(name, p.name), H.optional(index, p.kind), H.optional(default, p.default), H.optional(annotation, p.annotation), P.instance(p.cls))
  end)
  local ordered = P.attr(P.import_module("collections",0),"OrderedDict")
  local function signature(params, result, obj)
    local seq, parameters, last, optional = {}, P.dict(), -1, false
    if params ~= nil and params ~= N then
      for p in P.iter(params) do
        if not P.isinstance(p, G.Parameter) then type_error() end
        if p.index < last then value_error("wrong parameter order") end
        if P.has(parameters, p.name) then value_error("duplicate parameter name: "..P.repr(p.name)) end
        if p.index < VAR_POSITIONAL then
          if optional and p.default == empty then value_error("non-default argument follows default argument") end
          optional = p.default ~= empty
        end
        seq[#seq + 1], last = p, p.index
        P.set(parameters, p.name, p)
      end
    end
    local s = obj or P.instance(G.Signature)
    s.seq, s.parameters, s.return_annotation = seq, P.mapping_proxy(H.call(ordered, parameters)), H.optional(result, empty)
    return s
  end
  G.Signature.constructor = fn({"parameters", "return_annotation"}, 0, signature, 1)
  signature_ns.__init__ = native_method(function(a,k)
    local self,params,ann = bind(a,k,{"self","parameters","return_annotation"},1,2,1)
    signature(params,ann,self)
    return N
  end)
  local function reduction(ns, name, n, restore, parts, base)
    local f = P.native(function(args, kw)
      if #args == n+1 and base then
        local cls = args[n+1]
        if not P.issubclass(cls,base) then type_error() end
        args[n+1] = P.instance(cls)
      elseif #args ~= n then type_error() end
      if #kw ~= 0 then type_error() end
      return restore(table.unpack(args))
    end)
    G[name], f.name, f.module = f, name, "inspect"
    ns.__reduce__ = native_method(function(args)
      local values = parts(args[1])
      if base and args[1].cls ~= base then table.insert(values,args[1].cls) end
      return P.tuple({f, P.tuple(values)})
    end)
  end
  reduction(parameter_ns, "_restore_parameter", 4, parameter, function(p)
    return {p.name, p.index, p.default, p.annotation}
  end,G.Parameter)
  reduction(signature_ns, "_restore_signature", 2, signature, function(s)
    return {P.tuple(s.seq), s.return_annotation}
  end,G.Signature)
  local function bound_arguments(signature, values)
    local obj = P.instance(G.BoundArguments)
    obj.signature, obj.arguments = signature, values
    return obj
  end
  reduction(bound, "_restore_bound", 2, bound_arguments, function(b)
    return {b.signature, b.arguments}
  end)
  signature_ns.replace = native_method(function(args, kw)
    local s, params, result = bind(args, kw, {"self", "parameters", "return_annotation"}, 1, 1, 1)
    return signature(H.optional(params, P.list(s.seq)), H.optional(result, s.return_annotation), P.instance(s.cls))
  end)
  parameter_ns.__replace__ = parameter_ns.replace
  signature_ns.__replace__ = signature_ns.replace
  local function render(s, width)
    local parts, last = {}, -1
    for _, p in ipairs(s.seq) do
      if last == POSITIONAL_ONLY and p.index ~= POSITIONAL_ONLY then parts[#parts + 1] = "/" end
      if last < VAR_POSITIONAL and p.index == KEYWORD_ONLY then parts[#parts + 1] = "*" end
      parts[#parts + 1], last = display(p), p.index
    end
    if last == POSITIONAL_ONLY then parts[#parts + 1] = "/" end
    local result = "("..table.concat(parts, ", ")..")"
    if width ~= nil and width ~= N and P.truth(P.compare("Gt", P.length(result), width)) then
      result = "(\n    "..table.concat(parts, ",\n    ").."\n)"
    end
    if s.return_annotation ~= empty then result = result.." -> "..format(s.return_annotation) end
    return result
  end
  signature_ns.format = native_method(function(args, kw)
    return render(bind(args, kw, {"self", "max_width"}, 1, 1))
  end)
  signature_ns.__str__ = native_method(function(args) return render(args[1]) end)
  signature_ns.__repr__ = native_method(function(args) return "<Signature "..render(args[1])..">" end)
  local function comparison_key(s)
    local ordered, keywords = {}, {}
    for _, p in ipairs(s.seq) do
      local group = p.index == KEYWORD_ONLY and keywords or ordered
      group[#group + 1] = p
    end
    table.sort(keywords, function(a, b) return a.name < b.name end)
    return P.tuple({P.tuple(ordered), P.tuple(keywords), s.return_annotation})
  end
  signature_ns.__eq__ = native_method(function(args)
    if not P.isinstance(args[2], G.Signature) then return P.notimpl end
    return P.eq(comparison_key(args[1]), comparison_key(args[2]))
  end)
  signature_ns.__hash__ = native_method(function(args)
    return H.call(B.hash, comparison_key(args[1]))
  end)
  local function assign(args, kw, partial)
    local misplaced = {}
    local signature, next_arg = args[1], 2
    local pending_keywords, bound_values = P.dict(), P.dict()
    local kwargs_name
    for _, pair in ipairs(kw) do P.set(pending_keywords, pair[1], pair[2]) end
    for index, p in ipairs(signature.seq) do
      local key, value = p.name
      if p.index == VAR_KEYWORD then kwargs_name = key
      elseif p.index == VAR_POSITIONAL then
        if next_arg <= #args then value = P.tuple(table.move(args, next_arg, #args, 1, {})) end
        next_arg = #args + 1
      elseif p.index < VAR_POSITIONAL and next_arg <= #args then
        if p.index == POSITIONAL_OR_KEYWORD and P.has(pending_keywords, key) then
          type_error("multiple values for argument "..P.repr(key))
        end
        value, next_arg = args[next_arg], next_arg + 1
      elseif p.index > POSITIONAL_ONLY and P.has(pending_keywords, key) then
        value = P.pop(pending_keywords, key)
      elseif p.index == POSITIONAL_ONLY and P.has(pending_keywords, key) then
        if p.default == empty then type_error("missing a required positional-only argument: "..P.repr(key)) end
        -- A later **kwargs can still accept this name.
        misplaced[#misplaced + 1] = key
      elseif not partial and p.default == empty then
        if next_arg <= #args then type_error("too many positional arguments") end
        local label=p.index==KEYWORD_ONLY and index==#args and "keyword-only " or ""
        type_error("missing a required "..label.."argument: "..P.repr(key))
      end
      if value ~= nil then P.set(bound_values, key, value) end
    end
    if next_arg <= #args then type_error("too many positional arguments") end
    if pending_keywords.n > 0 then
      if not kwargs_name and #misplaced > 0 then
        type_error("got some positional-only arguments passed as keyword arguments: "..P.repr(table.concat(misplaced, ", ")))
      end
      if not kwargs_name then type_error("got an unexpected keyword argument "..P.repr(pending_keywords.keys[1])) end
      P.set(bound_values, kwargs_name, pending_keywords)
    end
    return bound_arguments(signature, bound_values)
  end
  signature_ns.bind = native_method(function(args, kw) return assign(args, kw, false) end)
  signature_ns.bind_partial = native_method(function(args, kw) return assign(args, kw, true) end)
  bound.apply_defaults = native_method(function(args, kw)
    local obj = bind(args, kw, {"self"}, 1)
    local with_defaults = P.dict()
    for _, p in ipairs(obj.signature.seq) do
      local value = P.lookup(obj.arguments, p.name)
      if value == nil then
        if p.default ~= empty then value = p.default
        elseif p.index == VAR_POSITIONAL then value = P.tuple({})
        elseif p.index == VAR_KEYWORD then value = P.dict() end
      end
      if value ~= nil then P.set(with_defaults, p.name, value) end
    end
    obj.arguments = with_defaults
    return N
  end)
  -- After an omitted argument, later values must be passed by name to preserve their positions.
  local function split(obj, keywords)
    local args, kw, gap = {}, P.dict(), false
    for _, p in ipairs(obj.signature.seq) do
      local value = P.lookup(obj.arguments, p.name)
      if value == nil then gap = true
      elseif p.index == VAR_KEYWORD then P.update(kw, value)
      elseif p.index == VAR_POSITIONAL then P.extend(args, value)
      elseif gap or p.index == KEYWORD_ONLY then P.set(kw, p.name, value)
      else args[#args + 1] = value end
    end
    return keywords and kw or P.tuple(args)
  end
  prop(bound, "args", split)
  prop(bound, "kwargs", function(x) return split(x, true) end)
  bound.__hash__ = N
  bound.__eq__ = native_method(function(args)
    local x, y = args[1], args[2]
    if not P.isinstance(y, G.BoundArguments) then return P.notimpl end
    return P.eq(x.signature, y.signature) and P.eq(x.arguments, y.arguments)
  end)
  bound.__repr__ = native_method(function(args)
    local parts, arguments = {}, args[1].arguments
    for key in P.iter(arguments) do parts[#parts + 1] = key.."="..P.repr(P.get(arguments, key)) end
    return "<BoundArguments ("..table.concat(parts, ", ")..")>"
  end)

  local slots = {}
  local function parameter_kind(prefix, default_kind)
    if prefix == "*" then return VAR_POSITIONAL end
    if prefix == "**" then return VAR_KEYWORD end
    return default_kind
  end

  local from_text = R.need("python/signature_text")(P,G,parameter,signature,parameter_kind)
  local function methods(names, params)
    for name in names:gmatch("%S+") do slots["__"..name.."__"] = params end
  end
  methods("repr str hash iter next len bool int float index bytes reversed copy enter sizeof getstate reduce", "self")
  methods("eq ne lt le ge gt add sub mul truediv floordiv mod and or xor lshift rshift matmul", "self value")
  methods("radd rsub rmul rtruediv rfloordiv rmod rand ror rxor rlshift rrshift rmatmul", "self value")
  methods("iadd isub imul itruediv ifloordiv imod iand ior ixor ilshift irshift imatmul", "self value")
  methods("neg pos invert abs", "self")
  methods("getitem delitem", "self key")
  methods("setitem", "self key value")
  methods("contains", "self key")
  methods("getattribute delattr", "self name")
  methods("setattr", "self name value")
  methods("deepcopy", "self memo")
  methods("getattr", "self name")
  methods("exit", "self exc_type exc_value traceback")
  methods("format", "self format_spec")
  methods("reduce_ex", "self protocol")
  methods("call", "self *args **kwargs")
  local function native_signature(f, skip_receiver)
    if f.parameters then
      local params = {}
      local result = f.parameters(function(name, index, default, annotation)
        if skip_receiver then
          skip_receiver = false
        else
          params[#params + 1] = parameter(name, index, default, annotation)
        end
      end)
      return signature(P.list(params), result)
    end
    local names = f == B.len and "obj" or f.signature_names
    local name = f.method or f.slot_name
    if not names and name then names = slots[name] end
    if not names then value_error("no signature found for builtin") end
    local params = {}
    for arg in names:gmatch("%S+") do
      local prefix, key = arg:match("^(%**)(.+)$")
      if skip_receiver or f.method and arg == "self" then skip_receiver = false
      else
        local index = parameter_kind(prefix, POSITIONAL_ONLY)
        params[#params + 1] = parameter(key, index)
      end
    end
    return signature(P.list(params))
  end
  local function class_signature_target(cls)
    local target = P.special_raw(cls, "__call__")
    if target and P.kind(target) ~= "native" then return P.special(cls, "__call__"), false end
    for _, base in ipairs(cls.mro) do
      if base == B.object then break end
      local ns = base.namespace
      if ns.__new__ and P.kind(ns.__new__) ~= "native" then return get(cls, "__new__"), true end
      if ns.__init__ then
        local init = get(cls, "__init__")
        if P.kind(init)=="instance" and init.is_partial then
          return H.method(init,"__get__",cls,cls),false
        end
        return init, P.kind(init) == "function" and not P.isinstance(ns.__init__, B.staticmethod)
          or P.kind(init) == "native"
      end
    end
  end

  local function drop_receiver(sig)
    local first = sig.seq[1]
    if not first or first.index > VAR_POSITIONAL then value_error("invalid method signature") end
    if first.index == VAR_POSITIONAL then return sig end
    return signature(P.list({table.unpack(sig.seq, 2)}), sig.return_annotation)
  end

  local function function_info(obj)
    local code = get(obj, "__code__")
    if P.kind(code) ~= "code" or type(get(obj, "__name__")) ~= "string" then return end
    local defaults = P.optional_attr(obj, "__defaults__")
    local kw = P.optional_attr(obj, "__kwdefaults__")
    local ann = get(obj, "__annotations__")
    if defaults ~= N and P.kind(P.payload(defaults)) ~= "tuple" then return end
    if kw ~= N and P.kind(P.payload(kw)) ~= "dict" then return end
    if ann ~= N and P.kind(P.payload(ann)) ~= "dict" then return end
    local args = H.call(G.getargs, code)
    local info = {names=P.get(args,0).data, positional_count=code.argcount or 0, posonly_count=code.posonly or 0}
    if defaults ~= N then info.defaults = defaults end
    if kw ~= N then info.kwdefaults = kw end
    if P.get(args,1) ~= N then info.vararg = P.get(args,1) end
    if P.get(args,2) ~= N then info.kwarg = P.get(args,2) end
    return info
  end
  local function python_signature(fn, skip_receiver, globals, locals, eval, original)
    if skip_receiver and fn.positional_count == 0 and not fn.vararg then value_error("invalid method signature") end
    local ann, params = annotations(original or fn, globals, locals, eval), {}
    local function add(name, index, default)
      if name then params[#params + 1] = parameter(name, index, default, P.lookup(ann, name)) end
    end
    for i = skip_receiver and 2 or 1, fn.positional_count do
      local index = i <= fn.posonly_count and POSITIONAL_ONLY or POSITIONAL_OR_KEYWORD
      add(fn.names[i], index, P.default(fn, i, fn.names[i]))
    end
    add(fn.vararg, VAR_POSITIONAL)
    for i = fn.positional_count + 1, #fn.names do
      add(fn.names[i], KEYWORD_ONLY, P.default(fn, i, fn.names[i]))
    end
    add(fn.kwarg, VAR_KEYWORD)
    return signature(P.list(params), P.lookup(ann, "return"))
  end

  local function partial_signature(obj, sig, unbound)
    local args, kw = {sig}, {}
    if unbound then args[2] = N end
    for value in P.iter(obj.args) do args[#args+1] = value end
    for name in P.iter(obj.keywords) do kw[#kw+1] = {name, P.get(obj.keywords, name)} end
    local ok, err = pcall(assign, args, kw, true)
    if not ok then
      if not P.matches(err, B.TypeError) then error(err, 0) end
      local label = unbound and "partialmethod" or P.repr(obj)
      value_error("partial object "..label.." has incorrect arguments")
    end
    local params, keyword_only = {}, false
    if unbound and sig.seq[1].index < VAR_POSITIONAL then params[1] = sig.seq[1] end
    for i, p in ipairs(sig.seq) do
      if p.index >= VAR_POSITIONAL or i >= #args then
        local default = P.lookup(obj.keywords, p.name)
        if p.index == POSITIONAL_OR_KEYWORD and default ~= nil then keyword_only = true end
        if keyword_only and p.index == POSITIONAL_OR_KEYWORD then
          p = parameter(p.name, KEYWORD_ONLY, H.optional(default, p.default), p.annotation)
        elseif p.index == KEYWORD_ONLY and default ~= nil then
          p = parameter(p.name, KEYWORD_ONLY, default, p.annotation)
        end
        if not keyword_only or p.index ~= VAR_POSITIONAL then params[#params+1] = p end
      end
    end
    return signature(P.list(params), sig.return_annotation)
  end

  local stop = P.native(function(args)
    return P.kind(args[1]) == "bound" or P.optional_attr(args[1], "__signature__") ~= nil
  end)
  local function describe(f, follow, globals, locals, eval, full, seen)
    local skip_receiver = false
    if not H.call(B.callable, f) then type_error(P.repr(f).." is not a callable object") end
    if H.enabled(follow) then f = unwrap(f, stop) end
    if P.kind(f) == "bound" then
      seen = seen or {}
      if seen[f.fn] then value_error("recursive method signature") end
      seen[f.fn] = true
      local sig = describe(f.fn, follow, globals, locals, eval, full, seen)
      if not full then return drop_receiver(sig) end
      return sig
    end
    local custom = get(f, "__signature__")
    if custom ~= N then
      if H.call(B.callable, custom) then custom = H.call(custom) end
      if type(custom) == "string" then return from_text(custom, false) end
      if not P.isinstance(custom, G.Signature) then type_error() end
      return custom
    end
    if P.kind(f) == "instance" or P.kind(f) == "function" then
      local text = get(f, "__text_signature__")
      if text ~= N and P.truth(text) then return from_text(text, skip_receiver) end
    end
    if P.kind(f) == "native" and f.partial_method then
      local method = f.partial_method
      return partial_signature(method, describe(method.func, follow, globals, locals, eval, full, seen), true)
    end
    if P.kind(f) == "native" or P.is_type(f) then
      local text = R.need("python/native_signatures")(P, f)
      if text == nil and not f.parameters then
        text = R.need("python/native_signatures")(P, f, true)
      end
      if text ~= nil then return from_text(text, skip_receiver or f.method ~= nil and not full) end
    end
    if P.kind(f) == "class" or P.kind(f) == "instance" then
      seen = seen or {}
      if seen[f] then value_error("recursive callable signature") end
      seen[f] = true
      if f.is_partial then
        return partial_signature(f, describe(f.func, follow, globals, locals, eval, full, seen))
      end
    end
    if P.kind(f) == "class" then
      local target, implicit = class_signature_target(f)
      if not target or target == B.object.namespace.__init__ then return signature() end
      if P.kind(target) == "native" and not target.partial_method then return native_signature(target, implicit and not full) end
      local sig = describe(target, follow, globals, locals, eval, full, seen)
      if implicit and not full then return drop_receiver(sig) end
      return sig
    elseif P.kind(f) == "instance" then
      local info = function_info(f)
      if info then return python_signature(info, false, globals, locals, eval, f) end
      f = get(f, "__call__")
      if P.kind(f) == "native" or P.kind(f) == "bound" or P.kind(f) == "instance" and f.is_partial then
        return describe(f, follow, globals, locals, eval, full, seen)
      end
      if not H.call(B.callable, f) then type_error(P.repr(f).." is not a callable object") end
    end
    if P.kind(f) == "bound" then skip_receiver, f = not full, f.fn end
    if H.enabled(follow) and skip_receiver then f = unwrap(f, stop) end
    if P.kind(f) == "native" then return native_signature(f, skip_receiver) end
    if P.kind(f) ~= "function" then type_error("unsupported callable") end
    return python_signature(f, skip_receiver, globals, locals, eval)
  end

  G.signature = fn({"obj", "follow_wrapped", "globals", "locals", "eval_str"}, 1, describe, 1)
  signature_ns.from_callable = H.call(B.classmethod, native_method(function(a,k)
    local cls = table.remove(a,1)
    local sig = P.call(G.signature,a,k)
    if cls == G.Signature then return sig end
    return P.call(cls,{P.list(sig.seq)},{{"return_annotation",sig.return_annotation}})
  end))
  G.FullArgSpec = H.call(named, "FullArgSpec", "args varargs varkw defaults kwonlyargs kwonlydefaults annotations")
  G.getcallargs = P.native(function(args, kw)
    if #args == 0 then type_error() end
    local f = args[1]
    local func=P.kind(f)=="bound" and f.fn or f
    if P.kind(func)=="function" then
      local supplied={table.unpack(args,2)}
      if f~=func then table.insert(supplied,1,f.receiver) end
      local values=P.bindargs(func,supplied,kw,true)
      local result=P.dict()
      for _,name in ipairs(func.names) do P.set(result,name,values[name]) end
      if func.vararg then P.set(result,func.vararg,values[func.vararg]) end
      if func.kwarg then P.set(result,func.kwarg,values[func.kwarg]) end
      return result
    end
    args[1] = describe(f, false, nil, nil, false, true)
    if P.kind(f) == "bound" then table.insert(args, 2, f.receiver) end
    local obj = assign(args, kw, false)
    H.method(obj, "apply_defaults")
    return obj.arguments
  end)
  G.getfullargspec = fn({"func"}, 1, function(f)
    local s = describe(f, false, nil, nil, false, true)
    local names, defaults, kwonly_names, kwonly_defaults, ann = {}, {}, {}, P.dict(), P.dict()
    local star, rest = N, N
    if s.return_annotation ~= empty then P.set(ann, "return", s.return_annotation) end
    for _, p in ipairs(s.seq) do
      if p.index < VAR_POSITIONAL then
        names[#names + 1] = p.name
        if p.default ~= empty then defaults[#defaults + 1] = p.default end
      elseif p.index == VAR_POSITIONAL then star = p.name
      elseif p.index == VAR_KEYWORD then rest = p.name
      else
        kwonly_names[#kwonly_names + 1] = p.name
        if p.default ~= empty then P.set(kwonly_defaults, p.name, p.default) end
      end
      if p.annotation ~= empty then P.set(ann, p.name, p.annotation) end
    end
    return H.call(G.FullArgSpec,
      P.list(names), star, rest,
      #defaults > 0 and P.tuple(defaults) or N,
      P.list(kwonly_names), kwonly_defaults.n > 0 and kwonly_defaults or N,
      ann)
  end)
end
