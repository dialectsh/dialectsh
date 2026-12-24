-- SPDX-License-Identifier: MIT
-- A parallel job's failure note (make_recipe.lua, scripts): a file of its own, made here first (O_EXCL, 0600), so that
-- a name someone put in a shared TMPDIR before (a link, a FIFO, a file) is never written through. It goes when the job
-- ends, and what is left when the jobs have ended.
local R, vp = R, vp
local M = {}

-- S: the session, DIR: where the notes go, remove(S, name): deletes one
function M.new(S, dir, remove)
  local marks = {}
  local K = {}

  -- -> the name of a new note | nil
  function K.new()
    -- (a signal waits until the file is on the list of those to remove)
    local mask = vp.mask(1)
    local name, fd
    for _ = 1, 8 do
      name = dir .. "/dsh-make-l" .. vp.self() .. "-" .. math.random(1 << 30)
      fd = R.open(S, name, "p")
      if fd then break end
    end
    if fd then
      vp.close(fd)
      marks[name] = true
    end
    vp.mask(mask)
    return fd and name or nil
  end

  function K.drop(name)
    if not name or not marks[name] then return end
    marks[name] = nil
    remove(S, name)
  end

  -- the run ended, OK or with the error E. (As a signal ends this make, the jobs that still run could write theirs
  -- anew: they are ended first.)
  function K.dropall(ok, e)
    if not ok and type(e) == "table" and e.k == "sig" then return end
    for name in pairs(marks) do K.drop(name) end
  end

  return K
end

return M
