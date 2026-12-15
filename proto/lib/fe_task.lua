-- SPDX-License-Identifier: MIT
-- Taskfile frontend: a go-task v3 Taskfile -> Lua text for lib/rt/task.lua (spec/15-task.md). Our own code. MIT
-- A Taskfile is data, not a program: reading it (YAML, includes) and its Go templates belong to the runtime, which
-- also searches for the Taskfile and reads the command line before the chunk runs (rt/task.lua cli). The chunk only
-- starts that run. Pure compiler, like every frontend.
local fe = {program = true, chunk = true, environment = "task"}

function fe.units(src)
  local done
  return function()
    if done then return nil end
    done = true
    return "__t.main()"
  end
end
return fe
