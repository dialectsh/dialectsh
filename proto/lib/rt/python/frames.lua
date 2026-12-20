-- SPDX-License-Identifier: MIT
-- Python frames are independent of compiler-created Lua closures such as the
-- bodies of protected regions. Line numbers are frozen as exceptions unwind.
local M = {}

function M.install(P)
  local stacks = setmetatable({}, {__mode="k"})
  local N = P.none
  local mt = {}

  function P.code(name, firstline, cells, free, fields, context, qualname, nested)
    return {tag="code", name=name, filename=context.filename, firstline=firstline, future_flags=context.future_flags,
      qualname=qualname, nested=nested, cells=P.tuple(cells), free=P.tuple(free), fields=P.tuple(fields)}
  end

  -- Async callables expose their initial frame before the first send.
  -- Reuse that same object once its coroutine actually starts.
  local pending = setmetatable({}, {__mode="k"})
  function P.reserve_frame(driver, env, fn)
    local free = fn and fn.owners or {}
    local frame = setmetatable({tag="frame", line=driver.code.firstline, code=driver.code}, mt)
    frame.env, frame.free = env, free
    frame.context = fn and fn.context or P.current_context()
    pending[driver.thread] = frame
    return frame
  end

  local tracing=false
  function P.trace_event(frame,event,arg)
    if tracing or not P.trace or P.trace==N then return end
    local callback=frame.callback
    if event=="call" then callback=P.trace end
    if not callback then return end
    tracing=true
    local ok,result=pcall(P.call,callback,{frame,event,arg},{})
    tracing=false
    if not ok then
      P.trace=N
      stacks[coroutine.running()]=frame.parent
      error(result,0)
    end
    if result~=N then frame.callback=result end
  end

  function P.frame(code, context, env, mapping, free)
    local thread = coroutine.running()
    local frame = pending[thread]
    if frame then
      pending[thread] = nil
      frame.parent, frame.context = stacks[thread], context
      frame.env, frame.mapping, frame.free = env, mapping, free
    else
      frame = setmetatable({
        tag="frame", line=code.firstline, code=code, parent=stacks[thread],
        context=context, env=env, mapping=mapping, free=free,
      }, mt)
    end
    stacks[thread] = frame
    if P.trace and P.trace~=N then P.trace_event(frame,"call",N) end
    return frame
  end

  function P.current_context()
    return stacks[coroutine.running()].context
  end

  -- A 3.13 list/set/dict comprehension temporarily shadows fast locals in
  -- its enclosing frame. Restore the previous set even on a failed expression.
  local guard = {}
  function guard:__close() self.frame.overlay = self.parent end
  function P.overlay(frame, env, names)
    local item = setmetatable({frame=frame, env=env, names=names, parent=frame.overlay}, guard)
    frame.overlay = item
    return item
  end

  function P.snapshot(frame)
    if frame.mapping and not frame.overlay then return frame.mapping end
    local result, code = P.dict(), frame.code
    local function collect(names, env, keep)
      for _, name in ipairs(names) do
        if env[name] ~= nil and (not keep or not P.has(result, name)) then P.set(result, name, env[name]) end
      end
    end
    local function overlays(item)
      if not item then return end
      overlays(item.parent)
      collect(item.names, item.env)
    end
    if frame.env then collect(code.fields.data, frame.env) end
    overlays(frame.overlay)
    if frame.env then
      collect(code.cells.data, frame.env, true)
      if frame.free then
        for i, name in ipairs(code.free.data) do
          local value = frame.free[i] and frame.free[i][name]
          if value ~= nil and not P.has(result, name) then P.set(result, name, value) end
        end
      end
    end
    if frame.extra then P.update(result, frame.extra) end
    return result
  end

  function P.locals()
    return P.snapshot(stacks[coroutine.running()])
  end

  function P.current_frame()
    return stacks[coroutine.running()]
  end

  local function prepend(err, frame)
    err.trace = {tag="traceback", frame=frame, line=frame.line, next=err.trace or N}
  end

  function P.capture_start(driver, err)
    prepend(err, driver.frame or P.reserve_frame(driver))
  end

  function P.capture(err, explicit)
    local frame = stacks[coroutine.running()]
    if frame and (explicit or not err.trace or err.trace.frame ~= frame) then
      prepend(err, frame)
    end
  end

  -- Bare raise unwinds the current frame without adding a site, even
  -- when a handler explicitly cleared the original traceback.
  local reraised = setmetatable({}, {__mode="kv"})
  function P.reraise_frame(err)
    local frame = P.current_frame()
    if frame then reraised[frame] = err end
  end

  function mt:__close(err)
    if self.callback then
      local value=self.return_value
      if err~=nil or value==nil then value=N end
      P.trace_event(self,"return",value)
    end
    local parent = self.parent
    stacks[coroutine.running()] = parent
    -- Retained tracebacks keep their Python callers reachable. Execution
    -- follows the stack above, independent of this inspection link.
    if type(err) == "table" and err.python then
      -- The synthetic group merging except* results has no raise site in
      -- this frame. Its children already carry the originating tracebacks.
      if reraised[self] ~= err and
        (err.trace and err.trace.frame ~= self or (not err.trace and not err.merged)) then
        prepend(err, self)
      end
      if parent then prepend(err, parent) end
    end
  end

  local source_lines
  local function source_line(code, line)
    if not P.source or code.filename ~= P.filename then return nil end
    if not source_lines then
      source_lines = {}
      local source = P.source:gsub("\r\n", "\n"):gsub("\r", "\n")
      for text in (source .. "\n"):gmatch("([^\n]*)\n") do
        source_lines[#source_lines+1] = text:match("^%s*(.-)%s*$")
      end
    end
    return source_lines[line]
  end
  P.source_line = source_line

  local function render(lines, err, skip)
    local tb = err.trace
    if tb and tb.frame == skip then tb = tb.next end
    if tb and tb ~= N then lines[#lines+1] = "Traceback (most recent call last):" end
    while tb and tb ~= N do
      local code = tb.frame.code
      lines[#lines+1] = string.format('  File "%s", line %d, in %s', code.filename:gsub("%c", "?"), tb.line, code.name)
      local text = source_line(code, tb.line)
      if text and text ~= "" then lines[#lines+1] = "    " .. text end
      tb = tb.next
    end
    local ok, message = pcall(P.show, err)
    if not ok then message = "<exception str() failed>" end
    -- A single final line keeps user text separate from the traceback frames.
    lines[#lines+1] = err.name .. (message == "" and "" or ": " .. message:gsub("\r", "\\r"):gsub("\n", "\\n"))
    local notes = P.read_attribute(err, "__notes__")
    if notes and P.kind(P.payload(notes)) == "list" then
      for _, note in ipairs(P.payload(notes).data) do
        local text = P.payload(note)
        if type(text) == "string" then lines[#lines+1] = text end
      end
    end
  end

  -- Follow causes before contexts, once per exception even for cycles
  -- created explicitly through __cause__ or __context__.
  function P.diagnostic(err, skip)
    local lines, chain, seen = {}, {}, {}
    while err and err ~= N and not seen[err] do
      seen[err] = true
      local cause = err.cause and err.cause ~= N
      chain[#chain+1] = {err, cause}
      if cause then err = err.cause
      elseif not err.suppressed then err = err.context
      else break end
    end
    for i = #chain, 1, -1 do
      local link = chain[i]
      if i < #chain then
        local text = link[2] and "The above exception was the direct cause of the following exception:"
          or "During handling of the above exception, another exception occurred:"
        lines[#lines+1] = "\n" .. text .. "\n"
      end
      render(lines, link[1], skip)
    end
    return table.concat(lines, "\n")
  end

  function P.unraisable(err, obj)
    local ok, text = pcall(P.repr, obj)
    local prefix = ok and "Exception ignored in: " .. text or "Exception ignored in object:"
    vp.write(2, prefix .. "\n" .. P.diagnostic(err, P.current_frame()) .. "\n")
  end
end

return M
