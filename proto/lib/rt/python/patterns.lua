-- SPDX-License-Identifier: MIT
-- Runtime protocol checks for structural patterns. A missing key or attribute
-- signals a failed match. Other exceptions from user callbacks propagate.
local M = {}

function M.install(P)
  local B, kind, fail = P.builtins, P.kind, P.fail

  -- Iterability alone does not qualify a type. Inspect native storage only
  -- to identify the family, then dispatch hooks on the original subject.
  function P.match_sequence(subject, count, starred)
    local tag = kind(P.payload(subject))
    if tag ~= "list" and tag ~= "tuple" and tag ~= "range" and not P.is_memoryview(subject) then return false end
    if starred then return count == 1 or P.length(subject) >= count-1 end
    return P.length(subject) == count
  end

  function P.match_mapping(subject, count)
    if kind(P.payload(subject)) ~= "dict" and not P.mapping_data(subject) then return false end
    return count == 0 or P.length(subject) >= count
  end

  function P.match_keys(subject, keys)
    -- The mapping can inspect or keep the default passed to get(). Supply
    -- an ordinary, fresh Python object rather than an internal marker.
    local get = P.attr(subject, "get")
    local missing, seen, values = P.instance(B.object), P.dict(), {}
    for i, key in ipairs(keys) do
      if P.has(seen, key) then fail("ValueError", "mapping pattern checks duplicate key") end
      P.set(seen, key, true)
      local value = P.call(get, {key, missing}, {})
      if value == missing then return nil end
      values[i] = value
    end
    return values
  end

  function P.match_rest(subject, keys)
    local rest = P.dict()
    P.update(rest, subject)
    for _, key in ipairs(keys) do P.delete(rest, key) end
    return rest
  end

  -- Some native classes accept one positional pattern against the instance
  -- itself. A subclass can override this by declaring __match_args__.
  local function matches_self(cls)
    local base = cls.layout or cls
    return base == B.bool or base == B.int or base == B.float or base == B.str
      or base == B.bytes or base == B.bytearray
      or base == B.list or base == B.tuple or base == B.dict or base == B.set or base == B.frozenset
  end

  local missing = {}
  local function attribute(obj, name)
    return P.call(B.getattr, {obj, name, missing}, {})
  end

  -- Class patterns fetch all attributes in order before testing the first
  -- subpattern. AttributeError (including from a descriptor) means no match.
  function P.match_class(subject, cls, count, keywords)
    if not P.is_type(cls) then fail("TypeError", "called match pattern must be a type") end
    if not P.call(B.isinstance, {subject, cls}, {}) then return nil end
    local attrs, seen = {}, {}
    local function read(name)
      if seen[name] then fail("TypeError", "multiple sub-patterns for attribute '" .. name .. "'") end
      seen[name] = true
      local value = attribute(subject, name)
      if value == missing then return false end
      attrs[#attrs+1] = value
      return true
    end
    if count > 0 then
      local args = attribute(cls, "__match_args__")
      if args ~= missing and kind(args) ~= "tuple" then fail("TypeError", "__match_args__ must be a tuple") end
      local itself = args == missing and matches_self(cls)
      local limit = itself and 1 or args.n or 0
      if count > limit then fail("TypeError", "too many positional sub-patterns") end
      if itself then
        attrs[1] = subject
      else
        for i = 1, count do
          local name = args.data[i]
          if type(name) ~= "string" then fail("TypeError", "__match_args__ elements must be strings") end
          if not read(name) then return nil end
        end
      end
    end
    for _, name in ipairs(keywords) do
      if not read(name) then return nil end
    end
    return attrs
  end
end

return M
