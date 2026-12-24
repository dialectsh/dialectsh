-- SPDX-License-Identifier: MIT
-- Script prompt escapes shared by print -P and parameter expansion.
local J = R.need("zsh_opts")
-- (J.Z has what lib/rt/zsh.lua adds to it: in a new strand the trace of its first command is what asks for this file)
R.need("zsh")
-- The directory hook can trigger another prompt through tracing.
local function lookup(S, mode, text)
  local name = "zsh_directory_name"
  if S.zdirlookup then return end
  if not S.funcs[name] and not S.vars.zsh_directory_name_functions and not (S.zauto and S.zauto[name]) then return end
  local st, noerr, noerrst = S.st, S.noerr, S.noerrst
  S.noerr, S.zdirlookup = noerr + 1, true
  local ok, r = pcall(J.Z.runhooks, S, name, st, mode, text)
  S.st, S.noerr, S.noerrst, S.zdirlookup = st, noerr, noerrst, nil
  if not ok then error(r, 0) end
  if r then
    local reply = J.Z.get(S, "reply")
    if type(reply) == "table" then return reply[1], tonumber(reply[2]) end
  end
end

local function resolve(S, u)
  local dir = lookup(S, "n", u:sub(2, -2))
  if dir then return dir end
  if not J.opt(S, "nomatch") then return "~" .. u end
  J.say(S, "no directory expansion: ~" .. u)
  error({k = "exit", n = 1, err = true, zerr = true}, 0)
end

local function abbreviate(S, path)
  local best, size = "", 0
  local function consider(name, root)
    if not root or root == "/" or #root <= size then return end
    if path == root or path:sub(1, #root + 1) == root .. "/" then
      best, size = "~" .. name, #root
    end
  end
  consider("", R.get(S, "HOME"))
  for name, root in pairs(S.zdirs or {}) do consider(name, root) end
  local label, length = lookup(S, "d", path)
  if label and length and math.tointeger(length) and length > size and length <= #path then
    best, size = "~[" .. label .. "]", length
  end
  return best .. path:sub(size + 1)
end

local function directory(S, code, count, path)
  path = path or R.get(S, "PWD") or vp.getcwd()
  if code == "~" or code == "c" or code == "." then
    path = abbreviate(S, path)
  end
  if code == "c" or code == "." or code == "C" then count = count and count ~= 0 and count or 1 end
  if not count or count == 0 then return path end
  local parts = {}
  for part in path:gmatch("[^/]+") do parts[#parts + 1] = part end
  if math.abs(count) >= #parts then return path end
  if count < 0 then
    local prefix = path:sub(1, 1) == "/" and "/" or ""
    return prefix .. table.concat(parts, "/", 1, -count)
  end
  return table.concat(parts, "/", #parts - count + 1)
end

local dates = {
  w = "%a %e", W = "%m/%d/%y", D = "%y-%m-%d",
  T = "%-H:%M", t = "%l:%M%p", ["@"] = "%l:%M%p", ["*"] = "%-H:%M:%S"
}
local function date(S, fmt, seconds, nanos)
  local special = {K = "%-H", L = "%-I", f = "%-d"}
  if not seconds then
    local now, _, micros = vp.wall()
    seconds, nanos = now, micros * 1000
  end
  fmt = fmt:gsub("%%(%d*)(.)", function(width, code)
    if code == "N" and width == "" then return string.format("%09d", nanos) end
    if code == "." then
      local digits = math.min(9, tonumber(width) or 3)
      if digits == 0 then return "" end
      local fraction = math.min(10 ^ digits - 1, math.floor(nanos / 10 ^ (9 - digits) + 0.5))
      return string.format("%09d", fraction):sub(-digits)
    end
    if width == "" then return special[code] end
  end)
  local tz = S.vars.TZ
  local zone = tz and tz.x and tz.v or false
  local function locale(name)
    local value = R.get(S, name)
    return value ~= "" and value or nil
  end
  local loc = locale("LC_ALL") or locale("LC_TIME") or locale("LANG")
  local function render(part)
    local ok, value = pcall(vp.strftime, part, seconds, zone, loc)
    return ok and value or ""
  end
  -- libc sees only the bytes up to the first NUL.
  return (fmt:gsub("[^\0]+", render))
end

local colors = {black = 0, red = 1, green = 2, yellow = 3, blue = 4, magenta = 5, cyan = 6, white = 7}
local function color(S, code, name)
  local base = code:lower() == "f" and "3" or "4"
  local hex = name:match("^#(%x+)$")
  if hex and (#hex == 3 or #hex == 6) then
    if #hex == 3 then hex = hex:gsub(".", "%0%0") end
    return string.format("\27[%s8;2;%d;%d;%dm", base, tonumber(hex:sub(1, 2), 16),
      tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5), 16))
  end
  local index = colors[name] or tonumber(name:match("^%d+$") or "")
  if not index or index > 255 then return "\27[" .. base .. "9m" end
  if index >= 8 and (R.get(S, "TERM") or ""):find("256color", 1, true) then
    if index < 16 then return "\27[" .. ((base == "3" and 90 or 100) + index - 8) .. "m" end
    return "\27[" .. base .. "8;5;" .. index .. "m"
  end
  return "\27[" .. base .. index .. "m"
end

-- %B %U %S and their ends, %E: SGR and erase sequences on a terminal type that has them, nothing on a dumb one.
-- Turning bold off resets every attribute (as sgr0 does), so the others still on, and the colours, are sent again
local attrs = {B = "\27[1m", U = "\27[4m", S = "\27[7m"}
local function attribute(S, state, code)
  local term = R.get(S, "TERM") or ""
  if code == "E" then return (term == "" or term == "dumb") and "" or "\27[K" end
  local on = code:upper()
  state[on] = code == on or nil
  if term == "" or term == "dumb" then return "" end
  if code == on then return attrs[on] end
  if code == "u" then return "\27[24m" end
  if code == "s" then return "\27[27m" end
  local again = {"\27[0m"}
  for _, k in ipairs({"U", "S"}) do
    if state[k] then again[#again + 1] = attrs[k] end
  end
  again[#again + 1] = state.F or ""
  again[#again + 1] = state.K or ""
  return table.concat(again)
end

local function jobcount(S) return #(S.jobs or {}) end

local function truncate(S, text, limit, marker, left)
  if J.X.dwidth(S, text) <= limit then return text end
  local remaining = limit - J.X.dwidth(S, marker)
  if remaining <= 0 then return marker end
  local chars = J.X.chars(S, text)
  local first, last, step = 1, #chars, 1
  if left then first, last, step = last, first, -1 end
  local kept = 0
  for k = first, last, step do
    remaining = remaining - J.X.dwidth(S, chars[k])
    if remaining < 0 then break end
    kept = kept + 1
  end
  if left then return marker .. table.concat(chars, "", #chars - kept + 1) end
  return table.concat(chars, "", 1, kept) .. marker
end

local function expand(S, text, full)
  local status = S.st or 0
  if full and J.opt(S, "promptsubst") then
    text = J.X.wordexp(S, text, true)
    S.st = status
  end
  if J.opt(S, "promptbang") then
    text = text:gsub("!!?", function(b) return b == "!!" and "!" or "0" end)
  end
  if not J.opt(S, "promptpercent") then return text end
  local state = {}
  local function escape(n, code)
    if code == "%" or code == ")" then return code end
    if ("BbUuSsE"):find(code, 1, true) then return attribute(S, state, code) end
    if code == "j" then return tostring(jobcount(S)) end
    if code == "l" or code == "y" then
      local tty = R.get(S, "TTY") or ""
      if tty == "" then return "()" end
      tty = tty:gsub("^/dev/", "")
      return code == "l" and (tty:gsub("^tty", "")) or tty
    end
    if code == "G" then return "" end
    if code == "{" or code == "}" then return "" end
    if code == "?" then return tostring(status) end
    if code == "#" then return R.get(S, "EUID") == "0" and "#" or "%" end
    if code == "!" or code == "h" then return "0" end
    if code == "L" then return R.get(S, "SHLVL") or "1" end
    if code == "n" then return R.get(S, "USERNAME") or R.get(S, "USER") or "" end
    if code == "f" or code == "k" then
      state[code:upper()] = nil
      return color(S, code, "default")
    end
    if code == "M" or code == "m" then
      local host = R.get(S, "HOST") or R.get(S, "HOSTNAME") or ""
      if code == "M" then return host end
      local labels = {}
      for part in host:gmatch("[^.]+") do labels[#labels + 1] = part end
      if n and n < 0 then return table.concat(labels, ".", math.max(1, #labels + n + 1)) end
      return table.concat(labels, ".", 1, math.min(#labels, math.max(n or 1, 1)))
    end
    if code == "N" or code == "x" then
      local frame = S.fstack and S.fstack[#S.fstack]
      local name = code == "N" and frame and frame.fn and frame.name
      return directory(S, code, n, name or S.srcfile or J.Z.get(S, "0"))
    end
    if code == "i" or code == "I" then
      local frame = S.fstack and S.fstack[#S.fstack]
      local base = code == "i" and frame and frame.fn and S.frameline or 0
      return tostring((S.line or 1) - base)
    end
    if code == "_" or code == "^" then
      local stack, parts = S.zpromptstack or {}, {}
      local count = n and n > 0 and math.min(n, #stack) or #stack
      for i = 1, count do
        parts[i] = stack[code == "_" and #stack - count + i or #stack - i + 1]
      end
      return table.concat(parts, " ")
    end
    if code == "v" then
      local values = J.Z.get(S, "psvar")
      if type(values) ~= "table" then return "" end
      if n and n < 0 then return values[#values + 1 + n] or "" end
      return values[math.max(n or 1, 1)] or ""
    end
    if ("/d~c.C"):find(code, 1, true) then return directory(S, code, n) end
    J.refuse(S, "prompt escape %" .. code)
  end
  local i = 1
  local function segment(stop, active, depth)
    if depth > 64 then J.refuse(S, "prompt nesting") end
    local out, prefix, limit, marker, left = {}, {}
    local function flush()
      local part = table.concat(out)
      prefix[#prefix + 1] = limit and truncate(S, part, limit, marker, left) or part
      out, limit = {}, nil
    end
    while i <= #text do
      local c = text:sub(i, i)
      i = i + 1
      if c == stop then
        flush()
        return table.concat(prefix)
      end
      if c ~= "%" then
        out[#out + 1] = c
      else
        local digits, code, nextpos = text:match("^(%d*)(%D)()", i)
        if not code then break end
        local negative = code == "-" and digits == "" and text:match("^%d*[v/d~c.CNxm]", nextpos)
        if negative then
          digits, code = "-" .. negative:sub(1, -2), negative:sub(-1)
          nextpos = nextpos + #negative
          if digits == "-" then digits = "-1" end
        end
        i = nextpos
        local n = tonumber(digits)
        if code == "<" or code == ">" then
          local close = text:find(code, i, true)
          if not close then J.refuse(S, "unterminated prompt truncation") end
          flush()
          if n and n > 0 then
            limit, marker, left = n, text:sub(i, close - 1), code == "<"
          end
          i = close + 1
        elseif code == "(" then
          local count, test, sep, body = text:match("^(%d*)(.)(.)()", i)
          if not body then
            i = #text + 1
            break
          end
          i = body
          n = tonumber(count) or n or 0
          local yes
          if test == "?" then yes = status == n
          elseif test == "!" then yes = R.get(S, "EUID") == "0"
          elseif test == "#" then yes = tonumber(R.get(S, "EUID")) == n
          elseif test == "L" then yes = (tonumber(R.get(S, "SHLVL")) or 1) >= n
          elseif test == "j" then yes = jobcount(S) >= n
          elseif test == "/" or test == "C" or test == "~" or test == "c" or test == "." then
            local raw = test == "/" or test == "C"
            local path = directory(S, raw and "/" or "~")
            local _, components = path:gsub("[^/]+", "")
            yes = components >= n
          elseif test == "v" or test == "V" then
            local values = J.Z.get(S, "psvar")
            if type(values) ~= "table" then values = {} end
            local slot = values[math.max(1, n)]
            yes = test == "v" and #values >= n or test == "V" and slot and slot ~= ""
          else J.refuse(S, "prompt condition " .. test) end
          local left = segment(sep, active and yes, depth + 1)
          local right = segment(")", active and not yes, depth + 1)
          out[#out + 1] = yes and left or right
        elseif code == "F" or code == "K" then
          local name = digits == "" and "0" or digits
          if text:sub(i, i) == "{" then
            local close = text:find("}", i + 1, true)
            if not close then J.refuse(S, "unterminated prompt color") end
            name = text:sub(i + 1, close - 1)
            i = close + 1
          end
          if active then
            local seq = color(S, code, name)
            state[code] = (name ~= "default" and name ~= "") and seq or nil
            out[#out + 1] = seq
          end
        elseif dates[code] then
          local fmt = dates[code]
          if code == "D" and text:sub(i, i) == "{" then
            local close = text:find("}", i + 1, true)
            if not close then J.refuse(S, "unterminated prompt date") end
            fmt = text:sub(i + 1, close - 1)
            i = close + 1
          end
          if active then out[#out + 1] = date(S, fmt) end
        elseif active then
          out[#out + 1] = escape(n, code)
        end
      end
    end
    flush()
    return table.concat(prefix)
  end
  return segment(nil, true, 0)
end
return {expand = expand, date = date, resolve = resolve, abbreviate = abbreviate}
