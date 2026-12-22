-- SPDX-License-Identifier: MIT
-- Python frames are independent of compiler-created Lua closures such as the
-- bodies of protected regions. Line numbers are frozen as exceptions unwind.
local M = {}

function M.install(P)
  local stacks = setmetatable({}, {__mode="k"})
  local N = P.none
  -- Share the type tag so depth fits alongside span and value in eight hash slots.
  local mt = {__index = {tag="frame"}}

  function P.code(name, firstline, cells, free, fields, context, qualname, nested, globals, attributes, info)
    return {tag="code", name=name, filename=context.filename, firstline=firstline, future_flags=context.future_flags,
      global_reads=globals, attribute_reads=attributes, info=info,
      qualname=qualname, nested=nested, cells=P.tuple(cells), free=P.tuple(free), fields=P.tuple(fields)}
  end

  -- Async callables expose their initial frame before the first send.
  -- Reuse that same object once its coroutine actually starts.
  local pending = setmetatable({}, {__mode="k"})
  function P.reserve_frame(driver, env, fn)
    local free = fn and fn.owners or {}
    local frame = setmetatable({line=driver.code.firstline, code=driver.code}, mt)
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

  -- A call consumes depth. Other scopes inherit it. Restoring the active
  -- frame on unwind also restores the coroutine's recursion budget.
  function P.frame(code, context, env, mapping, free, called)
    local thread = coroutine.running()
    local parent = stacks[thread]
    local depth = parent and parent.depth or 0
    if called then
      depth = depth + 1
      if depth >= P.recursion_limit then
        P.fail("RecursionError", "maximum recursion depth exceeded")
      end
    end
    local frame = pending[thread]
    if frame then
      pending[thread] = nil
      frame.parent, frame.context, frame.depth = parent, context, depth
      frame.env, frame.mapping, frame.free = env, mapping, free
    else
      -- Leave room for span and value in an ordinary function frame.
      frame = setmetatable({
        depth=depth, line=code.firstline, code=code, parent=parent,
        context=context, env=env,
      }, mt)
      if mapping then frame.mapping = mapping end
      if free then frame.free = free end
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
    err.trace = {tag="traceback", frame=frame, line=frame.line, span=frame.span, next=err.trace or N}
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
      local value=self.value
      if err~=nil or value==nil then value=N end
      P.trace_event(self,"return",value)
    end
    local parent = self.parent
    stacks[coroutine.running()] = parent
    -- Retained tracebacks keep their Python callers reachable. Execution
    -- follows the stack above, independent of this inspection link.
    if err and type(err) == "table" and err.python then
      -- The synthetic group merging except* results has no raise site in
      -- this frame. Its children already carry the originating tracebacks.
      if reraised[self] ~= err and
        (err.trace and err.trace.frame ~= self or (not err.trace and not err.merged)) then
        prepend(err, self)
      end
      if parent then prepend(err, parent) end
    end
  end

  local sources, margins = {}, {}
  function P.remember_source(filename, source)
    local lines, offsets = {}, {}
    source = source:gsub("\r\n", "\n"):gsub("\r", "\n")
    for text in (source .. "\n"):gmatch("([^\n]*)\n") do
      offsets[#offsets+1] = #(text:match("^%s*") or "")
      lines[#lines+1] = text:match("^%s*(.-)%s*$")
    end
    sources[filename], margins[filename] = lines, offsets
  end
  if P.source then P.remember_source(P.filename, P.source) end
  local function source_line(code, line)
    local lines = sources[code.filename]
    return lines and lines[line]
  end
  P.source_line = source_line

  -- The lexer counts bytes. Convert slices only for displayed tracebacks.
  local function columns(text, first, last)
    local slice = text:sub(first, last-1)
    return utf8.len(slice) or #slice
  end

  local function render_frame(lines, tb)
    local code = tb.frame.code
    lines[#lines+1] = string.format('  File "%s", line %d, in %s', code.filename:gsub("%c", "?"), tb.line, code.name)
    local text = source_line(code, tb.line)
    if not text or text == "" then return end
    lines[#lines+1] = "    " .. text
    if tb.span then
      -- Gen:mark stores columns before indentation is stripped from the source line.
      local margin = margins[code.filename][tb.line] or 0
      local start, anchor, anchor_end, finish = tb.span:match("(%d+):(%d+):(%d+):(%d+)")
      if not start then
        start, finish = tb.span:match("(%d+):(%d+)")
        if start - 1 <= margin and finish - 1 >= margin + #text then return end
        anchor, anchor_end = start, finish
      end
      start, anchor = start - margin, anchor - margin
      anchor_end, finish = anchor_end - margin, finish - margin
      if start < 1 or finish > #text + 1 then return end
      lines[#lines+1] = "    " .. string.rep(" ", columns(text, 1, start))
        .. string.rep("~", columns(text, start, anchor))
        .. string.rep("^", columns(text, anchor, anchor_end))
        .. string.rep("~", columns(text, anchor_end, finish))
    end
  end

  local repeat_limit = 3
  local function render(lines, err, skip)
    local tb = err.trace
    if tb and tb.frame == skip then tb = tb.next end
    if tb and tb ~= N then lines[#lines+1] = "Traceback (most recent call last):" end
    local previous, repeats = nil, 0
    local function flush()
      if repeats > repeat_limit then
        local count = repeats - repeat_limit
        lines[#lines+1] = string.format("  [Previous line repeated %d more time%s]", count, count == 1 and "" or "s")
      end
    end
    while tb and tb ~= N do
      local code = tb.frame.code
      local key = code.filename .. "\0" .. tb.line .. "\0" .. code.name
      if key == previous then
        repeats = repeats + 1
      else
        flush()
        previous, repeats = key, 1
      end
      if repeats <= repeat_limit then
        render_frame(lines, tb)
      end
      tb = tb.next
    end
    flush()
    local ok, message = pcall(P.show, err)
    if not ok then message = "<exception str() failed>" end
    if err.missing then
      local found, suggestion = pcall(R.need("python/suggestions").find, P, err)
      if found and suggestion then message = message .. ". Did you mean: '" .. suggestion .. "'?" end
    end
    local cls = err.class
    local name = cls and cls.qualname or err.name
    local module = cls and cls.namespace.__module__
    if type(module) == "string" and module ~= "builtins" and module ~= "__main__" then
      name = module .. "." .. name
    end
    lines[#lines+1] = name .. (message == "" and "" or ": " .. message)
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
