-- SPDX-License-Identifier: MIT
-- runtime half of the example csv block (trusted; library runtime halves do not run untrusted). MIT
local M = {}
function M.new(d, E, DM, S)
  local o = {}
  local function fields(line) local out, i, n = {}, 1, #line
    while i <= n + 1 do
      if line:sub(i, i) == '"' then local j, buf = i + 1, {}
        while true do local c = line:sub(j, j) if c == "" then break end
          if c == '"' then if line:sub(j + 1, j + 1) == '"' then buf[#buf + 1] = '"' j = j + 2 else j = j + 1 break end else buf[#buf + 1] = c j = j + 1 end end
        out[#out + 1] = table.concat(buf) i = j + 1
      else local j = line:find(",", i, true) or n + 1 out[#out + 1] = line:sub(i, j - 1) i = j + 1 end end
    return out end
  function o.parse(line, text, spec)
    if type(text) ~= "string" then DM.failat(line, "csv: the text is " .. DM.kind(text)) end
    local cols = {} for c in spec:gmatch("[^,]+") do local n, t = c:match("^(.-):(.*)$") cols[#cols + 1] = {n = n, t = t} end
    local rows, header, ln = DM.newlist(), nil, 0
    for l in (text:gsub("\r", "") .. "\n"):gmatch("([^\n]*)\n") do ln = ln + 1
      if l ~= "" then local f = fields(l)
        if not header then header = {} for i, h in ipairs(f) do header[h] = i end
          for _, c in ipairs(cols) do if not header[c.n] then DM.failat(line, "csv: no column " .. c.n .. " in the header") end end
        else local m = DM.newmap()
          for _, c in ipairs(cols) do local v = f[header[c.n]]
            if c.t == "int" then local x = math.tointeger(tonumber(v)) if not x then DM.failat(line, "csv line " .. ln .. ": " .. c.n .. " is not an integer: " .. tostring(v)) end v = x
            elseif c.t == "number" then local x = tonumber(v) if not x then DM.failat(line, "csv line " .. ln .. ": " .. c.n .. " is not a number") end v = x
            elseif c.t == "bool" then v = v == "true" or v == "1" end
            DM.put(m, c.n, v) end
          rows.n = rows.n + 1 rows[rows.n] = m end end end
    return rows end
  return o end
return M
