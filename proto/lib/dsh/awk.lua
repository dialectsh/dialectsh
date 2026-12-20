-- SPDX-License-Identifier: MIT
-- dsh sublanguage `awk { … }` and `awk(args) { … }`: an awk program, run by dialectsh's own awk (in-process). MIT
-- The text is awk's own: `$1` is a field. dsh values go in through args: a map gives awk variables
-- (`awk([min: 3]) { $2 > min }`, passed through the environment, so awk never reads them as program text or escapes),
-- other values are input files (a list gives one per element). Without files the input is stdin or `.input(x)`.
-- awk's line numbers are those of the dsh file. Methods and results are those of run { }.
-- End rule: strings, comments and `\` are known; a brace in a regex must be balanced or written `\{`.
local sub, find = string.sub, string.find
local match = string.match
local RUN = require("run")
local M = {}
local KEY = {}
for w in ("BEGIN END BEGINFILE ENDFILE if else while for do in break continue next nextfile exit return delete function func getline print printf"):gmatch("%S+") do
  KEY[w] = true
end
local BUILTIN = {}
for w in ("length substr index split sub gsub match sprintf tolower toupper int sqrt exp log sin cos atan2 rand srand system close fflush and or xor compl lshift rshift mktime strftime strtonum systime NR NF FS OFS RS ORS FILENAME FNR SUBSEP RSTART RLENGTH ENVIRON ARGC ARGV CONVFMT OFMT"):gmatch("%S+") do
  BUILTIN[w] = true
end
-- the names an awk program sets itself (x = …, x++, for (x in a), getline x, a[…], a function's parameters): awk's own
local function awkown(text)
  local own = {}
  for n in text:gmatch("([%a_][%w_]*)%s*[-+*/%%^]?=[^=~]") do own[n] = true end
  for n in text:gmatch("([%a_][%w_]*)%s*%+%+") do own[n] = true end for n in text:gmatch("%+%+%s*([%a_][%w_]*)") do own[n] = true end
  for n in text:gmatch("([%a_][%w_]*)%s*%-%-") do own[n] = true end for n in text:gmatch("%-%-%s*([%a_][%w_]*)") do own[n] = true end
  for n in text:gmatch("for%s*%(%s*([%a_][%w_]*)%s+in") do own[n] = true end
  for n in text:gmatch("getline%s+([%a_][%w_]*)") do own[n] = true end
  for n in text:gmatch("([%a_][%w_]*)%s*%[") do own[n] = true end
  for n in text:gmatch("split%s*%([^,]*,%s*([%a_][%w_]*)") do own[n] = true end
  for ps in text:gmatch("func%a*%s+[%a_][%w_]*%s*%(([^)]*)%)") do for n in ps:gmatch("[%a_][%w_]*") do own[n] = true end end
  return own end
-- awk(name = v): a name awk's grammar keeps (a keyword, a function) or an array of its own (ARGV, ENVIRON) cannot be a
-- variable; the scalar ones (FS, OFS, NR …) can, as with awk -v FS=,
local NOTVAR = {ARGV = true, ENVIRON = true}
local function notvar(n)
  if KEY[n] or (BUILTIN[n] and n:find("^%l")) then return n .. " is awk's own word; give the value another name" end
  if NOTVAR[n] then return n .. " is an array of awk's own; give the value another name" end end
M.block = {args = true, named = {map = true, check = notvar}, methods = RUN.METHODS, commands = false,
  fence = true,
  parse = function(C, b)
    local src, p, depth = C.src, b.open + 1, 0
    local span = C.span or function() end         -- colours for the editor, found on the way to the end
    local names = {}
    local stop = b.fence and b.fence.z + 1
    if b.fence then p = b.fence.a end
    while true do local c = sub(src, p, p)
      if stop and p >= stop then break end
      if find(c, "[%a_]") then local w = match(src, "^[%a_][%w_]*", p) if KEY[w] then span("keyword", p, p + #w - 1)
        elseif not BUILTIN[w] and not find(src, "^%s*%(", p + #w) then names[#names + 1] = {n = w, at = p} end p = p + #w goto next end
      if find(c, "%d") then local n = match(src, "^%d+%.?%d*", p) span("number", p, p + #n - 1) p = p + #n goto next end
      if c == "" then C.fail(b.open, "A1", "unfinished awk block", true)
      elseif c == '"' then local q = p + 1
        while true do local d = sub(src, q, q) if d == "" or d == "\n" then C.fail(p, "A1", "unfinished string", d == "") end
          if d == "\\" then q = q + 2 elseif d == '"' then break else q = q + 1 end end
        span("string", p, q) p = q + 1
      elseif c == "\\" then p = p + 2
    elseif c == "/" and find(sub(src, b.open, p - 1), "[%(,~!&|{};=\n%s]%s*$") and not find(sub(src, b.open, p - 1),
        "[%w_%)%]$]%s+$") and not find(sub(src, b.open, p - 1), "[%w_%)%]]%s*[%+%-][%+%-]%s*$") then
      -- x++ / 2 divides
        local q = p + 1                           -- a regex: after an operator or at the start (awk's own rule, roughly)
        while true do local d = sub(src, q, q)
          if d == "" or d == "\n" then q = nil break end
          if d == "\\" then
            q = q + 2
          elseif d == "[" then
            local e = find(src, "]", q + 2, true) q = e and e + 1 or q + 1
          elseif d == "/" then
            break
          else
            q = q + 1
          end
        end
        if q then span("pattern", p, q) end
        p = q and q + 1 or p + 1                  -- no closing / on the line: a division after all
      elseif c == "#" then local e = find(src, "\n", p, true) or #src + 1 span("comment", p, e - 1) p = e
      elseif c == "{" then depth = depth + 1 p = p + 1
      elseif c == "}" then if depth == 0 then break end depth = depth - 1 p = p + 1
      else p = p + 1 end
      ::next:: end
    -- a bare name the program does not set, which the script has: awk's empty variable, not the value;
    -- the host refuses it unless awk([name: …]) gives it
    local text = b.fence and sub(src, b.fence.a, b.fence.z) or sub(src, b.open + 1, p - 1)
    local own, strays = awkown(text), {}
    for _, u in ipairs(names) do if not own[u.n] then strays[#strays + 1] = {n = u.n, at = u.at, code = "A2", awk = true,
      hint = u.n .. " in awk { } is awk's own variable (empty unless the program sets it), not the script's " .. u.n .. "; give it to awk: awk(" .. u.n
          .. " = " .. u.n .. ") { … }"}
    end
  end
    if b.fence then return {text = text, line = C.lineof(b.open), strays = strays}, b.fence.e + 1 end
    if C.span then C.span("awk", b.open + 1, p - 1) end
    return {text = text, line = C.lineof(b.open), strays = strays}, p + 1 end,
  lower = function(C, b, node, chain)
    local w = C.writer() w.sync(b.line)
    w.put("__d.B.awk.cmd(" .. node.line .. ", " .. C.q((node.text:gsub("\r\n", "\n"))))
    for _, a in ipairs(b.args or {}) do w.put(", ") w.put(a) end
    w.put(")")
    return RUN.chain(C, b, w, chain, {}) end}
return M
