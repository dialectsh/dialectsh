-- SPDX-License-Identifier: MIT
-- grep's command line as GNU grep 3.11 reads it (getopt_long through lib/clitools/clilib.opt.lua, with GNU's
-- diagnostics and statuses), turned into the options the embedded toybox applet and the -P matcher of
-- lib/cmd/grep.lua read. MIT
local M = {}
local opt = R.need("../clitools/clilib.opt")
local help = R.pure("gnuhelp")

local USAGE = "Usage: grep [OPTION]... PATTERNS [FILE]...\nTry 'grep --help' for more information.\n"

-- GNU grep's long options in the order of its table: an ambiguous abbreviation lists them in this order
local SPEC = opt.spec {
  {"G", "basic-regexp"}, {"E", "extended-regexp"}, {"F", "fixed-regexp", "fixed-strings"}, {"P", "perl-regexp"},
  {"A", "after-context", arg = true}, {"B", "before-context", arg = true}, {"binary-files", arg = true},
  {"b", "byte-offset"}, {"C", "context", arg = true}, {"color", "colour", arg = "?"}, {"c", "count"},
  {"D", "devices", arg = true}, {"d", "directories", arg = true}, {"R", "dereference-recursive"},
  {"exclude", arg = true}, {"exclude-from", arg = true}, {"exclude-dir", arg = true},
  {"f", "file", arg = true}, {"l", "files-with-matches"}, {"L", "files-without-match"}, {"help"},
  {"include", arg = true}, {"i", "y", "ignore-case"}, {"no-ignore-case"}, {"T", "initial-tab"},
  {"label", arg = true}, {"line-buffered"}, {"n", "line-number"}, {"x", "line-regexp"},
  {"m", "max-count", arg = true}, {"h", "no-filename"}, {"no-group-separator"}, {"group-separator", arg = true},
  {"s", "no-messages"}, {"Z", "null"}, {"z", "null-data"}, {"o", "only-matching"}, {"q", "quiet", "silent"},
  {"r", "recursive"}, {"e", "regexp", arg = true}, {"v", "invert-match"}, {"a", "text"}, {"U", "binary"},
  {"u", "unix-byte-offsets"}, {"V", "version"}, {"H", "with-filename"}, {"w", "word-regexp"},
  {"I"}, {"X", arg = true},
  {"0"}, {"1"}, {"2"}, {"3"}, {"4"}, {"5"}, {"6"}, {"7"}, {"8"}, {"9"},
}

-- the flags passed on as they are, by the row's key
local PLAIN = {["byte-offset"] = "-b", count = "-c", ["files-with-matches"] = "-l",
  ["files-without-match"] = "-L", ["initial-tab"] = "--initial-tab", ["line-buffered"] = "--line-buffered",
  ["line-number"] = "-n", ["line-regexp"] = "-x", ["no-filename"] = "-h", ["no-group-separator"] =
  "--no-group-separator", ["no-messages"] = "-s", null = "-Z", ["null-data"] = "-z", ["only-matching"] = "-o",
  quiet = "-q", ["invert-match"] = "-v", ["with-filename"] = "-H", ["word-regexp"] = "-w"}
local MATCHER = {["basic-regexp"] = "G", ["extended-regexp"] = "E", ["fixed-regexp"] = "F", ["perl-regexp"] = "P"}
local XMATCHER = {grep = "G", egrep = "E", fgrep = "F", perl = "P", awk = "E", gawk = "E", posixawk = "E"}
local COLOR = {always = "always", yes = "always", force = "always", never = "never", no = "never",
  none = "never", auto = "auto", tty = "auto", ["if-tty"] = "auto"}
-- the largest count the applet takes; a larger one (GNU: up to INTMAX_MAX) means the same in practice
local BIG = 2147483647

-- a number as GNU's xstrtoimax reads it: blanks, a sign, digits. -> the integer (clamped) | nil
local function imax(s)
  local sign, digits = s:match("^%s*([+-]?)(%d+)$")
  if not digits then return nil end
  local n = math.tointeger(tonumber(digits)) or math.maxinteger
  return sign == "-" and -n or n
end

-- GNU's argmatch: the word, or the only listed one it begins. -> word | nil, the message for stderr
local function argmatch(v, list, option)
  local found
  for _, w in ipairs(list) do
    if w == v then return w end
  end
  for _, w in ipairs(list) do
    if v ~= "" and w:sub(1, #v) == v then
      if found then
        found = false
        break
      end
      found = w
    end
  end
  if found then return found end
  local t = {"grep: ", found == false and "ambiguous" or "invalid", " argument '", v, "' for '", option,
    "'\nValid arguments are:\n"}
  for _, w in ipairs(list) do t[#t + 1] = "  - '" .. w .. "'\n" end
  return nil, table.concat(t) .. USAGE
end

-- the whole of a file (- standard input): -> text | nil, error
function M.slurp(path)
  local fd, e
  if path == "-" then fd = 0 else fd, e = vp.open(path, "r") end
  if not fd then return nil, e end
  local chunks = {}
  while true do
    local d, err = vp.read(fd, 65536)
    if not d then
      if fd ~= 0 then vp.close(fd) end
      return nil, err
    end
    if d == "" then break end
    chunks[#chunks + 1] = d
  end
  if fd ~= 0 then vp.close(fd) end
  return table.concat(chunks)
end

-- one option (row key k, value v) into the state st; -> nil | the message for stderr, its status
local function apply(st, k, v, warn)
  local out = st.out
  local function context(n)
    local x = imax(v)
    if not x or x < 0 then return "grep: " .. v .. ": invalid context length argument\n" end
    st[n] = x
  end
  if MATCHER[k] or k == "X" then
    local m = MATCHER[k] or XMATCHER[v]
    if not m then return "grep: invalid matcher " .. v .. "\n" end
    if st.mode and st.mode ~= m then return "grep: conflicting matchers specified\n" end
    st.mode = m
  elseif PLAIN[k] then out[#out + 1] = PLAIN[k]
  elseif k == "regexp" or k == "file" then
    out[#out + 1] = k == "regexp" and "-e" or "-f"
    out[#out + 1] = v
    st.pats = st.pats + 1
  elseif k == "ignore-case" or k == "no-ignore-case" then st.ignore = k == "ignore-case"
  elseif k == "after-context" or k == "before-context" or k == "context" then return context(k:sub(1, 1):upper())
  elseif k == "max-count" then
    st.m = imax(v)
    if not st.m then return "grep: invalid max count\n" end
  elseif k == "binary-files" then
    if v == "text" or v == "without-match" then st.binary = v == "text" and "-a" or "-I"
    elseif v == "binary" then st.binary = nil
    else return "grep: unknown binary-files type\n" end
  elseif k == "text" or k == "I" then st.binary = k == "text" and "-a" or "-I"
  elseif k == "directories" then
    local w, msg = argmatch(v, {"read", "recurse", "skip"}, "--directories")
    if not w then return msg, 1 end
    st.dir = w
  elseif k == "devices" then
    if v ~= "read" and v ~= "skip" then return "grep: unknown devices method\n" end
  elseif k == "recursive" or k == "dereference-recursive" then st.dir = k == "recursive" and "recurse" or "deref"
  elseif k == "exclude-dir" then
    -- (GNU drops the trailing slashes of a directory pattern: --exclude-dir=s/ skips s)
    out[#out + 1] = "--exclude-dir=" .. (v:match("^(.-[^/])/+$") or v)
  elseif k == "include" or k == "exclude" or k == "label" or k == "group-separator" then
    out[#out + 1] = "--" .. k .. "=" .. v
  elseif k == "exclude-from" then
    local data, e = M.slurp(v)
    if not data then return "grep: " .. v .. ": " .. tostring(e) .. "\n" end
    for line in data:gmatch("[^\n]+") do out[#out + 1] = "--exclude=" .. line end
  elseif k == "color" then
    st.color = COLOR[v or "auto"]
    -- (GNU: a WHEN it does not know asks for the help text, which goes to stdout with status 0)
    if not st.color then st.help = true end
  elseif k == "unix-byte-offsets" then
    if warn then warn("warning: --unix-byte-offsets (-u) is obsolete") end
  elseif k == "version" or k == "help" then st[k] = true
  end
end

-- -> argv for the applet (b.color: the colour mode asked for) | b, message, info, status: message is the whole
-- text for stderr, info the text for stdout. warn(text) prints a warning at once, as GNU does while it reads
function M.normalize(a, posix, warn)
  local b = {"grep", jobtext = a.jobtext}
  local argv = table.move(a, 2, #a, 1, {})
  local st = {mode = a[1] == "egrep" and "E" or a[1] == "fgrep" and "F" or nil, pats = 0, out = {}}
  local operands, lastdigit, num = {}, nil, ""
  for row, v, _, at in opt.each(SPEC, argv, {posixly = posix and true or false}, operands) do
    if not row then return b, "grep: " .. v .. "\n" .. USAGE, nil, 2 end
    local k = row.key
    if k:match("^%d$") then
      -- -NUM: the digits of one word make one number (-15), a new word starts again
      num = (lastdigit == at and num or "") .. k
      st.C = imax(num)
      lastdigit = at
    else
      local msg, status = apply(st, k, v, warn)
      if msg then return b, msg, nil, status or 2 end
      lastdigit = nil
    end
  end
  if st.version then return b, nil, help.version("grep", "GNU grep 3.11") end
  if st.help then return b, nil, help.text("grep") end
  if st.pats == 0 and not operands[1] then return b, USAGE, nil, 2 end
  if st.mode and st.mode ~= "G" then b[#b + 1] = "-" .. st.mode end
  if st.ignore then b[#b + 1] = "-i" end
  if st.binary then b[#b + 1] = st.binary end
  local dir = ({skip = "--directories=skip", recurse = "-r", deref = "-R"})[st.dir]
  if dir then b[#b + 1] = dir end
  for _, k in ipairs {"A", "B", "C"} do
    if st[k] then b[#b + 1] = "-" .. k .. math.min(st[k], BIG) end
  end
  if st.m and st.m >= 0 then b[#b + 1] = "-m" .. math.min(st.m, BIG) end
  if st.color and st.color ~= "never" then b[#b + 1] = "--color=" .. st.color end
  table.move(st.out, 1, #st.out, #b + 1, b)
  b[#b + 1] = "--"
  table.move(operands, 1, #operands, #b + 1, b)
  b.color = st.color
  return b
end

-- GNU grep 3.8 and later warn about GREP_COLOR when colour is in effect and GREP_COLORS does not set mt=
function M.colorwarning(legacy, colors)
  if not legacy or legacy == "" or not legacy:match("^[%d;]+$") then return nil end
  for item in (colors or ""):gmatch("[^:]+") do
    if item:match("^mt=") then return nil end
  end
  return "grep: warning: GREP_COLOR='" .. legacy .. "' is deprecated; use GREP_COLORS='mt=" .. legacy .. "'\n"
end

-- The PCRE path prints its own records, including context and file lists.
function M.colors(spec,legacy,invert)
  local codes={fn="35",ln="32",se="36",ms="01;31",mc="01;31"}
  if legacy and legacy:match("^[%d;]+$") then codes.ms,codes.mc=legacy,legacy end
  local erase,reverse="\27[K",false
  for item in (spec or ""):gmatch("[^:]+") do
    local key,value=item:match("^(%a+)=([%d;]*)$")
    if key=="mt" then codes.ms,codes.mc=value,value
    elseif key then codes[key]=value
    elseif item=="ne" then erase=""
    elseif item=="rv" then reverse=true end
  end
  if reverse and invert then codes.sl,codes.cx=codes.cx,codes.sl end
  local reset="\27[m"..erase
  for key,code in pairs(codes) do codes[key]=code~="" and ("\27["..code.."m"..erase) or nil end
  local function paint(key,text)
    if codes[key] then return codes[key]..text..reset end
    return text
  end
  local function highlight(re,line,context)
    local base=codes[context and "cx" or "sl"] or ""
    local match=codes[context and "mc" or "ms"]
    if not match or context~=(invert==true) then
      return paint(context and "cx" or "sl",line)
    end
    local parts,from,init={},1,1
    while init<=#line do
      local first,last=re:find(line,init)
      if last and not first then error(last,0) end
      if not first then break end
      if first<=last then
        parts[#parts+1]=base..line:sub(from,first-1)..match..line:sub(first,last)..reset
        from=last+1
      end
      init=math.max(first,last)+1
    end
    if from<=#line then parts[#parts+1]=paint(context and "cx" or "sl",line:sub(from)) end
    return table.concat(parts)
  end
  return paint,highlight
end
return M
