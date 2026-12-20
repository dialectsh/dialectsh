-- SPDX-License-Identifier: MIT
-- Render postponed annotations for the future pass before name mangling.
-- Only primitive literals need runtime formatting.
local operators = require("operators")
local ast = require("ast")
local reject = require("diagnostics").reject
local M = {}

local delimiters = {
  Tuple={"(", ")"}, List={"[", "]"}, Set={"{", "}"}, GeneratorExp={"(", ")"},
  ListComp={"[", "]"}, SetComp={"{", "}"}, DictComp={"{", "}"},
}

local function precedence(expr)
  local kind = expr.kind
  if kind == "Lambda" or kind == "IfExp" then
    return operators.render_conditional
  end
  if kind == "BoolOp" then return expr.op == "Or" and operators.render_or or operators.render_and end
  if kind == "UnaryOp" then return expr.op == "Not" and operators.render_not or operators.render_unary end
  if kind == "Compare" then return operators.render_compare end
  if kind == "BinOp" then return operators.by_kind[expr.op].render_level end
  return operators.render_primary
end

local Renderer = {}
Renderer.__index = Renderer

local function new_renderer(root)
  return setmetatable({root=root, pieces={}}, Renderer)
end

function Renderer:add(text)
  ast.append_text(self.pieces, self.root, text)
end

function Renderer:literal(expr)
  if expr.kind == "Constant" and expr.value == math.huge then
    return self:add("1e309")
  end
  if expr.kind == "Complex" and expr.imag == math.huge then
    return self:add("1e309j")
  end
  local part = ast.node(expr, "FormattedValue", {value=expr})
  -- !r uses the scalar spelling from repr().
  part.conversion = ast.repr_conversion
  self.pieces[#self.pieces + 1] = part
end

function Renderer:joined()
  if #self.pieces == 1 and self.pieces[1].kind == "Constant" then
    return self.pieces[1]
  end
  return ast.node(self.root, "JoinedStr", {values=self.pieces})
end

function Renderer:sequence(items, singleton)
  for i, item in ipairs(items) do
    if i > 1 then self:add(", ") end
    self:emit(item)
  end
  if singleton and #items == 1 then
    self:add(",")
  end
end

function Renderer:tuple_body(expr)
  if expr.kind == "Tuple" and #expr.elts > 0 then self:sequence(expr.elts, true)
  else self:emit(expr) end
end

function Renderer:parameters(arguments)
  local count = 0
  local function arg(name, default)
    if count > 0 then self:add(", ") end
    self:add(name)
    if default then
      self:add("=")
      self:emit(default)
    end
    count = count + 1
  end
  for i, name, default in ast.positional_parameters(arguments) do
    arg(name, default)
    if i == #arguments.posonlyargs then self:add(", /") end
  end
  if arguments.vararg or #arguments.kwonlyargs > 0 then
    arg("*" .. (arguments.vararg or ""))
  end
  for i, name in ipairs(arguments.kwonlyargs) do arg(name, arguments.kw_defaults[i]) end
  if arguments.kwarg then arg("**" .. arguments.kwarg) end
end

function Renderer:call(expr)
  self:emit(expr.func, operators.render_primary)
  if #expr.args == 1 and #expr.keywords == 0 and expr.args[1].kind == "GeneratorExp" then
    return self:emit(expr.args[1])
  end
  self:add("(")
  self:sequence(expr.args)
  for i, kw in ipairs(expr.keywords) do
    if i > 1 or #expr.args > 0 then
      self:add(", ")
    end
    self:add(kw.arg and kw.arg .. "=" or "**")
    self:emit(kw.value)
  end
  self:add(")")
end

function Renderer:comprehension(expr)
  local marks = delimiters[expr.kind]
  self:add(marks[1])
  if expr.kind == "DictComp" then
    self:emit(expr.key)
    self:add(": ")
    self:emit(expr.value)
  else
    self:emit(expr.elt)
  end
  for _, clause in ipairs(expr.generators) do
    self:add(clause.is_async and " async for " or " for ")
    self:tuple_body(clause.target)
    self:add(" in ")
    self:emit(clause.iter, operators.render_or)
    for _, test in ipairs(clause.ifs) do
      self:add(" if ")
      self:emit(test, operators.render_or)
    end
  end
  self:add(marks[2])
end

function Renderer:format_parts(expr)
  for _, part in ipairs(expr.values) do
    if part.kind == "Constant" then
      self:add((part.value:gsub("[{}]", "%0%0")))
    else
      self:add("{")
      if part.value.kind == "Dict" or part.value.kind == "Set"
        or part.value.kind == "DictComp" or part.value.kind == "SetComp" then
        self:add(" ")
      end
      self:emit(part.value, operators.render_or)
      if part.conversion ~= ast.no_conversion then self:add("!" .. string.char(part.conversion)) end
      if part.format_spec then
        self:add(":")
        self:format_parts(part.format_spec)
      end
      self:add("}")
    end
  end
end

function Renderer:operation(expr, level)
  local kind = expr.kind
  if kind == "BinOp" then
    local power = expr.op == "Pow"
    self:emit(expr.left, power and level + 1 or level)
    self:add(" " .. operators.by_kind[expr.op].symbol .. " ")
    self:emit(expr.right, power and level or level + 1)
  elseif kind == "BoolOp" then
    for i, item in ipairs(expr.values) do
      if i > 1 then self:add(expr.op == "And" and " and " or " or ") end
      self:emit(item, level + 1)
    end
  elseif kind == "Compare" then
    self:emit(expr.left, level + 1)
    for i, op in ipairs(expr.ops) do
      self:add(" " .. operators.comparison_text[op] .. " ")
      self:emit(expr.comparators[i], level + 1)
    end
  elseif kind == "UnaryOp" then
    self:add(operators.unary_text[expr.op])
    if expr.op == "Not" then self:add(" ") end
    self:emit(expr.operand, level)
  elseif kind == "IfExp" then
    self:emit(expr.body, level + 1)
    self:add(" if ")
    self:emit(expr.test, level + 1)
    self:add(" else ")
    self:emit(expr.orelse, level)
  elseif kind == "Lambda" then
    local arguments = expr.args
    self:add("lambda")
    if #arguments.args + #arguments.posonlyargs + #arguments.kwonlyargs > 0 or arguments.vararg or arguments.kwarg then
      self:add(" ")
    end
    self:parameters(arguments)
    self:add(": ")
    self:emit(expr.body)
  end
end

function Renderer:atom(expr)
  local kind = expr.kind
  if kind == "Name" then self:add(expr.id)
  elseif kind == "Ellipsis" then self:add("...")
  elseif kind == "Constant" or kind == "Bytes" or kind == "BigInt" or kind == "Complex" then self:literal(expr)
  elseif kind == "Call" then self:call(expr)
  elseif kind == "Attribute" then
    self:emit(expr.value, operators.render_primary)
    if expr.value.kind == "BigInt" or (expr.value.kind == "Constant" and math.type(expr.value.value) == "integer") then
      self:add(" ")
    end
    self:add("." .. expr.attr)
  elseif kind == "Subscript" then
    self:emit(expr.value, operators.render_primary)
    self:add("[")
    self:tuple_body(expr.slice)
    self:add("]")
  elseif kind == "Slice" then
    self:emit(expr.lower)
    self:add(":")
    self:emit(expr.upper)
    if expr.step then
      self:add(":")
      self:emit(expr.step)
    end
  elseif kind == "Starred" then
    self:add("*")
    self:emit(expr.value, operators.by_kind.BitOr.render_level)
  elseif expr.generators then self:comprehension(expr)
  elseif kind == "Tuple" or kind == "List" or kind == "Set" then
    self:add(delimiters[kind][1])
    self:sequence(expr.elts, kind == "Tuple")
    self:add(delimiters[kind][2])
  elseif kind == "Dict" then
    self:add("{")
    for i, value in ipairs(expr.values) do
      if i > 1 then self:add(", ") end
      if expr.keys[i] then
        self:emit(expr.keys[i])
        self:add(": ")
      else
        self:add("**")
      end
      self:emit(value)
    end
    self:add("}")
  elseif kind == "JoinedStr" then
    self:add("f")
    local nested = new_renderer(self.root)
    nested:format_parts(expr)
    self:literal(nested:joined())
  elseif kind == "NamedExpr" then
    self:add("(" .. expr.target.id .. " := ")
    self:emit(expr.value)
    self:add(")")
  elseif kind == "Yield" or kind == "YieldFrom" then
    self:add(kind == "Yield" and "(yield" or "(yield from")
    if expr.value then
      self:add(" ")
      self:tuple_body(expr.value)
    end
    self:add(")")
  else reject(expr, "unsupported postponed annotation") end
end

function Renderer:emit(expr, minimum)
  if not expr then return end
  local level = precedence(expr)
  local wrap = minimum and level < minimum
  if wrap then self:add("(") end
  if level == operators.render_primary then self:atom(expr) else self:operation(expr, level) end
  if wrap then self:add(")") end
end

function M.render(root)
  local renderer = new_renderer(root)
  renderer:emit(root)
  return renderer:joined()
end

return M
