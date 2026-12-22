-- SPDX-License-Identifier: MIT
-- Indexed sh variables. Element zero stays in the ordinary scalar slot,
-- for arithmetic and reads by builtins. Arrays are not exported. Other
-- elements are sparse and never require allocating up to the largest key.
local R = R
local M = {}

local function index(S, x, sub, literal, assigning)
  if sub == "" then R.die(S, "empty array subscript") end
  if x.assoc then return sub end
  if literal then R.die(S, "quoted key requires an associative array") end
  -- An invalid assignment index fails the assignment with status 1.
  -- Expansion errors in reads retain the usual shell error status.
  local n, err = R.arith(S, sub, nil, assigning)
  if not n then R.die(S, err, 1) end
  return n & 0xffffffff
end

local function binding(S, name)
  if not name or not name:match("^[%a_][%w_]*$") then R.die(S, "invalid array name") end
  local x = S.vars[name] or {}
  if x.ro then R.die(S, name .. ": is read only") end
  S.vars[name] = x
  x.items = x.items or {}
  if name == "PATH" then S.owncache = nil end
  return x
end

local function keys(x)
  local list = {}
  if x.v ~= nil then list[1] = 0 end
  for i in pairs(x.items or {}) do list[#list+1] = i end
  table.sort(list)
  return list
end

local function get(x, i)
  if i == 0 then return x.v end
  return x.items and x.items[i]
end

local function store(S, name, x, i, value)
  if i == 0 then
    R.set(S, name, value)
  else
    if x.width or x.ibase then
      -- Formatting a member must not change the scalar arithmetic cache.
      local attrs = {width=x.width, left=x.left, zero=x.zero, ibase=x.ibase, iupper=x.iupper, iunsigned=x.iunsigned}
      value = R.need("sh_typeset").assign(S, attrs, value)
      if attrs.ivalue then x.ivalues = x.ivalues or {} end
      if x.ivalues then x.ivalues[i] = attrs.ivalue end
    elseif x.ivalues then
      x.ivalues[i] = nil
    end
    x.items[i] = value
  end
end

function M.reformat(S, name, x)
  for _,i in ipairs(keys(x)) do
    if i ~= 0 then
      local n = x.ivalues and x.ivalues[i]
      store(S, name, x, i, n and tostring(n) or x.items[i])
    end
  end
end

-- Slot zero carries the default attributes for new members. Removing
-- that slot leaves existing members' display and arithmetic values intact.
local function clearattrs(x)
  x.width, x.left, x.zero = nil, nil, nil
  x.ibase, x.iupper, x.iunsigned = nil, nil, nil
end

function M.assign(S, name, argv, append, mode)
  local x = binding(S, name)
  if x.assoc then R.die(S, name .. ": indexed assignment to associative array") end
  if mode == "-A" then clearattrs(x) end
  local start = 0
  if append then
    local last = x.v ~= nil and 0 or -1
    for i in pairs(x.items) do last = math.max(last, i) end
    start = last + 1
  elseif mode ~= "+A" then
    x.items, x.v, x.ivalue, x.ivalues = {}, nil, nil, nil
  end
  if start + #argv > 0x100000000 then R.die(S, name .. ": array index overflow") end
  for i,v in ipairs(argv) do store(S, name, x, start+i-1, v) end
end

function M.put(S, name, sub, value, append, literal)
  local x = binding(S, name)
  local i = index(S, x, sub, literal, true)
  if append and x.ibase then
    local old = i == 0 and x.ivalue or x.ivalues and x.ivalues[i]
    value = tostring((old or 0) + R.arith(S, value))
  elseif append then
    value = (get(x,i) or "") .. value
  end
  store(S, name, x, i, value)
end

function M.unset(S, name, sub)
  local x = S.vars[name]
  if not x then return end
  if x.ro then R.die(S, name .. ": is read only") end
  if name == "PATH" then S.owncache = nil end
  if sub == "@" or sub == "*" then
    x.items, x.v, x.ivalue, x.ivalues = {}, nil, nil, nil
  else
    local i = index(S, x, sub)
    if i == 0 then
      x.v, x.ivalue = nil, nil
      clearattrs(x)
    elseif x.items then
      x.items[i] = nil
      if x.ivalues then x.ivalues[i] = nil end
    end
  end
end

-- A command updates the status vector even when it did not set a
-- variable. Materialize its indexed view only when the script reads it.
local function lookup(S, name)
  if S.vars[name] then return S.vars[name] end
  if name ~= "PIPESTATUS" then return {} end
  local x = {v = R.get(S, name), items = {}}
  if S.pipestatus then
    for i = 2, #S.pipestatus do x.items[i-1] = tostring(S.pipestatus[i]) end
  end
  return x
end

function M.frag(S, name, sub, op, quoted, pattern)
  local x = lookup(S, name)
  local tag = quoted and 3 or 2
  if sub == "@" or sub == "*" then
    local list = keys(x)
    if op == "columns" then R.die(S, "expected one array element") end
    if op == "len" then return {tag, tostring(#list)} end
    local p = pattern and #list > 0 and pattern(S)
    for k,i in ipairs(list) do
      local v = op == "keys" and tostring(i) or get(x,i)
      list[k] = p and R.trimv(v, op, p, S) or v
    end
    if sub == "@" then return {quoted and 4 or 5, list} end
    if quoted then return {3, table.concat(list, R.ifs1(S, R.getv(S, "IFS")))} end
    return {5, list, true}
  end
  local i = index(S, x, sub)
  if op == "keys" then return {tag, name .. "[" .. i .. "]"} end
  local v = get(x, i)
  if not v and S.opts.nounset then R.die(S, name .. "[" .. i .. "]: parameter not set") end
  v = v or ""
  if pattern then v = R.trimv(v, op, pattern(S), S) end
  if op == "len" then v = tostring(R.bx.ismb(S) and utf8.len(v) or #v) end
  if op == "columns" then v = R.need("sh_typeset").columns(S, v) end
  return {tag, v}
end

-- Expose the same key ordering and quoting to typeset -p as to set.
function M.members(S, x, sub)
  if not sub or sub == "@" or sub == "*" then return keys(x) end
  local i = index(S, x, sub)
  if get(x, i) then return {i} end
  return {}
end

function M.quote(value)
  if value:match("^[%w_./+-]+$") then return value end
  return R.bx.quote(value)
end

M.get = get

function M.list(S, name)
  local x = lookup(S, name)
  for _,i in ipairs(keys(x)) do
    local value = get(x, i)
    local key = x.assoc and R.bx.quote(i) or i
    R.out(name .. "[" .. key .. "]=" .. M.quote(value) .. "\n")
  end
end

return M
