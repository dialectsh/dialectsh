-- SPDX-License-Identifier: MIT
-- GNU make jobserver. The first job uses the caller's slot. Additional
-- jobs borrow one byte apiece, including across recursive invocations.
local R, vp = R, vp
local M = {}

local function tokens(reader, writer, auth)
  local borrowed = {}
  local function acquire()
    local token = vp.read(reader, 1)
    if not token or token == "" then return false end
    borrowed[#borrowed + 1] = token
    return true
  end
  local function release()
    vp.write(writer, table.remove(borrowed))
  end
  -- what a make that a signal ends still holds goes back to the makes beside it
  local function giveback()
    while borrowed[1] do release() end
  end
  return {acquire = acquire, release = release, giveback = giveback, auth = auth, reader = reader, writer = writer}
end

local function fifo(S, path)
  local before, err = vp.stat(path)
  if not before then return nil, tostring(err) end
  if before.type ~= "p" then return nil, "Not a FIFO" end
  local fd, why = R.open(S, path, "fifo")
  if not fd then return nil, tostring(why) end
  local st = vp.stat("/proc/thread-self/fd/" .. fd)
  if not st or st.dev ~= before.dev or st.ino ~= before.ino or not vp.nonblock(fd) then
    vp.close(fd)
    return nil, "Not a FIFO"
  end
  return tokens(fd, fd, "fifo:" .. path)
end

local function pipe(S, r, w)
  -- A separate open file description keeps nonblocking reads local,
  -- including when the parent expects a blocking pipe.
  local reader = R.open(S, "/proc/thread-self/fd/" .. r, "r")
  if not reader or not vp.nonblock(reader) then
    if reader then vp.close(reader) end
    return
  end
  local gate = tokens(reader, w, r .. "," .. w)
  gate.pair = {r, w}
  return gate
end

function M.show(pair)
  vp.adopt(pair[1])
  vp.adopt(pair[2])
end

local function hide(pair) -- false: no memory to keep them from other strands
  return vp.hide(pair[1]) and vp.hide(pair[2])
end

local function inherited(S, auth, warn)
  local path = auth:match("^fifo:(.+)$")
  if path then
    local gate, why = fifo(S, path)
    if not gate then warn("cannot open jobserver " .. path .. ": " .. why) end
    return gate
  end
  local r, w = auth:match("^(%d+),(%d+)$")
  r, w = tonumber(r), tonumber(w)
  if not vp.pipepair or not r or r > 2147483647 or w > 2147483647 or not vp.pipepair(r, w) then return end
  local gate = pipe(S, r, w)
  if gate then
    if not hide(gate.pair) then
      M.show(gate.pair)
      vp.close(gate.reader)
      return
    end
    gate.pair.inherited = true
  end
  return gate
end

-- Keep the pipe ends private except while spawning recursive commands.
function M.call(opt, recursive, fn, cmd)
  local gate = opt.jobpipe
  if not gate or not recursive then return fn(cmd) end
  M.show(gate)
  local ok, a, b = pcall(fn, cmd)
  local hidden = hide(gate)
  if not ok then error(a, 0) end
  if not hidden then error("jobserver: not enough memory", 0) end
  return a, b
end

function M.setup(S, E, opt, env, warn)
  local js = opt.js and inherited(S, opt.js, warn)
  if opt.js and opt.forcedJobs then
    if not env.MAKE_RESTARTS then
      local count = opt.j == math.huge and 0 or opt.j
      warn("warning: -j" .. count .. " forced in submake: resetting jobserver mode.")
    end
  elseif opt.js then
    if not js then
      warn("warning: jobserver unavailable: using -j1.  Add '+' to parent make rule.")
      opt.j = 1
      return
    end
    opt.j = math.huge
    opt.jobpipe = js.pair
    return js
  end
  if not opt.j or opt.j == 1 or opt.j == math.huge then return end
  local gate, owned
  -- (under a policy or --untrusted no FIFO is made, whoever asks: the pipe serves)
  if opt.style ~= "pipe" and #R.hooks == 0 and not vp.untrusted() then
    local dir = env.MAKE_TMPDIR or env.TMPDIR or "/tmp"
    local path = dir .. "/dsh-make-" .. vp.self() .. "-" .. math.random(1 << 30)
    if pcall(function() E.sh.cmd("mkfifo", "-m", "600", path):run() end) then
      owned = path
      gate = fifo(S, path)
    end
  end
  if not gate then
    local r, w = vp.pipe()
    if r then
      gate = pipe(S, r, w)
      opt.jobpipe = gate and gate.pair
    end
  end
  if gate then
    vp.nonblock(gate.writer)
    vp.writesome(gate.writer, string.rep("+", opt.j - 1))
  end
  return gate, owned
end

return M
