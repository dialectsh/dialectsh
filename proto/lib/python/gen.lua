-- SPDX-License-Identifier: MIT
-- Emit Lua 5.4 for fe_python. Preserve Python evaluation order, including
-- reads of names that callbacks may rebind.
local scope = require("scope")
local ast = require("ast")
local diagnostics = require("diagnostics")
local quote, reject = scope.quote, diagnostics.reject
local codeinfo = require("codeinfo")
local constant = codeinfo.constant
local Gen = {}
Gen.__index = Gen

local function array(items)
  return "{" .. table.concat(items, ", ") .. "}"
end

local function strings(names)
  local items = {}
  for i, name in ipairs(names) do items[i] = quote(name) end
  return array(items)
end

function Gen:put(text)
  self.lines[#self.lines + 1] = string.rep("  ", self.indent) .. text
end

-- Keep the original buffer even when annotation checks redirect output.
function Gen:reserve_line(initial_text)
  local line = {buffer=self.lines, index=#self.lines + 1, indent=self.indent}
  self:put(initial_text)
  return line
end

local function replace_line(line, text)
  line.buffer[line.index] = string.rep("  ", line.indent) .. text
end

local function append_line(line, suffix)
  line.buffer[line.index] = line.buffer[line.index] .. suffix
end

function Gen:set_line(line)
  self:put("frame.line = " .. line .. "; frame.span = nil")
end

function Gen:open(text)
  self:put(text)
  self.indent = self.indent + 1
end

function Gen:close(text)
  self.indent = self.indent - 1
  self:put(text or "end")
end

function Gen:read_slot(name, expr)
  local source, free = scope.read_slot(self.scope, name)
  local value = self:temp(source, expr)
  -- A boolean marks a local or free slot. Only unbound reads need the runtime.
  if free ~= nil then
    local argument = tostring(free) .. ", " .. quote(name)
    self:put("if " .. value .. " == nil then P.local_read(nil, " .. argument .. ") end")
  end
  return value
end

function Gen:write_slot(name)
  return scope.write_slot(self.scope, name)
end

-- Nested bodies reveal the captures needed to finish each frame call.
function Gen:reserve_frame(child, name, node)
  local parent = child.parent
  if parent and parent.kind == "parameters" then
    parent = parent.parent
  end
  -- Inlined comprehensions are lexical scopes for the nested flag but
  -- contribute no component to the qualified name.
  parent = scope.code_scope(parent)
  -- A global declaration binds the name at module level even inside a function.
  child.qualname = name
  if parent and parent.qualname and parent.kind ~= "module" and not parent.globals[name] then
    local separator = (parent.kind == "function" or parent.kind == "lazy") and ".<locals>." or "."
    child.qualname = parent.qualname .. separator .. name
  end
  child.nested = (child.parent and child.parent.kind == "comp")
    or (child.parent and child.parent.kind == "parameters" and #child.parent.order > 0)
    or (parent and (parent.kind == "function" or parent.kind == "lazy" or parent.nested)) or false
  local first = node.decorator_list and node.decorator_list[1] or node
  local index = #self.codes + 1
  self.codes[index] = {scope=child, name=name, line=first.line, node=node}
  local code = "codes[" .. index .. "]"
  local frame_code = child.kind == "function" and "activation.code" or code
  self.codes[index].frame_call = self:reserve_line("local frame <close> = P.frame(" .. frame_code .. ", context")
  return code
end

local function frame_arguments(child, free)
  if child.kind == "module" then return "nil, context.locals, nil, context.called" end
  if child.kind == "class" then return "nil, plan.mapping" end
  local owners = #free == 0 and "nil" or array(scope.owner_references(child, free))
  local args = child.env .. ", nil, " .. owners
  if child.kind == "function" or child.kind == "comp" then return args .. ", true" end
  return args
end

-- Only after all bodies have emitted can code metadata and frame arguments
-- use the same complete, sorted list of free names.
function Gen:finish_code_table(body)
  local lines = {"local function layout(P, context)", "  local codes = {"}
  for _, code in ipairs(self.codes) do
    local child = code.scope
    local cells, free, names = scope.variables(child)
    local reuse = child.kind == "module" and "context.unit or " or ""
    local reads = ""
    local description
    if child.kind == "function" and #cells == 0 and #free == 0 and not child.generator and not child.is_async then
      description = codeinfo.describe(code, names, self.optimize)
    end
    if child.global_reads or child.attribute_reads or description then
      reads = ", " .. strings(child.global_reads or {}) .. ", " .. strings(child.attribute_reads or {})
    end
    if description then reads = reads .. ", " .. description end
    lines[#lines + 1] = "    " .. reuse .. "P.code(" .. quote(code.name) .. ", " .. code.line .. ", " ..
      strings(cells) .. ", " .. strings(free) .. ", " .. strings(names) .. ", context, " ..
      quote(child.qualname) .. ", " .. tostring(child.nested) .. reads .. "),"
    append_line(code.frame_call, ", " .. frame_arguments(child, free) .. ")")
  end
  lines[#lines + 1] = "  }"
  local module = self.mode ~= "single" and codeinfo.module(body, self.codes, self.optimize, self.mode)
  if module then lines[#lines + 1] = "  codes[1].info = " .. module end
  lines[#lines + 1] = "  if context.unit then context.unit.codes = codes end"
  lines[#lines + 1] = "  return codes"
  lines[#lines + 1] = "end"
  return table.concat(lines, "\n")
end

local max_local_temps, max_local_indent = 8, 12

-- Each allocation checks its level and serial. A spill adds t without
-- invalidating any earlier tmp1 through tmp8 locals in the same statement.
function Gen:fresh()
  self.serial = self.serial + 1
  local temp_locals = self.temp_locals
  if temp_locals then
    if temp_locals.level == self.indent and self.serial <= max_local_temps then
      local name = "tmp" .. self.serial
      temp_locals[#temp_locals + 1] = name
      return name
    end
    temp_locals.spill = true
  end
  return "t[" .. self.serial .. "]"
end

function Gen:mark(expr)
  if expr and expr.finish and expr.anchor then
    -- Tracebacks underline the expression with tildes and its inner anchor with carets.
    local span = table.concat({expr.col, expr.anchor, expr.anchor_end, expr.finish}, ":")
    self:put("frame.span = " .. quote(span))
  elseif expr and expr.finish then
    self:put("frame.span = " .. quote(expr.col .. ":" .. expr.finish))
  else
    self:put("frame.span = nil")
  end
end

function Gen:temp(text, expr)
  self:mark(expr)
  local name = self:fresh()
  self:put(name .. " = " .. text)
  return name
end

function Gen:vector(nodes, callable)
  local spread = false
  for _, expr in ipairs(nodes) do
    if expr.kind == "Starred" then spread = true end
  end
  if not spread then
    local items = {}
    for i, expr in ipairs(nodes) do items[i] = self:expr(expr) end
    return array(items)
  end
  local items_ref = self:temp("{}")
  for _, expr in ipairs(nodes) do
    if expr.kind == "Starred" then
      local value = self:expr(expr.value)
      if callable then self:put("P.spread(" .. items_ref .. ", " .. value .. ", " .. callable .. ")")
      else self:put("P.extend(" .. items_ref .. ", " .. value .. ")") end
    else
      self:put(items_ref .. "[#" .. items_ref .. "+1] = " .. self:expr(expr))
    end
  end
  return items_ref
end

local staged_pair_limit, dict_group_size = 15, 17

function Gen:dictionary(expr)
  local dict_ref = self:temp("P.dict()")
  local i = 1
  -- CPython 3.13 stages up to 15 pairs before the first hash. In longer
  -- runs hashing is interleaved with expression evaluation in groups of 17.
  while i <= #expr.values do
    if not expr.keys[i] then
      self:put("P.update(" .. dict_ref .. ", " .. self:expr(expr.values[i]) .. ")")
      i = i + 1
    else
      local first = i
      while expr.keys[i] and i - first < dict_group_size do i = i + 1 end
      local pending = {}
      for j = first, i - 1 do
        local key = self:expr(expr.keys[j])
        local value = self:expr(expr.values[j])
        local op = "P.set(" .. dict_ref .. ", " .. key .. ", " .. value .. ")"
        if i - first > staged_pair_limit then self:put(op) else pending[#pending + 1] = op end
      end
      for _, op in ipairs(pending) do self:put(op) end
    end
  end
  return dict_ref
end

function Gen:keywords(expr, callable)
  local kw, names = "{}", {}
  if #expr.keywords > 0 then
    local expanded = false
    kw = self:temp("{}")
    for _, pair in ipairs(expr.keywords) do
      if pair.arg then
        if names[pair.arg] then reject(expr, diagnostics.repeated_keyword(pair.arg)) end
        names[pair.arg] = true
      end
      local key = pair.arg and quote(pair.arg) or "nil"
      local value = self:expr(pair.value)
      expanded = expanded or not pair.arg
      if expanded then
        self:put("P.keyword(" .. kw .. ", " .. key .. ", " .. value .. ", " .. (callable or "nil") .. ")")
      else
        self:put(kw .. "[#" .. kw .. " + 1] = {" .. key .. ", " .. value .. "}")
      end
    end
  end
  return kw
end

local function simple_call(expr)
  -- Leave register space for the surrounding statement and nested loops.
  local max_positional_args = 32
  if #expr.keywords > 0 or #expr.args > max_positional_args then
    return false
  end
  for _, arg in ipairs(expr.args) do
    if arg.kind == "Starred" then return false end
  end
  return true
end

-- Supply a candidate frame for short explicit keyword lists. Keep names
-- in source order for callees that need the full keyword protocol.
function Gen:named_call(expr, fn, args)
  local keys, fields, seen = {}, {}, {}
  for i, pair in ipairs(expr.keywords) do
    local name = pair.arg
    if seen[name] then reject(expr, diagnostics.repeated_keyword(name)) end
    seen[name] = true
    keys[i] = quote(name)
    fields[i] = "[" .. keys[i] .. "] = " .. self:expr(pair.value)
  end
  return self:temp("P.named(" .. fn .. ", " .. args .. ", " .. array(fields) .. ", " .. table.concat(keys, ", ") .. ")", expr)
end

-- Keep keyword names aligned with their values, including nil placeholders
-- for positional arguments. The last supplied argument is always named.
function Gen:small_named(expr, fn)
  local values, keys, seen = {}, {}, {}
  for i, arg in ipairs(expr.args) do
    if arg.kind == "Starred" then return end
    keys[i] = "nil"
  end
  for i, pair in ipairs(expr.keywords) do
    if not pair.arg then return end
    keys[#expr.args + i] = quote(pair.arg)
  end
  for i, arg in ipairs(expr.args) do values[i] = self:expr(arg) end
  for _, pair in ipairs(expr.keywords) do
    if seen[pair.arg] then reject(expr, diagnostics.repeated_keyword(pair.arg)) end
    seen[pair.arg] = true
    values[#values + 1] = self:expr(pair.value)
  end
  for i = #values + 1, 4 do values[i] = "nil" end
  return self:temp("P.small_named(" .. fn .. ", " .. #expr.args .. ", " ..
    table.concat(values, ", ") .. ", " .. table.concat(keys, ", ") .. ")", expr)
end

function Gen:call(expr, loop)
  if simple_call(expr) then
    local fn, receiver
    if expr.func.kind == "Attribute" then
      local object = self:expr(expr.func.value)
      scope.record_read(self.scope, "attribute_reads", expr.func.attr)
      self:mark(expr.func)
      fn, receiver = self:fresh(), self:fresh()
      self:put(fn .. ", " .. receiver .. " = P.load_method(" .. object .. ", " .. quote(expr.func.attr) .. ")")
    else
      fn = self:expr(expr.func)
    end
    local args = {fn, receiver or "nil"}
    for _, arg in ipairs(expr.args) do args[#args + 1] = self:expr(arg) end
    local call = #expr.args <= 3 and "P.positional(" or "P.many_positional("
    return self:temp(call .. table.concat(args, ", ") .. ")", expr) .. (loop and ", " .. fn or "")
  end
  local fn = self:expr(expr.func)
  if #expr.args + #expr.keywords <= 4 then
    local result = self:small_named(expr, fn)
    if result then return result .. (loop and ", " .. fn or "") end
  end
  local args, spread
  if #expr.args == 1 and expr.args[1].kind == "Starred" and #expr.keywords > 0 then
    -- Evaluation and iteration can both run Python code. Evaluate the lone
    -- starred expression before keywords and expand it after them.
    spread = self:temp(self:expr(expr.args[1].value))
    args = self:temp("{}")
  else
    args = self:vector(expr.args, fn)
  end
  if not spread and #expr.keywords >= 2 and #expr.keywords <= 16 then
    local explicit = true
    for _, pair in ipairs(expr.keywords) do
      if not pair.arg then explicit = false end
    end
    if explicit then return self:named_call(expr, fn, args) .. (loop and ", " .. fn or "") end
  end
  local kw = self:keywords(expr, fn)
  if spread then self:put("P.spread(" .. args .. ", " .. spread .. ", " .. fn .. ")") end
  return self:temp("P.call(" .. fn .. ", " .. args .. ", " .. kw .. ")", expr) .. (loop and ", " .. fn or "")
end

-- A conditional jump consumes the truth test. Retesting its result as an
-- operand would invoke user __bool__ twice on a short-circuited path.
function Gen:condition(expr)
  if expr.kind == "BoolOp" or expr.kind == "Compare" or expr.kind == "IfExp" then
    return self:branch(expr, true)
  elseif expr.kind == "UnaryOp" and expr.op == "Not" then
    return "(not " .. self:condition(expr.operand) .. ")"
  end
  return "P.truth(" .. self:expr(expr) .. ")"
end

function Gen:branch(expr, test)
  local evaluate = test and self.condition or self.expr
  local result = self:fresh()
  if expr.kind == "IfExp" then
    self:open("if " .. self:condition(expr.test) .. " then")
    self:put(result .. " = " .. evaluate(self, expr.body))
    self:close("else")
    self.indent = self.indent + 1
    self:put(result .. " = " .. evaluate(self, expr.orelse))
    self:close()
  else
    local truth = test and result or "P.truth(" .. result .. ")"
    self:open("repeat")
    if expr.kind == "BoolOp" then
      local stop = expr.op == "And" and "not " or ""
      for i, value in ipairs(expr.values) do
        if i > 1 then self:put("if " .. stop .. truth .. " then break end") end
        self:put(result .. " = " .. evaluate(self, value))
      end
    else
      local left = self:expr(expr.left)
      for i, op in ipairs(expr.ops) do
        if i > 1 then self:put("if not " .. truth .. " then break end") end
        local right = self:expr(expr.comparators[i])
        local compare = "P.compare(" .. quote(op) .. ", " .. left .. ", " .. right .. ")"
        self:put(result .. " = " .. (test and "P.truth(" .. compare .. ")" or compare))
        left = right
      end
    end
    self:close("until true")
  end
  return result
end

local collections = {List="list", Tuple="tuple", Set="setof"}
-- Eager comprehensions run in their surrounding function. A generator
-- expression containing await or async for instead becomes an async generator.
function Gen:async_scope(node)
  local owner = scope.code_scope(self.scope)
  if owner.kind == "comp" then
    owner.is_async = true
  elseif not owner.is_async then
    reject(node, "asynchronous construct outside async function")
  end
end

-- CPython 3.13 converts simple text interpolation with a literal
-- argument tuple to formatted fields. That changes when __str__ runs:
-- conversion can occur before evaluating the next argument.
local function interpolation(expr)
  if expr.op ~= "Mod" or expr.left.kind ~= "Constant" or type(expr.left.value) ~= "string"
    or expr.right.kind ~= "Tuple" then
    return nil
  end
  local fmt, args, parts = expr.left.value, expr.right.elts, {}
  local pos, index = 1, 0
  local function literal(text)
    if text ~= "" then parts[#parts + 1] = {kind="Constant", value=text} end
  end
  while pos <= #fmt do
    local at = fmt:find("%", pos, true)
    if not at then
      literal(fmt:sub(pos))
      break
    end
    literal(fmt:sub(pos, at - 1))
    if fmt:sub(at + 1, at + 1) == "%" then
      literal("%")
      pos = at + 2
    else
      local flags, width, dot, precision, code, stop =
        fmt:match("^([+%- #0]*)(%d?%d?)(%.?)(%d?%d?)([sra])()", at + 1)
      if not code or (dot == "" and precision ~= "") then
        return nil
      end
      index = index + 1
      if not args[index] or args[index].kind == "Starred" then
        return nil
      end
      local align = width ~= "" and not flags:find("-", 1, true) and ">" or ""
      local spec = align .. width .. (dot == "." and "." .. (tonumber(precision) or 0) or "")
      parts[#parts + 1] = {kind="FormattedValue", value=args[index], conversion=code:byte(),
        format_spec={kind="Constant", value=spec}}
      pos = stop
    end
  end
  if index == #args then return {kind="JoinedStr", values=parts, interpolated=true} end
end

local specialized = {Add=true, Sub=true, Mult=true, Mod=true}
local function binary(op, left, right, mode)
  local prefix = "P." .. mode
  if specialized[op] then
    prefix = prefix .. op .. "("
  else
    prefix = prefix .. "(" .. quote(op) .. ", "
  end
  return prefix .. left .. ", " .. right .. ")"
end

local access = {
  Attribute = {load="P.load_field", store="P.store_field", delete="P.delattr"},
  Subscript = {load="P.get", store="P.set", delete="P.delete"},
}

function Gen:target_address(target)
  local object = self:expr(target.value)
  local key = target.kind == "Attribute" and quote(target.attr) or self:expr(target.slice)
  return object .. ", " .. key, access[target.kind]
end

local function load_target(address, ops)
  return ops.load .. "(" .. address .. ")"
end

local function store_target(address, ops, value)
  return ops.store .. "(" .. address .. ", " .. value .. ")"
end

local function delete_target(address, ops)
  return ops.delete .. "(" .. address .. ")"
end

function Gen:named_expression(expr)
  if expr.target.kind ~= "Name" then reject(expr) end
  local outer = self.scope
  while outer.kind == "comp" do
    if outer.names[expr.target.id] then
      reject(expr, diagnostics.comprehension_rebinding)
    end
    outer = outer.parent
  end
  local value = self:temp(self:expr(expr.value))
  self:store(expr.target, value)
  return value
end

function Gen:formatted_value(expr, single_field)
  local value = self:expr(expr.value)
  if expr.conversion ~= ast.no_conversion then
    value = self:temp("P.convert_field(" .. value .. ", " .. expr.conversion .. ")")
  end
  local fmt = expr.format_spec and self:expr(expr.format_spec) or '""'
  local suffix = single_field and ", true)" or ")"
  -- Conversion precedes format-spec evaluation, so formatting must skip it.
  return self:temp("P.format(" .. value .. ", " .. ast.no_conversion .. ", " .. fmt .. suffix)
end

function Gen:joined_string(expr)
  local first = expr.values[1]
  if not expr.interpolated and #expr.values == 1 and first.kind == "FormattedValue"
    and first.conversion == ast.no_conversion then
    return self:formatted_value(first, true)
  end
  local parts = {}
  for i, value in ipairs(expr.values) do parts[i] = self:expr(value) end
  -- A single Lua concatenation reserves one register per operand.
  -- Table constructors flush in batches, even for thousands of fields.
  local max_concat_parts = 32
  if #parts > max_concat_parts then return self:temp("P.join_strings(" .. array(parts) .. ")") end
  return self:temp(#parts == 0 and '""' or table.concat(parts, " .. "))
end

function Gen:expr(expr)
  if not expr then return "P.none" end
  local kind = expr.kind
  if kind == "Name" then
    if expr.id == "__debug__" then return tostring(self.optimize <= 0) end
    return self:read_slot(expr.id, expr)
  elseif kind == "Constant" then
    return constant(expr)
  elseif kind == "Complex" then
    return self:temp("P.complex(" .. constant({value=expr.real}) .. ", " .. constant({value=expr.imag}) .. ")")
  elseif kind == "Bytes" then
    return "P.bytes_literal(" .. quote(expr.value) .. ")"
  elseif kind == "Ellipsis" then
    return "P.builtins.Ellipsis"
  elseif kind == "BigInt" then
    return self:temp("P.ints.parse(" .. quote(expr.value) .. ", " .. expr.base .. ", false)")
  elseif collections[kind] then
    return self:temp("P." .. collections[kind] .. "(" .. self:vector(expr.elts) .. ")")
  elseif kind == "Dict" then
    return self:dictionary(expr)
  elseif kind == "Slice" then
    local start = self:expr(expr.lower)
    local stop = self:expr(expr.upper)
    return self:temp("P.slice(" .. start .. ", " .. stop .. ", " .. self:expr(expr.step) .. ")")
  elseif kind == "Subscript" or kind == "Attribute" then
    if kind == "Attribute" then scope.record_read(self.scope, "attribute_reads", expr.attr) end
    local address, ops = self:target_address(expr)
    return self:temp(load_target(address, ops), expr)
  elseif kind == "Call" then
    return self:call(expr)
  elseif kind == "BoolOp" or kind == "Compare" or kind == "IfExp" then
    return self:branch(expr, false)
  elseif kind == "UnaryOp" then
    return self:temp("P.unary(" .. quote(expr.op) .. ", " .. self:expr(expr.operand) .. ")")
  elseif kind == "BinOp" then
    local fields = interpolation(expr)
    if fields then return self:expr(fields) end
    local left = self:expr(expr.left)
    local right = self:expr(expr.right)
    return self:temp(binary(expr.op, left, right, "bin"), expr)
  elseif kind == "Lambda" then
    return self:func(expr)
  elseif kind == "NamedExpr" then
    return self:named_expression(expr)
  elseif kind == "Await" then
    self:async_scope(expr)
    return self:temp("P.await(" .. self:expr(expr.value) .. ")")
  elseif kind == "Yield" or kind == "YieldFrom" then
    if self.scope.is_async and kind == "YieldFrom" then
      reject(expr, "'yield from' inside async function")
    end
    if self.scope.kind ~= "function" then reject(expr, diagnostics.yield_outside_function) end
    local op = kind == "Yield" and "yieldval" or "delegate"
    return self:temp("P." .. op .. "(" .. self:expr(expr.value) .. ")")
  elseif expr.generators then
    return self:comprehension(expr)
  elseif kind == "JoinedStr" then
    return self:joined_string(expr)
  elseif kind == "FormattedValue" then
    return self:formatted_value(expr, false)
  end
  reject(expr)
end

-- Functions and generator expressions both expose reusable Python code.
-- Supply storage for each owner only after seeing the entire nested body.
function Gen:attach_body(result, child, closure_line, doc)
  if child.is_async then
    self:put(result .. ".is_async = true")
    self:put("P.async_flags(" .. result .. ".code, " .. result .. ".generator)")
  end
  self:put(result .. ".qualname = " .. quote(child.qualname))
  local _, free = scope.variables(child)
  local owners = scope.owner_references(child, free)
  if #free > 0 then
    local cells, sources, refs, seen = {}, {}, {}, {}
    for i, name in ipairs(free) do
      local source = owners[i]
      cells[i] = "P.cell(" .. source .. ", " .. quote(name) .. ")"
      if not seen[source] then
        seen[source] = true
        sources[#sources + 1] = source
        refs[#refs + 1] = "activation.owners[" .. i .. "]"
      end
    end
    replace_line(closure_line, "local " .. table.concat(sources, ", ") .. " = " .. table.concat(refs, ", "))
    self:put(result .. ".closure = P.tuple(" .. array(cells) .. ")")
  end
  local doc_text = ast.docstring_text(doc)
  if self.optimize < 2 and doc_text then
    self:put(result .. ".doc = " .. quote(doc_text))
  end
  local bindings = #owners > 0 and array(owners) or "nil"
  self:put("P.record_body(" .. result .. ", G, context, " .. bindings .. ")")
end

function Gen:comprehension_clause(expr, index, is_generator)
  local clause = expr.generators[index]
  if clause.is_async then self:async_scope(clause) end
  local seq = "first"
  if index > 1 then
    local inner = self:expr(clause.iter)
    seq = clause.is_async and ("P.async_iter(" .. inner .. ")") or ("P.iter(P.iter_object(" .. inner .. "))")
  end
  self:open("for item in " .. seq .. " do")
  local iter_start = self.serial + 1
  self:store(clause.target, "item")
  self:clear_slots(iter_start)
  for _, cond in ipairs(clause.ifs) do
    local cond_start = self.serial + 1
    self:open("if " .. self:condition(cond) .. " then")
    self:clear_slots(cond_start)
  end
  if index < #expr.generators then
    self:comprehension_clause(expr, index + 1, is_generator)
  elseif is_generator then
    local yielded = self:expr(expr.elt)
    self:put("local yield_tmp = " .. yielded)
    self:clear_slots(1)
    self:put("P.yieldval(yield_tmp)")
  elseif expr.kind == "DictComp" then
    local key = self:expr(expr.key)
    self:put("P.set(result, " .. key .. ", " .. self:expr(expr.value) .. ")")
  else
    self:put("P.push(result, " .. self:expr(expr.elt) .. ")")
  end
  for _ = 1, #clause.ifs do self:close() end
  self:close()
end

function Gen:comprehension(expr)
  local first = expr.generators[1]
  local outer = self:temp((first.is_async and "P.aiter(" or "P.iter_object(") .. self:expr(first.iter) .. ")")
  local is_generator = expr.kind == "GeneratorExp"
  local result = self:fresh()
  self:open("do")
  self:put("local source = " .. outer)
  self.scope = scope.new(self.scope, "comp", {}, is_generator and {".0"} or nil)
  self.scope.generator = is_generator
  for _, clause in ipairs(expr.generators) do scope.target(self.scope, clause.target) end
  local code, closure_line
  if is_generator then
    self:open('local fn = P.fn({".0"}, 1, 0, {}, function(' .. self.scope.env .. ', activation)')
    self:put("local G, context = activation.global_env, activation.context")
    closure_line = self:reserve_line("")
    self:put("local t = {}")
    code = self:reserve_frame(self.scope, "<genexpr>", expr)
  else
    self:open(result .. " = (function()")
    self:put("local t, " .. self.scope.env .. " = {}, {}")
  end
  local source = is_generator and (self.scope.env .. '[".0"]') or "source"
  -- Python 3.13 re-acquires synchronous iterators on loop entry. A
  -- generator expression can expose and replace .0 before that happens.
  local consume = first.is_async and "P.aconsume" or "P.iter"
  self:put("local first = " .. consume .. "(" .. source .. ")")
  if not is_generator then
    self:put("local overlay <close> = P.overlay(frame, " .. self.scope.env .. ", " .. strings(self.scope.order) .. ")")
    local ctor = ({DictComp="dict()", ListComp="list({})", SetComp="setof({})"})[expr.kind]
    self:put("local result = P." .. ctor)
  end
  self:comprehension_clause(expr, 1, is_generator)
  local child = self.scope
  self.scope = child.parent
  if is_generator then
    self:close("end, " .. code .. ", nil, nil, true)")
    self:attach_body("fn", child, closure_line)
    self:put(result .. " = P.call(fn, {source}, {})")
  else
    self:put("return result")
    self:close("end)()")
  end
  self:close()
  return result
end

function Gen:record_static_attribute(target)
  if target.kind ~= "Attribute" or self.scope.kind ~= "function" then return end
  local owner = self.scope.parent
  if not owner or not owner.attributes then return end
  if target.value.kind ~= "Name" or target.value.id ~= self.scope.first_positional_name then return end
  if owner.seen_attributes[target.attr] then return end
  owner.seen_attributes[target.attr] = true
  owner.attributes[#owner.attributes + 1] = target.attr
end

local function unpack_call(value, count, star_index)
  local position = star_index and star_index - 1 or -1
  return "P.unpack(" .. value .. ", " .. count .. ", " .. position .. ")"
end

function Gen:store(target, value)
  self:record_static_attribute(target)
  local kind = target.kind
  if kind == "Name" then
    local slot, storage = self:write_slot(target.id)
    if storage == "namespace" and self.scope.kind == "module" then
      self:put("store(L, " .. quote(target.id) .. ", " .. value .. ")")
    else
      self:put(slot .. " = " .. value)
    end
  elseif kind == "Attribute" or kind == "Subscript" then
    local address, ops = self:target_address(target)
    self:put(store_target(address, ops, value))
  elseif kind == "List" or kind == "Tuple" then
    local star
    for i, sub in ipairs(target.elts) do
      if sub.kind == "Starred" then
        if star then reject(sub, diagnostics.multiple_stars) end
        star = i
      end
    end
    local items = self:temp(unpack_call(value, #target.elts, star))
    for i, sub in ipairs(target.elts) do
      self:store(sub.kind == "Starred" and sub.value or sub, items .. "[" .. i .. "]")
    end
  else
    reject(target, diagnostics.invalid_target)
  end
end

function Gen:augmented(stmt)
  local target = stmt.target
  local old, address, ops
  self:record_static_attribute(target)
  if target.kind == "Name" then
    old = self:expr(target)
  elseif target.kind == "Attribute" or target.kind == "Subscript" then
    if target.kind == "Attribute" then scope.record_read(self.scope, "attribute_reads", target.attr) end
    address, ops = self:target_address(target)
    old = self:temp(load_target(address, ops))
  else
    reject(target, "invalid augmented assignment target")
  end
  local value = self:temp(binary(stmt.op, old, self:expr(stmt.value), "inplace"))
  if address then
    self:put(store_target(address, ops, value))
  else
    self:store(target, value)
  end
end

function Gen:delete(target)
  if target.kind == "Name" then
    local dest, storage = self:write_slot(target.id)
    local global = storage == "global"
    if global or storage == "namespace" then
      self:put("P.delete_name(" .. quote(target.id) .. ", " .. tostring(global) .. ")")
    else
      local is_free = storage ~= "local"
      self:put("P.local_read(" .. dest .. ", " .. tostring(is_free) .. ", " .. quote(target.id) .. ")")
      self:put(dest .. " = nil")
    end
  elseif target.kind == "Attribute" or target.kind == "Subscript" then
    self:put(delete_target(self:target_address(target)))
  elseif target.kind == "List" or target.kind == "Tuple" then
    for _, sub in ipairs(target.elts) do self:delete(sub) end
  else
    reject(target, "invalid deletion target")
  end
end

function Gen:decorators(node)
  local decorators = {}
  for i, decorator in ipairs(node.decorator_list or {}) do
    self:set_line(decorator.line)
    decorators[i] = self:expr(decorator)
  end
  return function(result)
    for i = #decorators, 1, -1 do
      self:set_line(node.decorator_list[i].line)
      self:put(result .. " = P.call(" .. decorators[i] .. ", {" .. result .. "}, {})")
    end
    return result
  end
end

function Gen:annotation_value(expr)
  if expr.kind == "Starred" then
    return unpack_call(self:expr(expr.value), 1) .. "[1]"
  end
  return self:expr(expr)
end

-- In CPython 3.13 annotation expressions run after all defaults, before
-- decorators are applied. Positional-only annotations follow regular ones.
function Gen:annotations(node)
  local arguments = node.args
  if not arguments.annotations and not node.returns then
    return
  end
  local mapping = self:temp("P.dict()")
  local function record(name, expr)
    if not expr then return end
    self:set_line(expr.line)
    local value = self:annotation_value(expr)
    self:put("P.set(" .. mapping .. ", " .. quote(name) .. ", " .. value .. ")")
  end
  if arguments.annotations then
    for _, name in ipairs(arguments.args) do record(name, arguments.annotations[name]) end
    for _, name in ipairs(arguments.posonlyargs) do record(name, arguments.annotations[name]) end
    record(arguments.vararg, arguments.annotations[arguments.vararg])
    for _, name in ipairs(arguments.kwonlyargs) do record(name, arguments.annotations[name]) end
    record(arguments.kwarg, arguments.annotations[arguments.kwarg])
  end
  record("return", node.returns)
  return mapping
end

-- Match runtime codeflags without importing runtime modules into the frontend.
local CO_OPTIMIZED, CO_NEWLOCALS, CO_NESTED = 1, 2, 16

-- Annotation scopes keep type parameters out of the surrounding locals.
-- Defer only the value expression and give each evaluation fresh temporaries.
function Gen:lazy_type(expr, name)
  if not expr then return "nil" end
  local result = self:fresh()
  self:open(result .. " = function()")
  local child = scope.new(self.scope, "lazy", {})
  self.scope = child
  self:put("local t, " .. child.env .. " = {}, {}")
  local code = self:reserve_frame(child, name, expr)
  local flags = CO_OPTIMIZED | CO_NEWLOCALS | (child.nested and CO_NESTED or 0)
  self:put(code .. ".flags = " .. flags)
  local value = self:annotation_value(expr)
  self:put("return " .. value)
  self:close()
  self.scope = child.parent
  return result
end

-- Aliases need an annotation scope even without explicit type parameters.
function Gen:begin_type_parameters(node)
  if not node.type_params and node.kind ~= "TypeAlias" then
    return
  end
  local names, variables = {}, {}
  for i, param in ipairs(node.type_params or {}) do names[i] = param.binding end
  self.scope = scope.new(self.scope, "parameters", {}, names)
  self:open("do")
  self:put("local " .. self.scope.env .. " = {}")
  for i, param in ipairs(node.type_params or {}) do
    local bound = self:lazy_type(param.bound, param.name)
    local constraints = self:lazy_type(param.constraints, param.name)
    local default = self:lazy_type(param.default, param.name)
    local slot = self:write_slot(param.binding)
    self:put(slot .. " = P.type_parameter(" .. quote(param.name) .. ", " .. quote(param.form) ..
      ", " .. bound .. ", " .. constraints .. ", " .. default .. ")")
    variables[i] = slot
  end
  return self:temp("P.tuple(" .. array(variables) .. ")")
end

function Gen:end_type_parameters()
  self:close()
  self.scope = self.scope.parent
end

function Gen:type_alias(node)
  local target = self:write_slot(node.binding)
  local params = self:begin_type_parameters(node)
  local init = self:lazy_type(node.value, node.name)
  self:put(target .. " = P.type_alias(" .. quote(node.name) .. ", " .. params .. ", " .. init .. ", context.globals)")
  self:end_type_parameters()
end

function Gen:function_signature(arguments)
  local names, defaults, positional_count = {}, {}, 0
  local function default(name, value)
    if value then
      self:set_line(value.line)
      defaults[#defaults + 1] = "[" .. quote(name) .. "]=" .. self:expr(value)
    end
  end
  for index, name, value in ast.positional_parameters(arguments) do
    names[index] = name
    positional_count = index
    default(name, value)
  end
  for i, name in ipairs(arguments.kwonlyargs) do
    names[#names + 1] = name
    default(name, arguments.kw_defaults[i])
  end
  -- P.fn takes variadics separately, but the body needs all local names.
  local regular = strings(names)
  if arguments.vararg then names[#names + 1] = arguments.vararg end
  if arguments.kwarg then names[#names + 1] = arguments.kwarg end
  return names, regular, positional_count, defaults
end

function Gen:func(node)
  local decorate = self:decorators(node)
  local arguments = node.args
  local names, regular, positional_count, defaults = self:function_signature(arguments)
  local params = self:begin_type_parameters(node)
  local annotations = self:annotations(node)
  local result = self:fresh()
  local child = scope.new(self.scope, "function", node.body, names)
  child.is_async = node.is_async
  if positional_count > 0 then child.first_positional_name = names[1] end
  self:open(result .. " = P.fn(" .. regular .. ", " .. positional_count .. ", " ..
    #arguments.posonlyargs .. ", " .. array(defaults) .. ", function(" .. child.env .. ", activation)")
  self:put("local G, context = activation.global_env, activation.context")
  local closure_line = self:reserve_line("")
  self.scope = child
  if node.kind == "Lambda" then self:put("local t = {}") end
  child.body_indent = self.indent
  local code = self:reserve_frame(child, node.name or "<lambda>", node)
  if node.kind == "Lambda" then
    self:put("frame.value = " .. self:expr(node.body))
    self:put("return frame")
  else
    self:block(node.body)
  end
  self.scope = child.parent
  local vararg_literal = arguments.vararg and quote(arguments.vararg) or "nil"
  local kwarg_literal = arguments.kwarg and quote(arguments.kwarg) or "nil"
  self:close("end, " .. code .. ", " .. vararg_literal .. ", " .. kwarg_literal .. ", " ..
    tostring(child.generator or false) .. ")")
  self:attach_body(result, child, closure_line, node.body[1])
  if annotations then self:put(result .. ".annotations = " .. annotations) end
  if params then
    self:put(result .. ".type_params = " .. params)
    self:end_type_parameters()
  end
  return decorate(result)
end

function Gen:class(node)
  local decorate = self:decorators(node)
  local params = self:begin_type_parameters(node)
  local builder = self:temp('P.class_builder(G)')
  local bases = self:vector(node.bases)
  if params then bases = self:temp("P.generic_base(" .. bases .. ", " .. params .. ")") end
  local kw = self:keywords(node)
  local child = scope.new(self.scope, "class", node.body)
  child.attributes, child.seen_attributes = {}, {}
  local env, result = child.env, self:fresh()
  local args = builder .. ", " .. quote(node.name) .. ", " .. bases .. ", " .. kw
  self:open(result .. " = P.run_class(" .. args .. ", function(plan, " .. env .. ")")
  self:put("local " .. env .. "cells = {}")
  self:open("do")
  self:reserve_frame(child, node.name, node)
  self:put(env .. '.__module__ = P.class_read(' .. env .. ', G, "__name__")')
  self:put(env .. ".__qualname__ = " .. quote(child.qualname))
  local first = node.decorator_list[1] or node
  self:put(env .. ".__firstlineno__ = " .. first.line)
  if params then self:put(env .. ".__type_params__ = " .. params) end
  if child.annotated then
    self:put("if " .. env .. ".__annotations__ == nil then " .. env .. ".__annotations__ = P.dict() end")
  end
  local doc = node.body[1]
  local doc_text = ast.docstring_text(doc)
  if self.optimize < 2 and doc_text then
    self:put(env .. ".__doc__ = " .. quote(doc_text))
  end
  local dictcell_line = self:reserve_line("")
  self.scope = child
  self:block(node.body)
  self.scope = child.parent
  self:put(env .. ".__static_attributes__ = P.tuple(" .. strings(child.attributes) .. ")")
  if child.cells.__classdict__ then
    replace_line(dictcell_line, env .. "cells.__classdict__ = plan.mapping")
    self:put("P.class_dict_cell(plan, " .. env .. "cells)")
  end
  if child.cells.__class__ then
    self:put("P.class_cell(plan, " .. env .. "cells)")
  end
  self:close()
  self:close("end)")
  if params then self:end_type_parameters() end
  self:put(self:write_slot(node.binding) .. " = " .. decorate(result))
end

-- Returns and loop exits may cross a protected region. The closest loop
-- consumes break and continue. The function itself consumes a returned value.
local function loop_exit(node)
  if type(node) ~= "table" then return false end
  if node.kind == "Break" or node.kind == "Continue" then
    return true
  end
  if node.kind == "For" or node.kind == "While" then
    -- Only exits in the else suite can target the enclosing loop.
    return loop_exit(node.orelse)
  end
  if node.kind == "FunctionDef" or node.kind == "ClassDef" then
    return false
  end
  for _, child in pairs(node) do
    if loop_exit(child) then return true end
  end
  return false
end

-- Branch bodies have their own slots. Drop temporary owners from
-- the header before the body runs, retaining the loop control flag.
function Gen:clear_slots(first)
  if self.serial == first then
    self:put("t[" .. first .. "] = nil")
  elseif self.serial > first then
    self:put("for i = " .. first .. ", " .. self.serial .. " do t[i] = nil end")
  end
end

function Gen:loop(stmt)
  local broke = self:temp("false")
  local first = self.serial + 1
  if stmt.kind == "For" then
    if stmt.is_async then self:async_scope(stmt) end
    local iterate = stmt.is_async and "P.async_iter(" or "P.loop_iter("
    local source
    if not stmt.is_async and stmt.iter.kind == "Call" then
      source = self:call(stmt.iter, true)
    else
      source = self:expr(stmt.iter)
    end
    self:open("for item in " .. iterate .. source .. ") do")
    self:store(stmt.target, "item")
  else
    self:open("while true do")
    self:put("if not " .. self:condition(stmt.test) .. " then break end")
  end
  self:clear_slots(first)
  -- Without a loop exit, a return can pass directly to the containing
  -- function or protected region. Avoid a new Lua closure per iteration.
  local wrapped = loop_exit(stmt.body)
  if wrapped then self:open("local flow = (function()") end
  self.scope.loops = self.scope.loops + 1
  self:block(stmt.body)
  self.scope.loops = self.scope.loops - 1
  if wrapped then
    self:close("end)()")
    self:open("if flow and flow.why == 'break' then")
    self:put(broke .. " = true")
    self:put("break")
    self:close()
    self:put("if flow and flow.why == 'return' then return flow end")
  end
  -- The next item or condition test belongs to the loop header.
  self:set_line(stmt.line)
  self:close()
  if #stmt.orelse > 0 then
    self:open("if not " .. broke .. " then")
    self:clear_slots(first)
    self:block(stmt.orelse)
    self:close()
  end
end

function Gen:propagate(flow)
  self:put("if " .. flow .. " ~= nil then return " .. flow .. " end")
end

function Gen:handler_type(handler)
  if handler.type then
    local outer_serial = self.serial
    self.serial = 0
    self:open("{function()")
    self:put("local t = {}")
    self:set_line(handler.line)
    self:put("return " .. self:expr(handler.type))
    self:close("end,")
    self.serial = outer_serial
  else
    self:put("{nil,")
  end
end

function Gen:handler_body(handler)
  self:open("function(caught)")
  if handler.name then
    local dest = self:write_slot(handler.name)
    self:put(dest .. " = caught")
    self:open("return P.protect(function()")
    self:block(handler.body)
    self:close("end, nil, nil, function() " .. dest .. " = nil end)")
  else
    self:block(handler.body)
  end
  self:close("end},")
end

function Gen:protect(stmt)
  local flow = self:fresh()
  self:open(flow .. " = P.protect(function()")
  self:block(stmt.body)
  self:close("end, {")
  -- break and continue may target loops inside an except* suite, but
  -- cannot exit it. A nested function gets a separate scope.
  local previous = self.scope.star_loop
  if stmt.starred then self.scope.star_loop = self.scope.loops end
  for _, handler in ipairs(stmt.handlers) do
    self:handler_type(handler)
    self:handler_body(handler)
  end
  self:put("},")
  self.scope.star_loop = previous
  local function optional(body, suffix)
    if #body == 0 then
      self:put("nil" .. suffix)
    else
      self:open("function()")
      self:block(body)
      self:close("end" .. suffix)
    end
  end
  optional(stmt.orelse, ",")
  optional(stmt.finalbody, stmt.starred and ", true)" or ")")
  self:propagate(flow)
end

function Gen:manager(stmt, i)
  if stmt.is_async then self:async_scope(stmt) end
  local item, flow = stmt.items[i], self:fresh()
  local first = self.serial + 1
  self:open(flow .. " = P.with(frame, " .. self:expr(item.context_expr) .. ", function(resource)")
  if item.optional_vars then self:store(item.optional_vars, "resource") end
  self:clear_slots(first)
  if i < #stmt.items then self:manager(stmt, i + 1) else self:block(stmt.body) end
  self:close(stmt.is_async and "end, true)" or "end)")
  self:propagate(flow)
end

function Gen:annotated_assignment(stmt)
  local target = stmt.target
  if stmt.value then
    self:store(target, self:expr(stmt.value))
  elseif target.kind ~= "Name" then
    -- Evaluate address components, without performing a load or store.
    self:target_address(target)
  end
  if self.scope.kind == "function" then
    -- Still compile for syntax checks and closure analysis.
    local lines = self.lines
    self.lines = {}
    self:expr(stmt.annotation)
    self.lines = lines
    return
  end
  self:set_line(stmt.annotation.line)
  local value = self:expr(stmt.annotation)
  if stmt.simple then
    local mapping = 'P.class_read(' .. self.scope.env .. ', G, "__annotations__")'
    self:put("P.set(" .. mapping .. ", " .. quote(target.id) .. ", " .. value .. ")")
  end
end

-- Conditionals and matches share one counter and the historical match prefix.
function Gen:label()
  self.labels = (self.labels or 0) + 1
  return "match" .. self.labels
end

function Gen:require_match(test, failure)
  self:put("if not (" .. test .. ") then goto " .. failure .. " end")
end

local function wildcard(pattern)
  return (pattern.kind == "MatchAs" or pattern.kind == "MatchStar") and not pattern.name
end

function Gen:sequence_pattern(pattern, value, captures, failure)
  local items, star = pattern.patterns, pattern.star
  local count = #items
  self:require_match("P.match_sequence(" .. value .. ", " .. count .. ", " .. tostring(star ~= nil) .. ")", failure)
  local discard = star and wildcard(items[star])
  local unpacked
  for i, sub in ipairs(items) do
    if not wildcard(sub) then
      local item
      if discard then
        -- With *_ CPython indexes just the required items. A failed
        -- prefix must not trigger indexing or length checks for the tail.
        local index = i - 1
        if i > star then index = "P.length(" .. value .. ") - " .. (count - i + 1) end
        item = self:temp("P.get(" .. value .. ", " .. index .. ")")
      else
        unpacked = unpacked or self:temp(unpack_call(value, count, star))
        item = unpacked .. "[" .. i .. "]"
      end
      self:pattern(sub, item, captures, failure)
    end
  end
end

function Gen:mapping_pattern(pattern, value, captures, failure)
  self:require_match("P.match_mapping(" .. value .. ", " .. #pattern.keys .. ")", failure)
  local keys = "{}"
  if #pattern.keys > 0 then
    keys = self:temp(self:vector(pattern.keys))
    local values = self:temp("P.match_keys(" .. value .. ", " .. keys .. ")")
    self:require_match(values, failure)
    for i, sub in ipairs(pattern.patterns) do
      self:pattern(sub, values .. "[" .. i .. "]", captures, failure)
    end
  end
  if pattern.rest then
    self:put(captures[pattern.rest] .. " = P.match_rest(" .. value .. ", " .. keys .. ")")
  end
end

function Gen:or_pattern(pattern, value, captures, failure)
  local done = self:label()
  for i, sub in ipairs(pattern.patterns) do
    if i == #pattern.patterns then
      self:pattern(sub, value, captures, failure)
    else
      local next_arm = self:label()
      self:pattern(sub, value, captures, next_arm)
      self:put("goto " .. done)
      self:put("::" .. next_arm .. "::")
    end
  end
  self:put("::" .. done .. "::")
end

function Gen:class_pattern(pattern, value, captures, failure)
  local cls = self:expr(pattern.cls)
  local count, names = #pattern.patterns, strings(pattern.kwd_attrs)
  local attrs = self:temp("P.match_class(" .. value .. ", " .. cls .. ", " .. count .. ", " .. names .. ")")
  self:require_match(attrs, failure)
  for i, sub in ipairs(pattern.patterns) do
    self:pattern(sub, attrs .. "[" .. i .. "]", captures, failure)
  end
  for i, sub in ipairs(pattern.kwd_patterns) do
    self:pattern(sub, attrs .. "[" .. (count + i) .. "]", captures, failure)
  end
end

function Gen:pattern(pattern, value, captures, failure)
  local kind = pattern.kind
  self:set_line(pattern.line)
  if kind == "MatchAs" or kind == "MatchStar" then
    if pattern.pattern then self:pattern(pattern.pattern, value, captures, failure) end
    if pattern.name then self:put(captures[pattern.name] .. " = " .. value) end
  elseif kind == "MatchValue" then
    self:require_match("P.truth(P.eq(" .. value .. ", " .. self:expr(pattern.value) .. "))", failure)
  elseif kind == "MatchSingleton" then
    self:require_match(value .. " == " .. self:expr(pattern.value), failure)
  elseif kind == "MatchOr" then
    self:or_pattern(pattern, value, captures, failure)
  elseif kind == "MatchSequence" then
    self:sequence_pattern(pattern, value, captures, failure)
  elseif kind == "MatchMapping" then
    self:mapping_pattern(pattern, value, captures, failure)
  elseif kind == "MatchClass" then
    self:class_pattern(pattern, value, captures, failure)
  else
    reject(pattern)
  end
end

-- Each case has a failure label, shared by nested patterns and the guard.
-- OR alternatives jump to their next arm on failure.
function Gen:match_statement(stmt)
  local subject = self:expr(stmt.subject)
  local done = self:label()
  for _, case in ipairs(stmt.cases) do
    local failure, captures = self:label(), {}
    self:open("do")
    -- Stage by spelling so alternatives can bind in different orders.
    -- Commit after the full pattern succeeds, even if its guard is false.
    for _, target in ipairs(case.targets) do captures[target.capture] = self:fresh() end
    self:pattern(case.pattern, subject, captures, failure)
    for _, target in ipairs(case.targets) do self:store(target, captures[target.capture]) end
    if case.guard then
      self:set_line(case.guard.line)
      self:require_match(self:condition(case.guard), failure)
    end
    self:clear_slots(1)
    self:block(case.body)
    self:put("goto " .. done)
    self:close()
    self:put("::" .. failure .. "::")
  end
  self:put("::" .. done .. "::")
end

function Gen:import_statement(stmt)
  if stmt.source then
    local names = {}
    if stmt.star then names[1] = "*" end
    for i, alias in ipairs(stmt.names) do names[i] = alias.name end
    local module = self:temp("P.import_name(" .. quote(stmt.source) .. ", " .. strings(names) .. ", " .. stmt.level .. ")")
    if stmt.star then self:put("P.import_star(" .. module .. ", L)") end
    for _, alias in ipairs(stmt.names) do
      self:store(alias.target, "P.import_from(" .. module .. ", " .. quote(alias.name) .. ")")
    end
  else
    for _, alias in ipairs(stmt.names) do
      local value = self:temp("P.import_name(" .. quote(alias.name) .. ", nil, 0)")
      for i = 2, #(alias.path or {}) do
        value = self:temp("P.import_from(" .. value .. ", " .. quote(alias.path[i]) .. ")")
      end
      self:store(alias.target, value)
    end
  end
end

-- Emit a flat if/elif chain with a shared exit.
function Gen:conditional(stmt)
  local done = self:label()
  local node = stmt
  while true do
    self.serial = 0
    self:set_line(node.line)
    self:open("if " .. self:condition(node.test) .. " then")
    self:clear_slots(1)
    self:block(node.body)
    self:put("goto " .. done)
    self:close()
    self:clear_slots(1)
    if #node.orelse == 1 and node.orelse[1].kind == "If" then
      node = node.orelse[1]
    else
      if #node.orelse > 0 then self:block(node.orelse) end
      break
    end
  end
  self:put("::" .. done .. "::")
end

function Gen:control_transfer(stmt)
  local kind = stmt.kind
  if kind == "Return" then
    if self.scope.kind ~= "function" then reject(stmt, diagnostics.return_outside_function) end
    if self.scope.star_loop then reject(stmt, "return cannot exit an except* block") end
    if self.scope.is_async and self.scope.generator and stmt.value then
      reject(stmt, "return with value in async generator")
    end
    self:put("frame.value = " .. self:expr(stmt.value))
    -- Only a direct return can reuse the tracing frame. Protected regions
    -- need an independent pending value while finally runs.
    if self.indent == self.scope.body_indent + 1 then
      self:put("do return frame end")
    else
      self:put("do return {why='return', value=frame.value} end")
    end
  else
    if self.scope.loops == 0 then reject(stmt, diagnostics.outside_loop[kind]) end
    if self.scope.loops == self.scope.star_loop then
      reject(stmt, kind:lower() .. " cannot exit an except* block")
    end
    self:put("do return {why='" .. kind:lower() .. "'} end")
  end
end

function Gen:raise_statement(stmt)
  if stmt.exc then
    local err = self:expr(stmt.exc)
    local cause = stmt.cause and self:expr(stmt.cause) or "nil"
    self:put("frame.span = nil")
    self:put("P.raise(" .. err .. ", " .. cause .. ")")
  else
    self:put("P.reraise()")
  end
end

function Gen:assert_statement(stmt)
  -- Validate the expression and its bindings even for optimized code.
  if self.optimize > 0 then self:open("if false then") end
  self:open("if not " .. self:condition(stmt.test) .. " then")
  local msg = stmt.msg and (", " .. self:expr(stmt.msg)) or ""
  self:mark(stmt.condition_span)
  self:put('P.fail("AssertionError"' .. msg .. ')')
  self:close()
  if self.optimize > 0 then self:close() end
end

function Gen:statement(stmt)
  local kind = stmt.kind
  if kind == "FunctionDef" then
    self:put(self:write_slot(stmt.binding) .. " = " .. self:func(stmt))
  elseif kind == "ClassDef" then
    self:class(stmt)
  elseif kind == "Expr" then
    local item = self:expr(stmt.value)
    if self.mode == "single" and self.scope.kind == "module" then
      self:put("P.interactive(" .. item .. ")")
    end
  elseif kind == "TypeAlias" then
    self:type_alias(stmt)
  elseif kind == "Import" then
    self:import_statement(stmt)
  elseif kind == "Assign" then
    local value = self:expr(stmt.value)
    for _, target in ipairs(stmt.targets) do self:store(target, value) end
  elseif kind == "AnnAssign" then
    self:annotated_assignment(stmt)
  elseif kind == "AugAssign" then
    self:augmented(stmt)
  elseif kind == "Delete" then
    for _, target in ipairs(stmt.targets) do self:delete(target) end
    self:put("if P.weak_refs then P.weak_dirty = true end")
  elseif kind == "Return" or kind == "Break" or kind == "Continue" then
    self:control_transfer(stmt)
  elseif kind == "Raise" then
    self:raise_statement(stmt)
  elseif kind == "Assert" then
    self:assert_statement(stmt)
  elseif kind == "Match" then
    self:match_statement(stmt)
  elseif kind == "If" then
    self:conditional(stmt)
  elseif kind == "For" or kind == "While" then
    self:loop(stmt)
  elseif kind == "Try" then
    self:protect(stmt)
  elseif kind == "With" then
    self:manager(stmt, 1)
  elseif kind ~= "Global" and kind ~= "Nonlocal" and kind ~= "Pass" then
    reject(stmt)
  end
end

-- Statement kind and indentation determine eligibility for local temporaries.
local allows_local_temps = {Assign=true, AugAssign=true, Expr=true, Return=true}

function Gen:block(body)
  for _, stmt in ipairs(body) do
    -- A temporary can own a live buffer export. Keep statement slots
    -- out of the surrounding frame and drop them on every exit path.
    local outer_serial = self.serial
    self.serial = 0
    local kind = stmt.kind
    local outer_temp_locals = self.temp_locals
    local start = self:reserve_line("do")
    self.indent = self.indent + 1
    self.temp_locals = allows_local_temps[kind] and self.indent <= max_local_indent and {level=self.indent} or nil
    self:set_line(stmt.line)
    self:put("if frame.callback then P.trace_event(frame, 'line', P.none) end")
    self:put("if P.check_signals then P.check_signals(frame) end")
    self:statement(stmt)
    local temp_locals = self.temp_locals
    if not temp_locals or temp_locals.spill then
      append_line(start, " local t = {}")
    end
    if temp_locals and #temp_locals > 0 then
      append_line(start, " local " .. table.concat(temp_locals, ", "))
    end
    self:close()
    -- Statement temporaries must be off the Lua stack before probing liveness.
    self:put("if P.finish_statement then P.finish_statement(frame" .. (kind == "Delete" and ",true" or "") .. ") end")
    self.temp_locals, self.serial = outer_temp_locals, outer_serial
  end
end

local function compile(body, mode, future_flags, optimize)
  local gen = setmetatable({
    lines={}, codes={},
    indent=0, serial=0,
    scope=scope.module(body),
  }, Gen)
  gen.mode, gen.optimize = mode, optimize or 0
  local definitions = gen:reserve_line("")
  gen:open("main(function(P, G, L, context)")
  if future_flags and future_flags ~= 0 then
    gen:put("context.future_flags = " .. future_flags)
  end
  gen:put("local codes = context.unit and context.unit.codes or layout(P, context)")
  gen:put("local names, store = context.names, context.store")
  gen:reserve_frame(gen.scope, "<module>", {line=1})
  if mode == "eval" then gen:put("local t = {}") end
  if gen.scope.annotated then
    gen:put("if L.__annotations__ == nil then L.__annotations__ = P.dict() end")
  end
  if mode == "eval" then
    gen:set_line(body[1].line)
    gen:put("return " .. gen:expr(body[1].value))
  else
    local first = body[1]
    local doc_text = ast.docstring_text(first)
    if gen.optimize < 2 and doc_text and mode ~= "single" then
      gen:put(gen:write_slot("__doc__") .. " = " .. quote(doc_text))
    end
    gen:block(body)
  end
  gen:close("end, layout)")
  replace_line(definitions, gen:finish_code_table(body))
  return table.concat(gen.lines, "\n")
end

return {compile=compile}
