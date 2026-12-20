-- SPDX-License-Identifier: MIT
-- dsh sublanguage `sh { … }` and `sh(a, b) { … }`: a POSIX sh island, run by dialectsh's own sh (never PATH). MIT
-- The text is sh's own: `$x` is a shell variable, not a dsh value. dsh values go in as positional parameters
-- (`sh(a, b)` gives $1 $2; a list gives one parameter per element) or as the environment (`.env([K: v])`).
-- The text is padded with line ends, so sh reports the line of the dsh file. Syntax is checked when the script loads.
-- Methods and results are those of run { } (lib/dsh/run.lua, M.chain).
local sub, find, match, concat = string.sub, string.find, string.match, table.concat
local RUN = require("run")
local M = {}

-- p just after an opener; returns the position after the matching closer (")" or "}").
-- Knows sh quotes, backslash, comments, $( ), ${ }, ` `, here-documents; a `}` or `)` in any of them does not end the block.
local function scanner(src, fail)
  local heres = {}                                -- here-document ends waiting for the next line end
  local function skipheres(p)                    -- p after a line end: skip the bodies
    while #heres > 0 do local h = table.remove(heres, 1)
      while true do
        if p > #src then fail(h.at, "H1", "unfinished here-document (no line '" .. h.word .. "')", true) end
        local e = find(src, "\n", p, true) or #src + 1
        local l = sub(src, p, e - 1) if h.tabs then l = match(l, "^\t*(.*)$") end
        p = e + 1
        if l == h.word then break end
      end
    end
    return p end
  local scan
  local function dq(p)                            -- p after '"'
    while true do local c = sub(src, p, p)
      if c == "" then fail(p - 1, "H1", "unfinished quote", true)
      elseif c == '"' then return p + 1
      elseif c == "\\" then p = p + 2
      elseif c == "$" and sub(src, p + 1, p + 1) == "(" then p = scan(p + 2, ")")
      elseif c == "$" and sub(src, p + 1, p + 1) == "{" then p = scan(p + 2, "}", true)
      elseif c == "`" then local e = find(src, "`", p + 1, true) if not e then fail(p, "H1", "unfinished `", true) end p = e + 1
      else p = p + 1 end end end
  function scan(p, closer, param)                -- param: inside ${ }, where any '}' closes
    local start = p - 1
    while true do local c = sub(src, p, p)
      if c == "" then
        fail(start, "H1", closer == "}" and "unfinished sh block: as in sh, a '}' ends it only as a word of its own (after a blank, ';' or a line end): sh { echo a }, not sh { echo a}; braces inside a word ({a,b}) are text" or "unfinished '('", true)
    elseif c == closer and (closer == ")" or param or p == start + 1 or find(sub(src, p - 1, p - 1), "[%s;&|]")) then
      return p + 1   -- `}` ends a group only as a word of its own
      elseif c == "\n" then p = skipheres(p + 1)
      elseif c == "'" then local e = find(src, "'", p + 1, true) if not e then fail(p, "H1", "unfinished quote", true) end p = e + 1
      elseif c == '"' then p = dq(p + 1)
      elseif c == "\\" then p = p + 2
      elseif c == "`" then local e = find(src, "`", p + 1, true) if not e then fail(p, "H1", "unfinished `", true) end p = e + 1
      elseif c == "#" and (p == 1 or find(sub(src, p - 1, p - 1), "[%s;&|()]")) then p = find(src, "\n", p, true) or #src + 1
    elseif c == "{" and (p == 1 or find(sub(src, p - 1, p - 1), "[%s;&|()]")) and find(sub(src, p + 1, p + 1), "^[%s]") then
      p = scan(p + 1, "}")   -- a group: '{' as a word of its own
      elseif c == "{" then p = p + 1              -- {a,b}, a{: text, as in sh
      elseif c == "(" then p = scan(p + 1, ")")
      elseif c == "$" and find(sub(src, p + 1, p + 1), "[({]") then p = scan(p + 2, sub(src, p + 1, p + 1) == "(" and ")" or "}", true)
      elseif c == "<" and sub(src, p + 1, p + 1) == "<" and sub(src, p + 2, p + 2) ~= "<" then
        local q = p + 2 local tabs = sub(src, q, q) == "-" if tabs then q = q + 1 end
        q = match(src, "^[ \t]*()", q)
        local w, e = match(src, "^(['\"]?)", q), nil
        local word
        if w ~= "" then e = find(src, w, q + 1, true) if not e then fail(q, "H1", "unfinished quote", true) end word = sub(src, q + 1, e - 1) e = e + 1
        else word = match(src, "^[^%s;&|()<>]+", q) if not word then fail(p, "H1", "'<<' needs a word") end e = q + #word word = word:gsub("\\", "") end
        heres[#heres + 1] = {word = word, tabs = tabs, at = p}
        p = e
      else p = p + 1 end
    end
  end
  return scan
end
M.scanner = scanner

-- the editor's colours inside the block: the sh prompt's own scanner (pure, never raises), its positions moved to ours;
-- command names and paths go out as cmd/word spans, so the prompt checks them as it does in run { }
local TOOL
local function inner(C, a, z)
  if TOOL == nil then local ok, t = pcall(require, "shtool") TOOL = ok and t or false end
  if not TOOL or z < a then return end
  local ok, r = pcall(TOOL.scan, sub(C.src, a, z), 0) if not ok then return end
  local d = a - 1
  for _, x in ipairs(r.spans) do C.span(x[1], x[2] + d, x[3] + d) end
  for _, n in ipairs(r.names) do
    if n.kind == "command" and n.text then C.span("cmd", n.a + d, n.b + d, n.text)
    elseif n.kind == "path" and n.text then C.span("word", n.a + d, n.b + d, {text = n.text}) end end end
-- $name in the text where name is the script's own val (sh { rm -rf "$dir"/* } with dir unset in sh): the names
-- sh itself sets in the text (name=, for name, read name, local name, getopts) are sh's
function M.ownvars(text)
  local own = {}
  for n in text:gmatch("([%a_][%w_]*)=") do own[n] = true end
  for n in text:gmatch("for%s+([%a_][%w_]*)") do own[n] = true end
  for l in text:gmatch("read%s+([^;&|\n]*)") do for n in l:gmatch("[%a_][%w_]*") do own[n] = true end end
  for l in text:gmatch("local%s+([^;&|\n]*)") do for n in l:gmatch("[%a_][%w_]*") do own[n] = true end end
  for n in text:gmatch("getopts%s+%S+%s+([%a_][%w_]*)") do own[n] = true end
  return own end
-- the $name and ${name uses outside single quotes, with their offsets; a here-document's body is read at the line end
-- after its <<: one with a quoted delimiter (<<'EOF', <<"EOF", <<\EOF) expands nothing, so it has no uses
function M.uses(text)
  local o, p, n, q, hd = {}, 1, #text, false, {}
  local function use(at) local nm = text:match("^{?([%a_][%w_]*)", at + 1) if nm then o[#o + 1] = {n = nm, at = at - 1} end end
  while p <= n do local c = text:sub(p, p)
    if c == "'" and not q then local e = text:find("'", p + 1, true) p = (e or n) + 1
    elseif c == "\\" then p = p + 2
    elseif c == '"' then q = not q p = p + 1
    elseif c == "$" then use(p) p = p + 1
    elseif c == "<" and not q and text:match("^<<[^<]", p) then
      local tabs, w, e = text:match("^<<(%-?)[ \t]*([^%s;&|<>()]+)()", p)
      if w then hd[#hd + 1] = {d = w:gsub("[\\'\"]", ""), quoted = w:find("[\\'\"]") ~= nil, tabs = tabs == "-"} p = e else p = p + 2 end
    elseif c == "\n" and #hd > 0 then p = p + 1
      for _, h in ipairs(hd) do
        while p <= n do local e = text:find("\n", p, true) or n + 1 local l = text:sub(p, e - 1)
          if (h.tabs and l:gsub("^\t+", "") or l) == h.d then p = e + 1 break end
          if not h.quoted then local a = p while a < e do local b = text:sub(a, a)
            if b == "\\" then a = a + 1 elseif b == "$" then use(a) end a = a + 1 end end
          p = e + 1 end end
      hd = {}
    else p = p + 1 end end
  return o end
-- sh(dir = out) { … "$dir" … }: a named value is a variable of the block's sh. It goes in as a positional parameter and
-- is taken from there before the text runs (dir=$1; shift), so its bytes are never sh text. sh's own variables are
-- refused as names: the block's environment or its parsing would change
local SPECIAL = {}
for w in ("IFS PATH ENV CDPATH HOME PS1 PS2 PS4 OPTIND OPTARG OPTERR LINENO PPID PWD OLDPWD SHELL MAIL MAILCHECK MAILPATH LANG LC_ALL LC_CTYPE LC_COLLATE LC_MESSAGES LC_NUMERIC NLSPATH FCEDIT HISTFILE HISTSIZE TERM TMPDIR"):gmatch("%S+") do
  SPECIAL[w] = true
end
local NAMED = {check = function(n)
  if SPECIAL[n] then
    return n .. " is a variable sh itself reads; give the value another name, or set it for the block with .env([" .. n .. ": …])"
  end
end}
M.block = {args = true, named = NAMED, methods = RUN.METHODS, commands = true, shvars = {own = M.ownvars, uses = M.uses},
  fence = true,
  parse = function(C, b)
    if b.fence then
      if C.span then
        inner(C, b.fence.a, b.fence.z)
      end
      return {text = sub(C.src, b.fence.a, b.fence.z), line = C.lineof(b.fence.a), at = b.fence.a}, b.fence.e + 1
    end
    local e = scanner(C.src, C.fail)(b.open + 1, "}")
    if C.span then C.span("sh", b.open + 1, e - 2) inner(C, b.open + 1, e - 2) end
    return {text = sub(C.src, b.open + 1, e - 2), line = C.lineof(b.open), at = b.open + 1}, e end,
  -- dialectsh --check: the text as the script's load checks it (lib/runtime.lua R.blockcheck)
  verify = function(b, node) return {lang = "sh", line = b.line, text = node.text, nline = node.line} end,
  lower = function(C, b, node, chain)
    -- sh counts lines from 1: pad to the line of the '{'; a CRLF script's CRs go. It runs with errexit and
    -- pipefail, as run { } does: set +e in the block for sh's own rule. They are
    -- sh's options (sh -e -o pipefail), not a set command in the text, which a policy could refuse
    local text = node.text:gsub("\r\n", "\n")
    -- the named values: on the text's first line, so sh's line numbers stay those of the dsh file
    -- ${10} and on need the braces: $10 is ${1}0
    if b.named then
      local t = {}
      for i, x in ipairs(b.named) do
        t[i] = x.n .. "=${" .. i .. "}"
      end text = concat(t, " ") .. "; shift " .. #b.named .. "; " .. text
    end
    text = string.rep("\n", node.line - 1) .. text
    C.prologue("__d.B.sh.check(" .. b.line .. ", " .. C.q(text) .. ")")
    local w = C.writer() w.sync(b.line)
    w.put('__sh.block(' .. (b.named and #b.named or 0) .. ', "sh", "-e", "-o", "pipefail", "-c", ' .. C.q(text) .. ', __d.B.sh.name()')
    -- the values are worked out in the order they are written (the positional ones first), then the named ones are put
    -- in front (__d.shfront), where the text takes them from
    local both = b.named and b.args and #b.args > 0
    if both then w.put(", __d.shfront(" .. #b.named) end
    for _, a in ipairs(b.args or {}) do if both then w.put(", __sh.v(__d.arg(") w.put(a) w.put("))") end end
    for _, x in ipairs(b.named or {}) do w.put(", __sh.v(__d.shone(" .. C.q(x.n) .. ", ") w.put(x.f) w.put("))") end
    if both then w.put(")") else for _, a in ipairs(b.args or {}) do w.put(", __sh.v(__d.arg(") w.put(a) w.put("))") end end
    w.put(")")
    return RUN.chain(C, b, w, chain, {}) end}
return M
