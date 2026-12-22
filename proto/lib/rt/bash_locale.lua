-- SPDX-License-Identifier: MIT
-- Bash changes these categories on assignment. Probe availability without
-- changing the process locale shared by all strands.
local categories = {
  LC_ALL = true, LC_CTYPE = true, LC_COLLATE = true, LC_MESSAGES = true,
  LC_TIME = true, LC_NUMERIC = true, LANG = true
}
local function changed(S, name, startup)
  if S.zsh or not vp.codeset then return end
  local all = R.get(S, "LC_ALL") or ""
  if all ~= "" and name ~= "LC_ALL" then return end
  local value = R.get(S, name) or ""
  if name ~= "LANG" and value ~= "" and not vp.codeset(value) then
    local msg = "warning: setlocale: " .. name .. ": cannot change locale (" .. value .. "): No such file or directory"
    if startup then
      vp.write(2, (S.arg0 or "bash") .. ": " .. msg .. "\n")
    else
      R.bx.say(S, msg)
    end
  end
  if startup or name == "LANG" or name == "LC_CTYPE" or name == "LC_ALL" then
    if startup then S.lastmb = false end
    R.bx.ismb(S)
  end
end
return {categories = categories, changed = changed}
