-- SPDX-License-Identifier: MIT
-- rt/patchhead.lua: what stands before the first hunk of a patch, for lib/cmd/patch.lua: the format of the hunks, the
-- names of the two files (GNU diff and git write one with special characters as a C string literal) and git's extended
-- header lines (new, deleted, renamed, copied, mode, the mode of an unchanged one). Each line is read by itself: blank
-- or other lines between them do not matter. MIT
local formats = R.need("patchformats")
local M = {}

local ESCAPES = {a = "\a", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t", v = "\v", ["\\"] = "\\", ['"'] = '"'}

-- the C string literal TEXT starts with -> its value, the text after it | nil: there is none, or it is damaged
function M.literal(text)
  if text:sub(1, 1) ~= '"' then return end
  local out, i = {}, 2
  while i <= #text do
    local c = text:sub(i, i)
    if c == '"' then return table.concat(out), text:sub(i + 1) end
    if c == "\n" then return end
    if c == "\\" then
      local octal = text:match("^[0-3][0-7][0-7]", i + 1)
      c = octal and string.char(tonumber(octal, 8)) or ESCAPES[text:sub(i + 1, i + 1)]
      if not c then return end
      i = i + (octal and 3 or 1)
    end
    out[#out + 1] = c
    i = i + 1
  end
end

-- whether a header's time STAMP is the epoch, which diff -N writes for a missing file. diff -c writes it without a zone,
-- so GNU takes every time from 25 hours before it to 26 hours after it for that: the zones of both sides matter less
local MONTHS = {Jan = "01", Dec = "12"}
local DAYS = {["1969-12-30"] = -2, ["1969-12-31"] = -1, ["1970-01-01"] = 0, ["1970-01-02"] = 1}
local function epoch(stamp)
  local date, h, m, s, rest = stamp:match("^(%d+%-%d+%-%d+) (%d%d):(%d%d):(%d%d)%.?%d*(.*)$")
  if not date then
    local month, day, year
    month, day, h, m, s, year = stamp:match("^%a+ (%a+) +(%d+) (%d%d):(%d%d):(%d%d) (%d+)$")
    if not month then return false end
    date, rest = ("%s-%s-%02d"):format(year, MONTHS[month] or "", tonumber(day)), ""
  end
  if not DAYS[date] then return false end
  local sign, zh, zm = (rest == "" and os.date(" %z", 0) or rest):match("^ ([-+])(%d%d)(%d%d)$")
  if not sign then return false end
  local offset = (zh * 60 + zm) * 60
  local time = DAYS[date] * 86400 + (h * 60 + m) * 60 + s
  time = sign == "-" and time + offset or time - offset
  return time > -25 * 3600 and time < 26 * 3600
end

-- the name in a line "--- NAME", "+++ NAME" or "*** NAME", with a tab and a time after it or without ("": none),
-- whether it is the name of a missing file
local function filename(line)
  local text = line:sub(5)
  local name, rest = M.literal(text)
  if not name then
    if text:sub(1, 1) == '"' then return "" end
    name = text:match("^([^\t\n]+)\t") or text:match("^(%S+)") or ""
    rest = text:sub(#name + 1)
  end
  return name, name == "/dev/null" or epoch(rest:match("^\t([^\n]+)") or "")
end

-- a name that is all the rest of its line (rename from NAME)
local function whole(text)
  return M.literal(text) or text
end

local function below(name) return name:match("^[^/]*/+(.+)$") end

-- Where A ends in TEXT, "A B", when neither is quoted and both have the same name below their first directory: the
-- position of the blank between them | nil. The name below A's gets longer from one blank to the next and that below
-- B's no longer, so only one blank gives both the same length, and only there the names are compared: a line is a
-- megabyte when somebody wants it to be
local function twins(text)
  local left = text:match("^[^/]*/+()")
  local blank, slash = left and text:find(" ", left, true), left
  while blank do
    slash = slash > blank and slash or text:find("/", blank + 1, true)
    if not slash then return end
    local right = text:match("^/+()", slash)
    local rest = #text + 1 - right
    if blank - left > rest then return end
    if blank - left == rest and rest > 0 and text:sub(left, blank - 1) == text:sub(right) then return blank end
    blank = text:find(" ", blank + 1, true)
  end
end

-- Where A ends in TEXT, "A B", for the names of a rename or copy, OLD and NEW, below the first directories of A and B:
-- the position of the blank between them | nil
local function renames(text, old, new)
  local left = text:match("^[^/]*/+()")
  local blank = left and left + #old
  if not left or text:sub(left, blank) ~= old .. " " then return end
  return below(whole(text:sub(blank + 1))) == new and blank or nil
end

-- the two names of "diff --git A B". One with a space is not quoted: A ends where both have the same name below their
-- first directory, or the names of a rename or copy, OLD and NEW
local function gitnames(text, old, new)
  local from, rest = M.literal(text)
  if from then
    rest = rest:match("^ (.+)$")
    if not rest then return end
    return from, whole(rest)
  end
  local first = text:find(" ", 1, true)
  if not first then return end
  local blank
  if old then blank = renames(text, old, new) else blank = twins(text) end
  if not blank and old and text:find(" ", first + 1, true) then return "a/" .. old, "b/" .. new end
  blank = blank or first
  return text:sub(1, blank - 1), whole(text:sub(blank + 1))
end

-- one of git's extended header lines, LINE, into HEAD -> true: it is one
local PLAIN = {"^similarity index ", "^dissimilarity index ", "^GIT binary patch\n", "^Binary files "}
local MODES = {["old mode"] = "oldmode", ["new mode"] = "newmode", ["new file mode"] = "created",
  ["deleted file mode"] = "deleted"}
local function extended(head, line)
  local what, mode = line:match("^(%l[%l ]*mode) ([0-7]+)\n?$")
  if what and MODES[what] then
    head[MODES[what]] = tonumber(mode, 8)
    head.git = true
    return true
  end
  local verb, way, name = line:match("^(%l+) (%l+) ([^\n]+)")
  if (verb == "rename" or verb == "copy") and (way == "from" or way == "to") then
    head[way] = whole(name)
    if way == "from" then head.verb = verb
    elseif head.verb == verb then
      head.action = verb == "rename" and "renamed" or "copied"
      head.git = true
    end
    return true
  end
  if line:match("^index ") then
    head.git = true
    mode = line:match("^index %x+%.%.%x+ ([0-7]+)\n?$")
    if mode then head.mode = tonumber(mode, 8) end
    return true
  end
  for _, pattern in ipairs(PLAIN) do
    if line:match(pattern) then
      head.git = true
      if pattern:find("binary", 1, true) then head.binary = true end
      return true
    end
  end
end

-- a line "--- NAME", "+++ NAME", "*** NAME" or "Index: NAME" into the state S -> true: it is one
local KEYS = {["--- "] = "dash", ["+++ "] = "plus", ["*** "] = "star"}
local function nameline(s, line, i, cr)
  local key = KEYS[line:sub(1, 4)]
  if key then
    local name, gone = filename(line)
    if name ~= "" then s[key], s.at[key], s.gone[key], s.cr = name, i, gone, cr end
    return true
  end
  if line:match("^Index: %S") then
    s.index = whole(line:match("^Index: (.*%S)"))
    return true
  end
end

-- the names that the lines read so far give a patch in FORMAT, whether each is of a missing file | nil: none
local function names(s, format, named)
  local first, second = "dash", "plus"
  if format == "c" then first, second = "star", "dash" end
  if s[first] and s[second] then return s[first], s[second], s.gone[first], s.gone[second] end
  local old = s[first] or s[second] or s.star or s.index
  if old then return old, old end
  if s.gitline then return gitnames(s.gitline, s.head.from, s.head.to) end
  if named then return "", "" end
end

-- the format of the hunks that start with LINE | nil: none do
local function mark(s, line, nextline)
  if line:match("^@@ %-") then return "u" end
  if line:match("^%*%*%*%*%*%*%*%*") and (nextline:match("^%*%*%* %d") or s.star and s.dash) then return "c" end
  if line:match(formats.command) and nextline:match("^[<>] ") then return "n" end
end

-- the header read so far in S as one without hunks, which ends before the line AFTER | nil: it says nothing by itself
local function alone(s, after)
  local head = s.head
  if not s.gitline or not head.git then return end
  head.old, head.new = gitnames(s.gitline, head.from, head.to)
  if not head.old then head.old, head.new = "a/" .. (head.from or ""), "b/" .. (head.to or "") end
  if head.created then head.old, head.creating = "/dev/null", true end
  if head.deleted then head.new, head.deleting = "/dev/null", true end
  head.after = after
  return head
end

-- The first line of a header of its own after a rename or copy that is complete without hunks: its names are others
local function another(s)
  local head = s.head
  if not head.action or not (s.dash and s.plus) then return end
  local from, to = gitnames(s.gitline, head.from, head.to)
  local function same(name, own, line)
    return name == "/dev/null" or name == line or name == own or name:sub(-#own - 1) == "/" .. own
  end
  if not (same(s.dash, head.from, from) and same(s.plus, head.to, to)) then return math.min(s.at.dash, s.at.plus) end
end

-- the header read so far in S, with hunks in FORMAT that start at the line I (CR: it ends with one); then what names()
-- gave
local function complete(s, i, format, cr, old, new, creating, deleting)
  local head = s.head
  head.first, head.format = i, format
  head.old, head.new = old, new
  head.creating, head.deleting = creating, deleting
  if head.action then
    head.old, head.new = gitnames(s.gitline, head.from, head.to)
    if not head.old then head.old, head.new = "a/" .. head.from, "b/" .. head.to end
  end
  if s.cr ~= nil then cr = s.cr end
  head.cr = cr
  return head
end

-- the next line of LINES, the one with the number I, for the state S -> the header, when it ends here | nil
local function step(s, lines, i, named)
  local line = lines[i]
  local cr = line:sub(-2) == "\r\n"
  if cr then line = line:sub(1, -3) .. "\n" end
  local gitline = line:match("^diff %-%-git (.+)\n")
  if gitline then
    local head = alone(s, i)
    if head then return head end
    s.head, s.at, s.gone, s.gitline = {apart = s.text}, {}, {}, gitline
    s.dash, s.plus, s.star, s.index, s.cr, s.text = nil, nil, nil, nil, nil, nil
    return
  end
  local format = mark(s, line, lines[i + 1] or "")
  if format then
    -- (the first range line of a context hunk tells whether its lines have CRs, the names of other formats, as in GNU)
    if format == "c" then s.cr = (lines[i + 1] or ""):sub(-2) == "\r\n" end
    local old, new, creating, deleting = names(s, format, named)
    if old then
      local before = another(s)
      return before and alone(s, before) or complete(s, i, format, cr, old, new, creating, deleting)
    end
    if line:match("^@@ %-%d+%f[%D],?%d* %+%d+%f[%D],?%d* @@") then
      s.lost = s.lost or i
      s.torn = s.torn or not s.text
    end
  end
  if nameline(s, line, i, cr) or s.gitline and extended(s.head, line) then return end
  if not cr and line:match("^%d+%f[%D],?%d*[acd]\n$") then s.ed = s.ed or i end
  s.text = s.text or line:find("%S") ~= nil
end

-- The header of the first patch in LINES from the line FROM on. NAMED: the file to patch was given, so hunks need no
-- names before them.
-- -> {first = the line of the first hunk, or after = the line after a header of git's without hunks,
--     format = "u", "c" or "n", old, new = the names, creating, deleting = the first or the
--     second is of a missing file, cr = its lines end with a CR too,
--     action = "renamed" or "copied", from, to = the names in those lines, oldmode, newmode, created, deleted, mode =
--     git's modes, binary = a git binary diff, apart = other text stands before it},
--    or {ed = the line an ed script starts at, old = the file's name} | nil: there is none;
--    the line of a hunk that belongs to no patch: only blank lines are between it and the hunks before it, or no
--    header follows. (One in a message that a patch follows is a quotation.)
function M.read(lines, from, named)
  local s = {head = {}, at = {}, gone = {}}
  for i = from, #lines do
    local head = step(s, lines, i, named)
    if head then return head, from > 1 and s.torn and s.lost or nil end
  end
  local head = alone(s, #lines + 1)
  if not head and s.ed and from == 1 and (named or s.index) then head = {ed = s.ed, old = s.index} end
  return head, (not head or from > 1 and s.torn) and s.lost or nil
end
return M
