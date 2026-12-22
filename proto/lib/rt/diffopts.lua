-- SPDX-License-Identifier: MIT
-- The command lines of diff and sdiff as GNU diffutils 3.10 reads them (getopt_long through
-- lib/clitools/clilib.opt.lua), with its messages ("Try 'diff --help'", missing and extra operands, bad lengths and
-- widths, conflicting output styles), and the helpers cmp and diff3 share: lib/rt/diff.lua, lib/cmd/cmp.lua,
-- lib/cmd/diff3.lua. MIT
local opt = R.need("../clitools/clilib.opt")
local help = R.pure("gnuhelp")
local M = {}

-- TOOL: MSG and the line that points to --help; -> 2
function M.usage(tool, getopt, msg)
  vp.write(2, tool .. ": " .. (getopt or msg) .. "\n" .. tool .. ": Try '" .. tool .. " --help' for more information.\n")
  return 2
end

-- TOOL: MSG (not under -s); -> 2
function M.fail(tool, msg, quiet)
  if not quiet then vp.write(2, tool .. ": " .. msg .. "\n") end
  return 2
end

-- a size as GNU's xstrtoumax reads it with diffutils' suffixes (k K M G ... with B: powers of 1000, iB or alone:
-- of 1024). -> integer | nil
local POW = {k = 1, K = 1, M = 2, G = 3, T = 4, P = 5, E = 6, Z = 7, Y = 8}
function M.size(s)
  local digits, suffix = s:match("^%s*%+?(%d+)(%a*)$")
  if not digits then return nil end
  local n = math.tointeger(tonumber(digits)) or math.maxinteger
  if suffix == "" then return n end
  local p, rest = POW[suffix:sub(1, 1)], suffix:sub(2)
  if not p or not (rest == "" or rest == "B" or rest == "iB") then return nil end
  local base = rest == "B" and 1000 or 1024
  for _ = 1, p do
    if n > math.maxinteger // base then return math.maxinteger end
    n = n * base
  end
  return n
end

-- a line with its tabs expanded to stops every TAB columns, counted from its start (-t, -E)
function M.expand(s, tab)
  local col, t = 0, {}
  for ch in s:gmatch("[^\128-\191][\128-\191]*") do
    if ch == "\t" then
      local n = tab - col % tab
      t[#t + 1] = (" "):rep(n)
      col = col + n
    else
      t[#t + 1] = ch
      if ch ~= "\n" then col = col + 1 end
    end
  end
  return table.concat(t)
end

-- a basic regular expression (GNU's, as -I and -F take) as the extended one vp.regex reads: \( \) \{ \} \| \+ \?
-- are the operators, the bare characters literals; a bracket expression stays as it is
function M.ere(re)
  local t, i = {}, 1
  while i <= #re do
    local c = re:sub(i, i)
    if c == "\\" and i < #re then
      local d = re:sub(i + 1, i + 1)
      t[#t + 1] = d:find("[(){}|+?]") and d or "\\" .. d
      i = i + 2
    elseif c == "[" then
      local j = i + 1
      if re:sub(j, j) == "^" then j = j + 1 end
      if re:sub(j, j) == "]" then j = j + 1 end
      while j <= #re and re:sub(j, j) ~= "]" do
        if re:sub(j, j) == "[" and re:sub(j + 1, j + 1):find("[:.=]") then
          j = (re:find(re:sub(j + 1, j + 1) .. "]", j + 2, true) or #re) + 1
        end
        j = j + 1
      end
      t[#t + 1] = re:sub(i, j)
      i = j + 1
    else
      t[#t + 1] = c:find("[(){}|+?]") and "\\" .. c or c
      i = i + 1
    end
  end
  return table.concat(t)
end

-- GNU diff's long options are in alphabetical order (an ambiguous abbreviation lists them so); ---no-directory
-- is GNU's hidden option, accepted and ignored
local DIFF = opt.spec {
  {"-no-directory"}, {"binary"}, {"q", "brief"}, {"changed-group-format", arg = true}, {"color", arg = "?"},
  {"context", arg = "?"}, {"c"}, {"C", arg = true}, {"e", "ed"}, {"x", "exclude", arg = true},
  {"X", "exclude-from", arg = true}, {"t", "expand-tabs"}, {"f", "forward-ed"}, {"from-file", arg = true},
  {"help"}, {"horizon-lines", arg = true}, {"D", "ifdef", arg = true}, {"w", "ignore-all-space"},
  {"B", "ignore-blank-lines"}, {"i", "ignore-case"}, {"ignore-file-name-case"},
  {"I", "ignore-matching-lines", arg = true}, {"b", "ignore-space-change"}, {"E", "ignore-tab-expansion"},
  {"Z", "ignore-trailing-space"}, {"inhibit-hunk-merge"}, {"T", "initial-tab"}, {"L", "label", arg = true},
  {"left-column"}, {"line-format", arg = true}, {"d", "minimal"}, {"N", "new-file"},
  {"new-group-format", arg = true}, {"new-line-format", arg = true}, {"no-dereference"},
  {"no-ignore-file-name-case"}, {"normal"}, {"old-group-format", arg = true}, {"old-line-format", arg = true},
  {"l", "paginate"}, {"palette", arg = true}, {"n", "rcs"}, {"r", "recursive"}, {"s", "report-identical-files"},
  {"sdiff-merge-assist"}, {"p", "show-c-function"}, {"F", "show-function-line", arg = true},
  {"y", "side-by-side"}, {"H", "speed-large-files"}, {"S", "starting-file", arg = true}, {"strip-trailing-cr"},
  {"suppress-blank-empty"}, {"suppress-common-lines"}, {"tabsize", arg = true}, {"a", "text"},
  {"to-file", arg = true}, {"unchanged-group-format", arg = true}, {"unchanged-line-format", arg = true},
  {"P", "unidirectional-new-file"}, {"unified", arg = "?"}, {"u"}, {"U", arg = true}, {"v", "version"},
  {"W", "width", arg = true}, {"h"},
  {"0"}, {"1"}, {"2"}, {"3"}, {"4"}, {"5"}, {"6"}, {"7"}, {"8"}, {"9"},
}
local SDIFF = opt.spec {
  {"diff-program", arg = true}, {"d", "minimal"}, {"help"}, {"W", "ignore-all-space"},
  {"B", "ignore-blank-lines"}, {"i", "ignore-case"}, {"I", "ignore-matching-lines", arg = true},
  {"b", "ignore-space-change"}, {"E", "ignore-tab-expansion"}, {"Z", "ignore-trailing-space"},
  {"l", "left-column"}, {"o", "output", arg = true}, {"H", "speed-large-files"}, {"strip-trailing-cr"},
  {"s", "suppress-common-lines"}, {"t", "expand-tabs"}, {"tabsize", arg = true}, {"a", "text"},
  {"v", "version"}, {"w", "width", arg = true},
}

-- the single letters lib/rt/diff.lua and lib/rt/diffout.lua read, by the key of an option without a value
local FLAG = {brief = "q", ["expand-tabs"] = "t", ["ignore-all-space"] = "w", ["ignore-blank-lines"] = "B",
  ["ignore-case"] = "i", ["ignore-space-change"] = "b", ["ignore-tab-expansion"] = "E",
  ["ignore-trailing-space"] = "Z", ["initial-tab"] = "T", ["left-column"] = "l", minimal = "d",
  ["new-file"] = "N", recursive = "r", ["report-identical-files"] = "s", ["sdiff-merge-assist"] = "M",
  ["strip-trailing-cr"] = "R", ["suppress-common-lines"] = "S", text = "a", ["unidirectional-new-file"] = "P",
  ["suppress-blank-empty"] = "suppressblank", ["show-c-function"] = "p", ["no-dereference"] = "noderef"}
-- the output style each option selects
local STYLE = {c = "context", C = "context", context = "context", u = "unified", U = "unified",
  unified = "unified", ed = "ed", rcs = "rcs", ["forward-ed"] = "forward", normal = "normal",
  ["side-by-side"] = "side", ifdef = "ifdef", ["line-format"] = "ifdef", ["old-line-format"] = "ifdef",
  ["new-line-format"] = "ifdef", ["unchanged-line-format"] = "ifdef", ["old-group-format"] = "ifdef",
  ["new-group-format"] = "ifdef", ["unchanged-group-format"] = "ifdef", ["changed-group-format"] = "ifdef"}
local COLOR = {never = "never", always = "always", auto = "auto"}

-- a word of the command line as diff -r repeats it in its "diff ..." lines: in single quotes when the shell would
-- read it otherwise
local function quote(w)
  if w ~= "" and not w:find("[^%w_@%%+,./:%-]") then return w end
  return "'" .. w:gsub("'", "'\\''") .. "'"
end

-- the value of one option into o; -> nil | the message for M.usage
local function apply(o, k, v)
  if STYLE[k] then
    if o.style and o.style ~= STYLE[k] then return "conflicting output style options" end
    o.style = STYLE[k]
  end
  if k == "C" or k == "U" or k == "context" or k == "unified" then
    if v then
      local n = M.size(v)
      if not n or v:find("%a") then return "invalid context length '" .. v .. "'" end
      o.context = math.max(o.context or 0, n)
    end
  elseif FLAG[k] then o[FLAG[k]] = true
  elseif k:match("format$") then
    o.formats = o.formats or {}
    o.formats[k] = v
  elseif k == "ifdef" then o.D = v
  elseif k == "label" then
    if #o.L == 2 then return false, "too many file label options" end
    o.L[#o.L + 1] = v
  elseif k == "exclude" then o.x[#o.x + 1] = v
  elseif k == "exclude-from" then
    local fd, e = vp.open(v, "r")
    if not fd then return false, v .. ": " .. tostring(e) end
    local t = {}
    repeat
      local d = vp.read(fd, 65536)
      t[#t + 1] = d
    until not d or d == ""
    vp.close(fd)
    for line in table.concat(t):gmatch("[^\n]+") do o.x[#o.x + 1] = line end
  elseif k == "ignore-matching-lines" then o.I[#o.I + 1] = v
  elseif k == "show-function-line" then o.F[#o.F + 1] = v
  elseif k == "width" or k == "tabsize" or k == "horizon-lines" then
    local n = M.size(v)
    if not n or v:find("%a") or n == 0 and k ~= "horizon-lines" then
      return "invalid " .. (k == "horizon-lines" and "horizon length" or k) .. " '" .. v .. "'"
    end
    o[k] = n
  elseif k == "color" then
    o.color = COLOR[v or "auto"]
    if not o.color then return "invalid color '" .. v .. "'" end
  elseif k == "palette" or k == "from-file" or k == "to-file" or k == "output" or k == "diff-program"
      or k == "starting-file" then
    o[k] = v
  elseif k == "version" or k == "help" or k == "paginate" then o[k] = true
  elseif k == "ignore-file-name-case" then o.namecase = true
  elseif k == "no-ignore-file-name-case" then o.namecase = nil
  end
end

-- argv of diff or sdiff: -> o, operands | nil, status. o.opts: the option words for diff -r's lines
function M.parse(S, a)
  local tool = a[1] == "sdiff" and "sdiff" or "diff"
  local argv = table.move(a, 2, #a, 1, {})
  local o = {L = {}, x = {}, I = {}, F = {}, opts = {}}
  local operands, last, seen = {}, 0, 0
  -- (options that change nothing: GNU's own diff ignores them too, or they ask for what is done anyway)
  local IGNORED = {h = true, binary = true, ["inhibit-hunk-merge"] = true, ["speed-large-files"] = true,
    ["-no-directory"] = true}
  for row, v, _, at in opt.each(tool == "sdiff" and SDIFF or DIFF, argv,
      {posixly = R.get(S, "POSIXLY_CORRECT") ~= nil}, operands) do
    if not row then return nil, M.usage(tool, v) end
    local k = row.key
    local msg, plain
    if not k:match("^%d$") and not IGNORED[k] then msg, plain = apply(o, k, v) end
    -- (sdiff hands its width and tab size to diff, which complains about them)
    if msg then return nil, M.usage(tool == "sdiff" and (k == "width" or k == "tabsize") and "diff" or tool, nil, msg) end
    if plain then return nil, M.fail(tool, plain) end
    -- the words of this option: those after the last one's, less the operands met in between
    local skip = #operands - seen
    for i = last + 1, at do
      if argv[i] ~= "--" then
        if skip > 0 then skip = skip - 1 else o.opts[#o.opts + 1] = quote(argv[i]) end
      end
    end
    last, seen = math.max(last, at), #operands
  end
  if o.version then
    vp.write(1, help.version(tool, "GNU diffutils 3.10"))
    return nil, 0
  end
  if o.help then
    vp.write(1, help.text(tool))
    return nil, 0
  end
  -- never accepted in silence: the output would be another one than was asked for
  local no = o.paginate and "-l (--paginate): pipe the output through pr" or o.namecase and "--ignore-file-name-case"
  -- (side by side, the lines after an ignored change would stand beside the wrong ones, and one could go missing)
  if (o.B or #o.I > 0) and (tool == "sdiff" or o.style == "side") then
    return nil, M.fail(tool, "-B and -I are not supported by the built-in " .. tool .. " side by side")
  end
  if no then return nil, M.fail(tool, "not supported by the built-in diff: " .. no) end
  if o["from-file"] and o["to-file"] then return nil, M.fail(tool, "--from-file and --to-file both specified") end
  if not (o["from-file"] or o["to-file"]) then
    if #operands == 0 then return nil, M.usage(tool, nil, "missing operand after '" .. tool .. "'") end
    if #operands == 1 then return nil, M.usage(tool, nil, "missing operand after '" .. operands[1] .. "'") end
    if #operands > 2 then return nil, M.usage(tool, nil, "extra operand '" .. operands[3] .. "'") end
  end
  if o.p then o.F[#o.F + 1] = "^[[:alpha:]$_]" end
  return o, operands
end

return M
