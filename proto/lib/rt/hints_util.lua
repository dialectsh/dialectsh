-- SPDX-License-Identifier: MIT
-- rt/hints_util.lua: the message for a call that a built-in utility does not support (R.nohost and R.fbgate in
-- lib/rt/policy.lua, lib/rt/exec.lua, lib/rt/resolve.lua, and the option errors of the utilities in lib/cmd). The
-- replacements are in lib/rt/hints/util.lua. MIT
local R, vp = R, vp
local H = R.need("hints")
local T = R.need("hints/util")
local M = {}

local C = R.need("hints_call")
local has, row = C.has, C.row

-- the long names the original has, as far as they are listed: here, and in lib/rt/gnulong.lua
local function names(name, t)
  local out, seen = {}, {}
  local function add(word)
    if not seen[word] then
      seen[word] = true
      out[#out + 1] = word
    end
  end
  for s in (R.need("gnulong")[name] or ""):gmatch("%S+") do add("--" .. s) end
  for _, r in ipairs(t) do for s in r[1]:gmatch("%-%-[%w-]+") do add(s) end end
  for s in ((t.none or "") .. " " .. (t.all or "")):gmatch("%-%-[%w-]+") do add(s) end
  for s in pairs(t.values or {}) do add(s) end
  return out
end
local function starts(list, word)
  local hits = {}
  for _, x in ipairs(list) do
    if x == word then return {x} end
    if x:sub(1, #word) == word then hits[#hits + 1] = x end
  end
  return hits
end

-- --time=creat: the row of the value, which may be a unique start of one as in GNU; nil and the original's message for a
-- value it does not know. groups: the values the option takes, with | between those of another meaning
local function valued(name, t, opt, value)
  local group, count = {}, 0
  local list = {}
  for g in t.values[opt]:gmatch("[^|]+") do
    for v in g:gmatch("%S+") do
      list[#list + 1] = v
      group[v] = g
    end
  end
  local hits = starts(list, value)
  for k, v in ipairs(hits) do if k == 1 or group[v] ~= group[hits[1]] then count = count + 1 end end
  if count == 1 then return row(t, opt .. "=" .. hits[1]) or row(t, opt) or {opt} end
  if t.choice then return nil, name .. ": error parsing flag " .. opt .. ": choice '" .. H.vis(value) .. "' is unrecognized\n" end
  local lines = {}
  for g in t.values[opt]:gmatch("[^|]+") do lines[#lines + 1] = "  - '" .. g:gsub(" ", "', '") .. "'\n" end
  return nil, name .. ": " .. (count == 0 and "invalid" or "ambiguous") .. " argument '" .. H.vis(value) .. "' for '" .. opt
    .. "'\nValid arguments are:\n" .. table.concat(lines) .. "Try '" .. name .. " --help' for more information.\n"
end

-- -> the spelling the message names, and its row {SPELLINGS, REPLACEMENT}: of the word as given (-fprint), of its value,
-- of the option, or of the option that it is a unique start of; the option alone when only its name is listed. The third
-- result is the original's own message, for a value or a start of a name that it refuses too
local function feature(name, t, word, value)
  if has(t.attached, word) then value = nil end
  local r = not (t.values and t.values[word] and value) and row(t, word)
  if r then return word, r end
  local opt, v = word:match("^(%-%-[^= ]+)=?(.*)$")
  if not opt then return word, nil end
  value = word:find("=", 1, true) and v or not has(t.attached, opt) and value
  local hits = t.exact and {opt} or starts(names(name, t), opt)
  if #hits > 1 then
    return opt, nil, name .. ": option '" .. H.vis(word) .. "' is ambiguous; possibilities: '" .. table.concat(hits, "' '") .. "'\n"
      .. (t.usage == false and "" or (t.usage or "Try '%s --help' for more information."):gsub("%%s", name) .. "\n")
  end
  local full = hits[1] or opt
  if t.values and t.values[full] and value and value ~= "" then
    local found, message = valued(name, t, full, value)
    return found and opt .. "=" .. value, found, message
  end
  r = row(t, full)
  if r then return opt, r end
  return opt, nil, nil, #hits == 1 and (not t.exact or has(t.all, opt))
end

-- the letter of -abc (or of tar's first word, abc) that ours refuses: the first the table has, else the word. What
-- follows a letter that takes a value is this value, in no message: it may be a password
local function letter(name, t, word, first)
  local letters = word:match("^%-([^-].*)") or first and word
  if not letters or #letters == 1 or row(t, word) then return word end
  local takes = C.taker(name, t)
  for l in letters:gmatch(".") do
    if row(t, "-" .. l) then return "-" .. l end
    if not first and takes and takes("-" .. l) then break end
  end
  return word
end
-- WORD without the value that it holds: --opt=value, -abVALUE
local function bare(name, t, word)
  local long, takes = word:match("^(%-%-[^=]+)="), C.taker(name, t)
  if long or not takes or not word:find("^%-[^-]") then return long or word end
  for k = 2, #word do
    if takes("-" .. word:sub(k, k)) then return word:sub(1, k) end
  end
  return word
end

-- ours has the option WORD (--format=X, -xy, -s with the next word) and refuses only this value of it
local function known(name, word, value)
  local accepts = R.accepts[name]
  if not accepts or name == "find" or name == "dd" then return false end
  local function takes(...)
    local ok, yes = pcall(accepts, {name, ...})
    return ok and yes and true
  end
  -- (it leaves the names that nobody knows to the utility: what it refuses is known)
  if takes(word:find("^%-%-") and "--no-such-option" or "-\1") then return true end
  local opt = word:match("^(%-%-[^=]+)=") or value and word:match("^%-%-[^=]+$")
  if opt then return takes(opt .. "=1") or takes(opt .. "=%f") or takes(opt .. "=auto") or takes(opt) end
  if word:find("^%-%-") then return false end
  if #word < 3 then return takes(word, "1") end
  for l in word:sub(2):gmatch(".") do
    if not takes("-" .. l) and not takes("-" .. l, "1") then return false end
  end
  return true
end

-- a word that the original does not know either: its own message
local function unknown(name, t, word)
  if name ~= "find" and word:find("^%-[^-]") and #word > 2 and R.accepts[name] then
    for l in word:sub(2):gmatch(".") do
      local ok, yes = pcall(R.accepts[name], {name, "-" .. l})
      if ok and not yes then
        word = "-" .. l
        break
      end
    end
  end
  word = H.vis(word)
  local usage = t.usage
  if usage == nil then usage = "Try '%s --help' for more information." end
  usage = usage and usage:gsub("%%s", name) .. "\n" or ""
  if name == "find" then return "find: unknown predicate `" .. word .. "'\n" end
  if name == "dd" then
    local key, value = word:match("^(%w+)=(.*)$")
    local kind = ({conv = "conversion", iflag = "input flag", oflag = "output flag", status = "status level"})[key]
    if kind then return "dd: invalid " .. kind .. ": '" .. value .. "'\n" .. usage end
    return "dd: unrecognized operand '" .. word .. "'\n" .. usage
  end
  if word:find("^%-%-") then return name .. ": unrecognized option '" .. word .. "'\n" .. usage end
  return name .. ": invalid option -- '" .. word:sub(2, 2) .. "'\n" .. usage
end

-- dd conv=notrunc,swab: the flag of the list that ours lacks
local function flag(t, word)
  local key, list = word:match("^(%w+)=(.*,.*)$")
  for f in (list or ""):gmatch("[^,]+") do
    if row(t, key .. "=" .. f) and not R.accepts.dd({"dd", key .. "=" .. f}) then return key .. "=" .. f end
  end
  key = word:match("^%w+=")
  return key and row(t, key:sub(1, -2)) and key:sub(1, -2) or word
end

-- why the original program is not run in place of ours, for a call that it could use to do what is refused (REASON:
-- "makes", lib/rt/refused.lua; "starts", lib/rt/starts.lua): no message names a way around that
local ONLYLINKS = {ln = true, link = true, mkfifo = true}
local function ending(name, t, r, program, reason)
  local hint = r and r[2]
  if r and r.trusted and vp.untrusted() then hint = nil end
  if reason == "makes" and ONLYLINKS[name] then hint = nil end
  if not reason or hint then return H.ending(hint, program) end
  local ref = t.ref or "the original " .. name
  if reason == "starts" then return ref .. " is not run in its place: it would start commands outside --untrusted" end
  local what = "hard links, FIFOs and device files are not made "
  if #R.hooks == 0 then return what .. "under --untrusted" end
  return what .. "by a built-in utility under a policy" .. (program and "; run " .. program or "")
end

-- whether an option of the call (with its value) is refused: FIRST, or one that the table lists and ours does not take
local function gonefn(name, t, first)
  local base = first:match("^%-%-[^=]+") or name ~= "find" and first:match("^%-%w") or first
  return function(o, v)
    if o == base then return true end
    if not row(t, o) and not (v and row(t, o .. "=" .. v)) then return false end
    local ok, yes = pcall(R.accepts[name], {name, o, v})
    return ok and not yes
  end
end

-- the other words of the call that ours refuses too, each with its hint when that is short
local function also(name, t, a, first, gone)
  local list = {}
  if name == "dd" then
    for i = 2, #a do
      local key, flags = a[i]:match("^(%w+)=(.*)$")
      if key and row(t, key) and key ~= first:match("^%w+") then list[#list + 1] = key end
      for f in (flags or ""):gmatch("[^,]+") do
        local x = key .. "=" .. f
        if x ~= first and row(t, x) then list[#list + 1] = x end
      end
    end
  else
    list = C.others(name, t, a, first:match("^%-%-[^=]+") or first, gone)
  end
  for k, o in ipairs(list) do
    local r = row(t, o)
    local hint = C.fill(name, t, r and r[2], nil)
    if not r or not r[2] then hint = "there is no replacement here" end
    list[k] = H.vis(o) .. (hint and #hint <= 90 and " (" .. hint .. ")" or "")
  end
  return #list > 0 and "; also not here: " .. table.concat(list, ", ") or ""
end

-- the word of a call that ours refuses as a whole: the first that the table lists; or one that the original does not
-- have, when the table lists all it has
local function inside(name, t, a)
  local stranger
  local takes = C.taker(name, t)
  for i = 2, #a do
    if a[i] == "--" then break end
    local before = i > 2 and a[i - 1]
    if takes and before and before:find("^%-[^-]") and takes("-" .. before:sub(-1)) == true and bare(name, t, before) == before then
      goto continue -- (the value of -P)
    end
    local word = a[i]:sub(1, 1) == "-" and #a[i] > 1 and letter(name, t, a[i], false)
    local long = word and word:match("^%-%-[^=]+")
    if word and row(t, long or word) then return word end
    local full = long and starts(names(name, t), long) or {}
    if #full == 1 and row(t, full[1]) then return word end
    if word and t.all and not stranger then
      if long and #starts(names("", t), long) == 0 or not long and not has(t.all, word:sub(1, 2)) then stranger = word end
    end
    ::continue::
  end
  return stranger
end

-- the text for the call NAME ARGUMENTS (a), refused for WHY: an option, "(call)" for the call as a whole or "collation"
-- (M.why in lib/rt/fallback.lua). host: "none", no such program here; "no", it may not run; else it is named by its
-- path. reason: why it may not
function M.call(S, name, a, why, host, reason)
  local t = T[name] or {}
  local ref = t.ref or "the original " .. name
  local program = not host and H.program(S, t.prog or name, false)
  local first = why
  local function text(subject, what, r)
    local more = ""
    if r and type(a) == "table" and R.accepts[name] then
      local gone = gonefn(name, t, first)
      r = {r[1], C.fill(name, t, r[2], a, first, gone), trusted = r.trusted}
      more = also(name, t, a, first, gone)
    elseif r then
      r = {r[1], C.fill(name, t, r[2]), trusted = r.trusted}
    end
    return H.vis(subject) .. ": " .. ref .. " " .. what .. "; " .. ending(name, t, r, program, reason) .. more .. "\n"
  end
  if why == "collation" then
    return text(name, "sorts by the locale here, the built-in " .. name .. " only by bytes", {"", t.collate})
  end
  if why == "(call)" then why = inside(name, t, a) or why end
  if why == "(call)" then return text(name, "can do this call, the built-in " .. name .. " cannot", row(t, why)) end
  if why:sub(1, 1) == "-" and why:sub(1, 2) ~= "--" and name ~= "find" and not row(t, why) then
    local whole = why
    why = letter(name, t, why, false)
    -- (-iinplace, a value of its own: the row -i=inplace)
    if row(t, whole:sub(1, 2) .. "=" .. whole:sub(3)) then why = whole:sub(1, 2) .. "=" .. whole:sub(3) end
  elseif name == "tar" and a and why == a[2] and why:sub(1, 1) ~= "-" then
    local takes = C.taker(name, t)
    for l in why:gmatch(".") do if takes("-" .. l) == nil then return unknown(name, t, "-" .. l) end end
    why = letter(name, t, why, true)
  elseif name == "dd" then
    why = flag(t, why)
  end
  -- the word after an option may be its value, and may be what is refused (--color always, -i inplace)
  local value
  for i = 2, #a do
    if a[i] == why and why:sub(1, 1) == "-" then
      value = a[i + 1]
      if value and row(t, why .. "=" .. value) then why = why .. "=" .. value end
      break
    elseif i > 2 and a[i] == why and row(t, a[i - 1]) then
      value = why
      why = a[i - 1]
      break
    end
  end
  if why:sub(1, 1) ~= "-" and name ~= "dd" then
    return text(name .. ": " .. why, "takes this, the built-in " .. name .. " does not", row(t, why))
  end
  local word, r, message, listed = feature(name, t, why, value)
  if message then return message end
  first = word
  if not r and known(name, why, value) then
    local ok, alone = pcall(R.accepts[name], {name, why})
    return H.vis(name .. ": " .. bare(name, t, why)) .. ": the built-in " .. name .. " does not take this "
      .. (ok and alone and "option together with the others; " or "value; ")
      .. ending(name, t, nil, program, reason) .. "\n"
  end
  if not r and not listed then
    if T[name] and not t.open then return unknown(name, t, word) end
    return H.vis(name .. ": " .. bare(name, t, word)) .. ": the built-in " .. name .. " does not have this option; "
      .. ending(name, t, nil, program, reason) .. "\n"
  end
  return text(name .. ": " .. word:gsub("^(%-%a)=", "%1 "), "has this option, the built-in " .. name .. " does not", r)
end

-- for a utility that finds the word itself: when the original has the option, says so and ends the utility with its
-- status for a wrong option; else returns, and the utility writes what the original writes. a: the call
function M.refuse(name, word, status, a)
  local t = T[name]
  if not t then return end
  local spelling, r, message, listed = feature(name, t, letter(name, t, word, false))
  if not r and not listed and not message then return end
  if r then r = {r[1], C.fill(name, t, r[2], a, spelling, gonefn(name, t, spelling))} end
  vp.write(2, message or H.vis(name .. ": " .. spelling) .. ": " .. t.ref .. " has this option, the built-in " .. name
    .. " does not; " .. ending(name, t, r, H.program(R.cur, t.prog or name, t.starts)) .. "\n")
  error({k = "exit", n = status or 1}, 0)
end

return M
