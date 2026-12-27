-- SPDX-License-Identifier: MIT
-- The policy of policy_dbm.py: only files named *.dat and *.dir may be changed, and of ro.dir only the open.
R.cooperative = true
R.hooks[1] = function(_, ev)
  if ev.kind ~= "open" or ev.mode == "<" then return end
  vp.write(1, ev.mode .. " " .. ev.real:match("[^/]*$") .. "\n")
  if not ev.real:find("%.d[ai][tr]$") or ev.real:find("/ro%.dir$") and ev.mode == ">" then return {deny = true} end
end
