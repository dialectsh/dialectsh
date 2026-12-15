-- SPDX-License-Identifier: MIT
-- an example library block: `csv(text) { name, age: int, height: number }` -> list of maps with typed values. MIT
-- Compile half (sealed, like the built-in blocks): it reads the schema and returns data; the host writes the call.
-- Use: DSH_BLOCK_PATH=examples/blocks, then `import block.csv` at the top of a script.
local M = {}
M.block = {library = true, args = true,
  parse = function(C, b)
    if not b.args or #b.args ~= 1 then C.fail(b.at, "C1", "csv(text) { columns } takes the text") end
    local p, src, cols = b.open + 1, C.src, {}
    while true do
      p = src:match("^[%s,]*()", p)
      if src:sub(p, p) == "}" then break end
      if src:sub(p, p) == "" then C.fail(b.open, "C1", "unfinished csv block", true) end
      local name, e = src:match("^([%a_][%w_]*)()", p) if not name then C.fail(p, "C1", "a column name expected") end
      local ty = "text" local t2, e2 = src:match("^%s*:%s*(%a+)()", e) if t2 then ty, e = t2, e2 end
      if ty ~= "text" and ty ~= "int" and ty ~= "number" and ty ~= "bool" then C.fail(p, "C1", "a column type is text, int, number or bool") end
      cols[#cols + 1] = name .. ":" .. ty p = e
    end
    return {cols = cols}, p + 1 end,
  lower = function(b, node) return {fn = "parse", args = {{value = b.args[1]}, {lit = table.concat(node.cols, ",")}}} end}
return M
