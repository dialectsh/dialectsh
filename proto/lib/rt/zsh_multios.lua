-- SPDX-License-Identifier: MIT
-- A helper strand concatenates input files or copies output to all destinations.
-- The shell opens each file through its normal redirection path, including policy
-- checks and noclobber. Saved descriptors hold the previous targets in order.
local M = {}
local worker = R.worker("local S,a=... R.need('zsh_multios').copy(a)", {"zsh_multios"})

function M.copy(a)
  if a.input then
    for fd = 3, a.last do
      while true do
        local data = vp.read(fd, 65536)
        if not data or data == "" then break end
        if not vp.write(1, data) then return end
      end
    end
  else
    while true do
      local data = vp.read(0, 65536)
      if not data or data == "" then return end
      for fd = 3, a.last do vp.write(fd, data) end
    end
  end
end

local function connect(S, undo, first, fd, input)
  local files = {}
  for j = first + 1, #undo do files[j - first + 2] = undo[j][2] end
  local last = #undo - first + 3
  if last >= 512 then return nil, "too many multio targets" end
  local saved, err = vp.save(fd)
  if not saved then return nil, err end
  files[last] = saved
  local r, w = vp.pipe()
  if not r then
    vp.close(saved)
    return nil, w
  end
  files[input and 1 or 0] = input and w or r
  local ok, id = pcall(R.launchfds, S, worker, files, {input = input, last = last}, true)
  vp.close(saved)
  local installed, msg
  if ok then installed, msg = vp.dup2(input and r or w, fd) end
  vp.close(r)
  vp.close(w)
  if not ok then error(id, 0) end
  undo.helpers = undo.helpers or {}
  undo.helpers[#undo.helpers + 1] = id
  return installed, msg
end

local function direction(entry)
  local op = entry[2]
  if op == ">&" and type(entry[3]) == "string" and entry[3]:match("^%d+$") then return "out" end
  if op == "<" or op == "<<" then return "in" end
  if op == ">" or op == ">|" or op == ">>" or op == ">>|" then return "out" end
end

function M.apply(S, list, i, undo, redirect)
  local fd, dir = list[i][1], direction(list[i])
  if not dir or type(fd) ~= "number" then return redirect(S, list[i], undo) end
  -- A pipeline already supplied the first redirection. Include the
  -- descriptor saved by the first explicit redirect in the helper's list.
  local first = #undo + 1
  if fd == 0 and dir == "in" and list.pipein or fd == 1 and dir == "out" and list.pipeout then
    first = first - 1
    list.pipein, list.pipeout = fd ~= 0 and list.pipein, fd ~= 1 and list.pipeout
  end
  repeat
    local entry = list[i]
    local target, err = entry[3]
    if type(target) == "function" then target, err = target(S) end
    if not target then return nil, err end
    for _, path in ipairs(type(target) == "table" and target or {target}) do
      local ok, msg = redirect(S, {fd, entry[2], path}, undo)
      if not ok then return nil, msg end
    end
    local following = list[i + 1]
    if not following or following[1] ~= fd or direction(following) ~= dir then break end
    i = i + 1
  until false
  if #undo > first then
    local ok, msg = connect(S, undo, first, fd, dir == "in")
    if not ok then return nil, msg end
  end
  return true, nil, i
end

return M
