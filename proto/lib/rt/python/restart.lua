-- SPDX-License-Identifier: MIT
-- System calls that a signal interrupts: the signal's Python handler runs, and unless it raises an exception the call
-- goes on where it was (PEP 475). Python's threads are green ones: a call that waits in the kernel stops them all, also
-- the one it waits for, so with other threads a read or write first waits in the scheduler, until it will not block.
local dfs = require("dfs")
-- What a pipe takes at once when it is ready to be written
local PIECE = 4096
local EACCES = 13
return function(P)
  local M = {}
  -- Runs the handlers of the signals that came. -> whether there were any
  function M.interrupted()
    local n = vp.pending()
    local came = n ~= 0
    while n ~= 0 do
      __onsignal(n)
      n = vp.pending()
    end
    if P.check_signals then P.check_signals(P.current_frame()) end
    return came
  end
  -- call(f, ...): the results of f(...), called again as long as it fails with EINTR
  function M.call(f,...)
    while true do
      local value,msg,num,more = f(...)
      if value or num ~= 4 then return value,msg,num,more end
      M.interrupted()
    end
  end
  -- The scheduler, if other threads run beside the caller
  function M.threads()
    local S = P.scheduler
    return S and S.shared() and S or nil
  end
  function M.read(fd,count)
    local S = M.threads()
    if S then S.waitfds{{fd=fd,r=true}} end
    return M.call(vp.read,fd,count)
  end

  -- Writes that wait for room in a pipe, a terminal or a socket stand in the file's queue, first come first served.
  -- Whoever waits writes the first of them, also when it is another thread's or the one its signal handler
  -- interrupted. So a write is never cut by another, and none waits for a thread that cannot go on before it
  local function room(fds,entry)
    local S = M.threads()
    if not S then
      vp.waitset{fds=fds}
      return M.interrupted()
    end
    S.wait(function() return entry.done or next((vp.waitset{fds=fds,ms=0})) ~= nil end,nil,fds)
  end
  local function piece(fd,queue)
    local first = queue[1]
    local at = first.at
    local count,msg,num
    if queue.socket then count,msg,num = vp.send(fd,first.data:sub(at+1,at+65536)) end
    -- (a policy refuses send(2); write(2) to a descriptor the program was given is no new right)
    if not queue.socket or num == EACCES then count,msg,num = vp.writesome(fd,first.data:sub(at+1,at+PIECE)) end
    if count then first.at = at+count
    elseif num ~= 11 and num ~= 4 then first.done,first.msg,first.num = true,msg,num end
    if first.at >= #first.data then first.done = true end
    if first.done then table.remove(queue,1) end
    if not count or count == 0 then M.interrupted() end
  end
  -- drain(fd, queue): waits until the writes that stand in the queue now are done
  function M.drain(fd,queue)
    local last,fds = queue[#queue],{{fd=fd,w=true}}
    while last and not last.done do
      room(fds,last)
      if not last.done then piece(fd,queue) end
    end
  end
  local function drop(entry)
    if entry.done then return end
    entry.done = true
    for i,e in ipairs(entry.queue) do
      if e == entry then return table.remove(entry.queue,i) end
    end
  end
  local waiting = {__close=drop}
  local function queued(fd,data,queue,came)
    P.write_entries = (P.write_entries or 0)+1
    local entry <close> = setmetatable({data=data,at=0,queue=queue,number=P.write_entries},waiting)
    queue[#queue+1] = entry
    if came then M.interrupted() end
    M.drain(fd,queue)
    if entry.num then return nil,entry.msg,entry.num end
    return true
  end
  -- write(fd, data, queue): all of data. queue is a table of the file fd belongs to; without one, the pieces of two
  -- threads' writes may mix, as with os.write
  function M.write(fd,data,queue)
    if data ~= "" and (queue and queue[1] or M.threads()) then
      local st = dfs.fstat(fd)
      if st and (st.type == "p" or st.type == "s" or st.type == "c") then
        queue = queue or {}
        queue.socket = st.type == "s"
        return queued(fd,data,queue)
      end
    end
    -- (a signal ends the call, with a part of data written or none: its handler runs now, not after the whole)
    local count,msg,num = vp.writesome(fd,data)
    if not count then return nil,msg,num end
    if count < #data then return queued(fd,data:sub(count+1),queue or {},true) end
    return true
  end
  -- finish(queues): at the end of the program, when no other thread runs any more: writes what still stands in the
  -- queues ({[fd] = queue}), the oldest entry that has room first. Nobody is left to hear of an error
  function M.finish(queues)
    while true do
      local fds = {}
      for fd,queue in pairs(queues) do
        if queue[1] then fds[#fds+1] = {fd=fd,w=true} end
      end
      local ready = #fds > 0 and vp.waitset{fds=fds}
      if not ready then return end
      M.interrupted()
      local oldest,at
      for i in pairs(ready) do
        local fd = fds[i].fd
        local first = queues[fd][1]
        if first and (not oldest or first.number < oldest.number) then oldest,at = first,fd end
      end
      if oldest then piece(at,queues[at]) end
    end
  end
  return M
end
