-- SPDX-License-Identifier: MIT
-- Read a file directly so even sources larger than the argv limit can be checked.
package.path = "lib/?.lua;lib/bash/?.lua"
local fe = require("fe_bash")
local file <close> = assert(io.open(arg[1], "rb"))
local source = assert(file:read("a"))
local units = {}
for code in fe.units(source) do
  assert(load(code, "=generated", "t"))
  units[#units + 1] = code
end

-- R.compile joins the chunks for --dump. Each has its own return statement.
local dump = table.concat(units, "\n")
local chunk, message = load(dump, "=generated", "t")
if not chunk then
  if #units < 2 then error(message) end
  print(message)
end
