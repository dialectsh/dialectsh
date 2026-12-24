-- SPDX-License-Identifier: MIT
-- Install ASCII transformations and search for bytes and bytearray. Patterns for
-- classification are fixed here. All user-supplied separators are literal.
local literal_search = R.need("python/literal_search")
local M = {}
local whitespace = " \t\r\n\v\f"
local function title(raw)
  return (raw:gsub("[A-Za-z]+", function(word)
    return word:sub(1, 1):upper() .. word:sub(2):lower()
  end))
end

function M.install(P)
  local kind, fail, N = P.kind, P.fail, P.none
  local bind_slots = P.bind_slots
  local buffer = P.buffer
  local methods = P.method_tables.bytes
  local function register_fixed(name, low, high, fn)
    methods[name] = P.fixed_method(low, high, fn)
  end
  local function result(obj, raw)
    if obj.tag == "bytes" and obj.raw == raw then return obj end
    return P[obj.tag](raw)
  end

  -- A start beyond the last byte also prevents an empty match. An end
  -- beyond the last byte, in contrast, is clipped to the end of the string.
  local function segment(obj, start, stop)
    start = (start == nil or start == N) and 0 or P.clip_index(P.wide_index(start))
    if stop ~= nil and stop ~= N then stop = P.clip_index(P.wide_index(stop)) else stop = #obj.raw end
    local n = #obj.raw
    if start < 0 then start = math.max(0, start + n) end
    if stop < 0 then stop = math.max(0, stop + n) end
    stop = math.min(n, stop)
    if start <= stop then return obj.raw:sub(start + 1, stop), start end
  end

  for _, name in ipairs({"find", "rfind", "index", "rindex", "count"}) do
    register_fixed(name, 1, 3, function(obj, value, start, stop)
      local needle = P.byte_needle(value)
      local raw, offset = segment(obj, start, stop)
      if name == "count" then
        if not raw then return 0 end
        if #needle == 0 then return #raw + 1 end
        return literal_search.count_nonempty(raw, needle)
      end
      local pos = raw and literal_search.locate(raw, needle, name:sub(1, 1) == "r")
      if pos then return offset + pos - 1 end
      if name == "index" or name == "rindex" then fail("ValueError", "subsection not found") end
      return -1
    end)
  end
  for _, name in ipairs({"startswith", "endswith"}) do
    register_fixed(name, 1, 3, function(obj, value, start, stop)
      local raw = segment(obj, start, stop)
      local suffix = name == "endswith"
      local target = P.payload(value)
      if kind(target) ~= "tuple" then return literal_search.matches_affix(raw, buffer(target), suffix) end
      for _, part in ipairs(target.data) do
        if literal_search.matches_affix(raw, buffer(part), suffix) then return true end
      end
      return false
    end)
  end
  for _, name in ipairs({"removeprefix", "removesuffix"}) do
    register_fixed(name, 1, 1, function(obj, value)
      local part = buffer(value)
      local raw, suffix = obj.raw, name == "removesuffix"
      if literal_search.matches_affix(raw, part, suffix) then
        raw = suffix and raw:sub(1, #raw - #part) or raw:sub(#part + 1)
      end
      return result(obj, raw)
    end)
  end
  for _, name in ipairs({"strip", "lstrip", "rstrip"}) do
    register_fixed(name, 0, 1, function(obj, value)
      local chars = (value == nil or value == N) and whitespace or buffer(value)
      local raw, first, last = obj.raw, 1, #obj.raw
      if name ~= "rstrip" then
        while first <= last and chars:find(raw:sub(first, first), 1, true) do first = first + 1 end
      end
      if name ~= "lstrip" then
        while last >= first and chars:find(raw:sub(last, last), 1, true) do last = last - 1 end
      end
      return result(obj, raw:sub(first, last))
    end)
  end
  register_fixed("join", 1, 1, function(obj, source)
    local parts = {}
    P.extend(parts, P.iter_object(source))
    for i, value in ipairs(parts) do parts[i] = buffer(value, "TypeError") end
    return P[obj.tag](table.concat(parts, obj.raw))
  end)
  register_fixed("replace", 2, 3, function(obj, old, new, limit)
    old, new = buffer(old), buffer(new)
    limit = limit == nil and -1 or P.index(limit)
    local raw, parts, pos = obj.raw, {}, 1
    while limit ~= 0 and pos <= #raw + 1 do
      local first, last = raw:find(old, pos, true)
      if not first then break end
      parts[#parts + 1] = raw:sub(pos, first - 1)
      parts[#parts + 1] = new
      pos = last + 1
      if #old == 0 then
        parts[#parts + 1] = raw:sub(pos, pos)
        pos = pos + 1
      end
      if limit > 0 then limit = limit - 1 end
    end
    parts[#parts + 1] = raw:sub(pos)
    return result(obj, table.concat(parts))
  end)
  for _, name in ipairs({"partition", "rpartition"}) do
    register_fixed(name, 1, 1, function(obj, value)
      local part, raw = buffer(value), obj.raw
      if #part == 0 then fail("ValueError", "empty separator") end
      local reverse = name == "rpartition"
      local pos = (literal_search.locate(raw, part, reverse) or 0) - 1
      local supplied = pos >= 0 and obj.tag == "bytes"
      if pos < 0 then pos, part = reverse and 0 or #raw, "" end
      local make = P[obj.tag]
      return P.tuple({make(raw:sub(1, pos)), supplied and value or make(part), make(raw:sub(pos + #part + 1))})
    end)
  end

  local function split(raw, sep, limit)
    local parts, pos = {}, 1
    if sep then
      if #sep == 0 then fail("ValueError", "empty separator") end
      return literal_search.split(raw, sep, limit)
    end
    while pos <= #raw do
      local first, last = raw:find("[^ \t\r\n\v\f]+", pos)
      if not first then break end
      if #parts == limit then
        parts[#parts + 1] = raw:sub(first)
        break
      end
      parts[#parts + 1] = raw:sub(first, last)
      pos = last + 1
    end
    return parts
  end
  for _, name in ipairs({"split", "rsplit"}) do
    methods[name] = function(obj, args, kw)
      local options = bind_slots(args, kw, 2, {sep=1, maxsplit=2})
      local limit = options[2] == nil and -1 or P.index(options[2])
      local sep
      if options[1] ~= nil and options[1] ~= N then sep = buffer(options[1]) end
      local raw, reverse = obj.raw, name == "rsplit"
      if reverse then
        raw = raw:reverse()
        if sep then sep = sep:reverse() end
      end
      local parts, items = split(raw, sep, limit), {}
      for i, part in ipairs(parts) do
        if reverse then part = part:reverse() end
        items[reverse and #parts - i + 1 or i] = P[obj.tag](part)
      end
      return P.list(items)
    end
  end
  methods.splitlines = function(obj, args, kw)
    local values = bind_slots(args, kw, 1, {keepends=1})
    local keep = values[1] ~= nil and P.truth(values[1])
    local raw, parts, pos = obj.raw, {}, 1
    while pos <= #raw do
      local first = raw:find("[\r\n]", pos)
      if not first then
        parts[#parts + 1] = P[obj.tag](raw:sub(pos))
        break
      end
      local last = raw:sub(first, first + 1) == "\r\n" and first + 1 or first
      parts[#parts + 1] = P[obj.tag](raw:sub(pos, keep and last or first - 1))
      pos = last + 1
    end
    return P.list(parts)
  end

  for name, pattern in pairs({isalpha="A-Za-z", isalnum="A-Za-z0-9", isdigit="0-9", isspace=whitespace}) do
    register_fixed(name, 0, 0, function(obj)
      return #obj.raw > 0 and not obj.raw:find("[^" .. pattern .. "]")
    end)
  end
  register_fixed("isascii", 0, 0, function(obj) return not obj.raw:find("[\128-\255]") end)
  register_fixed("islower", 0, 0, function(obj) return obj.raw:find("[a-z]") ~= nil and not obj.raw:find("[A-Z]") end)
  register_fixed("isupper", 0, 0, function(obj) return obj.raw:find("[A-Z]") ~= nil and not obj.raw:find("[a-z]") end)
  register_fixed("istitle", 0, 0, function(obj) return obj.raw:find("[A-Z]") ~= nil and title(obj.raw) == obj.raw end)
  register_fixed("capitalize", 0, 0, function(obj)
    return P[obj.tag](obj.raw:sub(1, 1):upper() .. obj.raw:sub(2):lower())
  end)
  register_fixed("upper", 0, 0, function(obj) return P[obj.tag](obj.raw:upper()) end)
  register_fixed("lower", 0, 0, function(obj) return P[obj.tag](obj.raw:lower()) end)
  register_fixed("title", 0, 0, function(obj) return P[obj.tag](title(obj.raw)) end)
  register_fixed("swapcase", 0, 0, function(obj)
    return P[obj.tag]((obj.raw:gsub("[A-Za-z]", function(c)
      return c:match("[A-Z]") and c:lower() or c:upper()
    end)))
  end)

  for _, name in ipairs({"ljust", "rjust", "center", "zfill"}) do
    register_fixed(name, 1, name == "zfill" and 1 or 2, function(obj, width, value)
      local width = P.index(width)
      local fill = " "
      if value ~= nil then
        local raw_fill = P.payload(value)
        if not P.byte_kind(kind(raw_fill)) then
          fail("TypeError", "center() argument 2 must be a byte string of length 1, not " .. P.type_name(value))
        end
        fill = raw_fill.raw
      end
      if #fill ~= 1 then
        fail("TypeError", "center() argument 2 must be a byte string of length 1, not " .. P.type_name(value))
      end
      local raw = obj.raw
      if width <= #raw then return result(obj, raw) end
      if width > P.MAX_OUTPUT_BYTES then fail("MemoryError") end
      local pad = width - #raw
      if name == "zfill" then
        local sign = raw:match("^[+-]") or ""
        return P[obj.tag](sign .. string.rep("0", pad) .. raw:sub(#sign + 1))
      end
      local left = P.left_padding(name, pad, width)
      return P[obj.tag](fill:rep(left) .. raw .. fill:rep(pad - left))
    end)
  end
  methods.expandtabs = function(obj, args, kw)
    local values = bind_slots(args, kw, 1, {tabsize=1})
    local width = values[1] == nil and 8 or P.index(values[1])
    if width > P.MAX_TABSIZE or width < P.MIN_TABSIZE then
      fail("OverflowError", "Python int too large to convert to C int")
    end
    local col, out = 0, {}
    for ch in obj.raw:gmatch(".") do
      if ch == "\t" then
        local spaces = width <= 0 and 0 or width - col % width
        out[#out + 1] = string.rep(" ", spaces)
        col = col + spaces
      else
        out[#out + 1] = ch
        col = (ch == "\r" or ch == "\n") and 0 or col + 1
      end
    end
    return P[obj.tag](table.concat(out))
  end
  methods.translate = function(obj, args, kw)
    local values = bind_slots(args, kw, 2, {delete=2})
    local map, delete = values[1], values[2]
    local replacements = {}
    if map ~= N then
      map = buffer(map)
      if #map ~= 256 then fail("ValueError", "translation table must be 256 characters long") end
      for i = 1, 256 do replacements[string.char(i - 1)] = map:sub(i, i) end
    end
    if delete ~= nil then
      for ch in buffer(delete):gmatch(".") do replacements[ch] = "" end
    end
    return result(obj, (obj.raw:gsub(".", replacements)))
  end
  function P.byte_maketrans(args, kw)
    if #kw ~= 0 or #args ~= 2 then P.bad_call(args, kw, 2, 2) end
    local source, target = buffer(args[1]), buffer(args[2])
    if #source ~= #target then fail("ValueError", "maketrans arguments must have same length") end
    local chars = {}
    for i = 1, 256 do chars[i] = string.char(i - 1) end
    for i = 1, #source do chars[source:byte(i) + 1] = target:sub(i, i) end
    return P.bytes(table.concat(chars))
  end
end

return M
