-- SPDX-License-Identifier: MIT
-- Originally written by Jan Kotek for Appubox.
-- file: file(1)-compatible type detection for common formats (see the filetype module). No libmagic database.
-- Options: -b -i/--mime --mime-type --mime-encoding -L -h -N -E -s -e TEST --exclude[-quiet] TEST -F SEP -f NAMEFILE -0? (unsupported) -v
local args = { ... }
local ft = require "filetype"

local function usage_fail(msg) io.stderr:write("file: ", msg, "\nUsage: file [-bhiLNsv] [--mime-type] [--mime-encoding] [-f namefile]... [-F separator] [file ...]\n"); os.exit(1) end
local o = { sep = ":" }
local operands, lists = {}, {}
local i = 1
local only = false
local unsupported = { z = 1, Z = 1, k = 1, r = 1, d = 1, m = 1, C = 1, p = 1, P = 1, l = 1, S = 1, c = 1, ["0"] = 1, n = 1, I = 1 }
-- -e/--exclude TEST: the tests file 5.46 names; those this file does not perform anyway are accepted and change nothing
local tests = { apptype = 1, ascii = 1, cdf = 1, compress = 1, csv = 1, elf = 1, encoding = 1, json = 1, simh = 1, soft = 1, tar = 1, text = 1, tokens = 1 }
local function exclude(t, quiet)
  if not t then usage_fail("option '--exclude' requires an argument") end
  if tests[t] then o.ex = o.ex or {}; o.ex[t] = true elseif not quiet then usage_fail("unknown test '" .. t .. "'") end
end
while i <= #args do
  local a = args[i]
  if only or a == "-" or a:sub(1, 1) ~= "-" then operands[#operands + 1] = a
  elseif a == "--" then only = true
  elseif a == "--brief" then o.b = true
  elseif a == "--mime" then o.mime = true
  elseif a == "--mime-type" then o.mime_type = true
  elseif a == "--mime-encoding" then o.mime_enc = true
  elseif a == "--dereference" then o.L = true
  elseif a == "--no-dereference" then o.L = false
  elseif a == "--no-pad" then o.N = true
  elseif a == "--special-files" then o.s = true
  elseif a == "--separator" then i = i + 1; o.sep = args[i] or usage_fail("option requires an argument")
  elseif a == "--files-from" then i = i + 1; lists[#lists + 1] = args[i] or usage_fail("option requires an argument")
  elseif a == "--exclude" then i = i + 1; exclude(args[i])
  elseif a == "--exclude-quiet" then i = i + 1; exclude(args[i], true)
  elseif a:find("^%-%-exclude=") then exclude(a:sub(11))
  elseif a:find("^%-%-exclude%-quiet=") then exclude(a:sub(17), true)
  elseif a == "--version" then io.write("file-5.46 (dialectsh file, no magic database)\n"); os.exit(0)
  elseif a == "--help" then io.write("Usage: file [OPTION...] [FILE...]\n(dialectsh file: -b -i --mime-type --mime-encoding -L -h -N -E -s -e -F -f)\n"); os.exit(0)
  elseif a:sub(1, 2) == "--" then usage_fail("unsupported option " .. a .. " (dialectsh file)")
  else
    local j = 2
    while j <= #a do
      local c = a:sub(j, j)
      if c == "b" then o.b = true elseif c == "i" then o.mime = true elseif c == "L" then o.L = true
      elseif c == "h" then o.L = false elseif c == "N" then o.N = true elseif c == "E" then o.E = true
      elseif c == "s" then o.s = true elseif c == "v" then io.write("file-5.46 (dialectsh file, no magic database)\n"); os.exit(0)
      elseif c == "F" or c == "f" or c == "e" then
        local v = a:sub(j + 1); if v == "" then i = i + 1; v = args[i] end
        if not v then usage_fail("option requires an argument -- '" .. c .. "'") end
        if c == "F" then o.sep = v elseif c == "e" then exclude(v) else lists[#lists + 1] = v end
        break
      elseif unsupported[c] then usage_fail("unsupported option -" .. c .. " (dialectsh file)")
      else usage_fail("invalid option -- '" .. c .. "'") end
      j = j + 1
    end
  end
  i = i + 1
end
local names = #lists == 0 and operands or {}
for _, path in ipairs(lists) do
  local h = (path == "-") and io.stdin or io.open(path, "rb")
  if not h then io.stderr:write("file: Cannot open `", path, "' (No such file or directory)\n"); os.exit(1) end
  while true do
    local line, why = h:read("l")
    if not line then
      if h ~= io.stdin then h:close() end
      if why then io.stderr:write("file: ", path, ": ", why, "\n"); os.exit(1) end
      break
    end
    names[#names + 1] = line
  end
end
if #lists > 0 then table.move(operands, 1, #operands, #names + 1, names) end
if #names == 0 then usage_fail("missing file operand") end
if os.getenv("POSIXLY_CORRECT") and o.L == nil then o.L = true end

local wid = 0
for _, n in ipairs(names) do
  local shown = (n == "-") and "/dev/stdin" or n
  local w = utf8.len(shown) or #shown
  if w > wid then wid = w end
end
local rc = 0
for _, n in ipairs(names) do
  local shown = (n == "-") and "/dev/stdin" or n
  local okd, desc, mime, cs = pcall(ft.describe, n, { follow = o.L, special = o.s, ex = o.ex })
  if not okd then desc, mime, cs = "data", "application/octet-stream", "binary" end   -- never abort the whole run
  local text
  local unread = not desc and cs   -- it opened, but cannot be read: file(1) says so in the line and in the status
  if unread then
    text, rc = mime, 1
  elseif not desc then
    if o.E then
      io.stdout:write(shown, o.sep, " ")
      io.stdout:flush()
      io.stderr:write("ERROR: ", (mime:gsub("^cannot open", "cannot stat")), "\n")
      rc = 1
      goto continue
    end
    text = mime; mime, cs = nil, nil
  elseif o.mime_type then text = mime
  elseif o.mime_enc then text = cs or "binary"
  elseif o.mime then text = cs and (mime .. "; charset=" .. cs) or mime
  else text = desc end
  if not desc and not unread and (o.mime or o.mime_type) then text = "cannot open `" .. n .. "' (No such file or directory)" end
  if o.b then io.stdout:write(text, "\n")
  else
    local pad = o.N and 0 or (wid - (utf8.len(shown) or #shown))
    io.stdout:write(shown, o.sep, string.rep(" ", pad), " ", text, "\n")
  end
  ::continue::
end
io.stdout:flush()
os.exit(rc)
