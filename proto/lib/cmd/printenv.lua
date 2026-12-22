-- SPDX-License-Identifier: MIT
-- printenv [-0] [NAME...]: the environment a command gets, or the values of the NAMEs (status 1 when one is unset),
-- as GNU printenv. MIT
local R = ...

local function run(S, a)
  local names, nul, i = {}, false, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #names + 1, names)
      break
    elseif x == "-0" or x == "--null" then nul = true
    elseif x:match("^%-%-.") then
      vp.write(2, "printenv: unrecognized option '" .. x .. "'\nTry 'printenv --help' for more information.\n")
      return 2
    elseif x:match("^%-.") then
      vp.write(2, "printenv: invalid option -- '" .. x:sub(2, 2) .. "'\nTry 'printenv --help' for more information.\n")
      return 2
    else names[#names + 1] = x end
    i = i + 1
  end
  local env, list = {}, R.environ(S)
  for _, l in ipairs(list) do
    local k, v = l:match("^([^=]*)=(.*)$")
    if k and env[k] == nil then env[k] = v end
  end
  local eol, out, status = nul and "\0" or "\n", {}, 0
  if #names == 0 then
    for _, l in ipairs(list) do out[#out + 1] = l .. eol end
  else
    for _, n in ipairs(names) do
      if env[n] and not n:find("=", 1, true) then out[#out + 1] = env[n] .. eol else status = 1 end
    end
  end
  if #out > 0 and not vp.write(1, table.concat(out)) then return 2 end
  return status
end

return {run = run}
