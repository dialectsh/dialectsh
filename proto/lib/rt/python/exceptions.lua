-- SPDX-License-Identifier: MIT
-- Exceptions use the ordinary class hierarchy and attribute protocols. The
-- unwinder keeps its private links outside the Python attribute dictionary.
local M = {}

function M.install(P)
  local B, kind, fail, N = P.builtins, P.kind, P.fail, P.none
  local ns = {__module__="builtins"}
  local Base = P.class("BaseException", {B.object}, ns)
  Base.layout, Base.has_dict, B.BaseException = Base, true, Base

  local function group(base, names)
    for name in names:gmatch("%S+") do
      local cls = P.class(name, {base}, {__module__="builtins"})
      cls.has_dict = true
      cls.builtin_exception = true
      B[name] = cls
    end
  end
  group(Base, "Exception GeneratorExit SystemExit KeyboardInterrupt")
  group(B.Exception, [[ArithmeticError AssertionError AttributeError ImportError LookupError
    MemoryError NameError RuntimeError StopIteration StopAsyncIteration TypeError ValueError
    OSError EOFError BufferError ReferenceError SyntaxError SystemError Warning]])
  group(B.ArithmeticError, "ZeroDivisionError OverflowError FloatingPointError")
  group(B.ImportError, "ModuleNotFoundError")
  group(B.RuntimeError, "RecursionError NotImplementedError PythonFinalizationError")
  group(B.NameError, "UnboundLocalError")
  group(B.LookupError, "KeyError IndexError")
  group(B.SyntaxError, "IndentationError _IncompleteInputError")
  group(B.IndentationError, "TabError")
  group(B.ValueError, "UnicodeError")
  group(B.UnicodeError, "UnicodeEncodeError UnicodeDecodeError UnicodeTranslateError")
  B.IOError,B.EnvironmentError = B.OSError,B.OSError
  group(B.OSError, [[BlockingIOError ChildProcessError ConnectionError FileExistsError
    FileNotFoundError InterruptedError IsADirectoryError NotADirectoryError PermissionError
    ProcessLookupError TimeoutError]])
  group(B.ConnectionError, "BrokenPipeError ConnectionAbortedError ConnectionRefusedError ConnectionResetError")
  group(B.Warning, [[UserWarning DeprecationWarning PendingDeprecationWarning SyntaxWarning
    RuntimeWarning FutureWarning ImportWarning UnicodeWarning BytesWarning ResourceWarning EncodingWarning]])

  function P.exception_class(cls)
    return kind(cls) == "class" and P.issubclass(cls, Base)
  end

  function P.is_exception(obj)
    return kind(obj) == "instance" and obj.python == true
  end

  -- OSError(number, text) is one of its subclasses for the numbers that have one
  local BY_ERRNO = {
    [1] = "PermissionError", [2] = "FileNotFoundError", [3] = "ProcessLookupError", [4] = "InterruptedError",
    [10] = "ChildProcessError", [11] = "BlockingIOError", [13] = "PermissionError", [17] = "FileExistsError",
    [20] = "NotADirectoryError", [21] = "IsADirectoryError", [32] = "BrokenPipeError",
    [103] = "ConnectionAbortedError", [104] = "ConnectionResetError", [108] = "BrokenPipeError", [110] = "TimeoutError",
    [111] = "ConnectionRefusedError", [114] = "BlockingIOError", [115] = "BlockingIOError",
  }
  function P.make_exception(cls, values)
    if cls == B.OSError and #values >= 2 and #values <= 5 then cls = B[BY_ERRNO[values[1]] or "OSError"] end
    local obj = P.instance(cls)
    obj.python, obj.name = true, cls.name
    obj.context, obj.cause = N, N
    obj.args = P.tuple(values)
    if cls == B.UnicodeDecodeError or cls == B.UnicodeEncodeError then
      obj.attrs.encoding, obj.attrs.object, obj.attrs.start, obj.attrs["end"], obj.attrs.reason = table.unpack(values)
    end
    if #values >= 2 and #values <= 5 and P.issubclass(cls, B.OSError) then
      obj.errno = values[1]
      obj.attrs.strerror = values[2]
      obj.attrs.filename = values[3]
      obj.attrs.filename2 = values[5]
      obj.file_error = true
      if values[3] ~= nil and values[3] ~= N then obj.args = P.tuple({values[1],values[2]}) end
    end
    if P.issubclass(cls, B.StopIteration) then obj.stop_value = values[1] end
    return obj
  end

  local function check(obj)
    if not P.is_exception(obj) then fail("TypeError", "expected an exception") end
    return obj
  end
  ns.__new__ = P.native(function(args)
    if not P.exception_class(args[1]) then fail("TypeError", "expected exception class") end
    if P.issubclass(args[1], B.BaseExceptionGroup) then
      fail("TypeError", "use BaseExceptionGroup.__new__() for exception groups")
    end
    return P.make_exception(args[1], table.move(args, 2, #args, 1, {}))
  end)
  ns.__init__ = P.native_method(function(args, kw)
    if #kw > 0 then P.bad_call(args, kw, 0) end
    local obj = check(args[1])
    obj.args = P.tuple(table.move(args, 2, #args, 1, {}))
    return N
  end)
  -- Only immutable builtins using both original slots can skip binding.
  P.exception_new, P.exception_init = ns.__new__, ns.__init__
  B.StopIteration.namespace.__init__ = P.native_method(function(args, kw)
    ns.__init__.body(args, kw)
    args[1].stop_value = args[2]
    return N
  end)

  local checked_method = P.checked_method
  local function method(total_arity, body)
    return checked_method(total_arity, body, check)
  end

  local function property(read, write, delete)
    local get = P.native(function(args) return read(check(args[1])) end)
    local set = P.native(function(args)
      write(check(args[1]), args[2])
      return N
    end)
    local remove = P.native(function(args)
      if not delete then fail("TypeError", "attribute may not be deleted") end
      delete(check(args[1]))
      return N
    end)
    return P.call(B.property, {get, set, remove}, {})
  end

  B.OSError.namespace.errno = property(function(obj)
    if obj.errno == nil then return N end
    return obj.errno
  end, function(obj, value) obj.errno = value end, function(obj) obj.errno = nil end)

  B.OSError.namespace.__init__ = P.native_method(function(args,kw)
    if #kw > 0 then P.bad_call(args, kw, 0) end
    check(args[1])
    return N
  end)

  B.SystemExit.namespace.__init__ = P.native_method(function(args, kw)
    ns.__init__.body(args, kw)
    local obj = args[1]
    if #args == 2 then obj.exit_code = args[2]
    elseif #args > 2 then obj.exit_code = obj.args
    else obj.exit_code = N end
    return N
  end)
  B.SystemExit.namespace.code = property(function(obj)
    if obj.exit_code == nil then return N end
    return obj.exit_code
  end, function(obj, value) obj.exit_code = value end, function(obj) obj.exit_code = nil end)

  ns.__dict__ = property(P.attribute_dict, P.replace_attributes)
  ns.args = property(function(obj) return obj.args end, function(obj, value)
    if kind(value) == "tuple" then obj.args = value
    else
      local items = {}
      P.extend(items, value)
      obj.args = P.tuple(items)
    end
  end)
  local function set_trace(obj, trace)
    if trace ~= N and kind(trace) ~= "traceback" then
      fail("TypeError", "__traceback__ must be a traceback or None")
    end
    if trace == N then trace = nil end
    obj.trace = trace
  end
  ns.__traceback__ = property(function(obj) return obj.trace or N end, set_trace)
  ns.with_traceback = method(2, function(obj, trace)
    set_trace(obj, trace)
    return obj
  end)
  ns.__suppress_context__ = property(function(obj) return obj.suppressed == true end, function(obj, value)
    if type(value) ~= "boolean" then fail("TypeError", "attribute value type must be bool") end
    obj.suppressed = value
  end)
  for _, name in ipairs({"cause", "context"}) do
    ns["__" .. name .. "__"] = property(function(obj) return obj[name] end, function(obj, value)
      if value ~= N then check(value) end
      obj[name] = value
      if name == "cause" then obj.suppressed = true end
    end)
  end
  -- Pickle and copy rebuild an exception from its class and args, then restore its __dict__.
  ns.__reduce__ = method(1, function(obj)
    local args = obj.args
    if obj.file_error and obj.attrs.filename ~= nil and obj.attrs.filename ~= N then
      local values = {obj.errno or N, obj.attrs.strerror or N, obj.attrs.filename}
      if obj.attrs.filename2 ~= nil and obj.attrs.filename2 ~= N then values[4], values[5] = N, obj.attrs.filename2 end
      args = P.tuple(values)
    end
    local state = P.attribute_dict(obj)
    if kind(state) == "dict" and state.n > 0 then return P.tuple({P.typeof(obj), args, state}) end
    return P.tuple({P.typeof(obj), args})
  end)
  ns.__setstate__ = method(2, function(obj, state)
    if state == N then return N end
    if kind(P.payload(state)) ~= "dict" then fail("TypeError", "state is not a dictionary") end
    for _, key in ipairs(P.payload(state).keys) do
      local value = P.lookup(P.payload(state), key)
      if value ~= nil then P.setattr(obj, key, value) end
    end
    return N
  end)
  ns.add_note = method(2, function(obj, text)
    if type(P.payload(text)) ~= "string" then
      fail("TypeError", "note must be a str, not '" .. P.type_name(text) .. "'")
    end
    local ok, notes = pcall(P.attr, obj, "__notes__")
    if not ok then
      if not (P.is_exception(notes) and P.matches(notes, B.AttributeError)) then error(notes, 0) end
      notes = P.list({})
      P.setattr(obj, "__notes__", notes)
    end
    if kind(P.payload(notes)) ~= "list" then fail("TypeError", "Cannot add note: __notes__ is not a list") end
    P.call(P.attr(notes, "append"), {text}, {})
    return N
  end)
  B.StopIteration.namespace.value = property(function(obj)
    if obj.stop_value == nil then return N end
    return obj.stop_value
  end, function(obj, value) obj.stop_value = value end, function(obj) obj.stop_value = nil end)

  local rendering = {}
  local function render(obj, repr)
    if rendering[obj] then fail("RecursionError", "maximum recursion depth exceeded") end
    rendering[obj] = true
    local ok, text = pcall(function()
      local args = obj.args
      if not repr and obj.attrs.msg and P.issubclass(obj.cls,B.SyntaxError) then
        local file,line=obj.attrs.filename,obj.attrs.lineno
        local name=type(file)=="string" and file:match("[^/]+$")
        local location=name or ""
        if line and line~=N then location=location..(name and ", " or "").."line "..P.show(line) end
        return P.show(obj.attrs.msg)..(location=="" and "" or " ("..location..")")
      end
      if not repr and obj.file_error then
        local s = "[Errno " .. P.show(obj.errno) .. "] " .. P.show(obj.attrs.strerror)
        if obj.attrs.filename ~= nil and obj.attrs.filename ~= N then s = s .. ": " .. P.repr(obj.attrs.filename) end
        local other = obj.attrs.filename2
        if other and other ~= N then s = s .. " -> " .. P.repr(other) end
        return s
      end
      if not repr then
        if args.n == 0 then return "" end
        if args.n == 1 then return P.show(args.data[1]) end
        return P.repr(args)
      end
      local parts = {}
      for i, v in ipairs(args.data) do parts[i] = P.repr(v) end
      return obj.cls.name .. "(" .. table.concat(parts, ", ") .. ")"
    end)
    rendering[obj] = nil
    if not ok then error(text, 0) end
    return text
  end
  ns.__str__ = method(1, function(obj) return render(obj, false) end)
  ns.__repr__ = method(1, function(obj) return render(obj, true) end)
  for _, cls in ipairs({B.UnicodeDecodeError, B.UnicodeEncodeError}) do
    cls.namespace.__str__ = method(1, function(obj)
      return P.codec_message(obj) or render(obj, false)
    end)
  end
  B.KeyError.namespace.__str__ = method(1, function(obj)
    if obj.args.n == 1 then return P.repr(obj.args.data[1]) end
    return render(obj, false)
  end)
  R.need("python/groups").install(P)
end

return M
