-- SPDX-License-Identifier: MIT
local J = R.need("zsh_opts")
local B, BB, X, Z = J.B, J.BB, J.X, J.Z
local find, match, sub = string.find, string.match, string.sub
local pmatch, zp, refuse = J.pmatch, J.zp, J.refuse

-- Each event calls the function with its own name before the registered list.
-- Take a snapshot so callbacks may change their registration safely.
function Z.runhooks(S, event, status, short, full)
  local function call(name)
    if status then S.st = status end
    if S.zauto and S.zauto[name] then Z.autoload(S, name) end
    local fn = S.funcs[name]
    if not fn then return end
    if event == "zsh_directory_name" then
      return X.callfn(S, fn, {name, short, full}) == 0
    end
    X.callfn(S, fn, short and {name, "", short, full} or {name})
  end
  local names = Z.get(S, event .. "_functions")
  if call(event) then return true end
  if type(names) == "table" then
    for _, name in ipairs(names) do if call(name) then return true end end
  end
end

-- add-zsh-hook manages arrays even when a hook has no events in a script.
local hooks = {"zshexit", "precmd", "zsh_directory_name", "chpwd", "preexec", "periodic", "zshaddhistory"}
local valid = {}
for _, name in ipairs(hooks) do valid[name] = true end
function Z.addhook(S, a)
  local i, flags = 1, ""
  while a[i] and match(a[i], "^%-") do
    local option = a[i]
    i = i + 1
    if option == "--" then break end
    if find(option, "[^%-dDUzkL]") then refuse(S, "add-zsh-hook " .. option) end
    flags = flags .. sub(option, 2)
  end
  if find(flags, "L") then
    local pattern = zp(S, a[i] or "*")
    for _, event in ipairs(hooks) do
      local key = event .. "_functions"
      if S.vars[key] and pmatch(S, pattern, event) then B.typeset(S, {"typeset", "-p", key}) end
    end
    return 0
  end
  if not valid[a[i]] or not a[i + 1] or a[i + 2] then refuse(S, "add-zsh-hook " .. (a[i] or "")) end
  local name, key = a[i + 1], a[i] .. "_functions"
  local names = Z.get(S, key) or {}
  if type(names) ~= "table" then names = {names} end
  local remove = find(flags, "[dD]")
  local pattern = find(flags, "D") and zp(S, name)
  local result = {}
  for _, n in ipairs(names) do
    if pattern and pmatch(S, pattern, n) or not pattern and n == name then
      if not remove then return 0 end
    else result[#result + 1] = n end
  end
  if not remove then
    result[#result + 1] = name
    if not S.funcs[name] then B.autoload(S, {"autoload", "-" .. flags, "--", name}) end
  end
  if #result == 0 then return BB.unset(S, {"unset", key}) end
  X.setarr(S, key, false, function() return result end)
  return 0
end
function Z.preexec(S, short, full)
  local status, prev = S.st, S.pipestatus
  Z.runhooks(S, "preexec", status, short, full)
  S.st, S.pipestatus = status, prev
end

function Z.exithooks(S, status)
  local ok, err = pcall(Z.runhooks, S, "zshexit", status)
  S.st = status
  if not ok then
    if type(err) == "table" and err.k == "exit" then return err.n end
    error(err, 0)
  end
  return status
end

return function(S) Z.runhooks(S, "chpwd") end
