-- SPDX-License-Identifier: MIT
-- rt/idle.lua: an interactive shell does not end of a typed Ctrl-C, whatever the moment, from its start-up file on.
-- Between two lines it has S.idle: an INT that comes then (the command it was for is over: sigwake was slow under load,
-- or a foreground strand held it) belongs to no line, and __onsignal drops it. What an INT may end, a line that is read
-- or run, a trap and a start-up file, goes through M.online.
local vp, R = vp, R
local M = {}

-- pcall for such a part. S.idle goes and comes back inside the protection: an INT in the moment before or after it would
-- end the shell
function M.online(S, f, ...)
  local idle = S.idle
  local function back(...)
    S.idle = idle
    return ...
  end
  return xpcall(function(...)
    S.idle = nil
    return back(f(...))
  end, back, ...)
end

-- f(S) reads the start-up files of a shell that will prompt: an INT ends that, and the prompt comes
function M.startfiles(S, f)
  S.idle = true
  local ok, e = M.online(S, f, S)
  if ok then return end
  if type(e) ~= "table" or e.k ~= "sig" or e.n ~= 2 then error(e, 0) end
  S.st = 130
  vp.write(2, "\n")
end
return M
