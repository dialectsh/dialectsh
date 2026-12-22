-- SPDX-License-Identifier: MIT
-- Scalar declarations in sh. Keep the rendered value in the normal variable
-- slot so expansion, export and arithmetic reads all see the same number.
local R = R
local M = {}
local alphabet = "0123456789abcdefghijklmnopqrstuvwxyz"

local function render(value, base, upper, unsigned)
  if base == 10 then return unsigned and string.format("%u", value) or tostring(value) end
  -- Extract digits in the negative range so INT64_MIN needs no negation.
  local n = value > 0 and -value or value
  local s = ""
  if unsigned and value < 0 then
    -- First divide the unsigned magnitude using its upper 63 bits.
    local half = value >> 1
    local low = (half % base) * 2 + (value & 1)
    local i = low % base + 1
    s = alphabet:sub(i, i)
    n = -((half // base) * 2 + low // base)
  end
  repeat
    local i = (-(n % base)) % base + 1
    s = alphabet:sub(i, i) .. s
    n = (n + (i - 1)) // base
  until n == 0
  if upper then s = s:upper() end
  return (value < 0 and not unsigned and "-" or "") .. base .. "#" .. s
end

-- Korn base 1 is a single character, interpreted in the selected sh
-- character mode. Unpaired high bytes use mksh's reversible private range.
local function code(mb, first)
  -- A shell value cannot contain NUL. The base-one output for it is 1#.
  if first == "" then return 0 end
  if #first > 1 then return utf8.codepoint(first) end
  local b = first:byte()
  if mb and b >= 128 then return 0xef00 + b end
  return b
end

function M.character(S, s)
  local mb = R.bx.ismb(S)
  local first = R.chat(mb, s, 1)
  if #first ~= #s then return nil end
  return code(mb, first)
end

function M.codes(S, s)
  local mb = R.bx.ismb(S)
  local values, i = {}, 1
  while i <= #s do
    local c = R.chat(mb, s, i)
    values[#values+1] = tostring(code(mb, c))
    i = i + #c
  end
  return values
end

local function chartext(S, value)
  if value == 0 then return "" end
  if not R.bx.ismb(S) or value >= 0xef80 and value <= 0xefff then return string.char(value & 255) end
  if value < 0 or value > 0x10ffff or value >= 0xd800 and value <= 0xdfff then return utf8.char(0xfffd) end
  return utf8.char(value)
end

local function integer(S, x, text)
  local base = x.ibase
  if base == 0 then
    base = tonumber(text:match("^%s*[-+]?(%d+)#")) or (text:match("^%s*[-+]?0[xX]%x") and 16 or 10)
    if base < 1 or base > 36 then base = 10 end
  end
  local value
  if text:sub(1, 2) == "1#" then
    value = M.character(S, text:sub(3))
    if not value then R.die(S, "expected one character after 1#") end
  elseif text:match("^%-?[1-9]%d*$") or text == "0" then
    value = tonumber(text, 10)
  else
    if text:match("^%s*%d+#%s*$") then text = text:gsub("#", "#0") end
    value = R.arith(S, text)
  end
  x.ivalue = value
  x.ibase = base
  if base == 1 then return "1#" .. chartext(S, value) end
  return render(value, base, x.iupper, x.iunsigned)
end

-- Unlike padding, a width query reports nonprinting characters to the caller.
function M.columns(S, s)
  if not R.bx.ismb(S) then
    return s:find("[%c\128-\159]") and "-1" or tostring(#s)
  end
  if not utf8.len(s) then return "-1" end
  local cells, total = R.need("../clitools/unicode"), 0
  for _,c in utf8.codes(s) do
    local w = cells.wcwidth(c)
    if w < 0 then return "-1" end
    total = total + w
  end
  return tostring(total)
end

-- Keep complete characters when a field is too long. Width is in
-- terminal columns, with a byte fallback for malformed input.
local function fit(s, limit, left, cells)
  local width = cells.width(s)
  if width <= limit then return s, width end
  if not utf8.len(s) then
    return left and s:sub(1, limit) or s:sub(#s - limit + 1), limit
  end
  local used = 0
  if left then
    for pos, c in utf8.codes(s) do
      local nextwidth = used + math.max(0, cells.wcwidth(c))
      if nextwidth > limit then return s:sub(1, pos - 1), used end
      used = nextwidth
    end
  else
    local pos = #s + 1
    while pos > 1 do
      local start = utf8.offset(s, -1, pos)
      local nextwidth = used + math.max(0, cells.wcwidth(utf8.codepoint(s, start)))
      if nextwidth > limit then
        while pos <= #s and cells.wcwidth(utf8.codepoint(s, pos)) == 0 do
          pos = utf8.offset(s, 2, pos)
        end
        return s:sub(pos), used
      end
      pos, used = start, nextwidth
    end
  end
  return s, width
end

function M.assign(S, x, text)
  if x.ibase then text = integer(S, x, text) end
  if not x.width then return text end
  local cells = R.need("../clitools/unicode")
  if x.width == 0 then x.width = cells.width(text) end
  if x.left then
    text = text:gsub("^[ 	]+", "")
    if x.zero then text = text:gsub("^0+", "") end
  else
    text = text:gsub("[ 	]+$", "")
  end
  local s, used = fit(text, x.width, x.left, cells)
  local fill = x.width - used
  if x.left then return s .. (" "):rep(fill) end
  if not x.zero then return (" "):rep(fill) .. s end
  local prefix = x.ibase and (s:match("^%-?%d+#") or s:match("^%-")) or ""
  return prefix .. ("0"):rep(fill) .. s:sub(#prefix + 1)
end

local function declare(S, arg, opt)
  local n, text = arg:match("^([%a_][%w_]*)=(.*)$")
  local all = arg:match("^([%a_][%w_]*)%[[@*]%]$")
  local indexed, sub, val = arg:match("^([%a_][%w_]*)%[(%d+)%]=(.*)$")
  if not indexed then indexed, sub = arg:match("^([%a_][%w_]*)%[(%d+)%]$") end
  n = n or all or indexed or arg
  if not n:match("^[%a_][%w_]*$") then
    R.say(S, "typeset: " .. n .. ": bad variable name")
    return 1
  end
  local frame
  if not opt.global then frame = S.frames[#S.frames] end
  local x = S.vars[n]
  if x and x.ro then
    R.say(S, "typeset: " .. n .. ": is read only")
    return 1
  end
  if frame and frame[n] == nil then
    frame[n] = x or false
    x = nil
  end
  x = x or {}
  S.vars[n] = x
  if frame then x.typesetlocal = true end
  if opt.width then
    x.width, x.left, x.zero = opt.width, opt.left, opt.zero
    text = text or (x.ivalue and tostring(x.ivalue)) or x.v
  end
  if opt.integer then
    x.ibase = opt.base or x.ibase or 0
    x.iupper = opt.upper or x.iupper
    x.iunsigned = opt.unsigned or x.iunsigned
    text = text or (x.ivalue and tostring(x.ivalue)) or x.v
  end
  if opt.assoc then
    if text or x.v or x.items and not x.assoc then
      R.say(S, "typeset: " .. n .. ": cannot convert to associative array")
      return 1
    end
    x.assoc = true
  end
  if opt.array or opt.assoc or all or indexed then x.items = x.items or {} end
  if text then R.set(S, n, text) end
  if x.items and (opt.width or opt.integer) then R.sharrays.reformat(S, n, x) end
  if val then R.sharrays.put(S, n, sub, val) end
  if opt.export then x.x = true end
  if opt.readonly then x.ro = true end
  return 0
end

-- The first local frame hiding a name holds its global binding. Restore
-- the visible binding even when arithmetic evaluation aborts a declaration.
local function global(S, arg, opt)
  local name = arg:match("^[%a_][%w_]*")
  for _, frame in ipairs(S.frames) do
    if frame[name] ~= nil then
      local localvar = S.vars[name]
      S.vars[name] = frame[name] or nil
      local ok, rc = pcall(declare, S, arg, opt)
      frame[name] = S.vars[name] or false
      S.vars[name] = localvar
      if not ok then error(rc, 0) end
      return rc
    end
  end
  return declare(S, arg, opt)
end

local function attrs(x, readonly)
  local s = "typeset"
  if x.ibase then
    s = s .. " -" .. (x.iunsigned and "U" or "") .. (x.iupper and "u" or "") .. "i"
    if x.ibase ~= 0 and x.ibase ~= 10 then s = s .. x.ibase end
  end
  if x.width then
    s = s .. " -" .. (x.zero and "Z" or "") .. (x.left and "L" or "R") .. x.width
  end
  if x.x then s = s .. " -x" end
  if readonly and x.ro then s = s .. " -r" end
  return s .. " "
end

local function listing(S, arg, opt)
  local n, sub = arg:match("^([%a_][%w_]*)%[(.+)%]$")
  n = n or arg
  local x = S.vars[n]
  if not x or not n:match("^[%a_][%w_]*$") then return 1 end
  local A = R.sharrays
  local values = opt.print or opt.values
  local prefix = opt.values and "" or attrs(x, true)
  local function value(v, number)
    if not values or not v then return "" end
    -- Recreate a formatted integer from its arithmetic value even if
    -- width truncation or zero padding made the display ambiguous.
    if opt.print and number then v = tostring(number) end
    return "=" .. A.quote(v)
  end
  if not x.items and not sub then
    R.out(prefix .. n .. value(x.v, x.ivalue) .. "\n")
    return 0
  end
  local members = A.members(S, x, sub)
  if sub and #members == 0 then return 1 end
  if not opt.values and not sub and (#members > 0 or opt.print) then
    if x.assoc then
      R.out("typeset -A " .. n .. "\n")
    else
      R.out("set -A " .. n .. "\n")
    end
    if opt.print and (x.ibase or x.width or x.x) then R.out(attrs(x, false) .. n .. "\n") end
  end
  if #members == 0 then
    if not opt.print or x.ro then R.out(prefix .. n .. "\n") end
    return 0
  end
  if opt.print then prefix = x.assoc and "" or "typeset " end
  for _, i in ipairs(members) do
    local key = x.assoc and R.bx.quote(i) or i
    local number = i == 0 and x.ivalue or x.ivalues and x.ivalues[i]
    R.out(prefix .. n .. "[" .. key .. "]" .. value(A.get(x, i), number) .. "\n")
  end
  if x.ro and opt.print and not sub then R.out("typeset -r " .. n .. "\n") end
  return 0
end

local function list(S, opt)
  local names = {}
  for n, x in pairs(S.vars) do
    if n:match("^[%a_][%w_]*$") and (not opt.integer or x.ibase)
        and (not opt.export or x.x) and (not opt.readonly or x.ro)
        and (not opt.array or x.items) and (not opt.assoc or x.assoc) then
      names[#names + 1] = n
    end
  end
  table.sort(names)
  for _, n in ipairs(names) do listing(S, n, opt) end
end

function M.typeset(S, a)
  local opt = {integer = a[1] == "integer"}
  local i = 2
  while a[i] and a[i]:match("^%-") do
    local arg = a[i]
    i = i + 1
    if arg == "--" then break end
    if arg == "-" then
      opt.values = true
      break
    end
    local flags, radix = arg:match("^%-([AagipUurxLRZ]+)(%d*)$")
    if not flags or (radix ~= "" and not flags:find("[iLRZ]$")) then
      -- Preserve the unavailable-command status for unsupported declarations.
      R.say(S, "typeset: unavailable in sh: " .. arg)
      return 127
    end
    if flags:find("p") then opt.print = true end
    if flags:find("g") then opt.global = true end
    if flags:find("A") then opt.assoc = true end
    if flags:find("a") then opt.array = true end
    if flags:find("i") then opt.integer = true end
    if flags:find("u") then opt.upper = true end
    if flags:find("U") then opt.unsigned = true end
    if flags:find("r") then opt.readonly = true end
    if flags:find("x") then opt.export = true end
    if flags:find("[iLRZ]$") and radix == "" and a[i] and a[i]:match("^%d+$") then
      radix = a[i]
      i = i + 1
    end
    if flags:find("[LRZ]") then
      opt.left = flags:find("L") ~= nil
      opt.zero = flags:find("Z") ~= nil
      opt.width = tonumber(radix) or 0
      if opt.width > 1048576 then
        R.say(S, "typeset: field width too large: " .. radix)
        return 2
      end
    elseif radix ~= "" then
      opt.base = tonumber(radix)
      if opt.base < 1 or opt.base > 36 then
        R.say(S, "typeset: invalid base: " .. radix)
        return 2
      end
    end
  end
  if not opt.integer and (opt.unsigned or opt.upper) then
    R.say(S, "typeset: -u and -U require -i")
    return 2
  end
  if i > #a then
    opt.values = not opt.print and (opt.values or opt.integer or opt.export or opt.readonly)
    list(S, opt)
    return 0
  end
  local rc = 0
  local apply = opt.print and listing or opt.global and global or declare
  for j = i, #a do
    if apply(S, a[j], opt) ~= 0 then
      if opt.print then
        -- A failed name lookup retains the sh command -v status.
        R.say(S, "typeset: " .. a[j] .. ": not found")
        rc = 127
      else
        rc = 1
      end
    end
  end
  return rc
end

return M
