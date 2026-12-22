-- SPDX-License-Identifier: MIT
-- Startup options belong to the invocation, even when Lua modules are shared.
local function digits(value, source)
  local n
  if value == "" then n = 0
  elseif value and value:match("^%s*[+-]?%d+$") then n = math.tointeger(tonumber(value)) end
  if n and (n == 0 or n >= 640 and n <= 2147483647) then return n end
  vp.write(2, "Fatal Python error: config_init_int_max_str_digits: " .. source ..
    ": invalid limit; must be >= 640 or 0 for unlimited.\nPython runtime state: preinitialized\n\n")
end

return function(S)
  local env = not S.python_ignore_env and R.get(S,"PYTHONINTMAXSTRDIGITS")
  if env and env ~= "" then
    S.python_digit_limit = digits(env,"PYTHONINTMAXSTRDIGITS")
    if not S.python_digit_limit then return false end
  end
  -- The runtime limit uses the first occurrence. sys._xoptions shows the last.
  for _,opt in ipairs(S.python_xoptions or {}) do
    if opt == "int_max_str_digits" or opt:match("^int_max_str_digits=") then
      S.python_digit_limit = digits(opt:match("=(.*)$"),"-X int_max_str_digits")
      return S.python_digit_limit ~= nil
    end
  end
  return true
end
