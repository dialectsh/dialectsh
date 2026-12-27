-- SPDX-License-Identifier: MIT
-- Set algebra uses the same lookup and retained key objects as dictionaries.
local M = {}

function M.install(P)
  local kind, B, N, fail = P.kind, P.builtins, P.none, P.fail
  local function concrete(obj)
    local k = kind(obj)
    return k == "set" or k == "frozenset"
  end
  local function view(obj)
    return kind(obj) == "view" and obj.view ~= "values"
  end
  local function setlike(obj)
    return concrete(obj) or view(obj)
  end
  P.setlike = setlike

  local function insert_all(target, source)
    if concrete(source) then
      if source == target then return end
      local i = 1
      while i <= #source.keys do
        local key = source.keys[i]
        P.insert_known(target, key, true, source)
        i = i + 1
      end
    else
      for item in P.iter(source) do P.push(target, item) end
    end
  end

  local function copy(source, frozen)
    local result
    if concrete(source) then
      result = P.dict_copy(source)
    else
      result = P.setof({})
      insert_all(result, source)
    end
    result.tag = frozen and "frozenset" or "set"
    return result
  end

  local function lookup_key(key)
    local payload = P.payload(key)
    if kind(payload) == "set" and (payload == key or P.special_raw(key, "__hash__") == N) then
      return copy(payload, true)
    end
    return key
  end

  function P.set_contains(obj, key, hash_source)
    return P.lookup(obj, lookup_key(key), hash_source) ~= nil
  end

  local function all_in(a, b)
    for value in P.iter(a) do
      if concrete(b) then
        if not P.set_contains(b, value, concrete(a) and a or nil) then return false end
      elseif not P.contains(b, value) then return false end
    end
    return true
  end

  function P.set_compare(op, a, b)
    a, b = P.payload(a), P.payload(b)
    if not setlike(a) or not setlike(b) then return P.notimpl end
    local x, y = P.length(a), P.length(b)
    if op == "Eq" then return x == y and all_in(a, b) end
    if op == "NotEq" then return x ~= y or not all_in(a, b) end
    if op == "Lt" then return x < y and all_in(a, b) end
    if op == "LtE" then return x <= y and all_in(a, b) end
    if op == "Gt" then return x > y and all_in(b, a) end
    return x >= y and all_in(b, a)
  end

  local function intersection(a, b)
    if not setlike(a) then a, b = b, a end
    if setlike(b) then
      -- Keep the object from the smaller operand. For a tie, a dictionary
      -- view wins over a set and the right operand wins between two views.
      if P.length(a) < P.length(b) or (P.length(a) == P.length(b) and view(a) and concrete(b)) then
        a, b = b, a
      end
    end
    local result = P.setof({})
    for value in P.iter(b) do
      if concrete(a) then
        local found, hash = P.lookup(a, value, concrete(b) and b or nil)
        if found then
          P.insert_known(result, value, true, hash and {known_hash=hash} or nil)
          if result.n == a.n then break end
        end
      elseif P.contains(a, value) then
        P.push(result, value)
      end
    end
    return result
  end

  local function items_xor(a, b)
    -- Avoid hashing an item tuple until it must enter the result. In
    -- particular, two equal mappings may contain unhashable values.
    local remaining = P.dict_copy(a.source)
    local result = P.setof({})
    for key in P.iter(b.source) do
      local old = P.lookup(remaining, key, b.source)
      local new = P.stored(b.source, key)
      if old ~= nil and (P.identical(old, new) or P.truth(P.eq(old, new))) then
        P.pop(remaining, key, nil, b.source)
      else
        P.push(result, P.tuple({key, new}))
      end
    end
    for _, key in ipairs(remaining.keys) do
      P.push(result, P.tuple({key, P.stored(remaining, key)}))
    end
    return result
  end

  local function difference(a, b, symmetric)
    -- Filtering the left keys probes the right hashes. For a much larger
    -- left side, copying then removing probes in the opposite direction.
    -- This is observable when key equality is asymmetric.
    local native = concrete(b) or kind(b) == "dict"
    if not symmetric and concrete(a) and native and a.n // 4 <= b.n then
      local kept = P.setof({})
      for key in P.iter(a) do
        if P.lookup(b, key, a) == nil then P.insert_known(kept, key, true, a) end
      end
      return kept
    end
    local result = copy(a, false)
    if symmetric and not concrete(b) then b = copy(b, false) end
    local hash_source = concrete(b) and b or nil
    for key in P.iter(b) do
      local removed = P.pop(result, key, false, hash_source)
      if symmetric and not removed then P.insert_known(result, key, true, hash_source) end
    end
    return result
  end

  local operations = {BitOr="union", BitAnd="intersection", Sub="difference", BitXor="symmetric_difference"}

  local function combine(op, a, b, frozen)
    local result
    if op == "BitOr" then
      result = copy(a, false)
      insert_all(result, b)
    elseif op == "BitAnd" then
      result = intersection(a, b)
    elseif op == "BitXor" and view(a) and view(b) and a.view == "items" and b.view == "items" then
      result = items_xor(a, b)
    else
      result = difference(a, b, op == "BitXor")
    end
    if frozen then result.tag = "frozenset" end
    return result
  end

  function P.set_binary(op, a, b)
    if not operations[op] then return P.notimpl end
    a, b = P.payload(a), P.payload(b)
    if view(a) or view(b) then return combine(op, a, b, false) end
    if concrete(a) and concrete(b) then return combine(op, a, b, kind(a) == "frozenset") end
    return P.notimpl
  end

  local function replace(obj, result)
    P.dict_slots.dense(obj)
    obj.n, obj.keys, obj.data, obj.hashes = result.n, result.keys, result.data, result.hashes
    obj.buckets = result.buckets
    if P.note_release then P.note_release() end
    obj.version = (obj.version or 0) + 1
  end

  local function update(op, obj, other)
    if op == "Sub" and concrete(P.payload(other)) then other = P.payload(other) end
    if op == "BitOr" then
      insert_all(obj, other)
    elseif op == "Sub" and obj ~= other then
      if concrete(other) and other.n // 8 > obj.n then other = intersection(obj, other) end
      for item in P.iter(other) do P.pop(obj, item, false, concrete(other) and other or nil) end
    else
      local result = combine(op, obj, other, false)
      replace(obj, result)
    end
  end
  function P.set_inplace(op, a, b)
    b = P.payload(b)
    if not operations[op] or not concrete(b) then return P.notimpl end
    update(op, a, b)
    return a
  end

  local function check(args, kw, n)
    if #kw ~= 0 or (n and #args ~= n) then P.bad_call(args, kw, n or 0, n) end
  end
  local function disjoint(obj, args, kw)
    if #kw ~= 0 then fail("TypeError", "isdisjoint() takes no keyword arguments") end
    check(args, kw, 1)
    local other = args[1]
    if concrete(obj) and obj == P.payload(other) then return obj.n == 0 end
    if setlike(other) and P.length(obj) < P.length(other) then obj, other = other, obj end
    for item in P.iter(other) do
      if concrete(obj) then
        if P.lookup(obj, item, concrete(other) and other or nil) ~= nil then return false end
      elseif P.contains(obj, item) then
        return false
      end
    end
    return true
  end
  P.view_disjoint = disjoint

  local function add_methods(group, frozen)
    group.isdisjoint = disjoint
    group.copy = function(obj, args, kw)
      check(args, kw, 0)
      if frozen then return obj end
      return copy(obj, false)
    end
    for name, op in pairs({issubset="LtE", issuperset="GtE"}) do
      group[name] = function(obj, args, kw)
        if #kw ~= 0 then fail("TypeError", name.."() takes no keyword arguments") end
        check(args, kw, 1)
        local other = args[1]
        if concrete(P.payload(other)) then other = P.payload(other) end
        if concrete(other) then return P.set_compare(op, obj, other) end
        if op == "LtE" then return intersection(obj, other).n == obj.n end
        for value in P.iter(other) do
          if not P.has(obj, value) then return false end
        end
        return true
      end
    end
    for op, name in pairs(operations) do
      group[name] = function(obj, args, kw)
        check(args, kw, op == "BitXor" and 1 or nil)
        if #args == 0 then return frozen and obj or copy(obj, false) end
        local result = obj
        for i, other in ipairs(args) do
          if concrete(P.payload(other)) then other = P.payload(other) end
          if i > 1 and op == "Sub" then
            update(op, result, other)
          else
            result = combine(op, result, other, frozen)
          end
        end
        return result
      end
      if not frozen then
        group[op == "BitOr" and "update" or name .. "_update"] = function(obj, args, kw)
          check(args, kw, op == "BitXor" and 1 or nil)
          if op == "BitAnd" then
            -- Do not publish a partial intersection if a later iterable fails.
            replace(obj, group.intersection(obj, args, kw))
          else
            for _, other in ipairs(args) do update(op, obj, other) end
          end
          return N
        end
      end
    end
    if frozen then return end
    group.clear = function(obj, args, kw)
      check(args, kw, 0)
      return P.dict_clear(obj)
    end
    group.discard = function(obj, args, kw)
      check(args, kw, 1)
      P.pop(obj, lookup_key(args[1]), false)
      return N
    end
    group.remove = function(obj, args, kw)
      check(args, kw, 1)
      if not P.pop(obj, lookup_key(args[1]), false) then fail("KeyError", args[1]) end
      return N
    end
    group.pop = function(obj, args, kw)
      check(args, kw, 0)
      if obj.n == 0 then fail("KeyError", "pop from an empty set") end
      -- Start at the first occupied slot. Reverse the dense keys once
      -- per drain so repeated pops can remove from the tail in O(1).
      if not obj.draining then
        local keys=obj.keys
        for i=1,obj.n//2 do
          local j=obj.n+1-i
          keys[i],keys[j]=keys[j],keys[i]
        end
        obj.draining=true
      end
      if obj.n==1 then obj.draining=nil end
      return P.dict_popitem(obj).data[1]
    end
  end

  local slots = {BitOr="or", BitAnd="and", BitXor="xor", Sub="sub"}
  function P.install_sets(promote, simple, unwrap)
    local methods = P.method_tables
    methods.frozenset = {}
    add_methods(methods.set, false)
    add_methods(methods.frozenset, true)
    B.set = P.native(function(args, kw)
      if #args > 1 or #kw ~= 0 then P.bad_call(args, kw, 0, 1) end
      if #args == 0 then return P.setof({}) end
      return copy(args[1], false)
    end)
    B.frozenset = P.native(function(args, kw)
      if #args > 1 or #kw ~= 0 then P.bad_call(args, kw, 0, 1) end
      if kind(args[1]) == "frozenset" then return args[1] end
      return copy(args[1] == nil and P.setof({}) or args[1], true)
    end)
    for _, name in ipairs({"set", "frozenset"}) do
      local mutable = name == "set"
      local base = promote(name, name, mutable and function() return P.setof({}) end or nil)
      local ns = base.namespace
      if mutable then
        ns.__hash__ = N
        ns.__init__ = P.native_method(function(args, kw)
          if #args < 1 or #args > 2 or #kw ~= 0 then P.bad_call(args, kw, 1, 2) end
          local obj = unwrap(base, args[1])
          P.dict_clear(obj)
          if #args == 2 then insert_all(obj, args[2]) end
          return N
        end)
      else
        simple(base, "__hash__", 0, function(x) return P.call(B.hash, {x}, {}) end)
      end
      simple(base, "__len__", 0, P.length)
      simple(base, "__iter__", 0, P.iter_object)
      simple(base, "__contains__", 1, P.set_contains)
      ns.__repr__=P.native_method(function(args,kw)
        check(args,kw,1)
        local raw=unwrap(base,args[1])
        if raw~=args[1] then return P.set_subclass_repr(args[1]) end
        return P.repr(raw)
      end)
      ns.__repr__.storage_repr=true
      for op, key in pairs({Eq="eq", NotEq="ne", Lt="lt", LtE="le", Gt="gt", GtE="ge"}) do
        simple(base, "__" .. key .. "__", 1, function(x, y) return P.set_compare(op, x, y) end)
      end
      for op, key in pairs(slots) do
        simple(base, "__" .. key .. "__", 1, function(x, y) return P.set_binary(op, x, y) end)
        simple(base, "__r" .. key .. "__", 1, function(x, y) return P.set_binary(op, y, x) end)
        if mutable then
          ns["__i" .. key .. "__"] = P.native_method(function(args, kw)
            check(args, kw, 2)
            local result = P.set_inplace(op, unwrap(base, args[1]), args[2])
            if result == P.notimpl then return result end
            return args[1]
          end)
        end
      end
    end
  end
end

return M
