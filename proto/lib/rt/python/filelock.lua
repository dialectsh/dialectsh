-- SPDX-License-Identifier: MIT
-- One thread at a time in a file: a read that waits for more input keeps its line together.
local HELD = {__close=function(lock) lock.owner = nil end}
local MAIN = {}
return function(P)
  local M = {}
  -- Whether owner can only go on after the caller returns to it: the main thread, or a thread that is not suspended
  -- but waits in a call which runs the others
  local function beneath(owner)
    return owner == MAIN or coroutine.status(owner.co) == "normal"
  end
  -- hold(lock, what): the lock (a table of the file) is the caller's until the value given back is closed; what names
  -- the file, for a signal handler that comes back into it. A thread that cannot be put aside (it waits in a generator)
  -- while the owner waits beneath it would wait for ever: it gets nothing and goes on
  function M.hold(lock,what)
    local S = P.scheduler
    local job = S and S.current or MAIN
    if lock.owner == job then P.fail("RuntimeError","reentrant call inside "..what()) end
    local fixed = job ~= MAIN and not (job.co == coroutine.running() and coroutine.isyieldable())
    while lock.owner do
      if fixed and beneath(lock.owner) then return nil end
      S.wait(function() return not lock.owner or fixed and beneath(lock.owner) end)
    end
    lock.owner = job
    return setmetatable(lock,HELD)
  end
  return M
end
