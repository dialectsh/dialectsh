-- SPDX-License-Identifier: MIT
-- What a recipe that did not come to its end leaves: a target it has begun to write is deleted, or the next run would
-- take it for finished (GNU make, "Interrupting or Killing make", ".DELETE_ON_ERROR", "Precious Files").
local R, vp = R, vp
local M = {}

-- run: of the make: {files, special, marked(kind, name), who, errw(text), failmsg(step, name, status, ignored)}
function M.new(run)
  local files, special, who, errw = run.files, run.special, run.who, run.errw
  -- by target: its time as its (first) recipe started (false: it was missing), and the other targets of that recipe
  local before, peers = {}, {}
  -- the recipes that run, oldest first: {name, step = the line, task, job() = its job}
  local running = {}
  local U = {}

  -- the recipe of NAMES starts
  function U.begin(names)
    for _, name in ipairs(names) do
      local st = vp.stat(name)
      -- (the recipes of a target with several :: rules make one file: it is unfinished until the last)
      if before[name] == nil then before[name] = st and st.mtns or false end
      peers[name] = names
    end
  end

  -- the running recipe of the target NAME is at STEP; TASK and JOB: of one beside others
  function U.step(name, step, task, job)
    local at = running[name]
    if not at then
      at = {name = name}
      running[name] = at
      running[#running + 1] = at
    end
    at.step, at.task, at.job = step, task, job
  end

  -- the recipe of the target NAME has ended
  function U.done(name)
    local at = running[name]
    if not at then return end
    running[name] = nil
    for i = #running, 1, -1 do
      if running[i] == at then table.remove(running, i) end
    end
  end

  -- (a pattern in .PRECIOUS keeps only files a pattern rule makes; a target with its own recipe needs its name, GNU)
  local function kept(name)
    if special.phony[name] then return true end
    local F = files[name]
    if F and (F.recipe or F.dcrules and F.dcrules[1]) then return special.precious[name] end
    return run.marked("precious", name)
  end

  local function deleteone(name, by)
    if kept(name) then return end
    local st = vp.stat(name)
    -- (only a file the recipe changed: its time is not the one it had as the recipe started, GNU)
    if not st or st.type ~= "f" or before[name] == st.mtns then return end
    local where = who .. ": *** " .. (by and "[" .. by .. "] " or "")
    -- (under a policy, as a write of the name: one it denies stays, and says so)
    local held <close>, why = R.dfs().hold(name, false)
    local ok = held
    if ok then ok, why = held:claim() end
    if ok then ok, why = held:unlink() end
    errw(where .. (ok and "Deleting file '" .. name .. "'\n" or "Not deleting file '" .. name .. "': " .. tostring(why) .. "\n"))
  end

  -- the recipe of NAME failed: its targets go with .DELETE_ON_ERROR, or when a signal ended a line (KILLED)
  function U.failed(name, killed)
    if not killed and not run.always() then return end
    deleteone(name)
    for _, m in ipairs(peers[name] or {}) do
      if m ~= name then deleteone(m, name) end
    end
  end

  -- the signal N ends this make: every job is ended, then what the running recipes have changed is deleted. A second
  -- signal waits until that is done
  function U.interrupted(n)
    if not running[1] then return end
    local mask = vp.mask(1)
    local list = running
    running = {}
    local jobs = {}
    for _, at in ipairs(list) do jobs[#jobs + 1] = at.job and at.job() end
    pcall(R.need("sh").endjobs, jobs)
    for i = #list, 1, -1 do
      if run.sync() and list[i].task then run.sync().select(list[i].task) end
      pcall(U.failed, list[i].name, true)
    end
    for i = #list, 1, -1 do
      local at = list[i]
      if run.sync() and at.task then run.sync().select(at.task) end
      if at.step then pcall(errw, run.failmsg(at.step, at.name, R.sigdesc(n), at.step.ignore)) end
      if run.sync() then pcall(run.sync().flush, at.task) end
    end
    vp.mask(mask)
  end

  return U
end

return M
