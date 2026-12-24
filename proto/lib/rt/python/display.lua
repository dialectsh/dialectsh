-- SPDX-License-Identifier: MIT
-- Provide representation and formatting for Python builtins and compiled strings.
local numeric_ascii = R.need("python/unicode").numeric_ascii
local printable = R.need("python/unicode").printable
local M = {}

local function unknown_code(code, name)
  return "Unknown format code '" .. code .. "' for object of type '" .. name .. "'"
end

function M.install(P)
  local kind, integer, fail = P.kind, P.integer, P.fail
  local N, B = P.none, P.builtins
  local I = P.ints

  local function float_text(v)
    if v ~= v then return "nan" end
    if v == math.huge then return "inf" end
    if v == -math.huge then return "-inf" end
    if v == 0 then return 1 / v < 0 and "-0.0" or "0.0" end
    local magnitude = math.abs(v)
    local power_of_two = string.format("%a", magnitude):match("^0x1p") ~= nil
    local digits, shift
    for precision = 1, 17 do
      local text = string.format("%." .. (precision - 1) .. "e", magnitude)
      local first, rest, exponent = text:match("^(%d)%.?(%d*)e([+-]%d+)$")
      digits, shift = first .. rest, tonumber(exponent)
      local rounded = tonumber(text)
      if rounded == magnitude then break end
      -- At a power of two the rounding interval above is wider. The
      -- next decimal can round-trip even when the nearest one fell short.
      if power_of_two and rounded < magnitude then
        local next_digits = tostring(tonumber(digits) + 1)
        if tonumber(next_digits .. "e" .. (shift - precision + 1)) == magnitude then
          shift = shift + #next_digits - precision
          digits = next_digits:gsub("0+$", "")
          break
        end
      end
    end
    local sign = v < 0 and "-" or ""
    if shift < -4 or shift >= 16 then
      local fraction = #digits > 1 and "." .. digits:sub(2) or ""
      return sign .. digits:sub(1, 1) .. fraction .. string.format("e%+03d", shift)
    end
    local point = shift + 1
    if point < 1 then
      return sign .. "0." .. string.rep("0", -point) .. digits
    end
    if point >= #digits then
      return sign .. digits .. string.rep("0", point - #digits) .. ".0"
    end
    return sign .. digits:sub(1, point) .. "." .. digits:sub(point + 1)
  end

  local function quote(v)
    local mark = "'"
    if v:find("'", 1, true) and not v:find('"', 1, true) then mark = '"' end
    local parts = {mark}
    for _, code in utf8.codes(v, true) do
      local c = utf8.char(code)
      if c == mark or c == "\\" then c = "\\" .. c
      elseif code == 9 then c = "\\t"
      elseif code == 10 then c = "\\n"
      elseif code == 13 then c = "\\r"
      elseif not printable(code) then
        local form = code < 256 and "\\x%02x" or (code < 65536 and "\\u%04x" or "\\U%08x")
        c = string.format(form, code)
      end
      parts[#parts + 1] = c
    end
    parts[#parts + 1] = mark
    return table.concat(parts)
  end

  local function special_text(v, name, args, preserve)
    local method = P.special(v, name)
    if method == nil then return nil end
    local text = P.call(method, args or {}, {})
    local raw = P.payload(text)
    if type(raw) ~= "string" then fail("TypeError", name == "__format__" and "__format__ must return a str, not " .. P.type_name(text)
      or name .. " returned non-string (type " .. P.type_name(text) .. ")") end
    return preserve and text or raw
  end

  -- Object ids are local to this run. Repr must never disclose a Lua address.
  local identities = setmetatable({}, {__mode = "k"})
  local floats, neg_zero = {}, {}
  function P.object_id(obj)
    local ids = identities
    if type(obj) == "number" and math.type(obj) == "float" then
      ids = floats
      if obj ~= obj then obj = string.pack("d", obj)
      elseif obj == 0 and 1 / obj < 0 then obj = neg_zero end
    end
    if not ids[obj] then
      P.identity.counter = P.identity.counter + 1
      ids[obj] = P.identity.counter
    end
    return ids[obj]
  end
  local function serial(obj)
    return string.format("0x%x", P.object_id(obj))
  end

  function P.default_repr(v)
    local cls = P.typeof(v)
    local module = cls.namespace and P.payload(cls.namespace.__module__)
    local prefix = type(module) == "string" and module ~= "builtins" and module .. "." or ""
    return "<" .. prefix .. P.payload(cls.qualname or cls.name) .. " object at " .. serial(v) .. ">"
  end

  local repr_stacks = setmetatable({}, {__mode = "k"})
  local function repr_active()
    local thread = coroutine.running()
    local state = repr_stacks[thread]
    if not state then
      state = {}
      repr_stacks[thread] = state
    end
    return state
  end

  local render
  local function collection(v, active, left, right, recursive)
    if active[v] then return recursive end
    active[v] = true
    local ok, out = pcall(function()
      local tag = kind(v)
      local parts = {}
      local i = 1
      while true do
        if tag == "dict" then
          local keys = v.keys
          if i > #keys then break end
          local key = keys[i]
          local val = P.stored(v, key)
          if val ~= nil then
            parts[#parts + 1] = render(key, true, active) .. ": " .. render(val, true, active)
          end
        elseif tag == "set" or tag == "frozenset" then
          local keys = v.keys
          if i > #keys then break end
          parts[#parts + 1] = render(keys[i], true, active)
        else
          if i > v.n then break end
          parts[#parts + 1] = render(v.data[i], true, active)
        end
        i = i + 1
      end
      local tail = tag == "tuple" and v.n == 1 and "," or ""
      return left .. table.concat(parts, ", ") .. tail .. right
    end)
    active[v] = nil
    if not ok then error(out, 0) end
    return out
  end

  local function render_class(v, repr, preserve)
    if v.meta and v.meta ~= B.type then
      local text
      if not repr then text = special_text(v, "__str__", nil, preserve) end
      if text == nil then text = special_text(v, "__repr__", nil, preserve) end
      if text ~= nil then return text end
    end
    local module = v.namespace.__module__
    local prefix = type(module) == "string" and module ~= "builtins" and module .. "." or ""
    return "<class '" .. prefix .. P.payload(v.qualname) .. "'>"
  end

  local function render_view(v, active)
    if active[v] then return "..." end
    active[v] = true
    local ok, out = pcall(function()
      local items = {}
      for item in P.iter(v) do items[#items + 1] = item end
      return (v.ordered and "odict_" or "dict_") .. v.view .. "(" .. render(P.list(items), true, active) .. ")"
    end)
    active[v] = nil
    if not ok then error(out, 0) end
    return out
  end

  function P.set_subclass_repr(v,active)
    local raw=v.storage
    active=active or {}
    if active[raw] then return v.cls.name .. "(...)" end
    if raw.n == 0 then return v.cls.name .. "()" end
    return v.cls.name .. "(" .. collection(raw, active, "{", "}", v.cls.name .. "(...)") .. ")"
  end

  local function render_instance(v, repr, active, preserve)
    if not repr and P.special_raw(v, "__str__") ~= B.object.namespace.__str__ then
      local text = special_text(v, "__str__", nil, preserve)
      if text ~= nil then return text end
    end
    local slot = P.special_raw(v, "__repr__")
    if kind(slot) == "native" and slot.storage_repr then
      local raw = v.storage
      local rtag = kind(raw)
      if rtag == "bytearray" then return P.bytes_repr(raw, v.cls.name) end
      if rtag == "set" or rtag == "frozenset" then
        return P.set_subclass_repr(v,active)
      end
      return render(raw, true, active)
    end
    if slot == B.object.namespace.__repr__ then return P.default_repr(v) end
    return special_text(v, "__repr__", nil, preserve)
  end

  render = function(v, repr, active, preserve)
    local tag = kind(v)
    if v == N then return "None" end
    if v == P.notimpl then return "NotImplemented" end
    if tag == "generator" then
      local name = P.payload(v.qualname or v.name or "<genexpr>")
      return "<generator object " .. name .. " at " .. serial(v) .. ">"
    end
    if tag == "ellipsis" then return "Ellipsis" end
    if tag == "union" or tag == "alias" then return P.typeexpr_repr(v, render, active) end
    if tag == "native" and v.module then return "<class '" .. v.module .. "." .. v.name .. "'>" end
    if tag == "boolean" then return v and "True" or "False" end
    if tag == "number" then
      if type(v) == "table" then return (I.negative(v) and "-" or "") .. I.digits(v, 10) end
      return math.type(v) == "integer" and tostring(v) or float_text(v)
    end
    if tag == "string" then return repr and quote(v) or v end
    if P.byte_kind(tag) then return P.bytes_repr(v) end
    if tag == "class" then return render_class(v, repr, preserve) end
    if tag == "native" and v.receiver ~= nil then
      local owner = P.typeof(v.receiver).name
      return "<built-in method " .. v.method .. " of " .. owner .. " object at " .. serial(v.receiver) .. ">"
    end
    if tag == "bound" and kind(v.fn) == "function" then
      return "<bound method " .. (v.fn.qualname or v.fn.name or "?") .. " of " .. render(v.receiver, true, active) .. ">"
    end
    if tag == "type" or (tag == "native" and v.name) then
      return "<class '" .. v.name .. "'>"
    end
    if tag == "range" then
      local args = {P.show(v.start), P.show(v.stop)}
      if v.step ~= 1 then args[3] = P.show(v.step) end
      return "range(" .. table.concat(args, ", ") .. ")"
    end
    if tag == "slice" then return "slice" .. render(P.slice_parts(v), true, active) end
    if tag == "list" then return collection(v, active, "[", "]", "[...]") end
    if tag == "tuple" then return collection(v, active, "(", ")", "(...)") end
    if tag == "dict" then return collection(v, active, "{", "}", "{...}") end
    if tag == "view" then return render_view(v, active) end
    if tag == "frozenset" then
      if active[v] then return "frozenset(...)" end
      if v.n == 0 then return "frozenset()" end
      return "frozenset(" .. collection(v, active, "{", "}", "frozenset(...)") .. ")"
    end
    if tag == "set" then
      if v.n == 0 then return "set()" end
      return collection(v, active, "{", "}", "set(...)")
    end
    if tag == "instance" then return render_instance(v, repr, active, preserve) end
    return "<" .. (tag or "object") .. ">"
  end

  -- Python-level str/repr retain a returned str subclass. Internal
  -- rendering (collection members, output streams) needs plain Lua text.
  function P.str_object(v) return render(v, false, repr_active(), true) end
  function P.repr_object(v) return render(v, true, repr_active(), true) end
  function P.show(v) return render(v, false, repr_active()) end
  function P.repr(v) return render(v, true, repr_active()) end

  local function ascii_text(text)
    local parts = {}
    for _, code in utf8.codes(text, true) do
      if code < 128 then parts[#parts + 1] = utf8.char(code)
      else
        local form = code < 256 and "\\x%02x" or (code < 65536 and "\\u%04x" or "\\U%08x")
        parts[#parts + 1] = string.format(form, code)
      end
    end
    return table.concat(parts)
  end

  function P.ascii_object(value)
    local result = P.repr_object(value)
    local text = P.payload(result)
    if not text:find("[\128-\255]") then return result end
    return ascii_text(text)
  end

  local function format_parts(spec)
    local explicit_fill = true
    local fill, align, rest = spec:match("^([%z\1-\127\194-\244][\128-\191]*)([<>=^])(.*)$")
    if align == nil then
      align, rest = spec:match("^([<>=^])(.*)$")
      fill, explicit_fill = " ", false
    end
    rest = rest or spec
    local sign, normalize, alternate, zero, width, grouping, precision, typ =
      rest:match("^([ +%-]?)(z?)(#?)(0?)(%d*)([,_]?)(%.?%d*)([a-zA-Z%%]?)$")
    if not sign or (precision ~= "" and not precision:match("^%.%d+$")) then
      fail("ValueError", "Invalid format specifier")
    end
    local count = tonumber(width) or 0
    if math.type(count) ~= "integer" then fail("ValueError", "Too many decimal digits in format string") end
    if count > 0x7fffffff then fail("MemoryError") end
    local prec
    if precision ~= "" then
      prec = tonumber(precision:sub(2))
      if math.type(prec) ~= "integer" then fail("ValueError", "Too many decimal digits in format string") end
    end
    if grouping ~= "" and (typ == "n" or typ == "c" or (grouping == "," and typ:match("[boxX]"))) then
      fail("ValueError", "invalid grouping option")
    end
    return fill, align, sign, alternate, zero, count, prec, typ, grouping, normalize, explicit_fill
  end

  P.format_parts = format_parts

  local function bigint_decimal(q)
    if I.cmp(q, 0) == 0 then return "0" end
    local parts = {}
    while I.cmp(q, 0) > 0 do
      local next_q, r = I.divmod(q, 1000000000)
      parts[#parts + 1] = I.cmp(next_q, 0) == 0 and tostring(r) or string.format("%09d", r)
      q = next_q
    end
    for i = 1, #parts // 2 do
      local j = #parts - i + 1
      parts[i], parts[j] = parts[j], parts[i]
    end
    return table.concat(parts)
  end

  local function format_high_precision(magnitude, precision, actual, alternate)
    if magnitude ~= magnitude then return "nan" end
    if magnitude == math.huge then return "inf" end
    if precision > 100000 then fail("MemoryError") end
    if magnitude == 0 then
      if actual == "f" then return "0." .. string.rep("0", precision) end
      if actual == "e" then return "0." .. string.rep("0", precision) .. "e+00" end
      if alternate == "#" then return "0." .. string.rep("0", math.max(0, precision - 1)) end
      return "0"
    end
    local bits = string.unpack("I8", string.pack("d", magnitude))
    local exp_bits = (bits >> 52) & 0x7ff
    local frac = bits & 0xfffffffffffff
    local mant, exp2
    if exp_bits == 0 then
      mant, exp2 = frac, -1074
    else
      mant, exp2 = (1 << 52) | frac, exp_bits - 1075
    end
    local function scaled(k)
      local num, den = mant, 1
      if exp2 >= 0 then num = I.shift(num, exp2, true) else den = I.shift(1, -exp2, true) end
      if k >= 0 then num = I.mul(num, I.pow(10, k)) else den = I.mul(den, I.pow(10, -k)) end
      local q, r = I.divmod(num, den)
      local cmp = I.cmp(I.shift(r, 1, true), den)
      if cmp > 0 or (cmp == 0 and I.bitwise("BitAnd", q, 1) ~= 0) then q = I.add(q, 1) end
      return bigint_decimal(q)
    end
    if actual == "f" then
      local digits = scaled(precision)
      if #digits <= precision then digits = string.rep("0", precision + 1 - #digits) .. digits end
      local split = #digits - precision
      return digits:sub(1, split) .. "." .. digits:sub(split + 1)
    end
    local exp10 = math.floor(math.log(magnitude, 10))
    local sig = actual == "e" and (precision + 1) or math.max(1, precision)
    local digits = scaled(sig - 1 - exp10)
    if #digits > sig then
      exp10 = exp10 + 1
      digits = scaled(sig - 1 - exp10)
    elseif #digits < sig then
      exp10 = exp10 - 1
      digits = scaled(sig - 1 - exp10)
    end
    if actual == "e" or exp10 < -4 or exp10 >= sig then
      local frac = digits:sub(2)
      if actual == "g" and alternate ~= "#" then frac = frac:gsub("0+$", "") end
      local dot = (frac ~= "" or alternate == "#") and ("." .. frac) or ""
      return digits:sub(1, 1) .. dot .. string.format("e%+03d", exp10)
    end
    local point = exp10 + 1
    local text
    if point <= 0 then
      text = "0." .. string.rep("0", -point) .. digits
    elseif point >= #digits then
      text = digits .. string.rep("0", point - #digits) .. (alternate == "#" and "." or "")
    else
      text = digits:sub(1, point) .. "." .. digits:sub(point + 1)
    end
    if alternate ~= "#" and text:find("%.") then text = text:gsub("0+$", ""):gsub("%.$", "") end
    return text
  end

  local function number_format(v, sign, alternate, precision, typ)
    if typ == "c" then
      if not I.isint(v) or precision or sign ~= "" or alternate ~= "" then fail("ValueError", "invalid character format") end
      if I.cmp(v, 0) < 0 or I.cmp(v, 0x10ffff) > 0 then fail("OverflowError", "%c arg not in range(0x110000)") end
      return "", utf8.char(v)
    end
    if typ == "n" then typ = I.isint(v) and "d" or "g" end
    local implicit = typ == ""
    local negative = I.negative(v) or (v == 0 and 1 / v < 0)
    local prefix = negative and "-" or (sign == "-" and "" or sign)
    if typ == "" then
      if precision == nil then
        local text = P.show(v)
        if alternate == "#" and not I.isint(v) then text = text:gsub("^(%-?%d+)(e)", "%1.%2") end
        return prefix, negative and text:sub(2) or text
      end
      if I.isint(v) then fail("ValueError", "Precision not allowed in integer format specifier") end
      typ = "g"
    end
    local bases = {b=2, o=8, d=10, x=16, X=16}
    local base = bases[typ]
    if base then
      if not I.isint(v) then fail("ValueError", unknown_code(typ, "float")) end
      if precision ~= nil then fail("ValueError", "Precision not allowed in integer format specifier") end
      if alternate == "#" and typ ~= "d" then prefix = prefix .. "0" .. typ end
      return prefix, I.digits(v, base, typ == "X")
    end
    local actual = typ == "%" and "f" or typ:lower()
    if actual ~= "e" and actual ~= "f" and actual ~= "g" then
      local name = I.isint(v) and "int" or "float"
      fail("ValueError", unknown_code(typ, name))
    end
    local magnitude = math.abs(I.float(v))
    if typ == "%" then magnitude = magnitude * 100 end
    local text
    if precision and precision > 99 then
      text = format_high_precision(magnitude, precision, actual, alternate)
    else
      local form = "%" .. alternate .. "." .. (precision or 6) .. actual
      text = string.format(form, magnitude)
    end
    if implicit and precision and text:match("^%d") and not text:find("e") then
      local count = #text:match("^%d+")
      if count >= math.max(1, precision) and not text:match("^0%.%d") then
        local places = math.max(0, precision - 1)
        if places > 99 then
          text = format_high_precision(magnitude, places, "e", alternate)
        else
          text = string.format("%" .. alternate .. "." .. places .. "e", magnitude)
        end
        if alternate ~= "#" then text = text:gsub("(%.%d-)0+e", "%1e"):gsub("%.e", "e") end
      elseif text:match("^%d+$") then
        text = text .. ".0"
      end
    end
    if typ ~= typ:lower() then text = text:upper() end
    if typ == "%" then text = text .. "%" end
    return prefix, text
  end

  -- Group only the integer part of a decimal value. With sign-aware
  -- zero padding the inserted zeros count toward each group too.
  local function group(text, separator, size, width)
    local digits, tail = text:match("^(%d+)(.*)$")
    if size == 4 then digits, tail = text, "" end
    if not digits then return text end
    local target = width - #tail
    if target > 0 then
      local needed = target - (target - 1) // (size + 1)
      if needed > #digits then digits = string.rep("0", needed - #digits) .. digits end
    end
    local first = (#digits - 1) % size + 1
    local parts = {digits:sub(1, first)}
    for i = first + 1, #digits, size do parts[#parts+1] = digits:sub(i, i + size - 1) end
    return table.concat(parts, separator) .. tail
  end

  P.join_strings = table.concat

  -- Conversion codes are byte values. -1 means no conversion.
  function P.convert_field(v, conversion)
    if conversion == string.byte("s") then v = P.str_object(v)
    elseif conversion == string.byte("r") then v = P.repr_object(v)
    elseif conversion == string.byte("a") then v = ascii_text(P.repr(v)) end
    return v
  end

  function P.format(v, conversion, spec, preserve)
    if conversion == -1 and math.type(v) == "integer" then
      if spec == "" or spec == "d" then return tostring(v) end
      if type(spec) == "string" then
        local width = spec:match("^0(%d%d?)d?$")
        if width then
          local text = tostring(v)
          local padding = tonumber(width) - #text
          if padding <= 0 then return text end
          local zeros = ("0"):rep(padding)
          if v < 0 then return "-" .. zeros .. text:sub(2) end
          return zeros .. text
        end
      end
    end
    local raw_spec = P.payload(spec)
    if type(raw_spec) ~= "string" then fail("TypeError", P.must_be("format() argument 2", "str", spec)) end
    if conversion ~= -1 then v = P.convert_field(v, conversion) end
    local custom = special_text(v, "__format__", {spec}, preserve)
    if custom ~= nil then return custom end
    if raw_spec == "" then return P.show(v) end
    v = P.payload(v)

    local fill, align, sign, alternate, zero, width, precision, typ, grouping, normalize, explicit_fill = format_parts(raw_spec)
    local tag = kind(v)
    local prefix, text
    if tag == "number" or tag == "boolean" then
      prefix, text = number_format(tag == "boolean" and integer(v) or v, sign, alternate, precision, typ)
      if align == nil then align = zero == "0" and "=" or ">" end
      if normalize == "z" then
        if typ == "c" or ((tag == "boolean" or I.isint(v)) and not typ:match("[eEfFgG%%]")) then
          fail("ValueError",
            "Negative zero coercion (z) not allowed in format specifier with integer presentation type")
        end
        if prefix == "-" and text:match("^0%.?0*[eE%%]?[%+%-]?0*$") then prefix = sign == "-" and "" or sign end
      end
      if grouping ~= "" then
        local size = typ:match("[boxX]") and 4 or 3
        local pad = align == "=" and (zero == "0" or fill == "0")
        text = group(text, grouping, size, pad and width - #prefix or 0)
      end
    elseif tag == "string" then
      if grouping ~= "" then fail("ValueError", "Cannot specify '" .. grouping .. "' with 's'.") end
      if typ ~= "" and typ ~= "s" then fail("ValueError", unknown_code(typ, "str")) end
      local refused = sign == " " and "Space" or sign ~= "" and "Sign" or normalize ~= "" and "Negative zero coercion (z)"
        or alternate ~= "" and "Alternate form (#)" or align == "=" and "'=' alignment"
      if refused then
        fail("ValueError", refused .. " not allowed in string format specifier")
      end
      align, prefix, text = align or "<", "", v
      if precision and precision <= #text then
        local limit = utf8.offset(text, precision + 1)
        if limit then text = text:sub(1, limit - 1) end
      end
    else
      fail("TypeError", "unsupported format string passed to " .. P.type_name(v) .. ".__format__")
    end
    if zero == "0" and not explicit_fill then fill = "0" end
    local pad = math.max(0, width - #prefix - utf8.len(text, 1, -1, true))
    if align == "<" then return prefix .. text .. string.rep(fill, pad) end
    if align == "=" then return prefix .. string.rep(fill, pad) .. text end
    if align == "^" then
      local half = pad // 2
      return string.rep(fill, half) .. prefix .. text .. string.rep(fill, pad - half)
    end
    return string.rep(fill, pad) .. prefix .. text
  end

  -- what follows the exclamation mark at pos is not one of s, r and a
  local function conversion_error(template, pos)
    local word = template:match("^[^:}]*", pos + 1)
    if pos + #word >= #template then return "expected '}' before end of string" end
    if word == "" then return "end of string while looking for conversion specifier" end
    return "Unknown conversion specifier " .. word
  end

  local function field_number(key)
    local digits = numeric_ascii(key)
    if not digits or not digits:match("^%d+$") then return nil end
    local n = tonumber(digits)
    if math.type(n) ~= "integer" then fail("ValueError", "Too many decimal digits in format string") end
    return n
  end

  -- Brackets consume all text up to the next closing bracket. A colon,
  -- brace, dot or exclamation mark there is part of the key.
  local function resolve_field(template, start, argument)
    local last = template:find("[{}!:%.%[]", start)
    if not last then
      fail("ValueError", start > #template and "Single '{' encountered in format string" or "expected '}' before end of string")
    end
    local value = argument(template:sub(start, last-1))
    while last <= #template do
      local c = template:sub(last, last)
      if c == "[" then
        local stop = template:find("]", last+1, true)
        if not stop or stop == last+1 then fail("ValueError", "invalid item field") end
        local key = template:sub(last+1, stop-1)
        value = P.get(value, field_number(key) or key)
        last = stop+1
      elseif c == "." then
        local stop = template:find("[{}!:%.%[]", last+1)
        if not stop or stop == last+1 then fail("ValueError", "empty attribute") end
        value = P.attr(value, template:sub(last+1, stop-1))
        last = stop
      elseif c == "!" or c == ":" or c == "}" then
        return value, last
      else
        fail("ValueError", "invalid field")
      end
    end
    fail("ValueError", "missing closing brace")
  end

  -- The field counter is shared by the outer template and nested specifications.
  -- Resolve field names as arguments, never as source expressions.
  function P.str_format(template, args, kw, mapping)
    local keywords, numbering, index = {}, nil, 0
    for _, pair in ipairs(kw) do keywords[pair[1]] = pair[2] end
    local function argument(key)
      local pos = field_number(key)
      if key ~= "" and not pos then
        if mapping ~= nil then return P.get(mapping, key) end
        if keywords[key] == nil then fail("KeyError", key) end
        return keywords[key]
      end
      if mapping ~= nil then fail("ValueError", "Format string contains positional fields") end
      local auto = key == ""
      if numbering ~= nil and numbering ~= auto then
        local first, second = "automatic field numbering", "manual field specification"
        if auto then first, second = second, first end
        fail("ValueError", "cannot switch from " .. first .. " to " .. second)
      end
      numbering = auto
      local i = auto and index or pos
      if auto then index = index + 1 end
      if i >= #args then fail("IndexError", "Replacement index " .. i .. " out of range for positional args tuple") end
      return args[i + 1]
    end
    local pos = 1
    local function expand(depth)
      local out = {}
      while pos <= #template do
        local mark = template:find("[{}]", pos) or (#template + 1)
        out[#out + 1] = template:sub(pos, mark - 1)
        pos = mark + 1
        if mark > #template then break end
        local brace = template:sub(mark, mark)
        if depth > 0 and brace == "}" then return table.concat(out) end
        if depth == 0 and template:sub(pos, pos) == brace then
          out[#out + 1] = brace
          pos = pos + 1
        elseif brace == "}" then
          fail("ValueError", "Single '}' encountered in format string")
        else
          if depth > 1 then fail("ValueError", "format fields nested too deeply") end
          local value, conv = nil, -1
          value, pos = resolve_field(template, pos, argument)
          if template:sub(pos, pos) == "!" then
            local c = template:sub(pos + 1, pos + 1)
            if not c:match("^[sra]$") then fail("ValueError", conversion_error(template, pos)) end
            conv = c:byte()
            pos = pos + 2
          end
          local delimiter = template:sub(pos, pos)
          pos = pos + 1
          if delimiter ~= "}" and delimiter ~= ":" then fail("ValueError", "expected ':' after conversion specifier") end
          local spec = delimiter == ":" and expand(depth + 1) or ""
          out[#out + 1] = P.format(value, conv, spec)
        end
      end
      if depth > 0 then fail("ValueError", "missing closing brace") end
      return table.concat(out)
    end
    return expand(0)
  end

  P.builtins.print = P.native(function(args, kw)
    local file, flush
    local sep, ending = " ", "\n"
    for _, pair in ipairs(kw) do
      local name, value = pair[1], pair[2]
      if name == "sep" or name == "end" then
        if value ~= N then
          local raw = P.payload(value)
          if type(raw) ~= "string" then fail("TypeError", P.must_be(name, "None or a string", value)) end
          if name == "sep" then sep = raw else ending = raw end
        end
      elseif name == "file" and value ~= N then
        file = value
      elseif name == "flush" then
        flush = P.truth(value)
      elseif name ~= "file" then
        fail("TypeError", "print() got an unexpected keyword argument " .. P.repr(name))
      end
    end
    file = file or (P.sys and P.lookup(P.sys, "stdout"))
    if file == N then return N end
    local function write(s)
      if file == nil then return P.write(s) end
      P.call(P.attr(file, "write"), {s}, {})
    end
    for i, value in ipairs(args) do
      if i > 1 then write(sep) end
      write(P.show(value))
    end
    write(ending)
    if flush and file then P.call(P.attr(file, "flush"), {}, {}) end
    return N
  end)
end

return M
