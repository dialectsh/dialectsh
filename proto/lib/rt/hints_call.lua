-- SPDX-License-Identifier: MIT
-- rt/hints_call.lua: a refused call of a utility, read as getopt reads it, so that a replacement can name the call's own
-- files and values (lib/rt/hints_util.lua). In a hint of lib/rt/hints/util.lua, {WHAT:DEFAULT} is
--   {call:sort F}  the call without what was refused       {rest:F}    the same without the utility's name
--   {flags:}       its other options, each after a blank   {all:F}     its operands
--   {one:F}        its only operand                        {first:F} {second:G}  the operands, when there are two
--   {value:N}      the value of the refused option         {kib:N}     that value, a size, in KiB
--   {-f:A}         the value of its option -f             {member:NAME}  its only operand, a name in an archive
--   {path:NAME}    the same without ./ at the start
--   {owner:-user U}  the value of --from=U:G as tests of find   {entry:NAME}  the second operand, a name in an archive
-- quoted for the shell; the defaults, all of them, when one cannot be shown: the call has an option that is not listed,
-- a word is long or has control characters, or the hint would drop an option that is not idle. MIT
local R, vp = R, vp
local M = {}

function M.has(list, key) return (" " .. (list or "") .. " "):find(" " .. key .. " ", 1, true) ~= nil end
local has = M.has
-- the row {SPELLINGS, HINT} of an option in the table of a utility
function M.row(t, key)
  for _, r in ipairs(t) do
    if has(r[1], key) then return r end
  end
  return has(t.none, key) and {key}
end

-- W for the shell, as a file name when it is an operand; nil for a word that a message does not show
local function quote(w, operand)
  if #w > 80 or w:find("%c") or w:find("\194[\128-\159]") then return nil end
  if operand and w:find("^%-.") then w = "./" .. w end
  -- (zsh reads =NAME as the path of NAME)
  return w:find("^[%w_@%%+:,./-][%w_@%%+=:,./-]*$") and w or R.quote(w)
end

-- whether an option takes a value: true (also the next word), "opt" (attached only), false; nil for one not listed
function M.taker(name, t)
  local spec = vp.tbopts(name) and R.need("tbopts").spec(name)
  if not spec and not t.takes then return nil end
  local gnu = (R.need("gnulong")[name] or ""):gsub("%s+", " ")
  return function(o)
    if has(t.takes, o) then return true end
    local long = o:match("^%-%-(.*)")
    local kind
    if spec and long then kind = spec.lo[long] elseif spec then kind = spec.sh[o:sub(2)] end
    if kind ~= nil then return kind end
    if M.row(t, o) or has(t.flags, o) or long and has(gnu, long) then return false end
    return nil
  end
end

-- tar cf A D: the letters of the first word, each with its value from the words that follow
local function oldstyle(a, takes)
  local out, i = {a[1]}, 3
  for l in a[2]:gmatch(".") do
    out[#out + 1] = "-" .. l
    if takes("-" .. l) == true then
      out[#out + 1] = a[i]
      i = i + 1
    end
  end
  return table.move(a, i, #a, #out + 1, out)
end

-- the words of the call: {opts = {{name, value, own}...}} (own: the value is a word of its own) or {operand}; nil when an
-- option is not listed
local function read(name, t, a)
  local takes = M.taker(name, t)
  if not takes then return nil end
  if name == "tar" and (a[2] or ""):find("^%a+$") then a = oldstyle(a, takes) end
  local words, i, over = {}, 2, false
  while a[i] do
    local w, word = a[i], {opts = {}}
    if over or w == "-" or w:sub(1, 1) ~= "-" then
      word = {operand = w}
    elseif w == "--" then
      over = true
    elseif w:sub(1, 2) == "--" then
      local nm, value = w:match("^([^=]+)=(.*)$")
      local kind = takes(nm or w)
      if kind == nil then return nil end
      local own = kind == true and not nm
      if own then i = i + 1 end
      word.opts[1] = {nm or w, own and a[i] or value, own}
    else
      for k = 2, #w do
        local kind, rest = takes("-" .. w:sub(k, k)), w:sub(k + 1)
        if kind == nil then return nil end
        local own = kind == true and rest == ""
        if own then i = i + 1 end
        word.opts[#word.opts + 1] = {"-" .. w:sub(k, k), own and a[i] or kind and rest ~= "" and rest or nil, own}
        if kind and rest ~= "" then break end
      end
    end
    words[#words + 1] = word
    i = i + 1
  end
  return words
end

-- find's words are its own: the refused one is followed by its value, the others stay as they are
local function readfind(a, refused)
  local words, i = {}, 2
  -- (GNU find takes no file beside the list)
  if refused == "-files0-from" and (a[2] or "-"):sub(1, 1) ~= "-" then return nil end
  while a[i] do
    if a[i] == refused then
      words[#words + 1] = {opts = {{refused, a[i + 1], true}}}
      i = i + 1
    else
      words[#words + 1] = {plain = a[i]}
    end
    i = i + 1
  end
  return words
end

local UNIT = {[""] = 1, K = 1024, M = 1048576, G = 1073741824, KB = 1000, MB = 1000000, GB = 1000000000}
local function kib(v)
  local n, unit = (v or ""):match("^(%d+)(%a*)$")
  local size = n and #n < 9 and UNIT[(unit:upper():gsub("IB$", ""))]
  return size and tostring((n * size + 1023) // 1024)
end

-- one option as it is written in a call; bare: without the - of a letter
local function spelled(o, bare)
  local long = o[1]:sub(1, 2) == "--"
  local text = (bare and not long) and o[1]:sub(2) or o[1]
  if not o[2] then return text, o[3] end
  local v = quote(o[2])
  if not v then return nil end
  return text .. (o[3] and " " or long and "=" or "") .. v, true
end

-- --from=U:G of chown and chgrp for find
local function owner(v)
  local user, group = (v or ""):match("^([^:]*):?(.*)$")
  local out = {}
  if user ~= "" then out[1] = quote(user) and "-user " .. quote(user) end
  if group ~= "" then out[#out + 1] = quote(group) and "-group " .. quote(group) end
  return #out > 0 and v:sub(-1) ~= ":" and table.concat(out, " ") or nil
end

-- what the words of the call are in a hint; refused: the option of the message; gone(option, value): whether an option
-- is refused
local function parts(name, words, refused, gone)
  local p = {["all"] = {}, flags = {}, rest = {}, kept = {}, value = nil}
  for _, w in ipairs(words) do
    if w.operand or w.plain then
      local q = quote(w.operand or w.plain, w.operand)
      if not q then return nil end
      if w.operand then p.all[#p.all + 1], p.member = q, w.operand end
      if w.operand and #p.all == 2 then p.entry = w.operand end
      p.absolute = p.absolute or (w.operand or ""):sub(1, 1) == "/"
      p.rest[#p.rest + 1] = q
    else
      local text
      for _, o in ipairs(w.opts) do
        if gone(o[1], o[2]) then
          if p.value == nil and refused:sub(1, #o[1]) == o[1] then p.value = o[2] end
        else
          local s = spelled(o, text ~= nil)
          if not s then return nil end
          text = (text or "") .. s
          p.kept[o[1]] = o[2] or true
        end
      end
      if text then
        p.flags[#p.flags + 1] = " " .. text
        p.rest[#p.rest + 1] = text
      end
    end
  end
  p.call = table.concat({name, table.unpack(p.rest)}, " ")
  return p
end

local function get(p, t, what)
  local all = p.all
  if what == "call" then return p.call end
  if what == "rest" then return table.concat(p.rest, " ") end
  if what == "flags" then return table.concat(p.flags) end
  if what == "all" then return #all > 0 and table.concat(all, " ") or nil end
  if what == "owner" then return owner(p.value) end
  -- (unzip reads a name as a pattern: [-]x is -x, and no option)
  if what == "entry" then return #all == 2 and quote((p.entry:gsub("^%-", "[-]"))) or nil end
  if what == "member" or what == "path" then
    local m = #all == 1 and p.member:gsub("(.)/+$", "%1")
    return m and quote(what == "path" and m:gsub("^%./+", "") or m) or nil
  end
  if what == "one" then return #all == 1 and all[1] or nil end
  if what == "first" or what == "second" then return #all == 2 and all[what == "first" and 1 or 2] or nil end
  if what == "kib" then
    for o in (t.units or ""):gmatch("%S+") do if p.kept[o] then return nil end end
    return kib(p.value)
  end
  local v = what == "value" and p.value or p.kept[what]
  return type(v) == "string" and v ~= "" and v ~= "-" and quote(v) or nil
end

local TOKEN = "{(%-?%a+):([^{}]*)}"
local function defaults(hint) return (hint:gsub(TOKEN, "%2")) end

-- HINT with the parts of the call a of the utility NAME in place of its tokens
function M.fill(name, t, hint, a, refused, gone)
  if not hint or not hint:find(TOKEN) then return hint end
  local words
  if name == "find" then words = a and readfind(a, refused) else words = a and read(name, t, a) end
  local p = words and parts(name, words, refused, gone)
  if not p then return defaults(hint) end
  if p.absolute and t.absolute and hint:find("{member:", 1, true) then return t.absolute end
  if not hint:find("{call:", 1, true) and not hint:find("{rest:", 1, true) and not hint:find("{flags:", 1, true) then
    for o in pairs(p.kept) do
      if not has(t.idle, o) and not hint:find("{" .. o .. ":", 1, true) then return defaults(hint) end
    end
  end
  local missing = false
  local text = hint:gsub(TOKEN, function(what)
    local s = get(p, t, what)
    missing = missing or not s
    return s
  end)
  -- (awk -v reads backslashes in its value)
  if text:find("awk -v", 1, true) and ((p.member or "") .. (p.value or "")):find("\\", 1, true) then missing = true end
  return (missing or #text > 360) and defaults(hint) or text
end

-- the other options of the call that ours refuses too: a list of their names
function M.others(name, t, a, first, gone)
  local words = a and name ~= "find" and read(name, t, a)
  local out, seen = {}, {[first:match("^%-%w") or first] = true}
  for _, w in ipairs(words or {}) do
    for _, o in ipairs(w.opts or {}) do
      if not seen[o[1]] and gone(o[1], o[2]) then out[#out + 1] = o[1] end
      seen[o[1]] = true
    end
  end
  return out
end

return M
