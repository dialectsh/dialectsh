-- SPDX-License-Identifier: MIT
-- Register str methods through the builtin method installer.
local unicode = R.need("python/unicode")
local literal_search = R.need("python/literal_search")
local textindex = R.need("python/textindex")
local M = {}

function M.install(P, methods, fixed, bounded_index)
  local kind, fail, N = P.kind, P.fail, P.none

  local function text(value, name, place)
    local raw = P.payload(value)
    if type(raw) == "string" then return raw end
    fail("TypeError", P.must_be(name and name .. "() argument " .. (place or 1) or "argument", "str", value))
  end

  methods.string.join = fixed(1, 1, function(separator, iterable)
    if type(iterable) == "table" and (iterable.tag == "list" or iterable.tag == "tuple") then
      local data, n = iterable.data, iterable.n
      local i = 1
      while i <= n and type(data[i]) == "string" do i = i + 1 end
      if i > n then return table.concat(data, separator, 1, n) end
    end
    local parts = {}
    if not P.iterable(iterable) then fail("TypeError", "can only join an iterable") end
    P.extend(parts, P.iter_object(iterable))
    for i, value in ipairs(parts) do
      local raw = P.payload(value)
      if type(raw) ~= "string" then
        fail("TypeError", "sequence item " .. i - 1 .. ": expected str instance, " .. P.type_name(value) .. " found")
      end
      parts[i] = raw
    end
    return table.concat(parts, separator)
  end)

  methods.string.format_map = fixed(1, 1, function(obj, mapping)
    return P.str_format(obj, {}, {}, mapping)
  end)
  methods.string.format = function(obj, args, kw) return P.str_format(obj, args, kw) end
  for name, body in pairs(unicode.methods) do
    methods.string[name] = fixed(0, 0, body)
  end

  -- The first and last byte of the part to search, which stays where it is: a loop with s.find(x, i) or
  -- s.startswith(x, i) would copy the rest of a long text each time.
  -- Unlike a slice, a start past the end cannot match even an empty string.
  local function segment(obj, start, stop)
    if (start == nil or start == N) and (stop == nil or stop == N) then return 1, #obj, true end
    local n = P.length(obj)
    start = (start == nil or start == N) and 0 or P.clip_index(P.wide_index(start))
    stop = (stop == nil or stop == N) and n or bounded_index(stop, n)
    if start < 0 then start = math.max(0, start + n) end
    if start > stop then return nil end
    return textindex.place(obj, start + 1), textindex.place(obj, stop + 1) - 1
  end

  for _, name in ipairs({"find", "rfind", "index", "rindex"}) do
    local right = name == "rfind" or name == "rindex"
    methods.string[name] = fixed(1, 3, function(obj, needle, start, stop)
      needle = text(needle, name)
      local first, last, whole = segment(obj, start, stop)
      local pos = first and literal_search.locate_between(obj, needle, right, first, last)
      if pos then
        if whole then return (utf8.len(obj, 1, pos - 1, true)) end
        return textindex.count(obj, pos)
      end
      if name == "index" or name == "rindex" then fail("ValueError", "substring not found") end
      return -1
    end)
  end

  methods.string.count = fixed(1, 3, function(obj, needle, start, stop)
    needle = text(needle, "count")
    local first, last, whole = segment(obj, start, stop)
    if not first then return 0 end
    local part = whole and obj or obj:sub(first, last)
    if needle == "" then return P.length(part) + 1 end
    return literal_search.count_nonempty(part, needle)
  end)

  local function delimiter(value, name)
    local sep = text(value, name)
    if sep == "" then fail("ValueError", "empty separator") end
    return sep
  end

  for _, name in ipairs({"partition", "rpartition"}) do
    local right = name == "rpartition"
    methods.string[name] = fixed(1, 1, function(obj, value)
      local sep = delimiter(value, name)
      local pos = literal_search.locate(obj, sep, right)
      if not pos then return P.tuple(right and {"", "", obj} or {obj, "", ""}) end
      return P.tuple({obj:sub(1, pos - 1), value, obj:sub(pos + #sep)})
    end)
  end

  methods.string.replace = function(obj, args, kw)
    if #kw > 0 and kw[1][1] ~= "count" then
      fail("TypeError", "replace() got an unexpected keyword argument " .. P.repr(kw[1][1]))
    end
    if #args < 2 then fail("TypeError", "replace() takes at least 2 positional arguments (" .. #args .. " given)") end
    if #args + #kw > 3 then fail("TypeError", "replace() takes at most 3 arguments (" .. #args + #kw .. " given)") end
    local old, new, count = args[1], args[2], args[3]
    old, new = text(old, "replace"), text(new, "replace", 2)
    if #kw == 1 then count = kw[1][2] end
    count = count == nil and -1 or P.index(count)
    local out, pos = {}, 1
    while count ~= 0 and pos <= #obj + 1 do
      local first, last = obj:find(old, pos, true)
      if not first then break end
      out[#out + 1], out[#out + 2] = obj:sub(pos, first - 1), new
      pos = last + 1
      if old == "" then
        if pos > #obj then break end
        local next_pos = utf8.offset(obj, 2, pos)
        out[#out + 1] = obj:sub(pos, next_pos - 1)
        pos = next_pos
      end
      if count > 0 then count = count - 1 end
    end
    out[#out + 1] = obj:sub(pos)
    return table.concat(out)
  end

  local whitespace = unicode.space
  local byte = string.byte
  local ascii_space = {}
  for code = 0, 127 do ascii_space[code] = whitespace(code) end

  -- Positions are byte boundaries. Move across whole code points, even when
  -- a backwards search encounters a combining character or lone surrogate.
  local function skip(obj, pos, stop, right, matches)
    while pos ~= stop do
      local byte = obj:byte(right and pos - 1 or pos)
      if byte < 128 then
        if matches == whitespace then
          if not ascii_space[byte] then break end
        elseif not matches(byte) then
          break
        end
        pos = right and pos - 1 or pos + 1
      else
        local first = right and utf8.offset(obj, -1, pos) or pos
        if not matches(utf8.codepoint(obj, first, first, true)) then break end
        pos = right and first or utf8.offset(obj, 2, pos)
      end
    end
    return pos
  end

  local function strip_set(value, name)
    local raw = P.payload(value)
    if type(raw) ~= "string" then fail("TypeError", name .. " arg must be None or str") end
    return raw
  end

  for _, name in ipairs({"strip", "lstrip", "rstrip"}) do
    methods.string[name] = fixed(0, 1, function(obj, chars)
      local removable = whitespace
      if chars ~= nil and chars ~= N then
        local points = {}
        for _, code in utf8.codes(strip_set(chars, name), true) do points[code] = true end
        removable = function(code) return points[code] end
      end
      if removable == whitespace and obj == P.ascii_line then
        local first, last = 1, #obj
        if name ~= "rstrip" then
          while ascii_space[byte(obj, first)] do first = first + 1 end
        end
        if name ~= "lstrip" then
          while last >= first and ascii_space[byte(obj, last)] do last = last - 1 end
        end
        local result = obj:sub(first, last)
        P.ascii_line = result
        return result
      end
      local first, stop = 1, #obj + 1
      if name ~= "rstrip" then first = skip(obj, first, stop, false, removable) end
      if name ~= "lstrip" then stop = skip(obj, stop, first, true, removable) end
      return obj:sub(first, stop - 1)
    end)
  end

  local function word(code) return not whitespace(code) end

  local function split_space(obj, limit, right)
    local parts, pos, stop = {}, 1, #obj + 1
    if right then pos, stop = stop, pos end
    while pos ~= stop do
      pos = skip(obj, pos, stop, right, whitespace)
      if pos == stop then break end
      local start = pos
      pos = #parts == limit and stop or skip(obj, pos, stop, right, word)
      parts[#parts + 1] = obj:sub(math.min(start, pos), math.max(start, pos) - 1)
    end
    return parts
  end

  local function split_literal(obj, sep, limit, right)
    if right then obj, sep = obj:reverse(), sep:reverse() end
    local parts = literal_search.split(obj, sep, limit)
    if right then
      for i, part in ipairs(parts) do parts[i] = part:reverse() end
    end
    return parts
  end

  local function split_text(value)
    if type(P.payload(value)) ~= "string" then fail("TypeError", P.must_be("", "str or None", value):sub(2)) end
    return value
  end

  for _, name in ipairs({"split", "rsplit"}) do
    local right = name == "rsplit"
    methods.string[name] = function(obj, args, kw)
      local supplied = P.bind_slots(args, kw, 2, {sep = 1, maxsplit = 2})
      local limit = supplied[2] == nil and -1 or P.index(supplied[2])
      local parts
      if supplied[1] == nil or supplied[1] == N then
        parts = split_space(obj, limit, right)
      else
        parts = split_literal(obj, delimiter(split_text(supplied[1])), limit, right)
      end
      if right then
        for i = 1, #parts // 2 do
          local j = #parts - i + 1
          parts[i], parts[j] = parts[j], parts[i]
        end
      end
      return P.list(parts)
    end
  end

  methods.string.splitlines = function(obj, args, kw)
    local keep = P.bind_slots(args, kw, 1, {keepends = 1})[1]
    keep = keep ~= nil and P.truth(keep)
    local lines, start = {}, 1
    for pos, code in utf8.codes(obj, true) do
      if pos >= start and ((code >= 10 and code <= 13) or (code >= 28 and code <= 30)
        or code == 0x85 or code == 0x2028 or code == 0x2029) then
        local last = pos + #utf8.char(code) - 1
        if code == 13 and obj:byte(pos + 1) == 10 then last = last + 1 end
        lines[#lines + 1] = obj:sub(start, keep and last or pos - 1)
        start = last + 1
      end
    end
    if start <= #obj then lines[#lines + 1] = obj:sub(start) end
    return P.list(lines)
  end

  for _, name in ipairs({"ljust", "rjust", "center", "zfill"}) do
    methods.string[name] = fixed(1, name == "zfill" and 1 or 2, function(obj, width, value)
      width = P.index(width)
      local fill = value == nil and " " or P.payload(value)
      if type(fill) ~= "string" then
        fail("TypeError", P.must_be("The fill character", "a unicode character", value))
      end
      if P.length(fill) ~= 1 then fail("TypeError", "The fill character must be exactly one character long") end
      local size = P.length(obj)
      if width <= size then return obj end
      local pad = width - size
      if pad > (P.MAX_OUTPUT_BYTES - #obj) // #fill then fail("MemoryError") end
      if name == "zfill" then
        local sign = obj:match("^[+-]") or ""
        return sign .. string.rep("0", pad) .. obj:sub(#sign + 1)
      end
      local left = P.left_padding(name, pad, width)
      return fill:rep(left) .. obj .. fill:rep(pad - left)
    end)
  end

  methods.string.expandtabs = function(obj, args, kw)
    local width = P.bind_slots(args, kw, 1, {tabsize = 1})[1]
    width = width == nil and 8 or P.index(width)
    if width > P.MAX_TABSIZE or width < P.MIN_TABSIZE then
      fail("OverflowError", "Python int too large to convert to C int")
    end
    local out, start, column = {}, 1, 0
    for pos, code in utf8.codes(obj, true) do
      if code == 9 then
        local spaces = width <= 0 and 0 or width - column % width
        out[#out + 1], out[#out + 2] = obj:sub(start, pos - 1), string.rep(" ", spaces)
        start, column = pos + 1, column + spaces
      else
        column = (code == 10 or code == 13) and 0 or column + 1
      end
    end
    out[#out + 1] = obj:sub(start)
    return table.concat(out)
  end

  local function affix_text(value, whole, suffix)
    local raw = P.payload(value)
    if type(raw) == "string" then return raw end
    local name = suffix and "endswith" or "startswith"
    if whole then fail("TypeError", P.must_be(name .. " first arg", "str or a tuple of str", value)) end
    fail("TypeError", "tuple for " .. name .. " must only contain str, not " .. P.type_name(value))
  end

  local function affix(obj, target, start, stop, suffix)
    local first, last = segment(obj, start, stop)
    target = P.payload(target)
    if kind(target) == "tuple" then
      for i = 1, target.n do
        local value = affix_text(target.data[i], false, suffix)
        if first and literal_search.matches_between(obj, first, last, value, suffix) then return true end
      end
      return false
    end
    local value = affix_text(target, true, suffix)
    return first ~= nil and literal_search.matches_between(obj, first, last, value, suffix)
  end

  methods.string.startswith = fixed(1, 3, function(obj, target, start, stop)
    return affix(obj, target, start, stop, false)
  end)
  methods.string.endswith = fixed(1, 3, function(obj, target, start, stop)
    return affix(obj, target, start, stop, true)
  end)
  methods.string.removeprefix = fixed(1, 1, function(obj, prefix)
    prefix = text(prefix, "removeprefix")
    if literal_search.matches_affix(obj, prefix, false) then return obj:sub(#prefix + 1) end
    return obj
  end)
  methods.string.removesuffix = fixed(1, 1, function(obj, suffix)
    suffix = text(suffix, "removesuffix")
    if literal_search.matches_affix(obj, suffix, true) then return obj:sub(1, #obj - #suffix) end
    return obj
  end)

  local function integral(value)
    return type(value) == "boolean" or P.ints.isint(value)
  end

  local function translation_key(key)
    local raw = P.payload(key)
    if integral(raw) then return key end
    if type(raw) ~= "string" then fail("TypeError", "keys in translate table must be strings or integers") end
    if P.length(raw) ~= 1 then fail("ValueError", "string keys in translate table must be of length 1") end
    return utf8.codepoint(raw, 1, 1, true)
  end

  function P.str_maketrans(args, kw)
    if #kw ~= 0 or #args < 1 or #args > 3 then P.bad_call(args, kw, 1, 3) end
    local result = P.dict()
    if #args == 1 then
      local mapping = args[1]
      if kind(mapping) ~= "dict" then fail("TypeError", "if you give only one argument to maketrans it must be a dict") end
      for _, key in ipairs(mapping.keys) do
        P.set(result, translation_key(key), P.stored(mapping, key))
      end
      return result
    end
    local source, target = text(args[1]), text(args[2])
    local delete = args[3] == nil and "" or text(args[3])
    if P.length(source) ~= P.length(target) then fail("ValueError", "the first two maketrans arguments must have equal length") end
    local pos = 1
    for _, code in utf8.codes(source, true) do
      P.set(result, code, utf8.codepoint(target, pos, pos, true))
      pos = utf8.offset(target, 2, pos)
    end
    for _, code in utf8.codes(delete, true) do P.set(result, code, N) end
    return result
  end

  local function mapped_char(lookup, mapping, code)
    local ok, value = pcall(lookup, mapping, code)
    if not ok then
      if not P.is_exception(value) or not P.matches(value, P.builtins.LookupError) then error(value, 0) end
      return utf8.char(code)
    end
    if value == nil then return utf8.char(code) end
    value = P.payload(value)
    if value == N or type(value) == "string" then return value end
    if not integral(value) then fail("TypeError", "character mapping must return integer, None or str") end
    local point = P.clip_index(P.integer(value))
    if point < 0 or point > 0x10ffff then fail("ValueError", "character mapping must be in range(0x110000)") end
    return utf8.char(point)
  end

  methods.string.translate = fixed(1, 1, function(obj, mapping)
    local lookup = kind(mapping) == "dict" and P.lookup or P.get
    local out, deleting = {}, false
    -- CPython caches ASCII lookups until a replacement needs the general
    -- path. Custom mappings observe the retry at that transition and after
    -- a run of deletions on the general path.
    local cache = unicode.methods.isascii(obj) and {}
    for _, code in utf8.codes(obj, true) do
      local value = cache and cache[code] or mapped_char(lookup, mapping, code)
      if cache then
        if value == N or (#value == 1 and value:byte() < 128) then
          cache[code] = value
        else
          cache = nil
          value = mapped_char(lookup, mapping, code)
        end
      elseif deleting and value ~= N then
        value = mapped_char(lookup, mapping, code)
      end
      deleting = not cache and value == N
      if value ~= N then out[#out + 1] = value end
    end
    return table.concat(out)
  end)
end

return M
