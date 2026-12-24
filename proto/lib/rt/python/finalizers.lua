-- SPDX-License-Identifier: MIT
-- Lua decides reachability. Never run Python in Lua's __gc context, which
-- may belong to a different interpreter and cannot yield.
return function(P)
  local ready, live, running = {}, 0, false
  local mt = {__gc=function(obj)
    ready[#ready+1] = obj
    live = live - 1
  end}

  function P.note_release()
    local frame = P.current_frame()
    if frame then frame.release = true end
  end

  function P.track_finalizer(obj)
    live = live + 1
    setmetatable(obj, mt)
    -- A single newly constructed temporary may escape into a dictionary.
    -- Match by token so the frame itself never retains the Python object.
    local frame = P.current_frame()
    if frame then
      local token = {}
      obj.finalizer_token = token
      frame.release = frame.release and true or token
    end
  end

  function P.note_store(value,previous)
    if type(value) ~= "table" or not value.finalizer_token then return end
    local frame = P.current_frame()
    if frame and frame.release == value.finalizer_token then
      frame.release = type(previous) == "table" and previous.finalizer_token and true or nil
    end
  end

  local function invoke(obj)
    local method = P.special(obj, "__del__")
    if method ~= nil then P.call(method, {}, {}) end
  end

  function P.finish_statement(frame, deleted)
    if deleted or frame.release or #ready > 0 then
      local collect = deleted or frame.release
      frame.release = nil
      P.run_finalizers(collect)
    end
  end

  function P.run_finalizers(collect)
    if running then return end
    running = true
    if collect and live > 0 then collectgarbage("collect") end
    local batch = ready
    ready = {}
    for _,obj in ipairs(batch) do
      local ok,err = P.pcall(invoke, obj)
      if not ok then
        if not P.is_exception(err) then error(err, 0) end
        P.unraisable(err, P.special_raw(obj, "__del__"))
      end
    end
    running = false
  end
end
