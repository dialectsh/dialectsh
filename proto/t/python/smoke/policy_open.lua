-- SPDX-License-Identifier: MIT
-- The policy of policy_open.py: tells the mode of each open of a file named f*, refuses reads of
-- fr, writes of fw, and of fa every open that may change what is there.
R.cooperative = true
R.hooks[1] = function(_, ev)
  local name = ev.kind == "open" and ev.real:match("/(f[rwna]?)$")
  if not name then return end
  vp.write(1, name .. " " .. ev.mode .. (ev.excl and " excl" or "") .. "\n")
  if name == "fa" and ev.mode ~= "<" and ev.mode ~= ">>" then return {deny = true} end
  if name == "fr" and ev.mode == "<" or name == "fw" and ev.mode:find(">", 1, true) then return {deny = true} end
end
