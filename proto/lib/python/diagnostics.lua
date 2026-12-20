-- SPDX-License-Identifier: MIT
-- Syntax errors shared by the lexer, parser and compiler passes.
local M = {}

function M.syntax(line, col, message, incomplete)
  error({k="syntax", line=line, col=col, m=message, incomplete=incomplete}, 0)
end

function M.is_syntax_error(value)
  return type(value) == "table" and value.k == "syntax"
end

function M.at(node, message)
  M.syntax(node.line, node.col, message)
end

function M.reject(node, message)
  M.syntax(node.line or 1, node.col or 1, message or ("unsupported Python construct: " .. tostring(node.kind)))
end

M.invalid_target = "invalid assignment target"
M.multiple_stars = "multiple starred expressions in assignment"

M.comprehension_rebinding = "assignment expression rebinds comprehension variable"

function M.postponed_rebinding(name)
  return "assignment expression cannot rebind comprehension iteration variable '" .. name .. "'"
end

function M.repeated_keyword(name)
  return "keyword argument repeated: " .. name
end

-- CPython quotes yield, return and break, and says 'continue' not properly in loop.
M.return_outside_function = "return outside function"
M.outside_loop = {Break="break outside loop", Continue="continue outside loop"}
M.yield_outside_function = "yield outside function"

-- CPython says name 'x' is parameter and global for a global conflict.
function M.redeclared_parameter(name)
  return "parameter '" .. name .. "' redeclared"
end

-- CPython says duplicate argument 'x' in function definition.
function M.duplicate_parameter(name)
  return "duplicate parameter '" .. name .. "'"
end

return M
