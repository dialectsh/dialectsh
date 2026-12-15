-- SPDX-License-Identifier: MIT
-- runtime of dsh `jq { }` blocks: `jq -c [-n] --argjson __dN json … filter`, outputs parsed back. MIT
local M = {}
function M.new(d, E, DM, S)
  local o = {}
  function o.run(line, hasinput, input, ...)
    local filter, args, n = {}, {}, 0
    for i = 1, select("#", ...) do local x = select(i, ...)
      local boxed, v = DM.unbox(x)
      if boxed then n = n + 1 args[#args + 1] = "--argjson" args[#args + 1] = "__d" .. n args[#args + 1] = d.m(v, "toJson") filter[#filter + 1] = "$__d" .. n
      else filter[#filter + 1] = x end end
    local cmd = {"jq", "-c"} if not hasinput then cmd[#cmd + 1] = "-n" end
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    cmd[#cmd + 1] = table.concat(filter)
    local c = E.sh.cmd(table.unpack(cmd))
    if hasinput then c = c:input(d.m(input, "toJson") .. "\n") end
    local out = DM.newlist()
    for l in c:lines() do if l ~= "" then out.n = out.n + 1 out[out.n] = d.m(l, "parseJson") end end
    return out end
  return o end
return M
