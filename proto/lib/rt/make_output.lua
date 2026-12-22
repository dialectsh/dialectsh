-- SPDX-License-Identifier: MIT
-- Output synchronization uses unlinked files, so jobs can produce more than
-- a pipe's capacity without blocking another job they are waiting for.
local R, vp = R, vp
local jobs = R.need("make_jobs")
local M = {}

local function stat(fd)
  return vp.stat("/proc/thread-self/fd/" .. fd)
end

local function same(a, b)
  return a and b and a.dev == b.dev and a.ino == b.ino
end

-- Each submake opens its own description of the GNU make lockfile.
local function mutex(S, opt, dir)
  if opt.output == "recurse" then return end
  if opt.mutex then
    local path = opt.mutex:match("^fnm:(.+)$")
    local st = path and vp.stat(path)
    if not st or st.type ~= "f" then return end
    local fd = R.open(S, path, "fifo")
    if fd and same(st, stat(fd)) then return fd end
    if fd then vp.close(fd) end
    return
  end
  local path = dir .. "/dsh-sync-" .. vp.self() .. "-" .. math.random(1 << 30)
  local fd = R.open(S, path, "p")
  if fd then
    opt.mutex = "fnm:" .. path
    return fd, path
  end
end

local function drain(stream, fd, begin)
  while true do
    local chunk = vp.read(stream.r, 65536)
    if not chunk or chunk == "" then return end
    begin()
    vp.write(fd, chunk)
  end
end

local function close(stream)
  vp.close(stream.w)
  vp.close(stream.r)
end

function M.new(old, S, opt, who, cwd, printdir, env)
  if old and old.mode == opt.output then
    old.printdir = printdir
    return old
  end
  if old then old.close() end
  if opt.output == "none" then return end
  local dir = env.MAKE_TMPDIR or env.TMPDIR or "/tmp"
  local function suppress()
    vp.write(2, who .. ": warning: cannot create temporary file, suppressing output-sync\n")
    opt.output, opt.mutex = "none", nil
  end
  local function spool()
    local w = R.opentmp(S, dir, true)
    if not w then return end
    local r = vp.openheld(w, "r")
    if not r then vp.close(w) return end
    return {w = w, r = r}
  end
  local probe = spool()
  if not probe then return suppress() end
  close(probe)
  local lock, owned = mutex(S, opt, dir)
  if not lock and opt.output ~= "recurse" then return suppress() end
  local merged = same(stat(1), stat(2))
  local phase, buffers = {}, {}
  local sync = {printdir = printdir, mode = opt.output}
  local active = phase
  local entered = false

  local function buffer()
    if not buffers[active] then
      local a = assert(spool(), "cannot create make output file")
      local b = merged and a or assert(spool(), "cannot create make error file")
      buffers[active] = {a, b}
    end
    return buffers[active]
  end

  function sync.write(fd, text)
    if sync.closed then return vp.write(fd, text) end
    vp.write(buffer()[fd].w, text)
  end

  local function acquire()
    if not lock then return end
    while true do
      local ok, err = vp.outputlock(lock, true)
      if ok then return end
      if ok == nil then error(err, 0) end
      R.checksig(S)
      vp.sleep(0.005)
    end
  end

  local function leave()
    if entered then vp.write(1, who .. ": Leaving directory '" .. cwd .. "'\n") end
    entered = false
  end

  local function dump(b)
    local function begin()
      if sync.printdir and not entered then
        vp.write(1, who .. ": Entering directory '" .. cwd .. "'\n")
        entered = true
      end
    end
    drain(b[1], 1, begin)
    if not merged then drain(b[2], 2, begin) end
    if sync.mode ~= "recurse" then leave() end
  end

  function sync.select(t)
    active = t or phase
  end

  function sync.flush(t)
    active = phase
    local b = buffers[t or phase]
    if not b then return end
    buffers[t or phase] = nil
    acquire()
    local ok, err = pcall(dump, b)
    if lock then vp.outputlock(lock, false) end
    close(b[1])
    if not merged then close(b[2]) end
    if not ok then error(err, 0) end
  end

  function sync.step(t, recursive)
    if sync.mode == "line" or recursive and sync.mode ~= "recurse" then sync.flush(t) end
    sync.select(t)
  end

  -- Redirect only while starting this line. The recipe inherits a copy
  -- of the strand's descriptors. No other job sees the temporary change.
  function sync.call(t, recursive, fn, cmd)
    if recursive and sync.mode ~= "recurse" then
      sync.flush(t)
      return jobs.call(opt, true, fn, cmd)
    end
    local b = buffer()
    local saved = {vp.save(1), vp.save(2)}
    for fd = 1, 2 do if saved[fd] then vp.dup2(b[fd].w, fd) end end
    local ok, result, signal = pcall(jobs.call, opt, recursive, fn, cmd)
    for fd = 1, 2 do
      if saved[fd] then
        vp.dup2(saved[fd], fd)
        vp.close(saved[fd])
      end
    end
    if not ok then error(result, 0) end
    return result, signal
  end

  function sync.close()
    if sync.closed then return end
    sync.closed = true
    for t in pairs(buffers) do sync.flush(t) end
    leave()
    if owned and same(vp.stat(owned), stat(lock)) then
      R.remove(owned)
      opt.mutex = nil
    end
    if lock then vp.close(lock) end
  end
  return sync
end

return M
