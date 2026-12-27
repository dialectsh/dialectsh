-- SPDX-License-Identifier: MIT
-- Supply iteration and sequence operations to compiled loops and Python builtins.
local M = {}

function M.install(P)
  local kind, integer, fail = P.kind, P.integer, P.fail

  local I = P.ints

  local function is_exception(err, name)
    return type(err) == "table" and err.python
      and P.matches(err, P.builtins[name])
  end

  local function positional(args, keywords, min, max)
    if #keywords > 0 or #args < min or #args > max then P.bad_call(args, keywords, min, max) end
  end

  local function index_value(value)
    if I.isint(P.payload(value)) then return P.payload(value) end
    if type(value) == "boolean" then
      return integer(value)
    end
    local method = P.special(value, "__index__")
    if not method then fail("TypeError", "'" .. P.type_name(value) .. "' object cannot be interpreted as an integer") end
    local result = P.call(method, {}, {})
    if not I.isint(P.payload(result)) and type(result) ~= "boolean" then
      fail("TypeError", "__index__ returned non-int (type " .. P.type_name(result) .. ")")
    end
    return integer(result)
  end

  -- Python indices can be unbounded. Only narrow for builtins taking
  -- Py_ssize_t, and only clip where Python explicitly clamps slice bounds.
  P.wide_index = index_value
  function P.index(value)
    local i = index_value(value)
    if type(i) == "table" then fail("OverflowError", "cannot fit '" .. P.type_name(value) .. "' into an index-sized integer") end
    return i
  end
  function P.clip_index(i)
    if type(i) == "table" then return I.negative(i) and math.mininteger or math.maxinteger end
    return i
  end

  local function iterator_until_exhausted(step, cls)
    local done = false
    local result = P.iterator(function()
      if done then return nil end
      local value = step()
      -- A callable may re-enter this iterator and exhaust it during step().
      if done then return nil end
      done = value == nil
      return value
    end)
    result.cls = cls
    return result
  end

  local function next_method(obj)
    local tag = kind(obj)
    if tag == "generator" then return P.gen_attr(obj, "__next__") end
    if tag == "iterator" then return P.iterator_attr(obj, "__next__") end
    return P.special(obj, "__next__")
  end

  function P.iterable(obj)
    local tag = kind(obj)
    if tag == "instance" or tag == "class" or tag == "number" or tag == "boolean" or tag == "none" or tag == "function" then
      return P.special_raw(obj, "__iter__") ~= nil or P.special_raw(obj, "__getitem__") ~= nil
    end
    return true
  end

  function P.has_next(obj)
    local tag = kind(obj)
    return tag == "generator" or tag == "iterator" or P.special_raw(obj, "__next__") ~= nil
  end

  local function advance(obj)
    local method = next_method(obj)
    if method == nil then fail("TypeError", "'" .. P.type_name(obj) .. "' object is not an iterator") end
    return P.call(method, {}, {})
  end

  local binary_iterators = {
    bytes = {tag="type", name="bytes_iterator"},
    bytearray = {tag="type", name="bytearray_iterator"},
  }
  local function byte_iterator(obj, tag)
    local index = 0
    local result = iterator_until_exhausted(function()
      if index >= #obj.raw then
        obj = nil
        return nil
      end
      index = index + 1
      return obj.raw:byte(index)
    end, binary_iterators[tag])
    result.length_hint = function()
      return obj and math.max(0, #obj.raw - index) or 0
    end
    return result
  end

  local function view_item(view, key)
    if view.view == "keys" then return key end
    local value = P.stored(view.source, key)
    if view.view == "values" then return value end
    return P.tuple({key, value})
  end

  local function dict_iterator(obj)
    -- cursor tracks logical insertion position across deletions, index is where that key is stored now.
    -- remaining catches extra keys even if size is unchanged.
    local cursor, remaining, size = math.mininteger, obj.n, obj.n
    local index, version, layout, done
    local after = P.dict_slots.after
    local result = iterator_until_exhausted(function()
      if size ~= obj.n then
        size = -1
        fail("RuntimeError", "dictionary changed size during iteration")
      end
      if version ~= obj.version or layout ~= obj.layout then
        index, version, layout = nil, obj.version, obj.layout
      end
      local key, at, place = after(obj, cursor, index)
      if key == nil or done then return nil end
      if remaining == 0 then
        done = true
        fail("RuntimeError", "dictionary keys changed during iteration")
      end
      cursor, remaining, index = place, remaining - 1, at + 1
      return key
    end)
    result.length_hint = function() return size == obj.n and remaining or 0 end
    return result
  end

  local function range_iterator(obj)
    local current, left = obj.start, obj.n
    local result = iterator_until_exhausted(function()
      if left == 0 then return nil end
      local value = current
      left = I.sub(left, 1)
      current = I.add(value, obj.step)
      return value
    end)
    result.remaining = function() return left end
    result.reduce = function()
      local stop = I.add(current,I.mul(left,obj.step))
      local rest = P.call(P.builtins.range,{current,stop,obj.step},{})
      return P.tuple({P.reduce_builtin("iter"),P.tuple({rest}),P.none})
    end
    return result
  end

  local function end_of_sequence(err)
    return is_exception(err, "IndexError") or is_exception(err, "StopIteration")
  end

  local function getitem_iterator(obj,unpacking)
    local getitem = P.special(obj, "__getitem__")
    if getitem then
      local i = 0
      local result = iterator_until_exhausted(function()
        local ok, value = pcall(P.call, getitem, {i}, {})
        if ok then
          i = i + 1
          return value
        end
        if not end_of_sequence(value) then
          error(value, 0)
        end
        obj, getitem = nil, nil
      end)
      result.length_hint = function()
        if not obj then return 0 end
        if P.special_raw(obj, "__len__") == nil then return P.notimpl end
        return math.max(0, P.length(obj) - i)
      end
      return result
    end
    if unpacking then fail("TypeError","cannot unpack non-iterable "..P.typeof(obj).name.." object") end
    fail("TypeError", "'" .. P.type_name(obj) .. "' object is not iterable")
  end

  local function iter_object(obj,unpacking)
    local tag = kind(obj)
    if tag == "alias" then return P.alias_iterator(obj) end
    if tag == "iterator" or tag == "generator" then return obj end
    if tag == "view" then
      local keys = iter_object(obj.source)
      local result = iterator_until_exhausted(function()
        local key = keys.step()
        if key == nil then return nil end
        return view_item(obj, key)
      end)
      result.length_hint = keys.length_hint
      return result
    end
    if tag == "dict" then return dict_iterator(obj) end
    if tag == "range" then return range_iterator(obj) end
    if tag == "list" or tag == "tuple" or tag == "set" or tag == "frozenset" then
      local i, size, exhausted = 0, obj.n, false
      local result = iterator_until_exhausted(function()
        if tag == "set" or tag == "frozenset" then
          if size ~= obj.n then
            size = -1
            fail("RuntimeError", "Set changed size during iteration")
          end
          i = i + 1
          return obj.keys[i]
        end
        if i >= obj.n then
          exhausted = true
          return nil
        end
        i = i + 1
        return obj.data[i]
      end)
      if tag == "list" or tag == "tuple" then
        result.setstate = function(position)
          position = P.index(position)
          if not exhausted then i = math.max(0,math.min(position,obj.n)) end
          return P.none
        end
        result.reduce = function()
          local source = exhausted and P.list({}) or obj
          return P.tuple({P.reduce_builtin("iter"),P.tuple({source}),not exhausted and i or nil})
        end
      end
      result.remaining = function()
        if exhausted or ((tag == "set" or tag == "frozenset") and size ~= obj.n) then return 0 end
        return math.max(0,obj.n-i)
      end
      result.length_hint = result.remaining
      return result
    end
    if P.byte_kind(tag) then return byte_iterator(obj, tag) end
    if type(obj) == "string" then
      local offset, index, exhausted = 1, 0, false
      local result = iterator_until_exhausted(function()
        if offset > #obj then
          exhausted = true
          return nil
        end
        index = index + 1
        local first = offset
        offset = utf8.offset(obj, 2, offset) or (#obj + 1)
        return obj:sub(first, offset - 1)
      end)
      result.setstate = function(position)
        position = P.index(position)
        if not exhausted then
          index = math.max(0, math.min(position, utf8.len(obj,1,-1,true)))
          offset = utf8.offset(obj,index + 1)
        end
        return P.none
      end
      result.reduce = function()
        local source = exhausted and "" or obj
        return P.tuple({P.reduce_builtin("iter"),P.tuple({source}),not exhausted and index or nil})
      end
      return result
    end
    local method = P.special(obj, "__iter__")
    if method==P.none then fail("TypeError", "'" .. P.type_name(obj) .. "' object is not iterable") end
    if method then
      local returned = P.call(method, {}, {})
      if not P.has_next(returned) then fail("TypeError", "iter() returned non-iterator of type '" .. P.type_name(returned) .. "'") end
      return returned
    end

    return getitem_iterator(obj,unpacking)
  end

  P.iter_object, P.next_method = iter_object, next_method

  -- Lua keeps the previous value in its hidden control variable. For
  -- either direction, a wrapped sum cannot be a valid successor.
  local function range_next(obj, previous)
    if previous == nil then
      if obj.n > 0 then return obj.start end
      return nil
    end
    local value = previous + obj.step
    if obj.step > 0 then
      if value > previous and value < obj.stop then return value end
    elseif value < previous and value > obj.stop then
      return value
    end
  end

  -- A for statement cannot expose its private iterator. Keep the
  -- sequence live so list growth and shrinkage affect the next step.
  function P.loop_iter(obj, factory)
    local tag = kind(obj)
    if tag == "list" or tag == "tuple" then
      local i = 0
      return function()
        if i >= obj.n then return nil end
        i = i + 1
        return obj.data[i]
      end
    end
    if tag == "range" and math.type(obj.start) == "integer" and math.type(obj.stop) == "integer"
      and math.type(obj.step) == "integer" and math.type(obj.n) == "integer" then
      return range_next, obj
    end
    -- Only a direct generator function call guarantees a fresh driver.
    -- A wrapper such as iter(g) may return a borrowed generator.
    if tag == "generator" and factory then
      if kind(factory) == "bound" then factory = factory.fn end
      if type(factory) == "table" and factory.tag == "function" and factory.generator then
        -- Lua closes the fourth generic-for value on every way out.
        return P.gen_next, obj, nil, obj
      end
    end
    return P.iter(obj)
  end

  function P.iter(obj)
    return P.consume(iter_object(obj))
  end

  function P.consume(source)
    local tag = kind(source)
    if tag == "iterator" then
      -- A callback in map or filter can signal StopIteration for one
      -- consumer. Keep the underlying iterator available to later next().
      if source.cls ~= P.builtins.map and source.cls ~= P.builtins.filter
        and source.cls ~= P.builtins.enumerate and source.cls ~= P.builtins.zip then
        return source.step
      end
      return function()
        local ok, value = pcall(source.step)
        if ok then return value end
        if not is_exception(value, "StopIteration") then error(value, 0) end
      end
    end
    if tag == "generator" then return function() return P.gen_next(source) end end
    local function step()
      local ok, value = pcall(advance, source)
      if ok then return value end
      if not is_exception(value, "StopIteration") then error(value, 0) end
    end
    if tag == "instance" and source.stream and P.stream_iterator then
      return P.stream_iterator(source, step)
    end
    return step
  end

  function P.iterator_attr(obj, name)
    if name == "__copy__" and obj.copy then
      return P.native(function(args, keywords)
        positional(args, keywords, 0, 0)
        return obj.copy()
      end)
    end
    if name == "__reduce__" and obj.reduce then
      return P.native(function(args, keywords)
        positional(args, keywords, 0, 0)
        return obj.reduce()
      end)
    end
    if name == "__setstate__" and obj.setstate then
      return P.native(function(args, keywords)
        positional(args, keywords, 1, 1)
        return obj.setstate(args[1])
      end)
    end
    if name == "__length_hint__" and obj.length_hint then
      return P.native(function(args, keywords)
        positional(args, keywords, 0, 0)
        return obj.length_hint()
      end)
    end
    if name == "__iter__" then
      return P.native(function(args, keywords)
        positional(args, keywords, 0, 0)
        return obj
      end)
    end
    if name == "__next__" then
      return P.native(function(args, keywords)
        positional(args, keywords, 0, 0)
        local value = obj.step()
        if value == nil then fail("StopIteration") end
        return value
      end)
    end
  end

  -- list/tuple construction asks range for a length before iterating it.
  -- Reject lengths that cannot fit a Lua array before filling it.
  function P.check_materialize(source)
    if kind(source) ~= "range" then return end
    local count=P.length(source)
    if count>0x7fffffff then fail("MemoryError") end
    -- A Lua array slot alone needs at least a pointer. Avoid spending
    -- seconds building a range that cannot fit under RLIMIT_AS.
    if count>1048576 then
      local limit=vp.rlimit(9)
      if limit and limit>=0 and count>limit//string.packsize("T") then fail("MemoryError") end
    end
  end

  local function check_length_hint(source)
    if P.special_raw(source, "__len__") ~= nil then
      local ok, err = pcall(P.length, source)
      if ok then return end
      if not is_exception(err, "TypeError") then error(err, 0) end
    end
    local hint = P.special(source, "__length_hint__")
    if hint == nil then return end
    local ok, value = pcall(P.call, hint, {}, {})
    if not ok then
      if is_exception(value, "TypeError") then return end
      error(value, 0)
    end
    if value == P.notimpl then return end
    local raw = P.payload(value)
    if not I.isint(raw) and type(raw) ~= "boolean" then
      fail("TypeError", "__length_hint__ must be an integer, not " .. P.type_name(raw))
    end
    if I.negative(raw) then fail("ValueError", "__length_hint__() should return >= 0") end
  end

  function P.extend(values, source)
    local step = P.iter(source)
    P.check_materialize(source)
    if kind(source) == "instance" or kind(source) == "class" then
      check_length_hint(source)
    elseif kind(source) == "iterator" and source.length_hint then
      local ok, err = pcall(source.length_hint)
      if not ok and not is_exception(err, "TypeError") then error(err, 0) end
    end
    for value in step do values[#values + 1] = value end
  end

  function P.unpack(obj, count, star)
    local values = {}
    local source = iter_object(obj,true)
    local next_item = P.consume(source)
    local fixed = star < 0 and count or star
    for i = 1, fixed do
      local value = next_item()
      if value == nil then
        local least = star < 0 and "" or "at least "
        local wanted = star < 0 and count or count - 1
        fail("ValueError", "not enough values to unpack (expected " .. least .. wanted .. ", got " .. i - 1 .. ")")
      end
      values[i] = value
    end
    if star < 0 then
      if next_item() ~= nil then fail("ValueError", "too many values to unpack (expected " .. count .. ")") end
      return values
    end

    local rest = {}
    P.extend(rest, source)
    local trailing = count - star - 1
    local starred = #rest - trailing
    if starred < 0 then
      fail("ValueError", "not enough values to unpack (expected at least " .. count - 1 .. ", got " .. fixed + #rest .. ")")
    end
    local middle = {}
    for i = 1, starred do middle[i] = rest[i] end
    values[star + 1] = P.list(middle)
    for i = 1, trailing do values[star + 1 + i] = rest[starred + i] end
    return values
  end

  function P.contains(obj, item)
    local method = P.special(obj, "__contains__")
    if method then return P.truth(P.call(method, {item}, {})) end
    if type(obj) == "string" then
      item = P.payload(item)
      if type(item) ~= "string" then fail("TypeError", "'in <string>' requires string as left operand, not " .. P.type_name(item)) end
      return obj:find(item, 1, true) ~= nil
    end
    local tag = kind(obj)
    if P.byte_kind(tag) then
      local needle = P.byte_needle(item)
      return obj.raw:find(needle, 1, true) ~= nil
    end
    if tag == "dict" then return P.has(obj, item) end
    if tag == "set" or tag == "frozenset" then return P.set_contains(obj, item) end
    if tag == "view" and obj.view == "keys" then return P.has(obj.source, item) end
    if tag == "view" and obj.view == "items" then
      local pair = P.payload(item)
      if kind(pair) ~= "tuple" or pair.n ~= 2 then return false end
      local found = P.lookup(obj.source, pair.data[1])
      return found ~= nil and (P.identical(found, pair.data[2]) or P.truth(P.eq(found, pair.data[2])))
    end
    if tag == "range" and (type(item) == "boolean" or I.isint(item)) then
      item = integer(item)
      local direction = I.negative(obj.step) and -1 or 1
      if direction * I.cmp(item, obj.start) < 0 or direction * I.cmp(item, obj.stop) >= 0 then
        return false
      end
      return I.mod(I.sub(item, obj.start), obj.step) == 0
    end
    if not P.iterable(obj) then fail("TypeError", "argument of type '" .. P.type_name(obj) .. "' is not iterable") end
    for value in P.iter(obj) do
      if P.identical(value, item) or P.truth(P.eq(value, item)) then return true end
    end
    return false
  end

  local function range_length(first, last, step)
    if I.negative(step) then first, last, step = last, first, I.neg(step) end
    if I.cmp(first, last) >= 0 then return 0 end
    local distance = I.sub(I.sub(last, first), 1)
    return I.add(I.divmod(distance, step), 1)
  end

  P.builtins.range = P.native(function(args, keywords)
    positional(args, keywords, 1, 3)
    local first, last, step = 0, nil, 1
    if #args == 1 then
      last = index_value(args[1])
    else
      first, last = index_value(args[1]), index_value(args[2])
      if #args == 3 then step = index_value(args[3]) end
    end
    if step == 0 then fail("ValueError", "range() arg 3 must not be zero") end
    return {tag = "range", start = first, stop = last, step = step,
        n = range_length(first, last, step)}
  end)

  P.builtins.iter = P.native(function(args, keywords)
    positional(args, keywords, 1, 2)
    if #args == 1 then return iter_object(args[1]) end
    local fn, sentinel = args[1], args[2]
    local tag = kind(fn)
    if tag ~= "function" and tag ~= "native" and tag ~= "bound" and tag ~= "alias"
      and tag ~= "class" and not P.special(fn, "__call__") then
      fail("TypeError", "iter(v, w): v must be callable")
    end
    return iterator_until_exhausted(function()
      local ok, value = pcall(P.call, fn, {}, {})
      if not ok then
        if is_exception(value, "StopIteration") then return nil end
        error(value, 0)
      end
      if not P.identical(sentinel, value) and not P.truth(P.eq(sentinel, value)) then return value end
    end)
  end)

  P.builtins.next = P.native(function(args, keywords)
    positional(args, keywords, 1, 2)
    if #args == 1 then return advance(args[1]) end
    local ok, value = pcall(advance, args[1])
    if ok then return value end
    if is_exception(value, "StopIteration") then return args[2] end
    error(value, 0)
  end)

  -- Preserve StopIteration arguments for explicit next(). Only the
  -- outer consumer should turn the exception into an end marker.
  local function source_step(source)
    if kind(source) == "iterator" then return source.step end
    return function() return advance(source) end
  end

  local function forwarding_step(obj)
    return source_step(iter_object(obj))
  end

  local enumerate_slots = {iterable = 1, start = 2}
  P.builtins.enumerate = P.native(function(args, kw)
    local values = P.bind_slots(args, kw, 2, enumerate_slots)
    local obj, start = values[1], values[2]
    if obj == nil then fail("TypeError", "enumerate() missing required argument 'iterable'") end
    local i = start == nil and 0 or index_value(start)
    local next_item = forwarding_step(obj)
    local first = true
    return iterator_until_exhausted(function()
      local value = next_item()
      if value == nil then return nil end
      if first then first = false else i = P.bin("Add", i, 1) end
      return P.tuple({i, value})
    end, P.builtins.enumerate)
  end)

  local function uneven(i, how)
    fail("ValueError", "zip() argument " .. i .. " is " .. how .. " than argument" .. (i == 2 and " 1" or "s 1-" .. i - 1))
  end

  local function next_row(sources, strict)
    if #sources == 0 then return nil end
    local row = {}
    for i, next_item in ipairs(sources) do
      local value = next_item()
      if value == nil then
        if strict then
          if i ~= 1 then uneven(i, "shorter") end
          for j = 2, #sources do
            if sources[j]() ~= nil then uneven(j, "longer") end
          end
        end
        return nil
      end
      row[i] = value
    end
    return row
  end

  P.builtins.zip = P.native(function(args, keywords)
    if #keywords > 1 or (#keywords == 1 and keywords[1][1] ~= "strict") then
      fail("TypeError", "zip() got an unexpected keyword argument " .. P.repr(keywords[#keywords][1]))
    end
    local strict = #keywords == 1 and P.truth(keywords[1][2])
    local inputs,sources={},{}
    for i,arg in ipairs(args) do inputs[i]=iter_object(arg) end
    local function configure(value)
      strict=P.truth(value)
      for i,input in ipairs(inputs) do sources[i]=(strict and P.consume or source_step)(input) end
      return P.none
    end
    configure(strict)
    local result=iterator_until_exhausted(function()
      local row = next_row(sources, strict)
      if row then return P.tuple(row) end
    end, P.builtins.zip)
    result.reduce=function() return P.tuple({P.builtins.zip,P.tuple(inputs),strict or nil}) end
    result.setstate=configure
    return result
  end)

  -- Float accumulation follows the Neumaier variant of compensated
  -- summation. Keep an infinite result if its correction becomes nonfinite.
  local function corrected(total, residual)
    if residual ~= 0 and math.abs(residual) < math.huge then return total + residual end
    return total
  end

  local function accumulate(next_item, total)
    if math.type(total) == "integer" then
      while true do
        local item = next_item()
        if item == nil then return total end
        if type(item) == "boolean" then item = integer(item) end
        if math.type(item) ~= "integer" then
          total = P.bin("Add", total, item)
          break
        end
        total = I.add(total, item)
        if type(total) ~= "number" then break end
      end
    end
    if math.type(total) == "float" then
      local residual = 0.0
      while true do
        local item = next_item()
        if item == nil then return corrected(total, residual) end
        local raw = P.payload(item)
        if math.type(item) == "float" then
          local combined = total + item
          if math.abs(total) >= math.abs(item) then
            residual = residual + ((total - combined) + item)
          else
            residual = residual + ((item - combined) + total)
          end
          total = combined
        elseif math.type(raw) == "integer" or type(raw) == "boolean" then
          total = total + integer(raw)
        else
          total = P.bin("Add", corrected(total, residual), item)
          break
        end
      end
    end
    for item in next_item do total = P.bin("Add", total, item) end
    return total
  end

  P.builtins.sum = P.native(function(args, keywords)
    if #args < 1 or #args > 2 or #keywords > 1 then
      fail("TypeError",
        #args < 1 and "sum() takes at least 1 positional argument (0 given)" or "sum() takes at most 2 arguments (" .. #args + #keywords .. " given)")
    end
    local total = 0
    if #keywords == 1 then
      if #args == 2 or keywords[1][1] ~= "start" then
        fail("TypeError",
          #args == 2 and "sum() takes at most 2 arguments (3 given)" or "sum() got an unexpected keyword argument " .. P.repr(keywords[1][1]))
      end
      total = keywords[1][2]
    elseif #args == 2 then
      total = args[2]
    end
    local next_item = P.iter(args[1])
    if type(P.payload(total)) == "string" then fail("TypeError", "sum() can't sum strings [use ''.join(seq) instead]") end
    if P.byte_kind(kind(P.payload(total))) then
      local name = kind(P.payload(total))
      fail("TypeError", "sum() can't sum " .. name .. " [use b''.join(seq) instead]")
    end
    return accumulate(next_item, total)
  end)

  local function quantifier(short_circuit)
    return P.native(function(args, keywords)
      positional(args, keywords, 1, 1)
      for item in P.iter(args[1]) do
        if P.truth(item) == short_circuit then return short_circuit end
      end
      return not short_circuit
    end)
  end

  P.builtins.all = quantifier(false)
  P.builtins.any = quantifier(true)

  function P.reversed_dict(source)
    local obj = kind(source) == "view" and source.source or source
    P.dict_slots.dense(obj)
    local size, index, version = obj.n, obj.n, obj.version
    -- Reverse traversal includes the position at the cursor.
    local cursor = obj.positions and obj.tail or size
    local result = iterator_until_exhausted(function()
      if obj.n ~= size then
        size = -1
        fail("RuntimeError", "dictionary changed size during iteration")
      end
      P.dict_slots.dense(obj)
      if version ~= obj.version then
        if cursor > (obj.tail or obj.n) then return nil end
        index, version = size, obj.version
        while index > 0 and (obj.positions and obj.positions[index] or index) > cursor do
          index = index - 1
        end
      end
      if index == 0 then return nil end
      local key = obj.keys[index]
      cursor = (obj.positions and obj.positions[index] or index) - 1
      index = index - 1
      if source == obj then return key end
      return view_item(source, key)
    end)
    result.length_hint = function() return size == obj.n and index or 0 end
    return result
  end

  P.builtins.reversed = P.native(function(args, keywords)
    positional(args, keywords, 1, 1)
    local obj = args[1]
    local method = P.special(obj, "__reversed__")
    if method == P.none then fail("TypeError", "'" .. P.type_name(obj) .. "' object is not reversible") end
    if method then return P.call(method, {}, {}) end
    local tag = kind(obj)
    if tag == "dict" or tag == "view" then return P.reversed_dict(obj) end
    if tag ~= "list" and tag ~= "tuple" and tag ~= "range" and type(obj) ~= "string"
      and not P.byte_kind(tag)
      and not P.special(obj, "__getitem__") then fail("TypeError", "'" .. P.type_name(obj) .. "' object is not reversible") end
    if tag == "range" then
      local stop = I.sub(obj.start,obj.step)
      local start = I.add(stop,I.mul(obj.n,obj.step))
      return range_iterator({start=start,step=I.neg(obj.step),n=obj.n})
    end
    local i,exhausted = P.length(obj),false
    local result = iterator_until_exhausted(function()
      if i == 0 then
        exhausted=true
        return nil
      end
      i = I.sub(i, 1)
      local ok, value = pcall(P.get, obj, i)
      if ok then return value end
      if not end_of_sequence(value) then
        error(value, 0)
      end
    end)
    result.setstate=function(position)
      local index=P.index(position)
      if not exhausted then i=math.max(-1,math.min(index,P.length(obj)-1))+1 end
      return P.none
    end
    result.reduce=function()
      local constructor=P.reduce_builtin("reversed")
      if exhausted or tag=="list" and i==0 then
        return P.tuple({constructor,P.tuple({tag=="list" and P.list({}) or P.tuple({})})})
      end
      return P.tuple({constructor,P.tuple({obj}),i-1})
    end
    return result
  end)

  P.builtins.map = P.native(function(args, keywords)
    positional(args, keywords, 2, math.maxinteger)
    local fn, sources, inputs = args[1], {}, {args[1]}
    for i = 2, #args do
      inputs[i] = iter_object(args[i])
      sources[i-1] = source_step(inputs[i])
    end
    local result = iterator_until_exhausted(function()
      local row = next_row(sources, false)
      if row then return P.call(fn, row, {}) end
    end, P.builtins.map)
    result.reduce = function() return P.tuple({P.builtins.map,P.tuple(inputs)}) end
    return result
  end)

  P.builtins.filter = P.native(function(args, keywords)
    positional(args, keywords, 2, 2)
    local fn, source = args[1], iter_object(args[2])
    local next_item = P.consume(source)
    local result = iterator_until_exhausted(function()
      for item in next_item do
        local result = item
        if fn ~= P.none then result = P.call(fn, {item}, {}) end
        if P.truth(result) then return item end
      end
    end, P.builtins.filter)
    result.reduce = function() return P.tuple({P.builtins.filter,P.tuple({fn,source})}) end
    return result
  end)
end

return M
