-- SPDX-License-Identifier: MIT
-- zformat formats plugin messages without expanding shell words in the template.
local J = R.need("zsh_opts")
local X = J.X

local function columns(S, a)
  local left, right, width = {}, {}, 0
  for i = 5, #a do
    local text, pos = a[i], 1
    local chars = {}
    while pos <= #text do
      local c = text:sub(pos, pos)
      if c == ":" then break end
      if c == "\\" and pos < #text then pos = pos + 1 end
      chars[#chars + 1] = text:sub(pos, pos)
      pos = pos + 1
    end
    local label = table.concat(chars)
    left[#left + 1] = label
    if pos < #text then
      right[#left] = text:sub(pos + 1)
      width = math.max(width, X.dwidth(S, label))
    end
  end
  for i, label in ipairs(left) do
    if right[i] then
      left[i] = label .. string.rep(" ", width - X.dwidth(S, label)) .. a[4] .. right[i]
    end
  end
  return left
end

local function field(S, value, width, limit)
  local size = X.dwidth(S, value)
  if limit and size > limit then
    local chars = X.chars(S, value)
    size = 0
    for i, ch in ipairs(chars) do
      local nextsize = size + X.dwidth(S, ch)
      if nextsize > limit then
        value = table.concat(chars, "", 1, i - 1)
        break
      end
      size = nextsize
    end
  end
  local pad = string.rep(" ", math.max(0, math.abs(width) - size))
  if width < 0 then return pad .. value end
  return value .. pad
end

local function format(S, fmt, values, strings)
  local pos = 1
  local function segment(stop, active, depth)
    if depth > 100 then J.refuse(S, "zformat nesting") end
    local out = {}
    while pos <= #fmt do
      local start = pos
      local c = fmt:sub(pos, pos)
      pos = pos + 1
      if c == stop then break end
      if c ~= "%" then
        out[#out + 1] = c
      else
        local width, limit, key, after = fmt:match("^(%-?%d*)(%.?%d*)(.?)()", pos)
        pos = after
        if key == "(" then
          local amount, code, sep, body = fmt:match("^(%-?%d*)(.)(.)()", pos)
          if not body then J.refuse(S, "incomplete zformat condition") end
          pos = body
          if amount ~= "" then width = amount end
          local n, value = tonumber(width) or 0, values[code] or ""
          local yes = false
          if active then
            if strings then
              local length = X.dwidth(S, value)
              if width:sub(1, 1) == "-" then yes = length <= -n else yes = length > n end
            else
              yes = J.arith(S, value == "" and "0" or value) == n
            end
          end
          local positive = segment(sep, active and yes, depth + 1)
          local negative = segment(")", active and not yes, depth + 1)
          out[#out + 1] = yes and positive or negative
        elseif values[key] and active then
          local size = tonumber(width) or 0
          if math.abs(size) > 1048576 then J.refuse(S, "zformat field width") end
          out[#out + 1] = field(S, values[key], size, tonumber(limit:sub(2)))
        elseif key == "%" or key == ")" or key == stop then
          out[#out + 1] = key
        else
          out[#out + 1] = fmt:sub(start, pos - 1)
        end
      end
    end
    return table.concat(out)
  end
  return segment(nil, true, 0)
end

return function(S, a)
  local mode, name, fmt = a[2], a[3], a[4]
  if not fmt then return 1 end
  if mode == "-a" then
    local words = columns(S, a)
    X.setarr(S, name, false, function() return words end)
  elseif mode == "-f" or mode == "-F" then
    local values = {}
    for i = 5, #a do
      local key, value = a[i]:match("^(.):(.*)$")
      if not key then return 1 end
      values[key] = value
    end
    X.assign(S, name, nil, false, format(S, fmt, values, mode == "-F"))
  else
    J.refuse(S, "zformat " .. mode)
  end
  return 0
end
