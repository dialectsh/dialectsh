-- SPDX-License-Identifier: MIT
-- Recursive descent for fe_python. Locations are one-based and false marks
-- missing list entries. Async def, for and with use ordinary nodes with is_async.
local lex = require("lex")
local literals = require("literal")
local operators = require("operators")
local ast = require("ast")
local diagnostics = require("diagnostics")
local syntax_at = diagnostics.at
local Parser = {}
Parser.__index = Parser

local function new(tokens, limit)
  return setmetatable({tokens=tokens, index=1, current=tokens[1], digit_limit=limit or literals.max_decimal_digits}, Parser)
end

local node = ast.node

function Parser:advance()
  local previous = self.current
  self.index = self.index + 1
  self.current = self.tokens[self.index]
  return previous
end

function Parser:take(text)
  if self.current.value == text then return self:advance() end
end

function Parser:expect(text)
  if not self:take(text) then syntax_at(self.current, "expected '" .. text .. "'") end
end

function Parser:expect_kind(kind, message)
  if self.current.kind ~= kind then
    local at = self.current
    diagnostics.syntax(at.line, at.col, message, kind == "INDENT" and at.kind == "EOF")
  end
  self:advance()
end

local reserved = {}
for word in ([[
  False None True and as assert async await break class continue def del elif
  else except finally for from global if import in is lambda nonlocal not or
  pass raise return try while with yield
]]):gmatch("%S+") do
  reserved[word] = true
end

local function is_identifier(token)
  return token.kind == "NAME" and not reserved[token.value]
end

function Parser:name()
  local token = self.current
  if not is_identifier(token) then
    syntax_at(token, "expected an identifier")
  end
  self:advance()
  local value = token.normalized or token.value
  if value == "True" or value == "False" or value == "None" then
    syntax_at(token, "invalid constant identifier")
  end
  return value
end

local function binding(at, name)
  if name == "__debug__" then syntax_at(at, "cannot bind __debug__") end
  return name
end

local function target(expr, mode)
  local kind = expr.kind
  if kind == "Name" then
    binding(expr, expr.id)
  elseif kind == "Attribute" then
    if mode ~= "delete" and mode ~= "augment" then
      binding(expr, expr.attr)
    end
  elseif mode ~= "single" and mode ~= "augment" and (kind == "List" or kind == "Tuple") then
    local starred = false
    for _, item in ipairs(expr.elts) do
      if item.kind == "Starred" then
        if mode == "delete" then syntax_at(item, "cannot delete a starred expression") end
        if starred then syntax_at(item, diagnostics.multiple_stars) end
        starred = true
        target(item.value)
      else
        target(item, mode)
      end
    end
  elseif kind ~= "Subscript" then
    syntax_at(expr, diagnostics.invalid_target)
  end
  return expr
end

-- Preserve oversized positive magnitudes for the runtime, including
-- 2**63. A leading minus is a separate unary operator in Python.
local bases = {x=16, b=2, o=8}
local function number(token, limit)
  local text = token.value:lower():gsub("_", "")
  if text:sub(-1) == "j" then
    local imag = tonumber(text:sub(1, -2))
    if not imag then syntax_at(token, "invalid imaginary literal") end
    return node(token, "Complex", {real=0.0, imag=imag * 1.0})
  end
  local base = bases[text:match("^0([xbo])")]
  if not base and text:find("[.e]") then
    local value = tonumber(text)
    if not value then syntax_at(token, "invalid float") end
    return node(token, "Constant", {value=value})
  end
  if base then text = text:sub(3)
  elseif limit > 0 and #text > limit then
    syntax_at(token, "exceeds the limit of " .. limit .. " digits")
  end
  base = base or 10
  local value = 0
  for i = 1, #text do
    local digit = tonumber(text:sub(i, i), base)
    if value > (math.maxinteger - digit) // base then
      return node(token, "BigInt", {value=text, base=base})
    end
    value = value * base + digit
  end
  return node(token, "Constant", {value=value})
end

-- A replacement field is parsed as an expression inside implicit parentheses.
-- Locate its tokens in the original file, including for multiline fields.
local function field_expression(field, limit)
  local ok, tokens = pcall(lex.tokens, "(" .. field.expr .. ")")
  local function locate(token)
    if token.line == 1 then token.col = token.col + field.col - 2 end
    token.line = token.line + field.line - 1
  end
  if not ok then
    if diagnostics.is_syntax_error(tokens) then locate(tokens) end
    error(tokens, 0)
  end
  for _, token in ipairs(tokens) do locate(token) end
  local parser = new(tokens, limit)
  parser:expect("(")
  local value = parser:rhs()
  parser:expect(")")
  parser:expect_kind("NEWLINE", "invalid f-string expression")
  if parser.current.kind ~= "EOF" then syntax_at(parser.current, "invalid f-string expression") end
  return value
end

local function format_parts(at, values, pieces, limit)
  for _, part in ipairs(pieces) do
    if part.expr then
      local field = node(part, "FormattedValue", {value=field_expression(part, limit)})
      local conversion = part.conversion and part.conversion:byte()
      if part.debug then
        ast.append_text(values, part, part.debug)
        if not part.format then conversion = conversion or ast.repr_conversion end
      end
      field.conversion = conversion or ast.no_conversion
      if part.format then
        field.format_spec = node(part, "JoinedStr", {values={}})
        format_parts(part, field.format_spec.values, part.format, limit)
      end
      values[#values + 1] = field
    else
      ast.append_text(values, at, part.value)
    end
  end
end

function Parser:strings()
  local first, values, formatted = self.current, {}, false
  local bytes = first.bytes
  -- Plain literals side by side, joined once.
  local run, start = {}, nil
  local function join()
    if #run > 0 then ast.append_text(values, start, table.concat(run)) end
    run = {}
  end
  while self.current.kind == "STRING" do
    local token = self:advance()
    if bytes ~= token.bytes then
      syntax_at(token, "cannot mix bytes and nonbytes literals")
    end
    if token.fstring then
      formatted = true
      join()
      format_parts(token, values, lex.fstring(token.value, token.line, token.col), self.digit_limit)
    else
      local text = lex.decode(token.value, token.line, token.col)
      if #run == 0 then start = token end
      if text ~= "" then run[#run + 1] = text end
    end
  end
  join()
  if formatted then return node(first, "JoinedStr", {values=values}) end
  if bytes then return node(first, "Bytes", {value=values[1] and values[1].value or ""}) end
  return values[1] or node(first, "Constant", {value=""})
end

-- Parameter declarations share a grammar between def and lambda. The slash
-- splits positional names but defaults span both groups, in source order.
function Parser:parameters(stop)
  local args = node(self.current, "arguments", {posonlyargs={}, args={}, defaults={}, kwonlyargs={}, kw_defaults={}})
  local allow_annotations = stop == ")"
  local used, star = {}, false
  local function parameter(vararg)
    local at = self.current
    local name = binding(at, self:name())
    if used[name] then syntax_at(at, diagnostics.duplicate_parameter(name)) end
    used[name] = true
    if allow_annotations and self:take(":") then
      args.annotations = args.annotations or {}
      args.annotations[name] = vararg and self:item(self.expression) or self:expression()
    end
    return name
  end

  local function add_parameter(at, name, default)
    if star then
      args.kwonlyargs[#args.kwonlyargs + 1] = name
      args.kw_defaults[#args.kw_defaults + 1] = default
      return
    end
    args.args[#args.args + 1] = name
    if default then
      args.defaults[#args.defaults + 1] = default
    elseif #args.defaults > 0 then
      syntax_at(at, "parameter without a default follows parameter with a default")
    end
  end

  while self.current.value ~= stop do
    local at = self.current
    if args.kwarg then syntax_at(at, "parameter follows **kwargs") end
    if self:take("/") then
      if star or #args.posonlyargs > 0 or #args.args == 0 then
        syntax_at(at, "invalid positional-only separator")
      end
      args.posonlyargs, args.args = args.args, {}
    elseif self:take("**") then
      args.kwarg = parameter()
    elseif self:take("*") then
      if star then syntax_at(at, "duplicate '*' parameter") end
      star = true
      if self.current.value ~= "," then args.vararg = parameter(true) end
    else
      local name = parameter()
      local default = self:take("=") and self:expression() or false
      add_parameter(at, name, default)
    end
    if not self:take(",") then break end
  end
  if star and not args.vararg and #args.kwonlyargs == 0 then
    syntax_at(self.current, "named arguments must follow bare '*'")
  end
  self:expect(stop)
  return args
end

function Parser:binary(minimum, nesting)
  local at = self.current
  -- Prefix and right-associative operators recurse before check_depth
  -- can see a tree. Bound that stack independently of left-folded chains.
  nesting = nesting or 0
  if nesting >= 8192 then
    error({k="syntax", line=at.line, col=at.col, parser_stack=true,
      m="Parser stack overflowed - Python source too complex to parse"}, 0)
  end
  local left
  if at.value ~= "not" and operators.unary[at.value] then
    self:advance()
    left = node(at, "UnaryOp", {op=operators.unary[at.value], operand=self:binary(operators.parse_unary, nesting+1)})
  elseif self:take("await") then
    left = node(at, "Await", {value=self:primary()})
  else
    left = self:primary()
  end
  while true do
    local op = operators.by_symbol[self.current.value]
    if not op or op.parse_level < minimum then
      return left
    end
    local operator_token = self:advance()
    -- Power binds tighter than unary minus on its left, looser on its right.
    local right = self:binary(op.kind == "Pow" and operators.parse_unary or op.parse_level + 1, nesting+1)
    left = node(at, "BinOp", {left=left, op=op.kind, right=right,
      anchor=operator_token.col, anchor_end=operator_token.col + #operator_token.value})
    local last = self.tokens[self.index - 1]
    if last.line == at.line then left.finish = last.col + #last.value end
  end
end

function Parser:bitwise_or()
  return self:binary(operators.by_kind.BitOr.parse_level)
end

-- Comparisons and Boolean chains are single AST nodes. Parenthesized
-- subexpressions remain separate nodes even when their operators match.
function Parser:comparison()
  local at = self.current
  if self:take("not") then
    return node(at, "UnaryOp", {op=operators.unary["not"], operand=self:comparison()})
  end
  local left = self:bitwise_or()
  local result
  while true do
    local op = operators.comparisons[self.current.value]
    if self:take("not") then
      self:expect("in")
      op = operators.comparisons["not in"]
    elseif op then
      self:advance()
      if op == "Is" and self:take("not") then
        op = operators.comparisons["is not"]
      end
    else
      return result or left
    end
    result = result or node(at, "Compare", {left=left, ops={}, comparators={}})
    result.ops[#result.ops + 1] = op
    result.comparators[#result.comparators + 1] = self:bitwise_or()
  end
end

local function boolean_chain(self, parse, word, op)
  local at = self.current
  local first = parse(self)
  if self.current.value ~= word then return first end
  local values = {first}
  while self:take(word) do values[#values + 1] = parse(self) end
  return node(at, "BoolOp", {op=op, values=values})
end

function Parser:conjunction()
  return boolean_chain(self, self.comparison, "and", "And")
end

function Parser:disjunction()
  return boolean_chain(self, self.conjunction, "or", "Or")
end

function Parser:expression()
  local at = self.current
  if self:take("lambda") then
    local args = self:parameters(":")
    return node(at, "Lambda", {args=args, body=self:expression()})
  end
  local body = self:disjunction()
  if not self:take("if") then return body end
  local test = self:disjunction()
  self:expect("else")
  return node(at, "IfExp", {body=body, test=test, orelse=self:expression()})
end

function Parser:named()
  local at = self.current
  if at.kind == "NAME" and self.tokens[self.index + 1].value == ":=" then
    local name = target(node(at, "Name", {id=self:name()}))
    self:advance()
    return node(at, "NamedExpr", {target=name, value=self:expression()})
  end
  return self:expression()
end

function Parser:item(parse)
  local star = self:take("*")
  if star then return node(star, "Starred", {value=self:bitwise_or()}) end
  return parse(self)
end

function Parser:line_end()
  return self.current.kind == "NEWLINE" or self.current.value == ";"
end

local function single_expression(first)
  if first.kind == "Starred" then syntax_at(first, "expected a comma after starred expression") end
  return first
end

-- A single trailing comma makes a tuple.
function Parser:comma_list(parse, at_end)
  local at = self.current
  local first = self:item(parse)
  if self.current.value ~= "," then return single_expression(first) end
  local elts = {first}
  while self:take(",") and not at_end(self.current.value) do
    elts[#elts + 1] = self:item(parse)
  end
  return node(at, "Tuple", {elts=elts, unparenthesized=true})
end

-- Loop targets stop before 'in', which would otherwise start a comparison.
function Parser:expressions(loop_target)
  local function parse()
    if loop_target then return self:bitwise_or() end
    return self:expression()
  end
  return self:comma_list(parse, function(token)
    return self:line_end() or token == "=" or token == ":" or token == ")" or (loop_target and token == "in")
  end)
end

function Parser:yield_expr()
  local at = self:advance()
  if self:take("from") then return node(at, "YieldFrom", {value=self:expression()}) end
  local result = node(at, "Yield")
  if not self:line_end() and self.current.value ~= ")" then
    result.value = self:expressions()
  end
  return result
end

local function check_iterable(expr)
  if type(expr) ~= "table" then return end
  if expr.kind == "NamedExpr" then
    syntax_at(expr, "assignment expression in comprehension iterable")
  end
  for _, value in pairs(expr) do check_iterable(value) end
end

function Parser:comprehension_start()
  return self.current.value == "for" or self.current.value == "async"
end

function Parser:generators()
  local generators = {}
  while self:comprehension_start() do
    local at = self.current
    local clause = node(at, "comprehension", {ifs={}, is_async=self:take("async") ~= nil})
    self:expect("for")
    clause.target = target(self:expressions(true))
    self:expect("in")
    clause.iter = self:disjunction()
    check_iterable(clause.iter)
    while self:take("if") do clause.ifs[#clause.ifs + 1] = self:disjunction() end
    generators[#generators + 1] = clause
  end
  return generators
end

function Parser:sequence(at, kind, stop, first)
  local elts = {}
  if not first and self:take(stop) then
    return node(at, kind, {elts=elts})
  end
  if kind == "Tuple" and self.current.value == "yield" then
    local result = self:yield_expr()
    self:expect(stop)
    return result
  end
  first = first or self:item(self.named)
  if self:comprehension_start() then
    if first.kind == "Starred" then syntax_at(first, "unpacking in a comprehension") end
    local comp = kind == "Tuple" and "GeneratorExp" or kind .. "Comp"
    local generators = self:generators()
    self:expect(stop)
    return node(at, comp, {elt=first, generators=generators})
  end
  if kind == "Tuple" and self:take(stop) then
    return single_expression(first)
  end
  elts[1] = first
  while self:take(",") and self.current.value ~= stop do
    elts[#elts + 1] = self:item(self.named)
  end
  self:expect(stop)
  return node(at, kind, {elts=elts})
end

function Parser:braces(at)
  local keys, values = {}, {}
  while self.current.value ~= "}" do
    local key, value
    if self:take("**") then
      key, value = false, self:bitwise_or()
    else
      local start = self.current
      key = self:item(self.named)
      if #keys == 0 and self.current.value ~= ":" then
        return self:sequence(at, "Set", "}", key)
      end
      if key.kind == "Starred" or (key.kind == "NamedExpr" and start.value ~= "(") then
        syntax_at(key, "invalid dictionary key")
      end
      self:expect(":")
      value = self:expression()
      if #keys == 0 and self:comprehension_start() then
        local generators = self:generators()
        self:expect("}")
        return node(at, "DictComp", {key=key, value=value, generators=generators})
      end
    end
    keys[#keys + 1], values[#values + 1] = key, value
    if not self:take(",") then break end
  end
  self:expect("}")
  return node(at, "Dict", {keys=keys, values=values})
end

function Parser:atom()
  local at = self.current
  if self:take("(") then return self:sequence(at, "Tuple", ")") end
  if self:take("[") then return self:sequence(at, "List", "]") end
  if self:take("{") then return self:braces(at) end
  if self:take("True") then return node(at, "Constant", {value=true}) end
  if self:take("False") then return node(at, "Constant", {value=false}) end
  if self:take("None") then return node(at, "Constant") end
  if self:take("...") then return node(at, "Ellipsis") end
  if at.kind == "STRING" then return self:strings() end
  if at.kind == "NUMBER" then return number(self:advance(), self.digit_limit) end
  if is_identifier(at) then
    return node(at, "Name", {id=self:name(), finish=at.col + #at.value})
  end
  syntax_at(at, "expected an expression")
end

function Parser:slice_item()
  local at = self.current
  local lower
  if at.value ~= ":" then lower = self:item(self.named) end
  if not self:take(":") then return lower end
  if lower and (lower.kind == "Starred" or (lower.kind == "NamedExpr" and at.value ~= "(")) then
    syntax_at(at, "invalid slice bound")
  end
  local result = node(at, "Slice", {lower=lower})
  local function bound()
    local next_token = self.current.value
    if next_token ~= ":" and next_token ~= "," and next_token ~= "]" then
      return self:expression()
    end
  end
  result.upper = bound()
  if self:take(":") then result.step = bound() end
  return result
end

function Parser:subscript()
  local at = self.current
  local value = self:slice_item()
  if self.current.value == "," or value.kind == "Starred" then
    local elts = {value}
    while self:take(",") and self.current.value ~= "]" do elts[#elts + 1] = self:slice_item() end
    value = node(at, "Tuple", {elts=elts})
  end
  self:expect("]")
  return value
end

function Parser:arguments(open, class_bases)
  local args, keywords, used = {}, {}, {}
  local unpack = false
  while self.current.value ~= ")" do
    local at = self.current
    if self:take("**") then
      unpack = true
      keywords[#keywords + 1] = node(at, "keyword", {value=self:expression()})
    elseif at.kind == "NAME" and self.tokens[self.index + 1].value == "=" then
      local name = binding(at, self:name())
      if used[name] then syntax_at(at, diagnostics.repeated_keyword(name)) end
      used[name] = true
      self:advance()
      keywords[#keywords + 1] = node(at, "keyword", {arg=name, value=self:expression()})
    elseif self:take("*") then
      if unpack then syntax_at(at, "iterable unpacking follows keyword unpacking") end
      args[#args + 1] = node(at, "Starred", {value=self:expression()})
    else
      if #keywords > 0 then syntax_at(at, "positional argument follows keyword argument") end
      local arg = self:named()
      if self:comprehension_start() then
        if #args > 0 or class_bases then
          syntax_at(at, "generator expression must be parenthesized")
        end
        args[1] = node(open, "GeneratorExp", {elt=arg, generators=self:generators()})
        break
      end
      args[#args + 1] = arg
    end
    if not self:take(",") then break end
  end
  self:expect(")")
  return args, keywords
end

function Parser:primary()
  local at = self.current
  local value = self:atom()
  while true do
    local token = self.current
    if self:take(".") then
      value = node(at, "Attribute", {value=value, attr=self:name()})
    elseif self:take("[") then
      value = node(at, "Subscript", {value=value, slice=self:subscript()})
    elseif self:take("(") then
      local args, keywords = self:arguments(token)
      value = node(at, "Call", {func=value, args=args, keywords=keywords})
    else
      return value
    end
    local last = self.tokens[self.index - 1]
    if last.line == at.line then
      value.finish = last.col + #last.value
      if value.kind ~= "Attribute" then value.anchor, value.anchor_end = token.col, value.finish end
    end
  end
end

function Parser:rhs()
  if self.current.value == "yield" then return self:yield_expr() end
  return self:expressions()
end

function Parser:assignment()
  local at = self.current
  local value = self:expressions()
  if self:take(":") then
    target(value, "single")
    -- Parentheses around a name disable recording in __annotations__.
    local simple = value.kind == "Name" and at.value ~= "("
    local annotation = self:expression()
    local rhs = self:take("=") and self:rhs() or nil
    return node(at, "AnnAssign", {target=value, simple=simple, annotation=annotation, value=rhs})
  end
  local op = operators.by_symbol[self.current.value:match("^(.+)=$")]
  if op then
    self:advance()
    target(value, "augment")
    return node(at, "AugAssign", {target=value, op=op.kind, value=self:rhs()})
  end
  if self.current.value ~= "=" then return node(at, "Expr", {value=value}) end
  local targets = {}
  while self:take("=") do
    targets[#targets + 1] = target(value)
    value = self:rhs()
  end
  return node(at, "Assign", {targets=targets, value=value})
end

local function dotted(parser)
  local parts = {parser:name()}
  while parser:take(".") do parts[#parts + 1] = parser:name() end
  return table.concat(parts, "."), parts
end

function Parser:import_statement()
  local at = self.current
  local result = node(at, "Import", {names={}, level=0})
  local from = self:take("from")
  if from then
    while self.current.value == "." or self.current.value == "..." do
      result.level = result.level + #self:advance().value
    end
    if result.level > 0 and self.current.value == "import" then result.source = ""
    else result.source = dotted(self) end
  end
  self:expect("import")
  if from and self:take("*") then
    result.star = true
    return result
  end
  local grouped = from and self:take("(")
  repeat
    local start = self.current
    local name, parts
    if from then name = self:name() else name, parts = dotted(self) end
    local alias = self:take("as") and self:name()
    local key = binding(start, alias or (parts and parts[1] or name))
    result.names[#result.names + 1] = {name=name, target=node(start, "Name", {id=key}), path=alias and parts, asname=alias}
    if not self:take(",") then break end
  until grouped and self.current.value == ")"
  if grouped then self:expect(")") end
  return result
end

local simple = {pass="Pass", ["break"]="Break", continue="Continue"}
function Parser:simple_statement()
  local at = self.current
  if at.value == "type" and is_identifier(self.tokens[self.index + 1]) then
    return self:type_alias()
  end
  if simple[at.value] then
    self:advance()
    return node(at, simple[at.value])
  elseif self:take("return") then
    local result = node(at, "Return")
    if not self:line_end() then result.value = self:expressions() end
    return result
  elseif self:take("raise") then
    local result = node(at, "Raise")
    if not self:line_end() then
      result.exc = self:expression()
      if self:take("from") then result.cause = self:expression() end
    end
    return result
  elseif self:take("assert") then
    local start = self.current
    local result = node(at, "Assert", {test=self:expression()})
    local last = self.tokens[self.index - 1]
    if last.line == at.line then
      result.condition_span = {col=start.col, finish=last.col + #last.value}
    end
    if self:take(",") then result.msg = self:expression() end
    return result
  elseif self:take("global") or self:take("nonlocal") then
    local names = {self:name()}
    while self:take(",") do names[#names + 1] = self:name() end
    return node(at, at.value == "global" and "Global" or "Nonlocal", {names=names})
  elseif self:take("del") then
    local targets = {}
    repeat
      targets[#targets + 1] = target(self:expression(), "delete")
    until not self:take(",") or self:line_end()
    return node(at, "Delete", {targets=targets})
  elseif at.value == "yield" then
    return node(at, "Expr", {value=self:yield_expr()})
  elseif at.value == "import" or at.value == "from" then
    return self:import_statement()
  else
    return self:assignment()
  end
end

function Parser:line(body)
  repeat
    body[#body + 1] = self:simple_statement()
  until not self:take(";") or self.current.kind == "NEWLINE"
  self:expect_kind("NEWLINE", "expected end of statement")
end

function Parser:suite()
  self:expect(":")
  local body = {}
  if self.current.kind == "NEWLINE" then
    self:advance()
    self:expect_kind("INDENT", "expected an indented block")
    body = self:block()
    if #body == 0 then syntax_at(self.current, "expected a statement") end
    self:expect_kind("DEDENT", "expected end of block")
  else
    self:line(body)
  end
  return body
end

local function annotation_scope(expr, what)
  if type(expr) ~= "table" then return end
  if expr.kind == "NamedExpr" or expr.kind == "Yield" or expr.kind == "YieldFrom" or expr.kind == "Await" then
    syntax_at(expr, "invalid expression in " .. what)
  end
  if expr.kind == "Lambda" then
    annotation_scope(expr.args.defaults, what)
    annotation_scope(expr.args.kw_defaults, what)
    return
  end
  for _, child in pairs(expr) do annotation_scope(child, what) end
end

function Parser:type_parameters()
  if not self:take("[") then return nil end
  local params, seen, default = {}, {}, false
  repeat
    local at = self.current
    local form = self:take("**") and "ParamSpec" or self:take("*") and "TypeVarTuple" or "TypeVar"
    local name = binding(self.current, self:name())
    if seen[name] then syntax_at(at, "duplicate type parameter '" .. name .. "'") end
    seen[name] = true
    local param = node(at, "TypeParameter", {name=name, form=form})
    if form == "TypeVar" and self:take(":") then
      local bound = self:expression()
      annotation_scope(bound, "type parameter")
      if bound.kind == "Tuple" then param.constraints = bound else param.bound = bound end
    end
    if self:take("=") then
      param.default = form == "TypeVarTuple" and self:item(self.expression) or self:expression()
      annotation_scope(param.default, "type parameter default")
      default = true
    elseif default then
      syntax_at(at, "non-default type parameter follows default type parameter")
    end
    params[#params + 1] = param
  until not self:take(",") or self.current.value == "]"
  self:expect("]")
  return params
end

function Parser:type_alias()
  local at = self:advance()
  local name = binding(self.current, self:name())
  local params = self:type_parameters()
  self:expect("=")
  local value = self:expression()
  annotation_scope(value, "type alias")
  return node(at, "TypeAlias", {name=name, type_params=params, value=value})
end

function Parser:definition()
  local decorators = {}
  while self:take("@") do
    decorators[#decorators + 1] = self:named()
    self:expect_kind("NEWLINE", "expected end of decorator")
  end
  local at = self.current
  local async = self:take("async")
  local def = self:take("def")
  if not def and (async or not self:take("class")) then
    diagnostics.syntax(at.line, at.col, "expected 'def' or 'class'", at.kind == "EOF")
  end
  local name = binding(self.current, self:name())
  local result = node(at, def and "FunctionDef" or "ClassDef",
    {name=name, decorator_list=decorators, is_async=async ~= nil, type_params=self:type_parameters()})
  if def then
    self:expect("(")
    result.args = self:parameters(")")
    if self:take("->") then result.returns = self:expression() end
    if result.type_params then
      annotation_scope(result.args.annotations, "generic function annotation")
      annotation_scope(result.returns, "generic function annotation")
    end
  else
    result.bases, result.keywords = {}, {}
    local open = self:take("(")
    if open then
      result.bases, result.keywords = self:arguments(open, true)
      if result.type_params then
        annotation_scope(result.bases, "generic class base")
        annotation_scope(result.keywords, "generic class keyword")
      end
    end
  end
  result.body = self:suite()
  return result
end

-- Each elif is an If alone in the else suite of the one before it. A loop
-- builds the chain, so that its length does not cost parser stack.
function Parser:conditional()
  local first, last
  repeat
    local at = self:advance()
    local branch = node(at, "If", {test=self:named(), orelse={}})
    branch.body = self:suite()
    if last then last.orelse[1] = branch end
    first, last = first or branch, branch
  until self.current.value ~= "elif"
  if self:take("else") then last.orelse = self:suite() end
  return first
end

function Parser:loop()
  local at = self:advance()
  local result
  if at.value == "for" then
    result = node(at, "For", {target=target(self:expressions(true))})
    self:expect("in")
    result.iter = self:expressions()
  else
    result = node(at, "While", {test=self:named()})
  end
  result.body = self:suite()
  result.orelse = self:take("else") and self:suite() or {}
  return result
end

function Parser:try_block()
  local result = node(self:advance(), "Try", {handlers={}, orelse={}, finalbody={}})
  result.body = self:suite()
  local bare = false
  while self.current.value == "except" do
    if bare then syntax_at(self.current, "bare except must come last") end
    local handler = node(self:advance(), "ExceptHandler")
    local starred = self:take("*") ~= nil
    if #result.handlers > 0 and result.starred ~= starred then
      syntax_at(handler, "cannot have both 'except' and 'except*' on the same 'try'")
    end
    result.starred = starred
    if starred and self.current.value == ":" then
      syntax_at(handler, "expected one or more exception types")
    end
    if self.current.value ~= ":" then
      handler.type = self:expression()
      if self:take("as") then handler.name = binding(self.current, self:name()) end
    else
      bare = true
    end
    handler.body = self:suite()
    result.handlers[#result.handlers + 1] = handler
  end
  if #result.handlers > 0 and self:take("else") then
    result.orelse = self:suite()
  end
  if self:take("finally") then
    result.finalbody = self:suite()
  elseif #result.handlers == 0 then
    local at = self.current
    diagnostics.syntax(at.line, at.col, "expected 'except' or 'finally'", at.kind == "EOF")
  end
  return result
end

-- Distinguish 'with (a, b):' (two managers) from 'with (a, b) as pair:'
-- (a single expression). Empty tuples, generators and the other forms
-- that need parentheses belong to an individual context expression.
function Parser:parenthesized_managers()
  if self.current.value ~= "(" then return false end
  local first = self.tokens[self.index + 1].value
  if first == ")" or first == "yield" then
    return false
  end
  local depth = 0
  for i = self.index, #self.tokens do
    local text = self.tokens[i].value
    if depth == 1 and (text == "for" or text == ":=") then
      return false
    end
    if depth == 1 and text == "*" and (i == self.index + 1 or self.tokens[i - 1].value == ",") then
      return false
    end
    if text == "(" or text == "[" or text == "{" then
      depth = depth + 1
    end
    if text == ")" or text == "]" or text == "}" then
      depth = depth - 1
      if depth == 0 then return self.tokens[i + 1].value == ":" end
    end
  end
  return false
end

function Parser:with_block()
  local result = node(self:advance(), "With", {items={}})
  local grouped = self:parenthesized_managers()
  if grouped then self:advance() end
  repeat
    local item = node(self.current, "withitem")
    item.context_expr = self:expression()
    if self:take("as") then item.optional_vars = target(self:expression()) end
    result.items[#result.items + 1] = item
  until not self:take(",") or (grouped and self.current.value == ")")
  if grouped then self:expect(")") end
  result.body = self:suite()
  return result
end

-- 'match' is a soft keyword. Only a logical line ending in a colon can
-- introduce a case block. Calls, subscripts and annotations remain ordinary
-- statements, including when 'case' itself is a name in the expression.
function Parser:match_header()
  if self.current.value ~= "match" then return false end
  for i = self.index + 1, #self.tokens do
    if self.tokens[i].kind == "NEWLINE" then return self.tokens[i - 1].value == ":" end
  end
  return false
end

function Parser:match_subject()
  return self:comma_list(self.named, function(token)
    return token == ":"
  end)
end

function Parser:capture_name()
  local at = self.current
  if at.value == "_" then syntax_at(at, "cannot use '_' as a target") end
  return binding(at, self:name())
end

function Parser:number_pattern(at, negative)
  if self.current.kind ~= "NUMBER" then syntax_at(self.current, "expected a number") end
  local left = self:atom()
  if self.current.value ~= "+" and self.current.value ~= "-" then
    if not negative then return left end
    if left.kind == "Complex" then return node(at, "Complex", {real=-0.0, imag=-left.imag}) end
    return node(at, "UnaryOp", {op="USub", operand=left})
  end
  if left.kind == "Complex" then syntax_at(at, "real number required in complex literal") end
  local subtract = self:advance().value == "-"
  if self.current.kind ~= "NUMBER" then syntax_at(self.current, "expected a number") end
  local right = self:atom()
  if right.kind ~= "Complex" then syntax_at(right, "imaginary number required in complex literal") end
  local real
  if left.kind == "BigInt" then
    real = literals.as_float(left.value, left.base)
    if real == math.huge then syntax_at(at, "integer too large in complex pattern") end
  else
    real = left.value
  end
  if negative then real = -real end
  if subtract then return node(at, "Complex", {real=real - 0.0, imag=0.0 - right.imag}) end
  return node(at, "Complex", {real=real + 0.0, imag=right.imag})
end

-- Pattern expressions have a restricted grammar. In particular a bare name
-- captures, whereas a dotted name is loaded each time the pattern is tried.
function Parser:pattern_value()
  local at = self.current
  local negative = self:take("-")
  if negative or at.kind == "NUMBER" then
    return self:number_pattern(at, negative)
  end
  if at.kind ~= "NAME" and at.kind ~= "STRING" then
    syntax_at(at, "expected a pattern")
  end
  local value = self:atom()
  if value.kind == "JoinedStr" then syntax_at(at, "formatted string in pattern") end
  if value.kind == "Name" then
    while self:take(".") do
      value = node(at, "Attribute", {value=value, attr=self:name()})
    end
  end
  return value
end

function Parser:class_pattern(at, cls)
  local result = node(at, "MatchClass", {cls=cls, patterns={}, kwd_attrs={}, kwd_patterns={}})
  local used = {}
  while self.current.value ~= ")" do
    local name = self.current
    if name.kind == "NAME" and self.tokens[self.index + 1].value == "=" then
      local attr = binding(name, self:name())
      if used[attr] then syntax_at(name, "attribute name repeated in class pattern: " .. attr) end
      used[attr] = true
      self:expect("=")
      result.kwd_attrs[#result.kwd_attrs + 1] = attr
      result.kwd_patterns[#result.kwd_patterns + 1] = self:pattern()
    else
      if #result.kwd_attrs > 0 then syntax_at(name, "positional patterns follow keyword patterns") end
      result.patterns[#result.patterns + 1] = self:pattern()
    end
    if not self:take(",") then break end
  end
  self:expect(")")
  return result
end

function Parser:mapping_pattern(at)
  local result = node(at, "MatchMapping", {keys={}, patterns={}})
  local seen, key_pool = {}, {}
  while self.current.value ~= "}" do
    if self:take("**") then
      result.rest = self:capture_name()
      self:take(",")
      break
    end
    local key = self:pattern_value()
    if key.kind == "Name" then syntax_at(key, "expected literal or dotted mapping key") end
    local literal = literals.literal_key(key, key_pool)
    if literal ~= nil then
      if seen[literal] then syntax_at(key, "mapping pattern checks duplicate key") end
      seen[literal] = true
    end
    self:expect(":")
    result.keys[#result.keys + 1] = key
    result.patterns[#result.patterns + 1] = self:pattern()
    if not self:take(",") then break end
  end
  self:expect("}")
  return result
end

-- The case header also permits an unparenthesized sequence. A single
-- parenthesized pattern is a group unless it has a trailing comma.
function Parser:pattern_list(at, stop)
  local result = node(at, "MatchSequence", {patterns={}})
  if stop and self:take(stop) then
    return result
  end
  repeat
    local star = self:take("*")
    local item
    if star then
      if result.star then syntax_at(star, "multiple starred names in sequence pattern") end
      result.star = #result.patterns + 1
      item = node(star, "MatchStar")
      if not self:take("_") then item.name = self:capture_name() end
    else
      item = self:pattern()
    end
    if #result.patterns == 0 and stop ~= "]" and self.current.value ~= "," then
      if star then syntax_at(star, "expected a comma after starred pattern") end
      if stop then self:expect(stop) end
      return item
    end
    result.patterns[#result.patterns + 1] = item
  until not self:take(",") or self.current.value == stop or self.current.value == "if" or self.current.value == ":"
  if stop then self:expect(stop) end
  return result
end

function Parser:closed_pattern()
  local at = self.current
  if self:take("(") then return self:pattern_list(at, ")") end
  if self:take("[") then return self:pattern_list(at, "]") end
  if self:take("{") then return self:mapping_pattern(at) end
  if self:take("_") then return node(at, "MatchAs") end
  local value = self:pattern_value()
  if value.kind == "Name" or value.kind == "Attribute" then
    if self:take("(") then return self:class_pattern(at, value) end
    if value.kind == "Name" then return node(at, "MatchAs", {name=binding(at, value.id)}) end
  elseif value.kind == "Constant" and (value.value == nil or type(value.value) == "boolean") then
    return node(at, "MatchSingleton", {value=value})
  end
  return node(at, "MatchValue", {value=value})
end

function Parser:pattern()
  local at = self.current
  local result = self:closed_pattern()
  if self.current.value == "|" then
    local patterns = {result}
    while self:take("|") do patterns[#patterns + 1] = self:closed_pattern() end
    result = node(at, "MatchOr", {patterns=patterns})
  end
  if self:take("as") then
    result = node(at, "MatchAs", {pattern=result, name=self:capture_name()})
  end
  return result
end

local function add_capture(targets, seen, at, name)
  if seen[name] then syntax_at(at, "multiple assignments to name '" .. name .. "' in pattern") end
  seen[name] = true
  -- Keep the original pattern spelling for staging. Private-name mangling
  -- can change the destination id.
  targets[#targets + 1] = node(at, "Name", {id=name, capture=name})
end

local validate_pattern

-- Each alternative must produce the same captures, possibly in a different
-- order. Only the first supplies assignment targets to the binding pass.
local function validate_alternatives(pattern, targets, seen, followed)
  local first, names
  for i, sub in ipairs(pattern.patterns) do
    local branch, bound = {}, {}
    validate_pattern(sub, branch, bound, followed or i < #pattern.patterns)
    if i == 1 then
      first, names = branch, bound
    else
      if #branch ~= #first then syntax_at(sub, "alternative patterns bind different names") end
      for name in pairs(bound) do
        if not names[name] then syntax_at(sub, "alternative patterns bind different names") end
      end
    end
  end
  for _, target in ipairs(first) do add_capture(targets, seen, target, target.id) end
end

function validate_pattern(pattern, targets, seen, followed)
  local kind = pattern.kind
  if kind == "MatchOr" then
    validate_alternatives(pattern, targets, seen, followed)
  elseif kind == "MatchAs" or kind == "MatchStar" then
    if pattern.pattern then
      validate_pattern(pattern.pattern, targets, seen, followed)
    elseif followed then
      local what = pattern.name and ("name capture '" .. pattern.name .. "'") or "wildcard"
      syntax_at(pattern, what .. " makes remaining patterns unreachable")
    end
    if pattern.name then add_capture(targets, seen, pattern, pattern.name) end
  else
    for _, sub in ipairs(pattern.patterns or {}) do validate_pattern(sub, targets, seen) end
    for _, sub in ipairs(pattern.kwd_patterns or {}) do validate_pattern(sub, targets, seen) end
    if pattern.rest then add_capture(targets, seen, pattern, pattern.rest) end
  end
end

function Parser:match_statement()
  local result = node(self:advance(), "Match", {subject=self:match_subject(), cases={}})
  self:expect(":")
  self:expect_kind("NEWLINE", "expected a newline")
  self:expect_kind("INDENT", "expected an indented case block")
  repeat
    local case = node(self.current, "match_case", {targets={}})
    self:expect("case")
    case.pattern = self:pattern_list(self.current)
    if self:take("if") then case.guard = self:named() end
    case.body = self:suite()
    validate_pattern(case.pattern, case.targets, {}, not case.guard and self.current.value == "case")
    result.cases[#result.cases + 1] = case
  until self.current.value ~= "case"
  self:expect_kind("DEDENT", "expected end of case block")
  return result
end

function Parser:async_statement()
  local keyword = self.tokens[self.index + 1].value
  if keyword == "def" then return self:definition() end
  local at = self:advance()
  if keyword ~= "for" and keyword ~= "with" then
    syntax_at(at, "expected 'def', 'for' or 'with'")
  end
  local statement = keyword == "for" and self:loop() or self:with_block()
  statement.line, statement.col, statement.is_async = at.line, at.col, true
  return statement
end

local compound = {
  async=Parser.async_statement,
  ["@"]=Parser.definition, def=Parser.definition, class=Parser.definition,
  ["if"]=Parser.conditional, ["for"]=Parser.loop, ["while"]=Parser.loop,
  try=Parser.try_block, with=Parser.with_block
}

function Parser:statement_into(body)
  local production = compound[self.current.value]
  if self:match_header() then
    body[#body + 1] = self:match_statement()
    return true
  elseif production then
    body[#body + 1] = production(self)
    return true
  elseif self.current.kind == "INDENT" then
    syntax_at(self.current, "unexpected indent")
  else
    self:line(body)
  end
end

function Parser:block()
  local body = {}
  while self.current.kind ~= "DEDENT" and self.current.kind ~= "EOF" do
    if self.current.kind == "NEWLINE" then
      self:advance()
    else
      self:statement_into(body)
    end
  end
  return body
end

local M = {}
-- Later passes recurse over the tree. Bound its depth here so that a long
-- operator chain or deep unary nesting is a syntax error, not a Lua stack
-- overflow or a generated chunk too large to load. Only nodes count, not
-- the lists between them, so an elif chain costs one level per branch.
-- CPython 3.13 takes sums and call chains of about 9990 levels and elif
-- chains of about 5950. The passes need well under a million Lua stack slots.
local max_depth, max_scope_depth = 10000, 1000
-- Charge these nodes against the compiler's nesting budget. Classes
-- contribute nested Lua blocks even though they emit no function here.
local counts_toward_scope_depth = {Lambda=true, FunctionDef=true, ClassDef=true, GeneratorExp=true}
local function check_depth(root)
  local stack, depths, scope_depths, top = {root}, {1}, {0}, 1
  while top > 0 do
    local node, depth, scope_depth = stack[top], depths[top], scope_depths[top]
    top = top - 1
    local at = node.line and node or root[1] or {}
    if depth > max_depth then
      error({k="syntax", line=at.line, col=at.col, recursion=true, m="too complex: nested too deeply"}, 0)
    end
    if counts_toward_scope_depth[node.kind] then scope_depth = scope_depth + 1 end
    if scope_depth > max_scope_depth then syntax_at(at, "too complex: functions nested too deeply") end
    for _, child in pairs(node) do
      if type(child) == "table" then
        top = top + 1
        stack[top] = child
        depths[top] = child.kind and depth + 1 or depth
        scope_depths[top] = scope_depth
      end
    end
  end
  return root
end

function Parser:skip_newlines()
  while self.current.kind == "NEWLINE" do self:advance() end
end

local function parse_body(source, mode, interactive, limit)
  local parser = new(lex.tokens(source), limit)
  if mode == "eval" then
    parser:skip_newlines()
    local at = parser.current
    local expr = parser:expressions()
    if expr.kind == "Tuple" and expr.unparenthesized then
      for _, item in ipairs(expr.elts) do
        if item.kind == "Starred" then syntax_at(item, "invalid syntax") end
      end
    end
    parser:skip_newlines()
    if parser.current.kind ~= "EOF" then syntax_at(parser.current, "invalid syntax") end
    return {node(at, "Expr", {value=expr})}
  end
  if mode == "single" then
    local body = {}
    parser:skip_newlines()
    if parser.current.kind == "EOF" then syntax_at(parser.current, "invalid syntax") end
    local compound_statement = parser:statement_into(body)
    parser:skip_newlines()
    if parser.current.kind ~= "EOF" then syntax_at(parser.current, "multiple statements found") end
    if interactive and compound_statement and source:sub(-2) ~= "\n\n" then
      local at = parser.current
      diagnostics.syntax(at.line, at.col, "incomplete input", true)
    end
    return body
  end
  local body = parser:block()
  if parser.current.kind ~= "EOF" then syntax_at(parser.current, "unexpected dedent") end
  return body
end

function M.parse(source, mode, interactive, limit)
  return check_depth(parse_body(source, mode, interactive, limit))
end

return M
