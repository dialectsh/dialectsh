-- SPDX-License-Identifier: MIT
-- patch's command line as GNU patch 2.8 reads it (getopt_long through lib/clitools/clilib.opt.lua, its "****"
-- messages and statuses), the names of its backups (-b, -B, -Y, -z, -V) and its ed scripts (-e), for
-- lib/cmd/patch.lua. MIT
local opt = R.need("../clitools/clilib.opt")
local help = R.pure("gnuhelp")
local D = R.need("diffopts")
local M = {}

-- GNU patch's long options in the order of its table (an ambiguous abbreviation lists them so)
local SPEC = opt.spec {
  {"b", "backup"}, {"B", "prefix", arg = true}, {"t", "batch"}, {"Y", "basename-prefix", arg = true},
  {"c", "context"}, {"d", "directory", arg = true}, {"x", "debug", arg = true}, {"D", "ifdef", arg = true},
  {"e", "ed"}, {"E", "remove-empty-files"}, {"f", "force"}, {"F", "fuzz", arg = true}, {"g", "get", arg = true},
  {"help"}, {"i", "input", arg = true}, {"l", "ignore-whitespace"}, {"merge", arg = "?"}, {"n", "normal"},
  {"N", "forward"}, {"o", "output", arg = true}, {"p", "strip", arg = true}, {"r", "reject-file", arg = true},
  {"R", "reverse"}, {"s", "quiet", "silent"}, {"T", "set-time"}, {"u", "unified"}, {"v", "version"},
  {"V", "version-control", arg = true}, {"z", "suffix", arg = true}, {"Z", "set-utc"}, {"binary"}, {"verbose"},
  {"dry-run"}, {"backup-if-mismatch"}, {"no-backup-if-mismatch"}, {"posix"}, {"quoting-style", arg = true},
  {"reject-format", arg = true}, {"read-only", arg = true}, {"follow-symlinks"},
}
-- the letters lib/cmd/patch.lua reads, by the key of the option
local KEY = {backup = "b", batch = "t", context = "c", directory = "d", ed = "e", ["remove-empty-files"] = "E",
  force = "f", fuzz = "F", input = "i", ["ignore-whitespace"] = "l", normal = "n", forward = "N",
  output = "out", strip = "p", ["reject-file"] = "r", reverse = "R", quiet = "s", unified = "u",
  suffix = "z", prefix = "prefix", ["basename-prefix"] = "Y", ["dry-run"] = "D", ["backup-if-mismatch"] = "B",
  ["no-backup-if-mismatch"] = "V", verbose = "verbose", binary = "binary", posix = "posix", ["version-control"] = "vc"}
local CONTROL = {none = "none", off = "none", simple = "simple", never = "simple", existing = "existing",
  ["nil"] = "existing", numbered = "numbered", t = "numbered"}

-- "patch: **** MSG" and status 2
local function fatal(msg)
  vp.write(2, "patch: **** " .. msg .. "\n")
  return nil, 2
end

-- -> o, operands | nil, status
function M.parse(S, a)
  local argv = table.move(a, 2, #a, 1, {})
  local o, f = {}, {}
  for row, v in opt.each(SPEC, argv, {posixly = R.get(S, "POSIXLY_CORRECT") ~= nil}, f) do
    if not row then return nil, D.usage("patch", v) end
    local k = row.key
    if k == "help" or k == "version" then
      vp.write(1, k == "help" and help.text("patch") or help.version("patch", "GNU patch 2.8"))
      return nil, 0
    elseif k == "strip" and not v:match("^%d+$") then return fatal("strip count " .. v .. " is not a number")
    elseif k == "fuzz" and not v:match("^%d+$") then return fatal("fuzz factor " .. v .. " is not a number")
    elseif k == "get" and not v:match("^[+-]?%d+$") then return fatal("get option value " .. v .. " is not a number")
    elseif k == "version-control" and not CONTROL[v] then
      vp.write(2, "patch: invalid argument '" .. v .. "' for '--version-control or -V option'\n" ..
        "Valid arguments are:\n  - 'none', 'off'\n  - 'simple', 'never'\n  - 'existing', 'nil'\n" ..
        "  - 'numbered', 't'\n")
      return nil, 2
    elseif k == "reject-format" and v ~= "context" and v ~= "unified" then
      return nil, D.usage("patch", nil, "unrecognized reject format: " .. v)
    elseif k == "merge" or k == "ifdef" then
      vp.write(2, R.need("hints_util").call(S, "patch", {}, "--" .. k))
      return nil, 2
    end
    if KEY[k] then o[KEY[k]] = k == "version-control" and CONTROL[v] or v or true end
  end
  if #f > 2 then return nil, D.usage("patch", nil, f[3] .. ": extra operand") end
  o.vc = o.vc or CONTROL[R.get(S, "PATCH_VERSION_CONTROL") or R.get(S, "VERSION_CONTROL") or ""] or "existing"
  o.suffix = R.get(S, "SIMPLE_BACKUP_SUFFIX") or ".orig"
  return o, f
end

-- the backup of NAME (a path below the patch's directory DIR): any of -B PREFIX before it, -Y PREFIX before its
-- last component and -z SUFFIX after it, else NAME.~N~ (-V numbered, or existing when one is there) or NAME.orig
function M.backupname(o, dir, name)
  if o.prefix or o.Y or o.z then
    local folder, base = (name:match("^(.*/)") or ""), name:match("[^/]*$")
    return (o.prefix or "") .. folder .. (o.Y or "") .. base .. (o.z or "")
  end
  if o.vc == "numbered" or o.vc == "existing" then
    local folder, base = (name:match("^(.*/)") or ""), name:match("[^/]*$")
    local top = 0
    local at = folder:sub(1, 1) == "/" and folder or dir .. "/" .. (folder ~= "" and folder or ".")
    local list = require("dfs").readdir(at)
    for _, e in ipairs(list or {}) do
      local n = e[1]:sub(1, #base + 2) == base .. ".~" and e[1]:match("^%.~(%d+)~$", #base + 1)
      if n then top = math.max(top, tonumber(n)) end
    end
    if o.vc == "numbered" or top > 0 then return folder .. base .. ".~" .. (top + 1) .. "~" end
  end
  return name .. o.suffix
end

-- an ed script (N[,M]a, c, d and the text up to ".") applied to the lines of INPUT: -> text | nil
-- The lines stand in two stacks, those before the place of the last command and those after it with the nearest on top:
-- diff -e writes its commands from the end of the file to its start, so each line moves over only once. The last line of
-- the file gets a newline when it has none, as from ed
function M.ed(script, input)
  local lines = R.need("compare").lines
  if input ~= "" and input:sub(-1) ~= "\n" then input = input .. "\n" end
  local before, after, cmds = lines(input), {}, lines(script)
  local function seek(n)
    while #before > n do after[#after + 1] = table.remove(before) end
    while #before < n do before[#before + 1] = table.remove(after) end
  end
  local i = 1
  while cmds[i] do
    local from, to, op = cmds[i]:match("^(%d+)%f[%D],?(%d*)([acd])\n$")
    if not from then return nil end
    from, to = tonumber(from), tonumber(to) or tonumber(from)
    if to < from or to > #before + #after or op ~= "a" and from < 1 then return nil end
    i = i + 1
    seek(op == "a" and from or to)
    if op ~= "a" then
      for _ = from, to do table.remove(before) end
    end
    if op ~= "d" then
      while cmds[i] and cmds[i] ~= ".\n" do
        before[#before + 1] = cmds[i]
        i = i + 1
      end
      -- (the script ends in the middle of the text: ed fails)
      if not cmds[i] then return nil end
      i = i + 1
    end
  end
  seek(#before + #after)
  return table.concat(before)
end

return M
