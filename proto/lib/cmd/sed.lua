-- SPDX-License-Identifier: MIT
-- sed: the command line as GNU sed 4.9 reads it (getopt_long through lib/clitools/clilib.opt.lua: its messages,
-- the whole usage on stderr with status 1 after a bad option or without a script), then the embedded toybox applet
-- with the options it knows. -u and --binary change nothing here (the applet writes each line as it goes), --debug
-- is accepted without its trace. MIT
local R = ...
local opt = R.need("../clitools/clilib.opt")
local help = R.pure("gnuhelp")
local M = {}

-- GNU sed's long options in the order of its table (an ambiguous abbreviation lists them so)
local SPEC = opt.spec {
  {"b", "binary"}, {"r", "E", "regexp-extended"}, {"debug"}, {"i", "in-place", arg = "?"},
  {"e", "expression", arg = true}, {"f", "file", arg = true}, {"l", "line-length", arg = true},
  {"z", "null-data", "zero-terminated"}, {"n", "quiet", "silent"}, {"posix"}, {"sandbox"}, {"s", "separate"},
  {"u", "unbuffered"}, {"version"}, {"help"}, {"follow-symlinks"},
}
local PLAIN = {["regexp-extended"] = "-E", ["null-data"] = "-z", quiet = "-n", separate = "-s", posix = "--posix",
  sandbox = "--sandbox", ["follow-symlinks"] = "--follow-symlinks"}

-- C's atoi, as GNU reads -l: leading blanks, a sign, the digits there are (none: 0)
local function atoi(s)
  local sign, digits = s:match("^%s*([+-]?)(%d*)")
  local n = math.tointeger(tonumber(digits ~= "" and digits or "0")) or math.maxinteger
  return sign == "-" and -n or n
end

-- -> argv for the applet | nil, the text for stderr, the status | nil, nil, 0, the text for stdout
function M.normalize(a, posix)
  local b = {"sed", jobtext = a.jobtext}
  local argv = table.move(a, 2, #a, 1, {})
  local operands, script = {}, false
  for row, v in opt.each(SPEC, argv, {posixly = posix and true or false}, operands) do
    if not row then return nil, "sed: " .. v .. "\n" .. help.text("sed"), 1 end
    local k = row.key
    if k == "version" then
      return nil, nil, 0, "sed (GNU sed) 4.9\ndialectsh " .. R.VERSION .. " supports --sandbox\n"
    elseif k == "help" then return nil, nil, 0, help.text("sed")
    elseif PLAIN[k] then b[#b + 1] = PLAIN[k]
    elseif k == "expression" or k == "file" then
      b[#b + 1] = k == "expression" and "-e" or "-f"
      b[#b + 1] = v
      script = true
    elseif k == "in-place" then b[#b + 1] = "-i" .. (v or "")
    elseif k == "line-length" then b[#b + 1] = "--line-length=" .. math.max(0, math.min(atoi(v), 1 << 30))
    end
  end
  if not script then
    if not operands[1] then return nil, help.text("sed"), 1 end
    b[#b + 1] = "-e"
    b[#b + 1] = table.remove(operands, 1)
  end
  b[#b + 1] = "--"
  table.move(operands, 1, #operands, #b + 1, b)
  return b
end

function M.accepts(a)
  return true
end

M.wraps = true

function M.run(S, a)
  -- (toybox tar runs "sed --tarxform" for --xform: the applet's own mode, not GNU's command line)
  if a[2] == "--tarxform" then return R.exec(S, a, nil, "util", {"applet"}) end
  local b, err, status, info = M.normalize(a, R.get(S, "POSIXLY_CORRECT"))
  if info then
    vp.write(1, info)
    return 0
  end
  if not b then
    vp.write(2, err)
    return status
  end
  return R.exec(S, b, nil, "util", {"applet"})
end

return M
