-- SPDX-License-Identifier: MIT
-- input mode of the POSIX sh frontend: prompt, colours, completion, the loop. Only sh; other languages bring their own. MIT
local C, SES = R.need("../edit/complete"), R.need("../edit/session")
local FA = R.need("../edit/facts") local F = FA.new(true) -- answers at once until the loop runs (tests)
local tty, fs = require("dtty"), require("dfs")
local A = R.need("../edit/args") local ours = A.ours
local T = assert(vp.libload(DSH_LIB .. "/sh/tool.lua", {string = string, table = table, math = math, ipairs = ipairs, pairs = pairs}))()
local M = {}
local BUILTIN = {}  -- one line for each builtin worth describing
for l in ([[cd change directory;echo print words;printf formatted output;read read a line;export export variables;unset remove variables;set shell options;shift drop arguments;eval run text as commands;exec replace the shell;exit end the shell;return leave a function;break leave a loop;continue next turn;trap run on signals;wait wait for jobs;jobs list jobs;kill send a signal;test evaluate a condition;true succeed;false fail;pwd current directory;umask creation mask;alias define an alias;unalias remove an alias;type what a name is;command run without functions;getopts parse options;times times used;. run a file here;: do nothing;hash remember paths;ulimit limits;readonly make constant]]):gmatch("[^;]+") do
  local n, d = l:match("^(%S+) (.*)$") BUILTIN[n] = d
end
local KW = {"if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case", "esac"}
local function pathvar(S) return C.abspath(R.get(S, "PATH") or "/usr/bin:/bin", vp.getcwd()) end
local function home(S) return R.get(S, "HOME") end
-- the directory a name is about: questions about one that does not answer are not repeated
local function where(S, p)
  if p:find("^~/") and home(S) then
    p = home(S) .. p:sub(2)
  end
  if p:sub(1, 1) ~= "/" then
    p = (vp.getcwd() or "/") .. "/" .. p
  end
  return p:match("^(.*)/[^/]*$") or "/"
end
local function programs(S) local p = F:get("programs", "PATH", pathvar(S)) return p and p.set end
local function stat(S, p) return F:get("stat", where(S, p), p) end

-- what a command word is; nil when unknown. o: another shell's names ({builtins = {name = desc}, keywords = {...}}, bash)
local function known(S, name, o)
  if S.aliases and S.aliases[name] then return "builtin" end
  if S.funcs[name] or BUILTIN[name] or R.special[name] or (o and o.builtins[name]) then return "builtin" end
  if name:find("/", 1, true) then
    local p = name:gsub("^~/", function()
      return (home(S) or "~") .. "/"
    end)
    local st = stat(S, p)
    return st and (st.type == "d" and "path" or st.x and "command") or nil, st == nil
  end
  if ours()[name] or vp.isapplet(name) then return "command" end
  local ps = programs(S) if not ps then return nil, true end return ps[name] and "command" or nil end

function M.spans(S, buf, cur, xo)
  local r = T.scan(buf, cur) local o = r.spans
  local budget = 12
  for _, n in ipairs(r.names) do
    if n.kind == "command" and n.text then local k, unsure = known(S, n.text, xo)
      -- no red while the word is still being typed and could become a command
      if k then o[#o + 1] = {k == "path" and "path" or k, n.a, n.b} elseif unsure then elseif not n.touched then o[#o + 1] = {"unknown", n.a, n.b}
    else
      local pre = false
      for p in pairs(programs(S) or {}) do
        if p:sub(1, #n.text) == n.text then
          pre = true
          break
        end
      end
      if not pre and not next(S.funcs, nil) then
        for b in pairs(BUILTIN) do
          if b:sub(1, #n.text) == n.text then
            pre = true
            break
          end
        end
      end
        if not pre and not n.text:find("/", 1, true) then o[#o + 1] = {"unknown", n.a, n.b} end end
    elseif n.kind == "path" and n.text and n.text ~= "" and budget > 0 then budget = budget - 1
      local p = n.text if p:find("^~/") and home(S) then p = home(S) .. p:sub(2) end
      if stat(S, p) then o[#o + 1] = {"path", n.a, n.b} end end end
  return o end

local function commandnames(S, xo) local o, seen = {}, {}
  local function add(n, d, k) if not seen[n] then seen[n] = true o[#o + 1] = {text = n, desc = d, kind = k} end end
  for n, f in pairs(S.funcs) do if f then add(n, "function") end end
  for n, v in pairs(S.aliases or {}) do add(n, "alias: " .. tostring(v)) end
  for n, d in pairs(BUILTIN) do add(n, d) end
  for n, d in pairs(xo and xo.builtins or {}) do add(n, d) end
  for _, n in ipairs(xo and xo.keywords or KW) do add(n, "keyword") end
  for n in pairs(ours()) do local s = C.spec(n) add(n, s and s[1] or "utility") end
  for n in pairs(F:need("programs", "PATH", pathvar(S)).set) do local s = C.spec(n) add(n, s and s[1] or "command") end
  return o end
local function variables(S, dollar) local o = {}
  for n, v in pairs(S.vars) do if v.v ~= nil and n:find("^[%a_][%w_]*$") then local t = tostring(v.v):gsub("%c", "?")
    if n:find("TOKEN") or n:find("SECRET") or n:find("PASS") or n:find("KEY") then
      t = "(hidden)"
    end o[#o + 1] = {text = n, desc = t ~= "" and t or "(empty)"}
  end
end
return o
end

-- completion at the cursor: {items, first, last}
function M.complete(S, buf, cur, xo)
  local ctx = T.scan(buf, cur).ctx
  if not ctx or ctx.kind == "comment" then return nil end
  -- a name at the end of a double-quoted word left open: the quote is closed and a space follows (as bash's)
  if ctx.kind == "variable" then
    local l, more = C.filter(variables(S), ctx.prefix, 5000)
    local o = {}
    local q = ctx.word and ctx.word.open == '"' and cur > #buf and '"' or ""
    for i, it in ipairs(l) do
      o[i] = {text = it.text .. (ctx.brace and not ctx.closed and "}" or "") .. q, show = it.text, desc = it.desc, space = q ~= "" or nil}
    end
    return {items = o, first = ctx.first, last = ctx.last, more = more} end
  if ctx.dynamic then -- $VAR/… : only plain leading variables are followed, for file names
    local v, rest = ctx.raw:match('^"?%$(%b{})(.*)$') if v then v = v:sub(2, -2) else v, rest = ctx.raw:match('^"?%$([%a_][%w_]*)(.*)$') end
    if rest and ctx.raw:find('^"') then rest = rest:gsub('^"/', "/") end -- "$HOME"/…: the quotes hold only the name
    local val = v and v:find("^[%a_][%w_]*$") and R.get(S, v)
    if not val or not rest:find("^/") or rest:find("[$'`\"]") then return nil end
    -- The scanner omits the variable and decodes escapes such as the space in $HOME/sub\ dir/.
    rest = ctx.prefix
    local l = F:need("paths", where(S, val .. rest), val .. rest, "file", home(S)).list local want = (val .. rest):match("[^/]*$")
    local lead = ctx.raw:match("^(.*/)")
    local items, more = C.filter(l, want, 5000)
    local o = {}
    local q = ctx.quote == '"' and '"' or "" local eat = q ~= "" and buf:sub(cur, cur) == q
    -- a finished name closes the quote that is open (the one after the cursor is taken over), then a space
    -- (a name T.quote cannot write inside double quotes, one with a newline, is single-quoted: the open double quote
    -- is closed before it, as the single quotes would be literal inside it, and is not closed again after it)
    for i, it in ipairs(items) do
      local qt, closed = T.quote(it.show, q)
      local t = closed and q ~= "" and lead .. q .. qt or lead .. (qt:gsub('^"', ""))
      if q ~= "" and not closed and (not it.nospace or eat) then
        t = t .. q
      end
      o[i] = {text = t, show = it.show, space = not it.nospace and (ctx.quote == "" or q ~= "")} end
    return {items = o, first = ctx.first, last = eat and ctx.last + 1 or ctx.last, more = more} end
  local prefix, items, want, more = ctx.prefix, nil, ctx.prefix, nil
  local raw = false
  local function files(kind) local p = F:need("paths", where(S, prefix), prefix, kind, home(S)) items = p.list want = p.base more = p.more end
  local h = {facts = F, where = function(p)
    return where(S, p)
  end, home = function()
    return home(S)
  end, commands = function()
    return commandnames(S, xo)
  end, variables = function()
    return variables(S)
  end, jobs = function()
    local o = {}
    for i, j in ipairs(S.jobs) do o[#o + 1] = {text = "%" .. (j.n or i), desc = j.text or "job", keep = true} end
    return o
  end}
  if prefix:find("^~[^/]*$") and ctx.quote == "" then -- ~user: the users the system knows, as their home directory
    items = {}
    local f = io.open("/etc/passwd")
    if f then
      for l in f:lines() do
        local u = l:match("^([^:#]+):")
        if u then
          items[#items + 1] = {text = "~" .. u .. "/", show = "~" .. u, nospace = true}
        end
      end f:close()
    end
  elseif ctx.pos == "command" then if prefix:find("/", 1, true) or prefix:find("^~") then files("exec") else items = commandnames(S, xo) end
  elseif ctx.pos == "name" or ctx.pos == "keyword" then return nil
  elseif ctx.pos == "redirect" or ctx.pos == "path" then files("file")
  else
    items, want, more = A.arguments(h, ctx.words or {}, prefix)
  end
  if not items then return nil end
  local l, m2 = C.filter(items, want, 5000)
  local out = {} local eat = ctx.quote ~= "" and buf:sub(cur, cur) == ctx.quote -- the closing quote after the cursor: taken over
  for i, it in ipairs(l) do
    local text = it.text if text:find("^%-") and ctx.pos ~= "command" and it.match and not it.valueof then text = "./" .. text end -- a file name must not become an option
    local qt, closed = T.quote(text, ctx.quote, text:find("^~[%w._-]*/") ~= nil)
    if ctx.quote ~= "" and not closed and (eat or not it.nospace) then qt = qt .. ctx.quote end
    out[i] = {text = qt, show = it.show or it.text, desc = it.desc, described = it.described, space = not it.nospace and not (it.text:find("=$")), kind = it.kind} end
  return {items = out, first = ctx.first, last = eat and ctx.last + 1 or ctx.last, more = more or m2} end

-- is the text complete? asked of the real parser
function M.state(S, buf)
  if #(buf:match("\\*$") or "") % 2 == 1 then return "more" end
  local fe = R.frontend("sh")
  local ok, e = pcall(function() for _ in fe.units(buf .. "\n", {line = 1, strict = true, aliases = function() return S.aliases end}) do end end)
  if ok then return "ok" end
  if type(e) == "table" and e.k == "syntax" then return e.eof and "more" or "error", e end
  return "error", {m = tostring(e)} end

local function execute(S, line)
  local state, e = M.state(S, line)
  if state == "error" then
    vp.write(2, "sh: " .. (e.line and e.line > 1 and "line " .. e.line .. ": " or "") .. "syntax error: " .. tostring(e.m):gsub("^syntax error:? ?", "")
        .. "\n") S.st = 2
    return
  end
  SES.guard(S, function() R.eval(S, line, "sh", "line") end) end
-- PS1 and PS2 when set (dash's prompts; unset, the input mode's own), expanded as a double-quoted word; $? stays.
-- PS1 as the editor's prompt segments (a colour sequence in it written as it is, taking no room), PS2 as the text
-- before each further line (control characters left out)
local function ps(S, n)
  local t = R.shprompttext(S, n)
  if not t then return nil end
  local function plain(x) return (x:gsub("[%z\1-\8\11-\31\127]", "")) end
  if n == 2 then return plain(t) end
  local o = {}
  for l in (t .. "\n"):gmatch("([^\n]*)\n") do if #o > 0 then o[#o + 1] = {nl = true} end
    local i = 1 while true do local a, z = l:find("\27%[[%d;?]*[%a]", i)
      local x = plain(l:sub(i, a and a - 1 or -1)) if x ~= "" then o[#o + 1] = {x} end
      if not a then break end o[#o + 1] = {l:sub(a, z), raw = true} i = z + 1 end end
  return o end
function M.run(S)
  BUILTIN.history = "list or clear history"
  BUILTIN.fc = "list recent commands"
  R.builtin.history, R.builtin.fc = R.histbuiltin, R.histbuiltin
  return SES.run(S, {name = "sh", spans = M.spans, complete = M.complete, state = M.state, execute = execute, ps = ps, facts = function(f)
    F = f
  end})
end
M.known, M.commandnames, M.variables, M.where = known, commandnames, variables, where
function M.facts(f) F = f end
return M
