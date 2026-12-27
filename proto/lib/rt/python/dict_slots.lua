-- SPDX-License-Identifier: MIT
-- rt/python/dict_slots.lua: a dict or set from which keys are being deleted. Its keys are otherwise a dense list, d.keys,
-- where a deletion looks for the key and moves all the later ones: time in the square of the size for a queue or a
-- cache. After a few deletions the keys therefore go into slots: d.slots[s] is a key or GONE, d.at[id] its slot, and
-- d.low and d.top are the first and the last slot with a key. d.positions[s] is the place of a slot in the order of
-- insertion, for iterators. Whoever reads d.keys gets the dense list back, made at that moment (the metatable).
local GONE = {}
local M = {}
-- Deletions from a dense list before it goes into slots. When the list is wanted again at once the number doubles, so
-- that code which takes turns at both does not pay for the change each time.
local FIRST, MOST = 4, 1024

return function(normalize)
  local function changed(d) d.layout = (d.layout or 0) + 1 end

  -- the live slots in order, as the dense lists of keys and positions
  local function gather(d)
    local keys, places, n = {}, d.positions and {}, 0
    local slots, positions = d.slots, d.positions
    for s = d.low, d.top do
      local key = slots[s]
      if key ~= GONE then
        n = n + 1
        keys[n] = key
        if places then places[n] = positions[s] end
      end
    end
    return keys, places
  end
  local function dense(d)
    if not rawget(d, "slots") then return d end
    local keys, places = gather(d)
    if d.gone < 4 * d.wait then d.wait = math.min(2 * d.wait, MOST) end
    setmetatable(d, nil)
    d.slots, d.at, d.low, d.top, d.gone = nil, nil, nil, nil, 0
    d.keys, d.positions = keys, places
    changed(d)
    return d
  end
  local mt = {__index = function(d, field)
    if field == "keys" then return dense(d).keys end
  end}
  M.dense = dense

  local function fill(d, keys, positions)
    local at = {}
    for s, key in ipairs(keys) do at[normalize(key)] = s end
    d.slots, d.at, d.positions, d.low, d.top = keys, at, positions, 1, #keys
    changed(d)
  end
  local function sparse(d)
    local keys = d.keys
    if d.tag == "dict" and not d.positions then
      d.positions, d.tail = {}, d.n
      for i = 1, d.n do d.positions[i] = i end
    end
    d.gone, d.wait = 0, d.wait or FIRST
    fill(d, keys, d.positions)
    d.keys = nil
    setmetatable(d, mt)
  end

  -- the slot s of the key id becomes empty; the ends move to the next key
  local function empty(d, id, s)
    local slots = d.slots
    slots[s] = GONE
    d.at[id] = nil
    d.gone = d.gone + 1
    if d.n > 1 then
      while slots[d.low] == GONE do d.low = d.low + 1 end
      while slots[d.top] == GONE do
        slots[d.top] = nil
        if d.positions then d.positions[d.top] = nil end
        d.top = d.top - 1
      end
    end
  end
  local function settle(d)
    if d.n == 0 then
      d.low, d.top = 1, 0
      d.slots = {}
      if d.positions then d.positions = {} end
      dense(d)
    elseif d.top - d.low > 2 * d.n + 64 or d.low > d.n + 64 then
      fill(d, gather(d))
    end
  end

  -- Takes the key id out of the order (its value and hash are the caller's); last: it is the last one and an iterator
  -- may meet the next key at its place. Returns the key. nil: it is not there.
  function M.remove(d, id, last)
    if not rawget(d, "slots") then
      local index
      if last then index = d.n
      else
        for i, key in ipairs(d.keys) do
          if normalize(key) == id then
            index = i
            break
          end
        end
        if not index then return end
        d.gone = (d.gone or 0) + 1
        if d.gone > (d.wait or FIRST) and d.n > 16 then sparse(d) end
      end
      if not rawget(d, "slots") then
        -- Dense storage shifts keys left on deletion. Preserve their logical
        -- positions for iterators that survive a same-size delete and insert.
        if d.tag == "dict" and not last and not d.positions then
          d.positions, d.tail = {}, d.n
          for i = 1, d.n do d.positions[i] = i end
        end
        if d.positions then
          local old = table.remove(d.positions, index)
          if last then d.tail = old - 1 end
        end
        d.n = d.n - 1
        return table.remove(d.keys, index)
      end
    end
    local s = last and d.top or d.at[id]
    if not s then return end
    local key = d.slots[s]
    if last and d.positions then d.tail = d.positions[s] - 1 end
    empty(d, id, s)
    d.n = d.n - 1
    settle(d)
    return key
  end
  -- a new key at the end, d.n already counted
  function M.append(d, key, id)
    local index = d.n
    if rawget(d, "slots") then
      index = d.top + 1
      d.top = index
      d.slots[index] = key
      d.at[id] = index
    else
      d.keys[index] = key
    end
    if d.positions then
      d.tail = d.tail + 1
      d.positions[index] = d.tail
    end
  end
  function M.first(d) if rawget(d, "slots") then return d.slots[d.low] end return d.keys[1] end
  function M.last(d) if rawget(d, "slots") then return d.slots[d.top] end return d.keys[d.n] end
  -- the key id becomes the first one
  function M.to_front(d, id)
    if not rawget(d, "slots") then sparse(d) end
    local s = d.at[id]
    if s == d.low then return end
    local key, place = d.slots[s], d.positions[d.low] - 1
    empty(d, id, s)
    d.low = d.low - 1
    d.slots[d.low], d.at[id], d.positions[d.low] = key, d.low, place
    changed(d)
    if d.top - d.low > 2 * d.n + 64 then fill(d, gather(d)) end
  end
  -- The key at the index (a slot's or the dense list's) after the place cursor in the order of insertion, that index
  -- and its place. index: where to go on, nil after a change of the layout
  function M.after(d, cursor, index)
    local slots, positions = rawget(d, "slots"), d.positions
    if not index then
      local lo, hi = 1, d.n + 1
      if slots then lo, hi = d.low, d.top + 1 end
      while lo < hi do
        local mid = (lo + hi) // 2
        if (positions and positions[mid] or mid) <= cursor then lo = mid + 1 else hi = mid end
      end
      index = lo
    end
    if slots then
      while slots[index] == GONE do index = index + 1 end
    end
    local key = (slots or d.keys)[index]
    if key == nil then return end
    return key, index, positions and positions[index] or index
  end
  return M
end
