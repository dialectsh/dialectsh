-- SPDX-License-Identifier: MIT
-- CPython 3.13 introspection for simple straight-line function bodies.
-- This is a read-only projection of the AST. Execution always uses gen.lua.
local ast = require("ast")
local quote = require("scope").quote
local reject = require("diagnostics").reject
local M = {}

local function constant(expr)
  local value = expr.value
  if value == nil then return "P.none" end
  if type(value) == "string" then return quote(value) end
  if type(value) == "boolean" then return tostring(value) end
  if value == math.huge then return "(1.0/0.0)" end
  if value == -math.huge then return "(-1.0/0.0)" end
  if value ~= value then reject(expr, "unsupported numeric literal") end
  -- %a preserves the float subtype and all the bits of a finite double.
  return math.type(value) == "float" and string.format("%a", value) or tostring(value)
end

M.constant = constant

-- Arguments of BINARY_OP, and the number of two-byte inline caches
-- following each instruction that reserves any.
local binary = {
  Add=0, BitAnd=1, FloorDiv=2, LShift=3, MatMult=4, Mult=5, Mod=6,
  BitOr=7, Pow=8, RShift=9, Sub=10, Div=11, BitXor=12,
}
local op = {
  LOAD_ASSERTION_ERROR=23, MAKE_FUNCTION=26, NOP=30, POP_TOP=32, PUSH_NULL=34, RETURN_VALUE=36,
  BINARY_OP=45, CALL=53, COMPARE_OP=58, LOAD_ATTR=82, LOAD_CONST=83,
  LOAD_FAST=85, LOAD_FAST_LOAD_FAST=88, LOAD_GLOBAL=91, POP_JUMP_IF_TRUE=100,
  RAISE_VARARGS=101, RETURN_CONST=103, STORE_FAST=110, STORE_FAST_LOAD_FAST=111,
  STORE_GLOBAL=113, STORE_NAME=114, RESUME=149,
}
local cache = {BINARY_OP=1, CALL=3, COMPARE_OP=1, LOAD_ATTR=9, LOAD_GLOBAL=4, POP_JUMP_IF_TRUE=1}

M.operations = {}
for name, number in pairs(op) do
  M.operations[number] = {name=name, size=2 + (cache[name] or 0) * 2}
end

local function pool()
  local data, indices = {}, {}
  return data, function(value)
    if not indices[value] then
      indices[value] = #data
      data[#data+1] = value
    end
    return indices[value]
  end
end

local function literal(expr)
  if not expr then return "P.none" end
  if expr.kind == "Constant" then return constant(expr) end
  if expr.kind == "Bytes" then return "P.bytes_literal(" .. quote(expr.value) .. ")" end
  if expr.kind == "Ellipsis" then return "P.builtins.Ellipsis" end
  if expr.kind == "Tuple" then
    local items = {}
    for i, element in ipairs(expr.elts) do
      items[i] = literal(element)
      if not items[i] then return end
    end
    return "P.tuple({" .. table.concat(items, ",") .. "})"
  end
end

local function encoder()
  local chunks, offsets, size = {}, {}, 0
  local previous, last_arg, last_line
  local function emit(line, name, arg)
    arg = arg or 0
    if arg > 255 then return false end
    -- Adjacent local operations on one line share a word for small slots.
    if name == "LOAD_FAST" and last_line == line and last_arg < 16 and arg < 16
        and (previous == "LOAD_FAST" or previous == "STORE_FAST") then
      name = previous .. "_LOAD_FAST"
      arg = last_arg * 16 + arg
      chunks[#chunks] = nil
      size = size - 2
    end
    if last_line ~= line then
      offsets[#offsets+1] = size
      offsets[#offsets+1] = line
    end
    local bytes = string.char(op[name], arg) .. string.rep("\0\0", cache[name] or 0)
    chunks[#chunks+1] = bytes
    size = size + #bytes
    previous, last_arg, last_line = name, arg, line
    return true
  end
  return emit, function()
    offsets[#offsets+1] = size
    local result = "raw=" .. quote(table.concat(chunks)) .. ",lines={" .. table.concat(offsets, ",") .. "}"
    if #chunks == 2 and previous == "RETURN_CONST" then
      result = result .. ",return_slot=" .. (last_arg + 1)
    end
    return result
  end
end

local function description(finish, constants, names)
  -- Delay all Python values and line tables until introspection.
  return "function() return {" .. finish() .. ",constants={" .. table.concat(constants, ",") ..
    "},names={" .. table.concat(names, ",") .. "}} end"
end

function M.describe(code, fields, optimize)
  local node = code.node
  local constants, add_constant = pool()
  local names, add_name = pool()
  local locals, assigned = {}, {}
  for i, name in ipairs(fields) do
    locals[name] = i - 1
    assigned[name] = code.scope.parameters[name]
  end
  local emit, finish = encoder()
  local function load(expr, calling)
    local line, kind = expr.line, expr.kind
    local value = literal(expr)
    if value then return emit(line, "LOAD_CONST", add_constant(value)) end
    if kind == "Name" then
      if expr.id == "__debug__" then return false end
      if locals[expr.id] then
        if not assigned[expr.id] then return false end
        return emit(line, "LOAD_FAST", locals[expr.id]) and (not calling or emit(line, "PUSH_NULL"))
      end
      return emit(line, "LOAD_GLOBAL", add_name(quote(expr.id)) * 2 + (calling and 1 or 0))
    elseif kind == "Attribute" then
      return load(expr.value) and emit(line, "LOAD_ATTR", add_name(quote(expr.attr)) * 2 + (calling and 1 or 0))
    elseif kind == "BinOp" and binary[expr.op] then
      -- Constant folding changes both pool order and instruction offsets.
      if literal(expr.left) and literal(expr.right) then return false end
      return load(expr.left) and load(expr.right) and emit(line, "BINARY_OP", binary[expr.op])
    elseif kind == "Call" and #expr.keywords == 0 and #expr.args < 30 then
      if expr.func.kind ~= "Name" and expr.func.kind ~= "Attribute" then return false end
      if not load(expr.func, true) then return false end
      for _, arg in ipairs(expr.args) do
        if not load(arg) then return false end
      end
      return emit(line, "CALL", #expr.args)
    end
  end

  local body = node.body
  if node.kind == "Lambda" then body = {{kind="Return", line=node.line, value=node.body}} end
  local doc = ast.docstring_text(body[1])
  add_constant(doc and optimize < 2 and quote(doc) or "P.none")
  emit(code.line, "RESUME")
  local line = code.line
  for i = doc and 2 or 1, #body do
    local stmt = body[i]
    line = stmt.line
    if stmt.kind == "Assign" and #stmt.targets == 1 then
      local target = stmt.targets[1]
      if target.kind ~= "Name" or not locals[target.id] or not load(stmt.value) then return end
      if not emit(line, "STORE_FAST", locals[target.id]) then return end
      assigned[target.id] = true
    elseif stmt.kind == "Expr" and stmt.value.kind == "Call" then
      if not load(stmt.value) then return end
      emit(line, "POP_TOP")
    elseif stmt.kind == "Assert" and not stmt.msg and optimize == 0 then
      local test = stmt.test
      if test.kind ~= "Compare" or #test.ops ~= 1 or test.ops[1] ~= "Eq" then return end
      if not load(test.left) or not load(test.comparators[1]) then return end
      emit(line, "COMPARE_OP", 88) -- equality with boolean conversion
      emit(line, "POP_JUMP_IF_TRUE", 2)
      emit(line, "LOAD_ASSERTION_ERROR")
      emit(line, "RAISE_VARARGS", 1)
    elseif stmt.kind == "Pass" then
      if i < #body then emit(line, "NOP") end
    elseif stmt.kind == "Return" and i == #body then
      local value = literal(stmt.value)
      if value then
        if not emit(line, "RETURN_CONST", add_constant(value)) then return end
      else
        if not load(stmt.value) then return end
        emit(line, "RETURN_VALUE")
      end
    else
      return
    end
  end
  if not body[#body] then return end
  if body[#body].kind ~= "Return" and not emit(line, "RETURN_CONST", add_constant("P.none")) then return end
  return description(finish, constants, names)
end

-- Fold only integer arithmetic whose intermediate values fit in Lua integers.
-- This describes metadata. Runtime evaluation still goes through Python ops.
local function small_integer(expr)
  if expr.kind == "Constant" and math.type(expr.value) == "integer" then return expr.value end
  if expr.kind == "UnaryOp" and expr.op == "USub" then
    local x = small_integer(expr.operand)
    if x and x ~= math.mininteger then return -x end
  elseif expr.kind == "BinOp" then
    local x, y = small_integer(expr.left), small_integer(expr.right)
    if not x or not y or x < -2147483648 or x > 2147483647 then return end
    if y < -2147483648 or y > 2147483647 then return end
    if expr.op == "Add" then return x + y end
    if expr.op == "Sub" then return x - y end
    if expr.op == "Mult" then return x * y end
  end
end

-- Module layouts preserve nested code identity. The generated accessor
-- closes over the code table instead of allocating child functions.
function M.module(body, codes, optimize, mode)
  local constants, add_constant = pool()
  local names, add_name = pool()
  local globals = codes[1].scope.globals
  local index = {}
  for i, code in ipairs(codes) do index[code.node] = i end
  local emit, finish = encoder()
  local line = 0
  local function store(name)
    return emit(line, globals[name] and "STORE_GLOBAL" or "STORE_NAME", add_name(quote(name)))
  end
  emit(line, "RESUME")
  if mode == "eval" then
    local expr = body[1].value
    local value = literal(expr) or small_integer(expr)
    if not value then return end
    emit(expr.line, "RETURN_CONST", add_constant(tostring(value)))
    return description(finish, constants, names)
  end
  local doc = ast.docstring_text(body[1])
  if doc and optimize < 2 then
    line = body[1].line
    emit(line, "LOAD_CONST", add_constant(quote(doc)))
    store("__doc__")
  end
  for i = doc and 2 or 1, #body do
    local stmt = body[i]
    if stmt.kind == "Assign" and #stmt.targets == 1 and stmt.targets[1].kind == "Name" then
      local value = literal(stmt.value)
      line = stmt.line
      if not value or not emit(line, "LOAD_CONST", add_constant(value)) then return end
      if not store(stmt.targets[1].id) then return end
    elseif stmt.kind == "FunctionDef" and index[stmt] then
      local args = stmt.args
      if stmt.type_params or stmt.returns or #stmt.decorator_list > 0 or #args.defaults > 0 then return end
      if args.annotations and next(args.annotations) then return end
      for _, value in ipairs(args.kw_defaults) do if value then return end end
      line = stmt.line
      if not emit(line, "LOAD_CONST", add_constant("codes[" .. index[stmt] .. "]")) then return end
      emit(line, "MAKE_FUNCTION")
      if not store(stmt.binding) then return end
    elseif #body == 1 and (stmt.kind == "Pass" or stmt.kind == "Expr" and literal(stmt.value)) then
      line = stmt.line
    elseif stmt.kind ~= "Global" then
      return
    end
  end
  if not emit(line, "RETURN_CONST", add_constant("P.none")) then return end
  return description(finish, constants, names)
end

return M
