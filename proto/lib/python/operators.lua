-- SPDX-License-Identifier: MIT
-- The parser reads symbols and the annotation renderer reads AST kinds.
-- Rendering includes boolean and conditional expressions on the same scale.
local binary = {
  {symbol="|", kind="BitOr", parse_level=4, render_level=7},
  {symbol="^", kind="BitXor", parse_level=5, render_level=8},
  {symbol="&", kind="BitAnd", parse_level=6, render_level=9},
  {symbol="<<", kind="LShift", parse_level=7, render_level=10},
  {symbol=">>", kind="RShift", parse_level=7, render_level=10},
  {symbol="+", kind="Add", parse_level=8, render_level=11},
  {symbol="-", kind="Sub", parse_level=8, render_level=11},
  {symbol="*", kind="Mult", parse_level=9, render_level=12},
  {symbol="/", kind="Div", parse_level=9, render_level=12},
  {symbol="//", kind="FloorDiv", parse_level=9, render_level=12},
  {symbol="%", kind="Mod", parse_level=9, render_level=12},
  {symbol="@", kind="MatMult", parse_level=9, render_level=12},
  {symbol="**", kind="Pow", parse_level=11, render_level=14},
}

local M = {
  by_symbol={}, by_kind={},
  parse_unary=10, render_unary=13, render_primary=15,
  render_conditional=2, render_or=3, render_and=4, render_not=5, render_compare=6,
}
for _, op in ipairs(binary) do
  M.by_symbol[op.symbol] = op
  M.by_kind[op.kind] = op
end

M.unary = {["+"]="UAdd", ["-"]="USub", ["~"]="Invert", ["not"]="Not"}
M.comparisons = {
  ["=="]="Eq", ["!="]="NotEq", ["<>"]="Diamond", ["<"]="Lt", ["<="]="LtE", [">"]="Gt", [">="]="GtE",
  ["in"]="In", ["is"]="Is", ["not in"]="NotIn", ["is not"]="IsNot"
}

local function invert(symbols)
  local result = {}
  for symbol, kind in pairs(symbols) do result[kind] = symbol end
  return result
end

M.unary_text = invert(M.unary)
M.comparison_text = invert(M.comparisons)

return M
