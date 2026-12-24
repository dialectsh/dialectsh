-- SPDX-License-Identifier: MIT
-- Exception groups retain the original exceptions as leaves. Splitting a
-- group derives only the enclosing nodes and preserves their traceback links.
local M = {}

function M.install(P)
  local B, kind, fail, N = P.builtins, P.kind, P.fail, P.none
  local ns = {__module__="builtins"}
  local BaseGroup = P.class("BaseExceptionGroup", {B.BaseException}, ns)
  local Group = P.class("ExceptionGroup", {BaseGroup, B.Exception}, {__module__="builtins"})
  BaseGroup.has_dict, Group.has_dict = true, true
  B.BaseExceptionGroup, B.ExceptionGroup = BaseGroup, Group

  local function sequence(value)
    local tag = kind(P.payload(value))
    if tag == "dict" then return false end
    return tag == "tuple" or tag == "list" or tag == "range" or tag == "string" or P.byte_kind(tag)
      or P.special_raw(value, "__getitem__") ~= nil
  end

  local function make(cls, message, source)
    if type(P.payload(message)) ~= "string" then
      local got = message == N and "None" or P.typeof(message).name
      fail("TypeError", "BaseExceptionGroup.__new__() argument 1 must be str, not " .. got)
    end
    if not sequence(source) then
      fail("TypeError", "second argument (exceptions) must be a sequence")
    end
    local children = source
    if kind(source) ~= "tuple" then
      local items = {}
      P.extend(items, source)
      children = P.tuple(items)
    end
    if children.n == 0 then fail("ValueError", "second argument (exceptions) must be a non-empty sequence") end
    local ordinary = true
    for i, err in ipairs(children.data) do
      if not P.is_exception(err) then
        fail("ValueError", "Item " .. (i - 1) .. " of second argument (exceptions) is not an exception")
      end
      if not P.isinstance(err, B.Exception) then ordinary = false end
    end
    if cls == BaseGroup and ordinary then cls = Group end
    if not ordinary and P.issubclass(cls, B.Exception) then
      fail("TypeError", "Cannot nest BaseExceptions in an ExceptionGroup")
    end
    local obj = P.make_exception(cls, {message, source})
    obj.message, obj.exceptions = message, children
    local tag = kind(P.payload(source))
    if tag ~= "tuple" and tag ~= "list" then obj.sequence_repr = P.repr(source) end
    return obj
  end

  ns.__new__ = P.native(function(args, kw)
    local cls = args[1]
    if #kw ~= 0 or not P.issubclass(cls, BaseGroup) then
      if #kw ~= 0 then P.bad_call(args, kw, 3, 3) end
      fail("TypeError", P.bad_allocation("BaseExceptionGroup", cls))
    end
    if #args ~= 3 then fail("TypeError", "BaseExceptionGroup.__new__() takes exactly 2 arguments") end
    return make(cls, args[2], args[3])
  end)

  local function check(obj)
    if not P.is_exception(obj) or not obj.exceptions then fail("TypeError", "expected an exception group") end
    return obj
  end
  for _, name in ipairs({"message", "exceptions"}) do
    local read = P.native(function(args) return check(args[1])[name] end)
    ns[name] = P.call(B.property, {read}, {})
  end

  local checked_method = P.checked_method
  local function method(total_arity, body)
    return checked_method(total_arity, body, check)
  end
  ns.__str__ = method(1, function(obj)
    local n = obj.exceptions.n
    return P.payload(obj.message) .. " (" .. n .. " sub-exception" .. (n == 1 and ")" or "s)")
  end)
  ns.__repr__ = method(1, function(obj)
    -- .args can contain a mutable source list. Format the immutable snapshot.
    local children = obj.exceptions
    if obj.args.n == 2 and kind(P.payload(obj.args.data[2])) == "list" then
      children = P.list(children.data)
    end
    local text = obj.sequence_repr or P.repr(children)
    return obj.cls.name .. "(" .. P.repr(obj.message) .. ", " .. text .. ")"
  end)
  ns.derive = method(2, function(obj, children)
    return make(BaseGroup, obj.message, children)
  end)

  local function derive(obj, children)
    if #children == 0 then return N end
    local result = P.call(P.attr(obj, "derive"), {P.list(children)}, {})
    if not P.isinstance(result, BaseGroup) then
      fail("TypeError", "derive must return an instance of BaseExceptionGroup")
    end
    -- Setting a cause, even None, also suppresses implicit context display.
    result.trace, result.cause, result.context, result.suppressed = obj.trace, obj.cause, obj.context, true
    local notes = P.read_attribute(obj, "__notes__")
    if notes ~= nil and sequence(notes) then
      local copy = {}
      P.extend(copy, notes)
      P.write_attribute(result, "__notes__", P.list(copy))
    end
    return result
  end

  -- A direct match on a group includes its entire subtree without invoking
  -- predicates on the children. subgroup() never derives the discarded side.
  local function partition(obj, match, both, depth)
    if depth >= 998 then fail("RecursionError", "maximum recursion depth exceeded") end
    if match(obj) then return obj, N end
    if not obj.exceptions then return N, obj end
    local left, right = {}, {}
    for _, child in ipairs(obj.exceptions.data) do
      local yes, no = partition(child, match, both, depth + 1)
      if yes ~= N then left[#left+1] = yes end
      if both and no ~= N then right[#right+1] = no end
    end
    return derive(obj, left), both and derive(obj, right) or N
  end

  local function condition(value)
    if kind(value) == "tuple" or P.exception_class(value) then
      return function(obj) return P.matches(obj, value) end
    end
    if kind(value) == "class" or not P.call(B.callable, {value}, {}) then
      fail("TypeError", "expected an exception type, a tuple of exception types, or a callable (other than a class)")
    end
    return function(obj) return P.truth(P.call(value, {obj}, {})) end
  end
  ns.split = method(2, function(obj, value)
    local left, right = partition(obj, condition(value), true, 0)
    return P.tuple({left, right})
  end)
  ns.subgroup = method(2, function(obj, value)
    local left = partition(obj, condition(value), false, 0)
    return left
  end)

  local function check_target(cls)
    if not P.exception_class(cls) then
      fail("TypeError", "catching classes that do not inherit from BaseException is not allowed")
    end
    if P.issubclass(cls, BaseGroup) then
      fail("TypeError", "catching ExceptionGroup with except* is not allowed. Use except instead.")
    end
  end

  local function split_handler(obj, target)
    if kind(target) == "tuple" then
      for _, cls in ipairs(target.data) do check_target(cls) end
    else
      check_target(target)
    end
    if obj == N then return N, N end
    if P.matches(obj, target) then
      if obj.exceptions then return obj, N end
      local wrapper = make(BaseGroup, "", P.tuple({obj}))
      P.capture(wrapper)
      return wrapper, N
    end
    if not obj.exceptions then return N, obj end
    local result = P.call(P.attr(obj, "split"), {target}, {})
    if kind(result) ~= "tuple" then
      fail("TypeError", obj.name .. ".split must return a tuple, not " .. P.typeof(result).name)
    end
    if result.n < 2 then
      fail("TypeError", obj.name .. ".split must return a 2-tuple, got tuple of size " .. result.n)
    end
    local left, right = result.data[1], result.data[2]
    if left ~= N and not P.is_exception(left) or right ~= N and not P.is_exception(right) then
      fail("TypeError", "split must return exceptions or None")
    end
    return left, right
  end

  -- Combine unmatched leaves and bare reraises by identity in the original
  -- tree. New exceptions (including an explicit 'raise part') stay separate
  -- and precede the reconstructed remainder in handler order.
  local function remember(leaves, obj, depth)
    if depth >= 998 then fail("RecursionError", "maximum recursion depth exceeded") end
    if not obj.exceptions then
      leaves[obj] = true
      return
    end
    for _, child in ipairs(obj.exceptions.data) do remember(leaves, child, depth + 1) end
  end

  function P.handle_group(original, handlers, activate)
    local rest, raised, leaves = original, {}, {}
    local function collect(err)
      if not P.is_exception(err) then error(err, 0) end
      if original.exceptions and err.trace == original.trace and err.cause == original.cause
          and err.context == original.context then
        remember(leaves, err, 0)
      else
        raised[#raised+1] = err
      end
    end
    for _, handler in ipairs(handlers) do
      local part
      part, rest = split_handler(rest, handler[1]())
      if part ~= N then
        activate(part)
        local ok, err = pcall(handler[2], part)
        if not ok then collect(err) end
      end
    end
    if rest ~= N then collect(rest) end
    if next(leaves) then
      local remainder = partition(original, function(obj) return leaves[obj] end, false, 0)
      if remainder ~= N then raised[#raised+1] = remainder end
    end
    if #raised == 1 then error(raised[1], 0) end
    if #raised > 1 then
      local combined = make(BaseGroup, "", P.list(raised))
      combined.merged = true
      error(combined, 0)
    end
  end
end

return M
