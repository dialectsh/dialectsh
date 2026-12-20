-- SPDX-License-Identifier: MIT
-- fe_python resolves future directives before binding so postponed names
-- create neither reads nor closure cells.
local ast = require("ast")
local diagnostics = require("diagnostics")
local reject = diagnostics.reject
local text = require("annotation_text")
local M = {}

local function directive(stmt)
  return stmt.kind == "Import" and stmt.level == 0 and stmt.source == "__future__"
end

-- scope is nil in the annotation itself, {} in a lambda body (which ends the
-- rebind search) and {names, parent} in a comprehension. Lambda defaults and a
-- comprehension's first iterable still belong to the enclosing scope.
local function validate(node, scope)
  if type(node) ~= "table" then return end
  local kind = node.kind
  if kind == "NamedExpr" then
    if not scope then reject(node, "named expression cannot be used within an annotation") end
    local name = node.target.id
    local outer = scope
    while outer and outer.names do
      if outer.names[name] then
        reject(node, diagnostics.postponed_rebinding(name))
      end
      outer = outer.parent
    end
  elseif kind == "Yield" or kind == "YieldFrom" then
    if not scope then reject(node, "yield expression cannot be used within an annotation") end
    if scope.names then reject(node, "'yield' inside comprehension") end
  elseif kind == "Await" then
    reject(node, "await expression cannot be used within an annotation")
  elseif kind == "Lambda" then
    validate(node.args.defaults, scope)
    validate(node.args.kw_defaults, scope)
    validate(node.body, {})
    return
  elseif node.generators then
    local child = {names={}, parent=scope}
    local function bind(name)
      child.names[name] = true
    end
    for _, clause in ipairs(node.generators) do ast.each_target_name(clause.target, bind) end
    for i, clause in ipairs(node.generators) do
      if i == 1 then validate(clause.iter, scope) else validate(clause.iter, child) end
      validate(clause.ifs, child)
    end
    validate(node.elt, child)
    validate(node.key, child)
    validate(node.value, child)
    return
  end
  for _, value in pairs(node) do validate(value, scope) end
end

local function postponed(expr)
  validate(expr)
  return text.render(expr)
end

local function rewrite(body, enabled, allowed)
  for _, stmt in ipairs(body) do
    if directive(stmt) and not allowed[stmt] then
      reject(stmt, "from __future__ imports must occur at the beginning of the file")
    end
    if enabled then
      if stmt.kind == "AnnAssign" then
        stmt.annotation = postponed(stmt.annotation)
      elseif stmt.kind == "FunctionDef" then
        for name, expr in pairs(stmt.args.annotations or {}) do
          stmt.args.annotations[name] = postponed(expr)
        end
        if stmt.returns then stmt.returns = postponed(stmt.returns) end
      end
    end
    if stmt.body then rewrite(stmt.body, enabled, allowed) end
    if stmt.orelse then rewrite(stmt.orelse, enabled, allowed) end
    if stmt.finalbody then rewrite(stmt.finalbody, enabled, allowed) end
    if stmt.handlers then rewrite(stmt.handlers, enabled, allowed) end
    if stmt.cases then rewrite(stmt.cases, enabled, allowed) end
  end
end

-- Mandatory features still bind their feature objects on import. They no
-- longer change the grammar. Explicit compile flags survive in co_flags.
local features = {
  nested_scopes=0, generators=0, division=0, absolute_import=0, with_statement=0,
  print_function=0, unicode_literals=0, generator_stop=0, annotations=0x1000000, barry_as_FLUFL=0x400000,
}

local function comparisons(node, diamond)
  if type(node) ~= "table" then return end
  if node.kind == "Compare" then
    for i, op in ipairs(node.ops) do
      if op == "Diamond" then
        if not diamond then reject(node, "invalid syntax") end
        node.ops[i] = "NotEq"
      elseif op == "NotEq" and diamond then
        reject(node, "with Barry as BDFL, use '<>' instead of '!='")
      end
    end
  end
  for _, child in pairs(node) do comparisons(child, diamond) end
end

-- Normalize comparisons and replace postponed annotations in the parsed body.
function M.prepare(body, inherited)
  local allowed, flags = {}, inherited or 0
  for i, statement in ipairs(body) do
    if directive(statement) then
      allowed[statement] = true
      if statement.star then reject(statement, "future feature * is not defined") end
      for _, alias in ipairs(statement.names) do
        if alias.name == "braces" then reject(alias.target, "not a chance") end
        if not features[alias.name] then
          reject(alias.target, "future feature " .. alias.name .. " is not defined")
        end
        flags = flags | features[alias.name]
      end
    elseif i ~= 1 or not ast.docstring_text(statement) then
      break
    end
  end
  comparisons(body, flags & features.barry_as_FLUFL ~= 0)
  rewrite(body, flags & features.annotations ~= 0, allowed)
  return flags
end
return M
