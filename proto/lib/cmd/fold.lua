-- SPDX-License-Identifier: MIT
-- fold [-bs] [-w WIDTH] [FILE...]: wrap lines at WIDTH columns, as GNU fold: a byte is a column, a tab moves to the next
-- multiple of 8, a backspace goes back one and a carriage return to column 0 (with -b each of them is one column too).
-- -s breaks after the last blank of the line when there is one. Under a UTF-8 locale a character is never split and
-- takes its display width (wide 2, combining 0), as the multibyte GNU fold; coreutils 9.7 counts bytes there too. MIT
local R = ...
local H = vp.libload(DSH_LIB .. "/cmd/_misc.lua", _ENV)(R)

local function usage(msg)
  H.fail("fold: " .. msg .. "\nTry 'fold --help' for more information.", 1)
end

local function width(v)
  if not v or not v:match("^%d+$") then H.fail("fold: invalid number of columns: '" .. tostring(v) .. "'", 1) end
  local n = tonumber(v)
  if n < 1 then H.fail("fold: invalid number of columns: '" .. v .. "': Numerical result out of range", 1) end
  return n
end

local function parse(a)
  local o, files, i = {w = 80}, {}, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #files + 1, files)
      break
    elseif x == "--bytes" then o.b = true
    elseif x == "--spaces" then o.s = true
    elseif x:match("^%-%-width=") then o.w = width(x:sub(9))
    elseif x == "--width" then
      i = i + 1
      if not a[i] then usage("option '--width' requires an argument") end
      o.w = width(a[i])
    elseif x:match("^%-%-") then
      R.need("hints_util").refuse("fold", x)
      usage("unrecognized option '" .. x .. "'")
    elseif x:match("^%-%d+$") then o.w = width(x:sub(2))
    elseif x:match("^%-.") then
      local k = 2
      while k <= #x do
        local c = x:sub(k, k)
        if c == "b" then o.b = true
        elseif c == "s" then o.s = true
        elseif c == "w" then
          local v = x:sub(k + 1)
          if v == "" then
            i = i + 1
            v = a[i]
            if not v then usage("option requires an argument -- 'w'") end
          end
          o.w = width(v)
          break
        else
          R.need("hints_util").refuse("fold", "-" .. c)
          usage("invalid option -- '" .. c .. "'")
        end
        k = k + 1
      end
    else files[#files + 1] = x end
    i = i + 1
  end
  if #files == 0 then files[1] = "-" end
  return o, files
end

local cells

-- the column after unit u (one byte, or one UTF-8 character under o.u)
local function advance(o, col, u)
  if o.b then return col + #u end
  local c = u:byte()
  if c == 8 then return col > 0 and col - 1 or 0 end
  if c == 13 then return 0 end
  if c == 9 then return col + 8 - col % 8 end
  if o.u and c >= 0x80 then
    local w = utf8.len(u) and cells.wcwidth(utf8.codepoint(u)) or 1
    return col + (w < 0 and 1 or w)
  end
  return col + 1
end

-- the unit that starts at byte p: a whole UTF-8 character under o.u, else one byte
local function unit(o, data, p)
  if not o.u then return data:sub(p, p) end
  local u = data:match("^[\xC2-\xF4][\x80-\xBF]*", p)
  if u and #u <= 4 and utf8.len(u) == 1 then return u end
  return data:sub(p, p)
end

-- fold one input; out(s) writes
local function fold(o, data, out)
  local buf, n, col = {}, 0, 0
  local function recount()
    col = 0
    for k = 1, n do col = advance(o, col, buf[k]) end
  end
  local p = 1
  while p <= #data do
    local c = unit(o, data, p)
    p = p + #c
    if c == "\n" then
      out(table.concat(buf, "", 1, n) .. "\n")
      n, col = 0, 0
    else
      local nc = advance(o, col, c)
      while nc > o.w and n > 0 do
        local cut
        if o.s then
          for k = n, 1, -1 do
            if buf[k] == " " or buf[k] == "\t" then cut = k break end
          end
        end
        cut = cut or n
        out(table.concat(buf, "", 1, cut) .. "\n")
        table.move(buf, cut + 1, n, 1)
        n = n - cut
        recount()
        nc = advance(o, col, c)
      end
      n = n + 1
      buf[n] = c
      col = nc
    end
  end
  if n > 0 then out(table.concat(buf, "", 1, n)) end
end

local function utf8loc(S)
  local function env(k)
    local v = R.get(S, k)
    return v and v ~= "" and v or nil
  end
  return vp.codeset(env("LC_ALL") or env("LC_CTYPE") or env("LANG") or "C") == "UTF-8"
end

local function run(S, a)
  local o, files = parse(a)
  if not o.b and utf8loc(S) then
    o.u = true
    cells = cells or R.need("../clitools/unicode")
  end
  local status = 0
  for _, f in ipairs(files) do
    local data, e = H.read(f)
    if not data then
      vp.write(2, "fold: " .. f .. ": " .. tostring(e) .. "\n")
      status = 1
    else
      local parts = {}
      fold(o, data, function(s) parts[#parts + 1] = s end)
      if not vp.write(1, table.concat(parts)) then return 1 end
    end
  end
  return status
end

return {run = run}
