-- SPDX-License-Identifier: MIT
-- Project parser nodes into ordinary Python instances. A trailing * denotes
-- list fields and ? denotes optional fields, both for constructors and dump.
local schema = [[
mod Module body* type_ignores*
mod Expression body
mod Interactive body*
stmt FunctionDef name args body* decorator_list* returns? type_comment? type_params*
stmt AsyncFunctionDef name args body* decorator_list* returns? type_comment? type_params*
stmt ClassDef name bases* keywords* body* decorator_list* type_params*
stmt Return value?
stmt Delete targets*
stmt Assign targets* value type_comment?
stmt TypeAlias name type_params* value
stmt AugAssign target op value
stmt AnnAssign target annotation value? simple
stmt For target iter body* orelse* type_comment?
stmt AsyncFor target iter body* orelse* type_comment?
stmt While test body* orelse*
stmt If test body* orelse*
stmt With items* body* type_comment?
stmt AsyncWith items* body* type_comment?
stmt Match subject cases*
stmt Raise exc? cause?
stmt Try body* handlers* orelse* finalbody*
stmt TryStar body* handlers* orelse* finalbody*
stmt Assert test msg?
stmt Import names*
stmt ImportFrom module? names* level?
stmt Global names*
stmt Nonlocal names*
stmt Expr value
stmt Pass
stmt Break
stmt Continue
expr BoolOp op values*
expr NamedExpr target value
expr BinOp left op right
expr UnaryOp op operand
expr Lambda args body
expr IfExp test body orelse
expr Dict keys* values*
expr Set elts*
expr ListComp elt generators*
expr SetComp elt generators*
expr DictComp key value generators*
expr GeneratorExp elt generators*
expr Await value
expr Yield value?
expr YieldFrom value
expr Compare left ops* comparators*
expr Call func args* keywords*
expr FormattedValue value conversion format_spec?
expr JoinedStr values*
expr Constant value kind?
expr Attribute value attr ctx
expr Subscript value slice ctx
expr Starred value ctx
expr Name id ctx
expr List elts* ctx
expr Tuple elts* ctx
expr Slice lower? upper? step?
AST comprehension target iter ifs* is_async
excepthandler ExceptHandler type? name? body*
AST arguments posonlyargs* args* vararg? kwonlyargs* kw_defaults* kwarg? defaults*
AST arg arg annotation? type_comment?
AST keyword arg? value
AST alias name asname?
AST withitem context_expr optional_vars?
AST match_case pattern guard? body*
pattern MatchValue value
pattern MatchSingleton value
pattern MatchSequence patterns*
pattern MatchMapping keys* patterns* rest?
pattern MatchClass cls patterns* kwd_attrs* kwd_patterns*
pattern MatchStar name?
pattern MatchAs pattern? name?
pattern MatchOr patterns*
type_param TypeVar name bound? default_value?
type_param ParamSpec name default_value?
type_param TypeVarTuple name default_value?
]]

local operators = {
  {"operator", "Add Sub Mult MatMult Div Mod Pow LShift RShift BitOr BitXor BitAnd FloorDiv"},
  {"unaryop", "Invert Not UAdd USub"},
  {"cmpop", "Eq NotEq Lt LtE Gt GtE Is IsNot In NotIn"},
  {"boolop", "And Or"},
  {"expr_context", "Load Store Del"},
}

return function(P, G)
  local N = P.none
  local types, singletons = {}, {}
  local specs = setmetatable({}, {__index=function(known, cls)
    for _, parent in ipairs(cls.mro or {}) do
      local spec = rawget(known, parent)
      if spec then return spec end
    end
  end})
  local locations = P.tuple({"lineno", "col_offset", "end_lineno", "end_col_offset"})
  local function define(base, name, fields)
    local names, spec = {}, {}
    for field, mode in fields:gmatch("([%w_]+)([*?]?)") do
      names[#names+1] = field
      spec[field] = mode
    end
    local positioned = base == "expr" or base == "stmt" or base == "pattern" or base == "excepthandler"
      or base == "type_param" or name == "arg" or name == "keyword" or name == "alias"
    spec.order, spec.positioned = names, positioned
    local namespace = {__module__="ast", _fields=P.tuple(names), _attributes=positioned and locations or P.tuple({})}
    if not base then
      namespace.__init__ = P.native_method(function(args, kw)
        local obj = args[1]
        local keys = P.attr(obj, "_fields")
        if P.kind(keys) ~= "tuple" then P.fail("TypeError", "_fields must be a tuple") end
        if #args > keys.n + 1 then P.fail("TypeError", "too many positional arguments") end
        for i = 2, #args do obj.attrs[keys.data[i-1]] = args[i] end
        for _, pair in ipairs(kw) do
          if obj.attrs[pair[1]] ~= nil then P.fail("TypeError", "multiple values for argument") end
          obj.attrs[pair[1]] = pair[2]
        end
        for _, key in ipairs(keys.data) do
          if obj.attrs[key] == nil then
            local mode = specs[obj.cls][key]
            if mode == "*" then obj.attrs[key] = P.list({})
            elseif mode == "?" then obj.attrs[key] = N
            elseif key == "ctx" then obj.attrs[key] = singletons.Load end
          end
        end
        return N
      end)
    end
    local cls = P.class(name, {types[base]}, namespace)
    G[name], types[name], specs[cls] = cls, cls, spec
  end
  define(nil, "AST", "")
  for line in schema:gmatch("[^\n]+") do
    local base, name, fields = line:match("^([%w_]+) ([%w_]+)%s*(.*)$")
    if not types[base] then define("AST", base, "") end
    define(base, name, fields)
  end
  for _, family in ipairs(operators) do
    define("AST", family[1], "")
    for name in family[2]:gmatch("%S+") do
      define(family[1], name, "")
      singletons[name] = P.instance(types[name])
    end
  end

  local function convert(node, context)
    local kind = node.kind
    if node.is_async and (kind == "For" or kind == "With" or kind == "FunctionDef") then kind = "Async" .. kind end
    if kind == "Import" and node.source then kind = "ImportFrom" end
    if kind == "Try" and node.starred then kind = "TryStar" end
    if kind == "TypeParameter" then kind = node.form end
    if kind == "BigInt" or kind == "Complex" or kind == "Bytes" or kind == "Ellipsis" then kind = "Constant" end
    local cls = types[kind]
    if not cls then P.fail("NotImplementedError", "unsupported AST node") end
    local obj = P.instance(cls)
    local attrs = obj.attrs
    if node.line and specs[cls].positioned then
      attrs.lineno, attrs.col_offset = node.line, node.col - 1
      attrs.end_lineno = node.finish and node.line or N
      attrs.end_col_offset = node.finish and node.finish - 1 or N
    end
    local function value(field, raw)
      if field == "ctx" then return singletons[context or "Load"] end
      if field == "kind" then return N end
      if field == "op" or field == "ops" then return singletons[raw] end
      if field == "simple" or field == "is_async" then return raw and 1 or 0 end
      if kind == "Constant" then
        if node.kind == "BigInt" then return P.ints.parse(raw, node.base, false) end
        if node.kind == "Bytes" then return P.bytes_literal(raw) end
        if node.kind == "Complex" then return P.complex(node.real, node.imag) end
        if node.kind == "Ellipsis" then return P.builtins.Ellipsis end
        if raw == nil then return N end
        return raw
      end
      if kind == "MatchSingleton" and field == "value" then return convert(raw).attrs.value end
      if kind == "TypeAlias" and field == "name" then return convert({kind="Name", id=raw}, "Store") end
      if field == "default_value" then raw = node.default end
      if field == "bound" then raw = raw or node.constraints end
      if field == "module" then raw = node.source ~= "" and node.source or nil end
      if not raw then return N end
      if kind == "arguments" and type(raw) == "string" then
        return convert({kind="arg", arg=raw, annotation=node.annotations and node.annotations[raw]})
      end
      if field == "names" and type(raw) == "table" then
        return convert({kind="alias", name=raw.name, asname=raw.asname})
      end
      if type(raw) ~= "table" then return raw end
      local ctx
      if field == "target" or field == "optional_vars" then ctx = "Store"
      elseif field == "targets" then ctx = kind == "Delete" and "Del" or "Store"
      elseif field == "elts" or kind == "Starred" then ctx = context end
      return convert(raw, ctx)
    end
    for _, field in ipairs(specs[cls].order) do
      if specs[cls][field] == "*" then
        local items = {}
        for i, child in ipairs(node[field] or {}) do items[i] = value(field, child) end
        if field == "names" and node.star then items[1] = convert({kind="alias", name="*"}) end
        attrs[field] = P.list(items)
      else
        attrs[field] = value(field, node[field])
      end
    end
    return obj
  end

  function P.ast_from_body(body, mode)
    if mode == "eval" then return convert({kind="Expression", body=body[1].value}) end
    return convert({kind=mode == "single" and "Interactive" or "Module", body=body})
  end
  return specs
end
