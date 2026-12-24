-- SPDX-License-Identifier: MIT
-- rt/starts.lua: the utilities that start a command their arguments, their environment or their input name, ours or the
-- host's program of that name: true, or a function (S, arguments, assignments before the command) that says whether
-- this call can. Untrusted, a call ours does not support is handed to the host's program only when it cannot (R.nohost,
-- lib/rt/policy.lua): the host's would start the host's bash, where the restricted mode does not reach. Named here is
-- what starts something; an option that may be an abbreviation of one counts, and so does a call that is not clear.
-- (Not here: a utility whose calls are never handed over, as split; and a program that the host's starts by its own
-- choice, as tar -z and file -z do: it is the system's, lib/rt/hostenv.lua.) t/policy-wrappers.sh compares this list
-- with its table and with the sources. MIT
local R = R

-- a variable the program would see: assigned before the command, or the shell's. Empty is unset
local function var(S, assigns, name)
  for i = assigns and #assigns or 0, 1, -1 do
    if assigns[i][1] == name then return assigns[i][2] ~= "" and assigns[i][2] or nil end
  end
  local v = R.get(S, name)
  return v ~= "" and v or nil
end
-- whether one of the options is among t.long (names) or t.short (letters), as getopt_long reads them: any start of a long
-- name counts, unless it is the whole name of another option (t.whole); t.value: the letters that take a value, which
-- is the rest of the word or the next one, "--" too. t.first: the first word needs no "-" (tar cf)
local function option(a, t)
  local open = false -- the word before may take this one as its value
  for i = 2, #a do
    local x = a[i]
    if x == "--" then
      if not open then return false end
      open = false
    elseif x:sub(1, 2) == "--" then
      local name = x:match("^%-%-([^=]*)")
      if not (" " .. (t.whole or "") .. " "):find(" " .. name .. " ", 1, true) then
        for l in t.long:gmatch("%S+") do
          if l:sub(1, #name) == name then return true end
        end
      end
      open = not x:find("=", 1, true)
    elseif x:match("^%-.") or t.first and i == 2 then
      open = false
      for l in x:gsub("^%-", ""):gmatch(".") do
        if (t.short or ""):find(l, 1, true) then return true end
        if (t.value or ""):find(l, 1, true) then
          open = x:sub(1, 1) ~= "-" or x:sub(-1) == l
          if x:sub(1, 1) == "-" then break end
        end
      end
    else
      open = false
    end
  end
  return false
end
-- the words of an options variable; one with quotes is not read
local function words(text)
  if text:find("[\"'\\]") then return nil end
  local a = {""}
  for w in text:gmatch("%S+") do a[#a + 1] = w end
  return a
end
-- an archive HOST:FILE, which tar and cpio reach through rsh or ssh: a word with a colon before any slash. One that
-- begins with "-" is an archive when the option before it may take a value; the value of another option (--mtime=12:00)
-- is none
local function remote(a)
  for i = 2, #a do
    local x, before = a[i], a[i - 1]
    if x:match("^[^/]*:") then
      if x:sub(1, 1) ~= "-" or x:match("^%-%-[fF][^=]*=") or x:match("^%-%w*[fFIO]") then return true end
      if before:match("^%-%-[fF][^=]*$") or before:match("^%-%w*[fFIO]$") or i == 3 and before:match("^%w*f") then
        return true
      end
    elseif x:match("^%-%-force%-l") then
      return false
    end
  end
  return false
end

local TAR = {
  long = "use-compress-program to-command checkpoint-action rsh-command rmt-command info-script new-volume-script "
    .. "multi-volume",
  short = "IFM", value = "bCfgHKLNTVX", whole = "checkpoint", first = true
}
local RG = {long = "pre hostname-bin", value = "ABCEMTdefgjmrt"}
local function only(t) return function(_, a) return option(a, t) end end

local M = {
  -- (system(), its pipes and -i's library: any program may have them)
  awk = true,
  -- (a server with CGI and modules, which its configuration names: ours serves one directory)
  httpd = true,
  env = true, nice = true, nohup = true, stdbuf = true, taskset = true, time = true, timeout = true, toybox = true,
  watch = true, xargs = true, sdiff = true,
  find = function(_, a)
    for i = 2, #a do
      if a[i]:match("^%-exec") or a[i]:match("^%-ok") then return true end
    end
    return false
  end,
  tar = function(S, a, assigns)
    local more = var(S, assigns, "TAR_OPTIONS")
    more = not more and {""} or words(more)
    local tape = var(S, assigns, "TAPE")
    return not more or option(a, TAR) or option(more, TAR) or remote(a) or remote(more) or remote({"", "-f", tape})
  end,
  cpio = function(_, a) return option(a, {long = "rsh-command", value = "CDEFHIMOR"}) or remote(a) end,
  rg = function(S, a, assigns) return var(S, assigns, "RIPGREP_CONFIG_PATH") ~= nil or option(a, RG) end,
  -- -T runs unzip, or what -TT names; a letter of -abc or of a value that may be one counts
  zip = function(S, a, assigns)
    local function tests(l)
      if not l then return true end
      for i = 2, #l do
        if l[i]:match("^%-[^-]*T") then return true end
      end
      return option(l, {long = "test unzip-command"})
    end
    for _, name in ipairs({"ZIPOPT", "ZIP"}) do
      local v = var(S, assigns, name)
      if v and tests(words(v)) then return true end
    end
    return tests(a)
  end,
  sort = only({long = "compress-program", value = "kStTo"}),
  -- (strip is found on PATH too)
  install = only({long = "strip strip-program", short = "s", value = "gmotS"}),
  -- the pager, the browser and groff, which options, variables and PATH name: only a call that prints where a page is
  -- starts none
  man = function(S, a, assigns)
    local where = false
    for i = 2, #a do
      local x = a[i]
      if x == "-w" or x == "-W" or x == "--where" or x == "--path" or x == "--location" or x == "--where-cat"
            or x == "--location-cat" then
        where = true
      elseif x:match("^%-") and x ~= "-a" and x ~= "--all" then
        return true
      end
    end
    return not where or var(S, assigns, "MANOPT") ~= nil
  end
}
return M
