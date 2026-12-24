-- SPDX-License-Identifier: MIT
-- rt/calloptions.lua: what a call says to a program whose option table is not ours, for the lists that judge a call
-- before the host's program gets it (lib/rt/starts.lua, lib/rt/refused.lua). MIT
local R = R
local M = {}

-- a variable the program would see: assigned before the command, or the shell's. Empty is unset
function M.var(S, assigns, name)
  for i = assigns and #assigns or 0, 1, -1 do
    if assigns[i][1] == name then return assigns[i][2] ~= "" and assigns[i][2] or nil end
  end
  local v = R.get(S, name)
  return v ~= "" and v or nil
end
-- the number of letters in x that take a value (the words after tar's first, "cbf", are the values of its letters)
local function values(x, letters)
  local n = 0
  for l in x:gmatch(".") do
    if letters:find(l, 1, true) then n = n + 1 end
  end
  return n
end
M.values = values
-- whether one of the options is among t.long (names) or t.short (letters), as getopt_long reads them: any start of a
-- long name counts, unless it is the whole name of another option (t.whole); t.value: the letters that take a value, which
-- is the rest of the word or the next one, "--" too (without t.value a "--" ends no options, as it may be a value
-- anywhere); t.maybe: those that take one in some programs of that name. t.first: the first word needs no "-", and the
-- values of its letters are the words after it (tar cbf 20 a)
function M.option(a, t)
  local maybe = (t.value or "") .. (t.maybe or "")
  local open = 0 -- so many of the next words may be values
  for i = 2, #a do
    local x = a[i]
    local after = open > 0 and open - 1 or 0
    if x == "--" then
      if open == 0 and t.value then return false end
    elseif x:sub(1, 2) == "--" then
      local name = x:match("^%-%-([^=]*)")
      if not (" " .. (t.whole or "") .. " "):find(" " .. name .. " ", 1, true) then
        for l in t.long:gmatch("%S+") do
          if l:sub(1, #name) == name then return true end
        end
      end
      if not x:find("=", 1, true) then after = math.max(after, 1) end
    elseif x:match("^%-.") then
      for k = 2, #x do
        local l = x:sub(k, k)
        if (t.short or ""):find(l, 1, true) then return true end
        if k == #x and maybe:find(l, 1, true) then after = math.max(after, 1) end
        if (t.value or ""):find(l, 1, true) then break end
      end
    elseif t.first and i == 2 then
      for l in x:gmatch(".") do
        if (t.short or ""):find(l, 1, true) then return true end
      end
      after = values(x, maybe)
    end
    open = after
  end
  return false
end
-- the other way round: where the call has the option for certain (nil: nowhere). It is written out, stands before the
-- first operand (where POSIXLY_CORRECT ends the options) and is no value of the option before it: that must be one known
-- to take none, as programs have options that their --help does not name (cpio --rename-batch-file). t: long (one name),
-- short (one letter), value and first as above, longvalue: the long ones with a value, nolong and noshort: the options
-- that take none; whole names and letters
function M.surely(a, t)
  local value = 0 -- so many of the next words are values
  local function among(list, name) return list and (" " .. list .. " "):find(" " .. name .. " ", 1, true) end
  for i = 2, #a do
    local x = a[i]
    local bare = t.first and i == 2 and x:match("^[^-]") ~= nil
    if value > 0 then
      value = value - 1
    elseif x == "--" or not bare and not x:match("^%-.") then
      return nil
    elseif x:sub(1, 2) == "--" then
      local name = x:sub(3)
      if name == t.long then return i end
      if among(t.longvalue, name) then
        value = 1
      elseif not name:find("=", 1, true) and not among(t.nolong, name) then
        return nil
      end
    else
      for k = bare and 1 or 2, #x do
        local l = x:sub(k, k)
        if l == t.short then return i end
        if t.value:find(l, 1, true) then
          if not bare then
            value = k == #x and 1 or 0
            break
          end
          value = value + 1
        elseif not t.noshort:find(l, 1, true) then
          return nil
        end
      end
    end
  end
  return nil
end
-- the words of an options variable; one with quotes is not read
function M.words(text)
  if text:find("[\"'\\]") then return nil end
  local a = {""}
  for w in text:gmatch("%S+") do a[#a + 1] = w end
  return a
end
-- the call with the words of its options variable put first (some programs read them so: its last option may take the
-- call's first word as its value)
function M.joined(more, a)
  local all = table.move(more, 1, #more, 1, {})
  return table.move(a, 2, #a, #all + 1, all)
end
-- cpio's options: those with a value, and those certain to have none (not -f, --nonmatching, which
-- takes one in bsdcpio)
M.CPIO = {
  value = "CDEFHIMORW", noshort = "0ABabcdiLklmnoprSstuVv",
  nolong = "absolute-filenames append create dereference device-independent dot extract force-local help ignore-devno "
    .. "ignore-dirnlink link list make-directories no-absolute-filenames no-preserve-owner null "
    .. "numeric-uid-gid only-verify-crc pass-through preserve-modification-time quiet rename renumber-inodes "
    .. "reproducible reset-access-time sparse swap swap-bytes swap-halfwords to-stdout unconditional usage verbose "
    .. "version",
  longvalue = "block-size directory file format io-size message owner pattern-file quote-chars quoting-style warning"
}
return M
