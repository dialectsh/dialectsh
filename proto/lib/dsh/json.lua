-- SPDX-License-Identifier: MIT
-- dsh sublanguage `json { … }`: a JSON value written in place, checked when the script compiles. MIT
-- `${ e }` stands where a value or a key may stand and gives a dsh value (never text). Objects become maps
-- (key order kept), arrays lists, null null. Lines are kept: each value is emitted on its own source line.
local sub, find, match = string.sub, string.find, string.match
local JT = require("jsontext")
local M = {}
M.MAX = 100                                     -- values per literal call (Lua's register limit); longer ones are joined
M.block = {
  parse = function(C, b)
    local src, fail, span, F, J, q = C.src, C.fail, C.span, C.F, C.J, C.q
    local p = b.open + 1
    local function ws() while true do p = match(src, "^[ \t\r\n]*()", p)
        if sub(src, p, p + 1) == "//" then p = find(src, "\n", p, true) or #src + 1 else return end end end
    local function interp()                       -- p at '$'
      if span then span("interp", p, p + 1) end
      local fr, e = C.expr(p + 1) p = e return fr end
    local function str()
      local a = p
      local e = p + 1
      while true do local c = sub(src, e, e)
        if c == "" or c == "\n" then fail(a, "J1", "unfinished string", c == "") end
        if c == "\\" then e = e + 2 elseif c == '"' then break else e = e + 1 end end
      local ok, v = pcall(JT.decode, sub(src, a, e), {})
      if not ok then fail(a, "J1", "JSON: " .. tostring(type(v) == "table" and v.m or v)) end
      if span then span("dq", a, e) end
      p = e + 1 return F(C.lineof(a), q(v)) end
    local value
    local function many(close, item, head)
      local parts, n = {}, 0
      p = p + 1 ws()
      if sub(src, p, p) == close then p = p + 1 return F(C.lineof(p - 1), head .. ")") end
      while true do
        n = n + 1
        parts[#parts + 1] = item() ws()
        local d = sub(src, p, p)
        if d == close then p = p + 1 break end
        if d ~= "," then fail(p, "J2", "',' or '" .. close .. "' expected") end
        p = p + 1 ws()
        if sub(src, p, p) == close then fail(p, "J2", "no ',' before '" .. close .. "' in JSON") end
      end
      -- a map entry is two values
      local per = head == "__d.JM(" and M.MAX // 2 or M.MAX
      local function call(a, z) local o = J(F(0, head)) for i = a, z do if i > a then o = J(o, ", ") end o = J(o, parts[i]) end return J(o, ")") end
      if #parts <= per then return call(1, #parts) end
      local o = J(F(0, head == "__d.JM(" and "__d.JMx(" or "__d.Lx("))
      for i = 1, #parts, per do if i > 1 then o = J(o, ", ") end o = J(o, call(i, math.min(i + per - 1, #parts))) end
      return J(o, ")") end
    function value()
      ws() local c, l = sub(src, p, p), C.lineof(p)
      if c == "{" then return many("}", function()
          ws() local k
          if sub(src, p, p) == '"' then
            k = str()
          elseif sub(src, p, p + 1) == "${" then
            k = interp()
          else
            fail(p, "J2", "a key (a string or ${ }) expected")
          end
          ws() if sub(src, p, p) ~= ":" then fail(p, "J2", "':' expected") end p = p + 1
          return J(k, ", ", value()) end, "__d.JM(")
      elseif c == "[" then return many("]", value, "__d.L(")
      elseif c == '"' then return str()
      elseif sub(src, p, p + 1) == "${" then return interp()
      elseif find(src, "^true%f[^%w_]", p) then p = p + 4 return F(l, "true")
      elseif find(src, "^false%f[^%w_]", p) then p = p + 5 return F(l, "false")
      elseif find(src, "^null%f[^%w_]", p) then p = p + 4 return F(l, "nil")
      else local n, why = nil, nil
        if c == "-" or find(c, "^%d") then n, why = JT.number(src, p) if not n then fail(p, "J2", why) end end
        if not n or not tonumber(n) then
          fail(p, "J2", c == "" and "unfinished JSON" or c == "$" and "a JSON value expected; a dialectsh script value goes in as ${name}"
              or "a JSON value expected", c == "")
        end
        if span then span("num", p, p + #n - 1) end
        p = p + #n
        -- past dsh's integers (Lua reads them as a Double): an error, as parseJson; -2^63 has no Lua literal of its own
        if not find(n, "[.eE]") then
          if math.type(tonumber(n)) == "integer" then
            return F(l, n == "-9223372036854775808" and "(-9223372036854775807 - 1)" or n)
          end
          fail(p, "J2", "the integer " .. n
              .. " does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807); for an approximate value write a Double: " .. n .. ".0")
        end
        if math.abs(tonumber(n)) == math.huge then fail(p, "J2", "the number " .. n .. " is past the range of a Double (about 1.8e308)") end
        -- the exact number of its decimal text, as parseJson reads it (a Double when that does not fit)
        local f = F(l, "__d.jn(" .. q(n) .. ")") f.call = true return f end
    end
    -- `json { "k": v, … }`: the block's braces are the object's; otherwise the block holds one value
    ws()
    local objectbody = false
    if sub(src, p, p) == '"' then local e = p + 1
      while sub(src, e, e) ~= '"' and sub(src, e, e) ~= "" do e = e + (sub(src, e, e) == "\\" and 2 or 1) end
      objectbody = find(src, "^[ \t\r\n]*:", e + 1) ~= nil
    elseif sub(src, p, p + 1) == "${" then local d, e = 0, p + 1
      repeat local c = sub(src, e, e)                -- a dsh string inside may hold braces: step over it
        if c == '"' or c == "'" then local z = e + 1 while sub(src, z, z) ~= c and sub(src, z, z) ~= "" do z = z + (sub(src, z, z) == "\\" and 2 or 1) end e = z
        elseif c == "{" then d = d + 1 elseif c == "}" then d = d - 1 end e = e + 1 until d == 0 or c == ""
      objectbody = find(src, "^[ \t\r\n]*:", e) ~= nil end
    local v
    if objectbody then p = b.open v = value() return v, p end
    v = value() ws()
    if sub(src, p, p) ~= "}" then fail(p, "J2", sub(src, p, p) == "" and "unfinished json block" or "one JSON value per block", sub(src, p, p) == "") end
    return v, p + 1 end,
  lower = function(C, b, v) v = C.J(v) v.call = true return v end}
return M
