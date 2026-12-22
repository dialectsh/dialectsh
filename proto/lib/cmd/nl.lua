-- SPDX-License-Identifier: MIT
-- nl [-p] [-b STYLE] [-h STYLE] [-f STYLE] [-d CC] [-i N] [-l N] [-n ln|rn|rz] [-s SEP] [-v N] [-w N] [FILE...]:
-- number lines as GNU nl. The input is logical pages of header, body and footer sections begun by lines of the
-- delimiter three, two or one times (\: by default); such a line is printed empty and, without -p, starts the count
-- again. STYLE is a (all lines), t (not empty), n (none) or pBRE (lines matching the basic regular expression); -l N
-- with a counts N empty lines in a row as one. A line not numbered gets the width and separator as blanks. MIT
local R = ...
local H = vp.libload(DSH_LIB .. "/cmd/_misc.lua", _ENV)(R)

local function usage(msg)
  H.fail("nl: " .. msg .. "\nTry 'nl --help' for more information.", 1)
end

local LONG = {["body-numbering"] = "b", ["section-delimiter"] = "d", ["footer-numbering"] = "f",
  ["header-numbering"] = "h", ["line-increment"] = "i", ["join-blank-lines"] = "l", ["number-format"] = "n",
  ["no-renumber"] = "p", ["number-separator"] = "s", ["starting-line-number"] = "v", ["number-width"] = "w"}
local TAKES = {b = true, d = true, f = true, h = true, i = true, l = true, n = true, s = true, v = true, w = true}
local WHAT = {b = "body numbering style", f = "footer numbering style", h = "header numbering style",
  i = "line number increment", l = "line number of blank lines", n = "line numbering format",
  v = "starting line number", w = "line number field width"}

-- a basic regular expression as an extended one (the engine reads extended syntax)
local function basic(s)
  local out, escaped, bracket = {}, false, false
  for c in s:gmatch(".") do
    if escaped then
      out[#out + 1] = c:match("[+?(){}|]") and c or "\\" .. c
      escaped = false
    elseif c == "\\" then escaped = true
    else
      if c == "[" then bracket = true elseif c == "]" then bracket = false end
      out[#out + 1] = not bracket and c:match("[+?(){}|]") and "\\" .. c or c
    end
  end
  return table.concat(out)
end

local function set(o, k, v)
  if k == "b" or k == "f" or k == "h" then
    if v:match("^[atn]$") then o[k] = v
    elseif v:sub(1, 1) == "p" then o[k] = {basic(v:sub(2))}
    else H.fail("nl: invalid " .. WHAT[k] .. ": '" .. v .. "'", 1) end
  elseif k == "n" then
    if not (v == "ln" or v == "rn" or v == "rz") then H.fail("nl: invalid line numbering format: '" .. v .. "'", 1) end
    o.n = v
  elseif k == "i" or k == "l" or k == "v" or k == "w" then
    local n = v:match("^[+-]?%d+$") and tonumber(v)
    if not n or (k ~= "v" and n < (k == "i" and 0 or 1)) then
      H.fail("nl: invalid " .. WHAT[k] .. ": '" .. v .. "'", 1)
    end
    o[k] = n
  elseif k == "d" then
    o.d = #v == 1 and v .. ":" or v
  else
    o[k] = v or true
  end
end

local function parse(a)
  local o, files, i = {b = "t", h = "n", f = "n", i = 1, l = 1, n = "rn", s = "\t", v = 1, w = 6, d = "\\:"}, {}, 2
  while a[i] do
    local x = a[i]
    if x == "--" then
      table.move(a, i + 1, #a, #files + 1, files)
      break
    elseif x:match("^%-%-.") then
      local name, eq, v = x:match("^%-%-([^=]+)(=?)(.*)$")
      local k
      for l, s in pairs(LONG) do
        if l == name then k = s break end
        if l:sub(1, #name) == name then
          if k then usage("option '" .. x .. "' is ambiguous") end
          k = s
        end
      end
      if not k then usage("unrecognized option '" .. x .. "'") end
      if TAKES[k] and eq == "" then
        i = i + 1
        v = a[i]
        if not v then usage("option '--" .. name .. "' requires an argument") end
      end
      set(o, k, TAKES[k] and v or nil)
    elseif x:match("^%-.") then
      local p = 2
      while p <= #x do
        local c = x:sub(p, p)
        if not LONG[c] and not ("bdfhilnpsvw"):find(c, 1, true) then usage("invalid option -- '" .. c .. "'") end
        if TAKES[c] then
          local v = x:sub(p + 1)
          if v == "" then
            i = i + 1
            v = a[i]
            if not v then usage("option requires an argument -- '" .. c .. "'") end
          end
          set(o, c, v)
          break
        end
        set(o, c)
        p = p + 1
      end
    else
      files[#files + 1] = x
    end
    i = i + 1
  end
  if #files == 0 then files[1] = "-" end
  return o, files
end

local function number(o, n)
  local s = tostring(n)
  if o.n == "ln" then return s .. (" "):rep(o.w - #s) end
  if o.n == "rz" then
    if n < 0 then return "-" .. ("0"):rep(o.w - #s) .. s:sub(2) end
    return ("0"):rep(o.w - #s) .. s
  end
  return (" "):rep(o.w - #s) .. s
end

local function run(S, a)
  local o, files = parse(a)
  local d = o.d
  local st = {no = o.v, sect = "b", blanks = 0}
  local out, status = {}, 0
  local function line(s)
    if d ~= "" and (s == d:rep(3) or s == d:rep(2) or s == d) then
      st.sect = s == d:rep(3) and "h" or s == d:rep(2) and "b" or "f"
      if not o.p then st.no = o.v end
      st.blanks = 0
      out[#out + 1] = "\n"
      return
    end
    local style, num = o[st.sect], false
    if style == "a" then
      if s == "" then
        st.blanks = st.blanks + 1
        if st.blanks >= o.l then num, st.blanks = true, 0 end
      else
        num, st.blanks = true, 0
      end
    elseif style == "t" then num = s ~= ""
    elseif type(style) == "table" then
      local m, e = vp.regex(style[1], s)
      if m == nil then H.fail("nl: " .. tostring(e), 1) end
      num = m and true or false
    end
    if num then
      out[#out + 1] = number(o, st.no) .. o.s .. s .. "\n"
      st.no = st.no + o.i
    else
      out[#out + 1] = (" "):rep(o.w + #o.s) .. s .. "\n"
    end
  end
  for _, f in ipairs(files) do
    local data, e = H.read(f)
    if not data then
      vp.write(2, "nl: " .. f .. ": " .. tostring(e) .. "\n")
      status = 1
    else
      local p = 1
      while p <= #data do
        local q = data:find("\n", p, true) or #data + 1
        line(data:sub(p, q - 1))
        p = q + 1
      end
      if #out > 4096 then
        if not vp.write(1, table.concat(out)) then return 1 end
        out = {}
      end
    end
  end
  if not vp.write(1, table.concat(out)) then return 1 end
  return status
end

return {run = run}
