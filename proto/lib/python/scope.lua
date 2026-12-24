-- SPDX-License-Identifier: MIT
-- Lexical binding and name resolution for gen.lua. Closures share environment
-- tables for captured bindings. Inlined scopes share an enclosing code owner.
local ast = require("ast")
local diagnostics = require("diagnostics")
local reject = diagnostics.reject
local M = {}

-- All source-controlled names are string keys, never Lua identifiers.
function M.quote(text)
  return '"' .. text:gsub('[%z\1-\31\127-\255"\\]', function(c)
    return string.format("\\%03d", string.byte(c))
  end) .. '"'
end

-- Private identifiers take their prefix from the innermost lexical class.
-- Keep definition names for reflection and tracebacks. Only the binding is
-- mangled. Attribute strings passed to getattr or **kwargs are ordinary data.
local function private(prefix, name)
  if prefix and name and name:sub(1, 2) == "__" and name:sub(-2) ~= "__" then
    return prefix .. name
  end
  return name
end

-- Mangle bindings and references in place before collecting lexical names.
local function prepare(node, prefix, globals)
  if type(node) ~= "table" then return end
  local kind = node.kind
  if kind == "Name" then
    node.id = private(prefix, node.id)
  elseif kind == "Attribute" then
    node.attr = private(prefix, node.attr)
  elseif kind == "ClassDef" or kind == "FunctionDef" or kind == "TypeAlias" then
    node.binding = private(prefix, node.name)
    if kind == "ClassDef" then
      local stripped = node.name:gsub("^_+", "")
      local inner = stripped ~= "" and "_" .. stripped or nil
      local base_prefix = node.type_params and inner or prefix
      prepare(node.decorator_list, prefix, globals)
      prepare(node.type_params, inner, globals)
      prepare(node.bases, base_prefix, globals)
      prepare(node.keywords, base_prefix, globals)
      prepare(node.body, inner, globals)
      return
    end
  elseif kind == "TypeParameter" then
    node.binding = private(prefix, node.name)
  elseif kind == "arguments" then
    for _, names in ipairs({node.posonlyargs, node.args, node.kwonlyargs}) do
      for i, name in ipairs(names) do names[i] = private(prefix, name) end
    end
    node.vararg = private(prefix, node.vararg)
    node.kwarg = private(prefix, node.kwarg)
    if node.annotations then
      local annotations = {}
      for name, value in pairs(node.annotations) do annotations[private(prefix, name)] = value end
      node.annotations = annotations
    end
  elseif kind == "ExceptHandler" then
    node.name = private(prefix, node.name)
  elseif kind == "Nonlocal" or kind == "Global" then
    for i, name in ipairs(node.names) do
      node.names[i] = private(prefix, name)
      if kind == "Global" then globals[node.names[i]] = node end
    end
  end
  for _, value in pairs(node) do prepare(value, prefix, globals) end
end

-- A nested global declaration also changes module name resolution in
-- exec(code, globals, locals). Check declaration order in its own scope
-- before merging the names into the module for code generation.
function M.module(body)
  local globals = {}
  prepare(body, nil, globals)
  local scope = M.new(nil, "module", body)
  for name in pairs(globals) do
    scope.globals[name] = true
    scope.names[name] = nil
  end
  return scope
end

local function before(a, b)
  return not b or a.line < b.line or (a.line == b.line and a.col < b.col)
end

local function reference(scope, name, node)
  if scope.shadowed and scope.shadowed[name] then
    return
  end
  if before(node, scope.first_use[name]) then scope.first_use[name] = node end
end

local function bind(scope, name)
  if not scope.names[name] then
    scope.order[#scope.order + 1] = name
    scope.names[name] = true
  end
end

local function validate_target(target)
  if target.kind ~= "Subscript" and target.kind ~= "Attribute" then
    reject(target, diagnostics.invalid_target)
  end
end

function M.target(scope, target)
  ast.each_target_name(target, function(name)
    bind(scope, name)
  end, validate_target)
end

-- A comprehension owns its loop variables, but assignment expressions bind
-- in the nearest enclosing ordinary scope, even when evaluation is lazy.
local function comprehension_bindings(scope, node)
  if type(node) ~= "table" then return end
  if node.kind == "Lambda" then
    comprehension_bindings(scope, node.args.defaults)
    comprehension_bindings(scope, node.args.kw_defaults)
    return
  elseif node.kind == "NamedExpr" then
    if scope.kind == "class" then
      reject(node, "assignment expression in comprehension within class body")
    end
    reference(scope, node.target.id, node.target)
    M.target(scope, node.target)
  end
  for _, value in pairs(node) do comprehension_bindings(scope, value) end
end

local function shadow_type_parameters(scope, params)
  local previous = scope.shadowed
  if params then
    local shadowed = {}
    for name in pairs(previous or {}) do shadowed[name] = true end
    for _, param in ipairs(params) do shadowed[param.binding] = true end
    scope.shadowed = shadowed
  end
  return previous
end

local visit

-- Bodies are visited later in their own scopes.
local function visit_function_header(scope, node)
  if node.name then
    reference(scope, node.binding, node)
    bind(scope, node.binding)
  end
  visit(scope, node.decorator_list)
  visit(scope, node.args.defaults)
  visit(scope, node.args.kw_defaults)
  local prev = shadow_type_parameters(scope, node.type_params)
  for _, value in pairs(node.args.annotations or {}) do visit(scope, value) end
  visit(scope, node.returns)
  scope.shadowed = prev
end

local function visit_class_header(scope, node)
  reference(scope, node.binding, node)
  bind(scope, node.binding)
  visit(scope, node.decorator_list)
  local prev = shadow_type_parameters(scope, node.type_params)
  visit(scope, node.bases)
  visit(scope, node.keywords)
  scope.shadowed = prev
end

local function visit_declaration(scope, node)
  local global = node.kind == "Global"
  for _, name in ipairs(node.names) do
    if (global and scope.nonlocals[name]) or (not global and scope.globals[name]) then
      reject(node, "name '" .. name .. "' is nonlocal and global")
    end
    if scope.parameters[name] then reject(node, diagnostics.redeclared_parameter(name)) end
    local declarations = global and scope.globals or scope.nonlocals
    -- A repeated declaration after the first use is still an error.
    if not declarations[name] or before(declarations[name], node) then
      declarations[name] = node
    end
  end
end

local function visit_match_case(scope, node)
  -- A capture is local throughout the enclosing function, including when
  -- its case is never selected. Guards can read the newly bound names.
  visit(scope, node.pattern)
  for _, target in ipairs(node.targets) do
    M.target(scope, target)
    reference(scope, target.id, target)
  end
  visit(scope, node.guard)
  visit(scope, node.body)
end

local function visit_annotated_assignment(scope, node)
  -- Even an unreachable annotation requests a mapping at module or class
  -- entry. In functions the expression is analyzed but never evaluated.
  scope.annotated = scope.annotated or {}
  if node.simple and before(node, scope.annotated[node.target.id]) then
    scope.annotated[node.target.id] = node
  end
  if node.simple or node.value then
    M.target(scope, node.target)
  end
  if node.simple or node.value or node.target.kind ~= "Name" then
    visit(scope, node.target)
  end
  visit(scope, node.annotation)
  visit(scope, node.value)
end

local function visit_children(scope, node)
  if not node.kind then
    for _, child in ipairs(node) do visit(scope, child) end
  else
    for _, value in pairs(node) do visit(scope, value) end
  end
end

function visit(scope, node)
  if type(node) ~= "table" then return end
  local kind = node.kind
  if kind == "Name" then
    reference(scope, node.id, node)
    return
  elseif kind == "FunctionDef" or kind == "Lambda" then
    return visit_function_header(scope, node)
  elseif kind == "ClassDef" then
    return visit_class_header(scope, node)
  elseif node.generators then
    visit(scope, node.generators[1].iter)
    comprehension_bindings(scope, node)
    return
  elseif kind == "TypeAlias" then
    reference(scope, node.binding, node)
    bind(scope, node.binding)
    return
  elseif kind == "Import" then
    if node.star and scope.kind ~= "module" then
      reject(node, "import * only allowed at module level")
    end
    for _, alias in ipairs(node.names) do
      M.target(scope, alias.target)
      reference(scope, alias.target.id, alias.target)
    end
    return
  elseif kind == "Global" or kind == "Nonlocal" then
    return visit_declaration(scope, node)
  elseif kind == "Yield" or kind == "YieldFrom" then
    if scope.kind ~= "function" then reject(node, diagnostics.yield_outside_function) end
    scope.generator = true
  elseif kind == "ExceptHandler" and node.name then
    reference(scope, node.name, node)
    bind(scope, node.name)
  elseif kind == "match_case" then
    return visit_match_case(scope, node)
  elseif kind == "Assign" or kind == "Delete" then
    for _, target in ipairs(node.targets) do M.target(scope, target) end
  elseif kind == "AnnAssign" then
    return visit_annotated_assignment(scope, node)
  elseif kind == "For" or kind == "AugAssign" or kind == "NamedExpr" then
    M.target(scope, node.target)
  elseif node.optional_vars then
    M.target(scope, node.optional_vars)
  end
  visit_children(scope, node)
end

-- Python 3.13 inlines eager comprehensions. Their iteration names remain
-- private, but any cells they need belong to the enclosing code object.
function M.code_scope(scope)
  while scope and scope.kind == "comp" and not scope.generator do scope = scope.parent end
  return scope
end

local function capture(scope, owner, name)
  if scope == owner then return end
  local source = owner
  scope, owner = M.code_scope(scope), M.code_scope(owner)
  if scope == owner then return end
  owner.cells[name] = true
  while scope ~= owner do
    scope.free[name] = source
    scope = M.code_scope(scope.parent)
  end
end

local function sorted_names(set, exclude)
  local names = {}
  for name in pairs(set) do
    if not exclude or not exclude[name] then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

function M.variables(scope)
  -- Parameters with cells keep their local slot order. Other cell names
  -- and all free names are sorted independently.
  local cells = {}
  for _, name in ipairs(scope.order) do
    if scope.parameters[name] and scope.cells[name] then
      cells[#cells + 1] = name
    end
  end
  for _, name in ipairs(sorted_names(scope.cells, scope.parameters)) do cells[#cells + 1] = name end
  local fields, seen = {}, {}
  if scope.kind == "function" or scope.generator then
    for _, item in ipairs(scope.fields) do
      local name = item.name
      if not seen[name] and (scope.parameters[name] or item.inline or not scope.cells[name]) then
        fields[#fields + 1], seen[name] = name, true
      end
    end
  end
  return cells, sorted_names(scope.free), fields
end

-- Record emitted fast-local references separately from lexical declarations.
-- A name may be both a cell and a temporary comprehension loop variable.
local function field(scope, name, inline)
  local seen = inline and scope.inline or scope.seen
  if seen[name] then return end
  seen[name] = true
  scope.fields[#scope.fields + 1] = {name=name, inline=inline}
end

local function resolve_nonlocal(parent, name, node)
  local outer = parent
  while outer and outer.kind ~= "module" do
    if outer.kind == "class" then
      if name == "__class__" or name == "__classdict__" then
        break
      end
    else
      if outer.globals[name] then
        outer = nil
        break
      end
      if outer.names[name] then
        if outer.kind == "parameters" then
          reject(node, "nonlocal binding not allowed for type parameter")
        end
        break
      end
    end
    outer = outer.parent
  end
  if not outer or outer.kind == "module" then
    reject(node, "no binding for nonlocal '" .. name .. "'")
  end
  return outer
end

function M.new(parent, kind, body, names)
  local depth = parent and parent.depth + 1 or 0
  local scope = {
    parent=parent, kind=kind, depth=depth, loops=0, declared_temps=0,
    -- order tracks first binding encounters. Declaration errors use source positions.
    names={}, order={}, first_use={}, globals={}, nonlocals={}, parameters={},
    -- References emitted into this code object, including inlined names.
    env=parent and ("L" .. depth) or "L", fields={}, seen={}, inline={},
    -- Cells owned here and names captured from enclosing scopes.
    cells={}, free={},
  }
  for _, name in ipairs(names or {}) do
    if scope.parameters[name] then reject(body, diagnostics.duplicate_parameter(name)) end
    scope.parameters[name] = true
    field(scope, name)
    bind(scope, name)
  end
  visit(scope, body)
  if scope.annotated then
    for name, node in pairs(scope.annotated) do
      local declaration = scope.globals[name] or scope.nonlocals[name]
      if declaration and (kind ~= "module" or before(node, declaration)) then
        local conflict = before(node, declaration) and declaration or node
        reject(conflict, "annotated name '" .. name .. "' can't be " .. declaration.kind:lower())
      end
    end
    if kind == "class" then
      for i, name in ipairs(scope.order) do
        if name == "__annotations__" then
          table.remove(scope.order, i)
          break
        end
      end
      scope.names.__annotations__ = true
      table.insert(scope.order, 1, "__annotations__")
    end
  end
  for name, first in pairs(scope.first_use) do
    local declaration = scope.globals[name] or scope.nonlocals[name]
    if declaration and before(first, declaration) then
      reject(declaration, "name '" .. name .. "' used before " .. declaration.kind:lower() .. " declaration")
    end
  end
  for name in pairs(scope.globals) do scope.names[name] = nil end
  for name, node in pairs(scope.nonlocals) do
    scope.names[name] = nil
    local outer = resolve_nonlocal(parent, name, node)
    capture(scope, outer, name)
  end
  return scope
end

-- Annotation scopes see the live class dictionary. A missing key
-- still has to consult any outer cell before falling back to globals.
local function annotation_slot(current, class_scope, name, quoted_name)
  local outer = class_scope.parent
  while outer and outer.kind ~= "module" do
    if outer.kind ~= "class" and (outer.globals[name] or outer.names[name]) then
      break
    end
    outer = outer.parent
  end
  local cell = "nil"
  if outer and outer.kind ~= "module" and not outer.globals[name] then
    capture(current, outer, name)
    cell = outer.env
  end
  capture(current, class_scope, "__classdict__")
  return "P.annotation_name(" .. class_scope.env .. ", " .. class_scope.env .. "cells, G, " .. cell .. ", " .. quoted_name .. ")"
end

local function can_see_class_dict(current, scope, name)
  if scope.kind ~= "class" or name == "__class__" or name == "__classdict__" then return false end
  return (current.kind == "parameters" and current.parent == scope)
    or (current.kind == "lazy" and current.parent.parent == scope)
end

local function bound_slot(current, scope, name, quoted_name, writing)
  capture(current, scope, name)
  if scope == current then
    local code = M.code_scope(scope)
    field(code, name, scope ~= code)
  end
  local slot = scope.env .. "[" .. quoted_name .. "]"
  if writing then
    if scope ~= current then return slot, "free" end
    return slot, scope.kind == "class" and "namespace" or "local"
  end
  if scope.kind == "class" then return "P.class_read(" .. scope.env .. ", G, " .. quoted_name .. ")" end
  if current.kind == "class" then
    return "P.class_free(" .. current.env .. ", " .. scope.env .. ", " .. quoted_name .. ")"
  end
  return slot, scope ~= current
end

function M.record_read(current, field, name)
  local owner = M.code_scope(current)
  if owner.kind ~= "function" and not owner.generator then return end
  local reads = owner[field]
  if not reads then
    reads = {}
    owner[field] = reads
  end
  if not reads[name] then
    reads[name] = true
    reads[#reads + 1] = name
  end
end

local function resolve_slot(current, name, writing)
  if name == "super" and not writing and (current.kind == "function" or current.kind == "comp") then
    -- A super read records an implicit __class__ capture.
    M.read_slot(current, "__class__")
  end
  local scope, quoted_name = current, M.quote(name)
  while scope and scope.kind ~= "module" do
    if can_see_class_dict(current, scope, name) then
      local slot = annotation_slot(current, scope, name, quoted_name)
      if writing then return slot, "annotation" end
      return slot
    elseif scope.kind == "class" and scope ~= current then
      if name == "__class__" or name == "__classdict__" then
        capture(current, scope, name)
        local cell = scope.env .. "cells." .. name
        if writing then return cell, "class_cell" end
        return "P.local_read(" .. cell .. ", true, " .. quoted_name .. ")"
      end
    elseif scope.globals[name] then
      break
    elseif scope.names[name] then
      return bound_slot(current, scope, name, quoted_name, writing)
    end
    scope = scope.parent
  end
  if current.kind == "module" and not current.globals[name] then
    if writing then return "L[" .. quoted_name .. "]", "namespace" end
    local read = "context.read_name(" .. quoted_name .. ")"
    if not current.names[name] then return read end
    -- False goes through the reader again, only after an exact dict hit.
    return "(names and not names.hashes and names.data[" .. quoted_name .. "] or " .. read .. ")"
  end
  if not writing and current.kind == "class" and not current.globals[name] then
    return "P.class_read(" .. current.env .. ", G, " .. quoted_name .. ")"
  end
  if writing then return "G[" .. quoted_name .. "]", "global" end
  M.record_read(current, "global_reads", name)
  return "P.global(G, " .. quoted_name .. ")"
end

local function owner_storage(owner)
  return owner.env .. (owner.kind == "class" and "cells" or "")
end

-- Two free names from one parent need two owner entries but only one Lua local.
function M.owner_references(child, free)
  local owners = {}
  for i, name in ipairs(free) do
    owners[i] = owner_storage(child.free[name])
  end
  return owners
end

function M.read_slot(current, name)
  return resolve_slot(current, name, false)
end

function M.write_slot(current, name)
  return resolve_slot(current, name, true)
end

return M
