-- SPDX-License-Identifier: MIT
-- What one print() or writelines() writes to a file, a pipe or a child reaches it in one write, so that another
-- thread's text does not come between a line and its end while the pipe is full.
local M = {}
-- Texts are collected up to this many bytes, and those of an iterator that may take its time only up to the end of a
-- line. Past that they are written in several pieces; a piece that ends its line still goes with the one before it.
local MOST, SOME, FEW = 1 << 20, 65536, 64
local NEWLINE = 10

function M.install(P)
  local N, fail = P.none, P.fail
  local MAIN, WEAK = {}, {__mode="k"}
  local function thread()
    local S = P.scheduler
    return S and S.current or MAIN
  end

  -- encoded(s, item): the bytes that write(item) gives to the stream s, and the text or bytes they came from
  local function encoded(s, item)
    if s.closed then fail("ValueError", P.closed_message(s.obj, "write")) end
    if not s.writable then P.raise(P.make_exception(P.UnsupportedOperation, {"not writable"})) end
    local text = s.binary and P.buffer(item) or P.payload(item)
    if type(text) ~= "string" then
      fail("TypeError",
        s.name == nil and "string argument expected, got '" .. P.type_name(item) .. "'" or P.must_be("write() argument", "str", item))
    end
    local raw = text
    if not s.binary then
      if s.newline and s.newline ~= "" and s.newline ~= "\n" then raw = raw:gsub("\n", s.newline) end
      if s.encode then raw = s.encode(raw)
      elseif s.errors then raw = P.codec.encode(raw, s.encoding or "utf-8", s.errors) end
      if s.escape then raw = s.escape(raw) end
    end
    return raw, text
  end
  P.encoded_write = encoded

  local function push(c)
    local n = c.n
    if n == 0 then return end
    local text = n == 1 and c[1] or table.concat(c, "", 1, n)
    for i = n, 1, -1 do c[i] = nil end
    c.n, c.size = 0, 0
    c.stream.push(text)
  end
  local function add(c, raw)
    local ends = raw:byte(-1) == NEWLINE
    if c.size >= c.most and not ends then push(c) end
    local n = c.n + 1
    c[n], c.n, c.size = raw, n, c.size + #raw
    return ends
  end
  -- settle(s): what this thread has collected for s is written now, because something else happens to s: the __str__ of
  -- a printed object prints, or a signal's handler
  local function settle(s)
    local c = s.collecting[thread()]
    if c then push(c) end
  end
  P.settle_writes = settle

  -- collect(s, most, body, ...): body(c, ...) adds its texts to c. They are written at its end; at an exception, those
  -- that came before it
  local function collect(s, most, body, ...)
    if s.collecting then settle(s) end
    local here = thread()
    local all = s.collections or setmetatable({}, WEAK)
    s.collections, s.collecting = all, all
    local outer = all[here]
    local c = s.spare or {stream=s, n=0, size=0}
    s.spare, c.most = nil, most
    all[here] = c
    local ok, err = P.pcall(body, c, ...)
    all[here] = outer
    if next(all) == nil then s.collecting = nil end
    if ok then
      push(c)
      s.spare = c
      return
    end
    if P.is_exception(err) then
      local written, why = P.pcall(push, c)
      if not written and not P.is_exception(why) then error(why, 0) end
    end
    error(err, 0)
  end

  -- own(file): the stream of a file whose write() is ours, not one of a class of the program
  local function own(file)
    local s = type(file) == "table" and file.stream
    if not s or not (s.queue or s.whole) or file.attrs.write ~= nil then return end
    for _, cls in ipairs(file.cls.mro) do
      local space = cls.namespace
      if space.__getattribute__ ~= nil then return end
      if space.write ~= nil then return space.write == P.stream_write and s or nil end
    end
  end

  -- easy(s): a text goes to s as it is, except one with surrogates when s.escape is there
  local function easy(s)
    local newline = s.newline
    return not (s.binary or s.encode or s.errors or s.closed or not s.writable
      or newline and newline ~= "" and newline ~= "\n")
  end
  local SURROGATE = "\237[\160-\191]"
  local PLAIN = {string=true, number=true, boolean=true}
  -- line(s, args, sep, ending): the whole text of a print of a few strings and numbers, when nothing has to be encoded
  local function line(s, args, sep, ending)
    local count = #args
    if count > FEW or not easy(s) then return end
    local text
    if count == 1 and PLAIN[type(args[1])] then text = P.show(args[1]) .. ending
    else
      local out = {}
      for i = 1, count do
        local value = args[i]
        local kind = type(value)
        if not PLAIN[kind] then return end
        out[i] = kind == "string" and value or P.show(value)
      end
      text = table.concat(out, sep) .. ending
    end
    if s.escape and text:find(SURROGATE) then return end
    return text
  end
  local function add_text(c, text)
    local s = c.stream
    if not easy(s) or s.escape and text:find(SURROGATE) then text = encoded(s, text) end
    add(c, text)
  end
  local function print_parts(c, args, sep, ending)
    for i, value in ipairs(args) do
      if i > 1 then add_text(c, sep) end
      add_text(c, type(value) == "string" and value or P.show(value))
    end
    add_text(c, ending)
  end
  -- print_line(file, args, sep, ending); file is nil when the program has no sys.stdout
  function P.print_line(file, args, sep, ending)
    local s = file == nil and P.stdout_stream or own(file)
    if s then
      -- (nothing is collected yet that the first one's __str__ could come before)
      if type(args[1]) == "table" then
        local shown = P.show(args[1])
        args = table.move(args, 1, #args, 1, {})
        args[1] = shown
      end
      local text = line(s, args, sep, ending)
      if not text then return collect(s, MOST, print_parts, args, sep, ending) end
      if s.collecting then settle(s) end
      return s.push(text)
    end
    local function write(text) P.call(P.attr(file, "write"), {text}, {}) end
    for i, value in ipairs(args) do
      if i > 1 then write(sep) end
      write(P.show(value))
    end
    write(ending)
  end

  local function lines_of(c, lines, some)
    local s = c.stream
    for item in P.iter(lines) do
      if add(c, (encoded(s, item))) and c.size >= some then push(c) end
    end
  end
  function P.write_lines(s, lines)
    if not (s.queue or s.whole) then
      for item in P.iter(lines) do s.push((encoded(s, item))) end
      return N
    end
    local kind = P.kind(lines)
    local ready = kind == "list" or kind == "tuple"
    collect(s, (ready or not s.binary) and MOST or SOME, lines_of, lines, ready and SOME or 0)
    return N
  end
end

return M
