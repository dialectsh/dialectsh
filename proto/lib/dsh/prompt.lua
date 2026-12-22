-- SPDX-License-Identifier: MIT
-- input mode of dsh: a line is the body of run { }, unless it is a dsh statement or `= expression` (spec/10-dsh.md "The prompt").
-- Highlighting and completion of command lines (lib/edit/cmdtool.lua), fed by the dsh compiler itself. `cd` and `exit` belong to the prompt. MIT
local C, SES, A, LIB = R.need("../edit/complete"), R.need("../edit/session"), R.need("../edit/args"), R.need("sh")
local FA = R.need("../edit/facts") local F = FA.new(true)
local function pure(n)
  return assert(vp.libload(DSH_LIB .. "/edit/" .. n .. ".lua", {string = string, table = table, math = math, ipairs = ipairs, pairs = pairs,
      tostring = tostring, type = type, error = error, pcall = pcall}))()
end
local T = pure("cmdtool")
local M = {}
local fe = R.frontend("dsh")
local RT = R.need("dsh")
local session = {names = {}, params = {}}                     -- names: dsh names of earlier lines -> kind; their values are fields of E.__s
local tfe = {keywords = {}, tool = function(src)
  return fe.prompttool(src, session.names, session.params)
end}   -- what lib/edit/cmdtool.lua expects of a frontend
-- the prelude's names are the compiler's (fe.prelude), its block languages fe.blocks; these give them a description.
-- t/dsh/prompt.lua checks that every prelude name has one here, and that WORDS has every keyword the compiler marks
local PREDESC = {println = "print a line", print = "print", eprintln = "print a line to standard error", eprint = "print to standard error",
    urlEncode = "one URL component encoded: urlEncode(s)", urlDecode = "%XX decoded: urlDecode(s)",
  isTty = "a terminal? isTty(\"stdout\")", readSecret = "a password, not echoed: readSecret(prompt)", env = "the environment: env.NAME",
      args = "the arguments of the shell",
  exit = "end the shell: exit(n)", onExit = "run at the end: onExit { }", sqlite = "databases: sqlite.open(path)", glob = "file names: glob(\"*.c\")",
      sleep = "wait: sleep(s)",
  task = "a build task: task(name, deps = […]) { }", watch = "run on change: watch([\"*.c\"]) { changed -> }",
      test = "a self-test: test(\"name\") { assert(…) }",
  assert = "assert(cond, message)", abs = "abs(x)", min = "min(a, b)", max = "max(a, b)", pow = "pow(x, n)", ln = "ln(x)", now = "seconds since 1970: now()",
  ["repeat"] = "repeat(n) { i -> }", waitAny = "the first job done: waitAny(jobs)", stdin = "the script's input: stdin.text()",
      stdout = "the script's output: stdout.isTty()", stderr = "standard error: stderr.isTty()",
  File = "a file: File(path)", Bytes = "binary data: Bytes.of(…)", http = "HTTP: http.get(url)", Random = "random numbers: Random.nextInt(a, b)",
      SecureRandom = "random for secrets: SecureRandom.token(n)",
  math = "math.sqrt(x), math.PI", script = "this script: script.dir", uuid = "a random UUID: uuid()", uuid7 = "a time-ordered UUID: uuid7()",
      digest = "digest(\"sha256\", x)",
  hmac = "hmac(\"sha256\", key, x)",
  async = "an async task: async { }", awaitAll = "awaitAll(tasks)", scope = "scope(limit = n) { }", withTimeout = "withTimeout(s) { }",
  XmlNode = "an XML node", DateTime = "a document's date and time", Table = "a table of rows: Table.of(list), Table.fromCsv(text), Table.ls(dir)"}
local PRELUDE = {} for n in pairs(fe.prelude) do PRELUDE[n] = PREDESC[n] or "prelude" end
local WORDS = {val = "keyword", var = "keyword", fun = "keyword", ["if"] = "keyword", ["else"] = "keyword", ["for"] = "keyword", ["while"] = "keyword",
    ["do"] = "keyword",
  try = "keyword", catch = "keyword", finally = "keyword", throw = "keyword", ["return"] = "keyword", ["break"] = "keyword", continue = "keyword",
      when = "keyword", is = "keyword",
  data = "keyword: data class", class = "keyword", ["in"] = "keyword", ["true"] = "Boolean", ["false"] = "Boolean", null = "keyword"}
local BLOCKDESC = {run = "commands: run { … }", sql = "SQLite: sql { … }", sh = "POSIX sh: sh { … }", re = "a regex: re { … }",
    awk = "awk: awk { … }", json = "JSON: json { … }",
  make = "make rules: make { … }", jq = "jq: jq { … }", cli = "options: cli(args) { … }", sel = "a query: sel { … }"}
for n, b in pairs(fe.blocks) do WORDS[n] = BLOCKDESC[n] or b.what or "block" end
local function pathvar(S) return C.abspath(R.get(S, "PATH") or "/usr/bin:/bin", vp.getcwd()) end
local function home(S) return R.get(S, "HOME") end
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
local OWN = {cd = true, exit = true, history = true}
-- `cd` and `exit` belong to the prompt, and run { } refuses them: an own line is highlighted and completed as a
-- command of the same length that run { } takes (set after ownline below)
local standin
local function known(S, name)
  if OWN[name] then return true end
  if name:find("/", 1, true) then
    local p = name:gsub("^~/", function()
      return (home(S) or "~") .. "/"
    end)
    local st = stat(S, p)
    return st and st.type ~= "d" and st.x, st == nil
  end
  if LIB.builtin(name) or A.ours()[name] or vp.isapplet(name) then return true end
  local ps = programs(S) if not ps then return nil, true end return ps[name] and true end
function M.spans(S, buf, cur)
  local r = T.scan(tfe, (standin(buf)), cur, session) local o, budget = r.spans, 12
  for _, n in ipairs(r.names) do
    if n.kind == "command" then local k, unsure = known(S, n.text)
      if k then o[#o + 1] = {"command", n.a, n.b} elseif not unsure and not n.touched then o[#o + 1] = {"unknown", n.a, n.b} end
    elseif n.text ~= "" and budget > 0 then budget = budget - 1 if stat(S, n.text) then o[#o + 1] = {"path", n.a, n.b} end end end
  return o end

-- values of the session ------------------------------------------------------------
local function d() return session.E and session.E.__d or {} end
local function live(n) local s = session.E and session.E.__s return s and s[fe.luaname(n)] end
local function show(v) local ok, t = pcall(RT.str, v) t = (ok and t or type(v)):gsub("%c", "?") return #t > 50 and t:sub(1, 50) .. "…" or t end
local function sessionnames(add)
  for n, k in pairs(session.names) do local v = live(n) add(n, (k == "fun" and "function" or k) .. (k ~= "fun" and ": " .. show(v) or "")) end end
local function commandnames(S) local o, seen = {}, {}
  local function add(n, d) if not seen[n] then seen[n] = true o[#o + 1] = {text = n, desc = d} end end
  add("history", "list or clear history")
  add("cd", "change directory") add("exit", "end the shell")
  sessionnames(add)
  for n in pairs(A.ours()) do local s = C.spec(n) add(n, s and s[1] or "utility") end
  for n in pairs(F:need("programs", "PATH", pathvar(S)).set) do local s = C.spec(n) add(n, s and s[1] or "command") end
  return o end
local function names(words) local o, seen = {}, {}
  local function add(n, d) if not seen[n] then seen[n] = true o[#o + 1] = {text = n, desc = d} end end
  sessionnames(add) for n, d in pairs(PRELUDE) do add(n, d) end
  if words then for n, d in pairs(WORDS) do add(n, d) end end
  return o end

-- members of a live value: the runtime's own method tables
local LISTPROPS, STRPROPS = {size = "property", lastIndex = "property", indices = "property"}, {length = "property", byteLength = "property"}
local function members(S, v, o)
  local function add(n, d) o[#o + 1] = {text = n, desc = d, call = d == "method"} end   -- a method completes with '('
  local function tab(t, d) for n in pairs(t) do if type(n) == "string" then add(n, d or "method") end end end
  local t, m = type(v), getmetatable(v)
  if t == "string" then tab(STRPROPS, "property") tab(RT.SM)
  elseif RT.islist(v) then tab(LISTPROPS, "property") tab(RT.LM)
  elseif RT.ismap(v) then   -- a key named like a member is not reached by '.' (spec/10 "Member access"); a record has fields and copy
    for _, k in ipairs(v.k) do
      if type(k) == "string" and k:find("^[%a_][%w_]*$") and (v.cls or not (RT.MPROP[k] or RT.MMETH[k])) then
        add(k, (v.cls and "field: " or "key: ") .. show(v.v[k]))
      end
    end
    -- a map read from data (JSON, CSV, a SQL row) refuses .size and the other properties
    if v.cls then add("copy", "method") else if not (v.data or v.cols) then tab(RT.MPROP, "property") end tab(RT.MMETH) end
  elseif m and m.__name == "range" then add("first", "property") add("last", "property") add("size", "property") tab(RT.LM)
  elseif t == "number" or (m ~= nil and m == RT.BOX) then tab(RT.NUMM) add("toJson", "method")
elseif v == d().env then
  for n, x in pairs(S.vars) do
    if x.x then
      add(n, (n:find("KEY") or n:find("TOKEN") or n:find("PASS") or n:find("SECRET")) and "(hidden)" or show(x.v))
    end
  end
  elseif m and RT.objects[m] then
    -- a registered type (File, http, math, Random, …): its methods and properties; a lazy one gives its module's
    local s = RT.objects[m] if s.members then local ok, x = pcall(s.members) s = ok and x or s end
    if type(s.m) == "table" then tab(s.m) end if type(s.get) == "table" then tab(s.get, "property") end
    if type(m.__index) == "table" then tab(m.__index) end
  elseif m and type(m.__index) == "table" then tab(m.__index)
elseif t == "table" and not m then
  for k, x in pairs(v) do
    if type(k) == "string" and k:find("^[%a_][%w_]*$") then
      add(k, type(x) == "function" and "method" or show(x))
    end
  end
  else return end
  add("toString", "method") add("let", "method") add("also", "method") end
-- the receiver before `.`: a name chain of the session, a string literal, or a block
local blockrt
local SAMPLE = {File = function() return d().File(".") end, Random = function() return d().Random(1) end}
local function receiver(S, r)
  r = r:gsub("%s+$", "")
  if r:find("['\"]$") then return "" end
  local blk = r:match("([%a_][%w_]*)%s*%b()%s*%b{}$") or r:match("([%a_][%w_]*)%s*%b{}$")
  if blk and fe.blocks[blk] then
    if fe.blocks[blk].methods then return nil, fe.blocks[blk].methods end
    local h = blockrt(blk) if h and h.sample then local ok, x = pcall(h.sample) return ok and x or nil end
    return nil end
  -- a constructor of the prelude, File(…) or Random(…): a sample of its kind, so nothing runs while typing
  local ctor, rest = r:match("([%a_][%w_]*)%s*%b()([%w_%.]*)$")
  local v, first = nil, true
  local chain = r:match("[%a_][%w_]*[%w_%.]*$")
  if ctor and SAMPLE[ctor] and not session.names[ctor] and (rest == "" or rest:find("^%.")) then
    if r:sub(1, -#r:match("[%a_][%w_]*%s*%b()[%w_%.]*$") - 1):find("[%w_%.%]%)}]$") then return nil end
    local ok, x = pcall(SAMPLE[ctor]) if not ok or x == nil then return nil end
    v, first, chain = x, false, rest
  elseif not chain or r:sub(1, -#chain - 1):find("[%w_%.%]%)}]$") then return nil end
  for p in chain:gmatch("[^%.]+") do
    if first then first = false if session.names[p] then v = live(p) elseif PRELUDE[p] then v = d()[p] else return nil end
    else local ok, x = pcall(d().get or function() end, v, p) if not ok then return nil end v = x end
    if v == nil then return nil end end
  return v end
-- the runtime half of a block language (lib/rt/dsh_<name>.lua) gives its tools: complete(inner text) -> items, prefix; sample() -> a value
function blockrt(n) local ok, h = pcall(function() return d().B[n] end) return ok and h or nil end
-- the innermost block that is open at the end of pre: {n = name, a = position of its '{'}, from the compiler's spans
local function openblock(pre)
  local ev = fe.tool(pre, {session = {names = session.names, params = session.params}}) local st = {}
  for _, x in ipairs(ev) do if x[1] == "block" then st[#st + 1] = {n = x[4], a = x[2]} elseif x[1] == "blockend" then st[#st] = nil end end
  return st[#st] end
local parenafter                                -- the buffer has '(' just after the cursor: a method completes without one
local function finish(items, prefix, cur)
  local seen, u = {}, {} for _, it in ipairs(items) do if not seen[it.text] then seen[it.text] = true u[#u + 1] = it end end items = u
  local l, more = C.filter(items, prefix, 5000)
  local o = {}
  for i, it in ipairs(l) do
    o[i] = {text = it.call and not parenafter and it.text .. "(" or it.text, show = it.call and it.text .. "()" or it.text, desc = it.desc}
  end
  return {items = o, first = cur - #prefix, last = cur - 1, more = more} end
-- dsh text up to the cursor (a statement, `= e`, or the inside of ${ }); cur is the buffer position after it
local function dshcomplete(S, pre, cur)
  local _, _, err = fe.tool(pre, {session = {names = session.names, params = session.params}})
  if err and err.code == "D1" and not pre:find("%${[^}]*$") then return nil end                 -- in a string or comment
  local prefix = pre:match("[%a_][%w_]*$") or "" local before = pre:sub(1, #pre - #prefix)
  if before:find("[%d]$") then return nil end
  if before:find("%.$") and not before:find("%.%.$") then
    local v, methods = receiver(S, before:gsub("%??%.$", ""))
    local items = {}
    if methods then
      for n in pairs(methods) do
        items[#items + 1] = {text = n, desc = type(methods[n]) == "string" and "→ " .. methods[n] or "method", call = true}
      end
    elseif v ~= nil then
      members(S, v, items)
    else
      return nil
    end
    return finish(items, prefix, cur) end
  return finish(names(true), prefix, cur) end

-- a directory is not finished (no closing quote, no space): its specials get backslashes, so Enter runs the line
local function bslash(t) if t:find("%c") then return nil end local h = t:match("^~/") or ""
  return h .. (t:sub(#h + 1):gsub("[^%w_%-%./:=@%+,%%%^\128-\255]", "\\%0")) end
function M.complete(S, buf, cur, inner)
  local pre = buf:sub(1, cur - 1) parenafter = buf:sub(cur, cur) == "("
  local x = pre:match("%${([^}]*)$") if x then return dshcomplete(S, x, cur) end                 -- ${ } of a run line or of a string
  local kind = inner and "run" or fe.linekind(buf, session.names)
  if kind ~= "run" then
    local src = fe.dshtext(pre, kind)
    local b = openblock(src)
    if b then local L, a = fe.blocks[b.n], b.a + 1
      if L.commands then                                          -- a command block: complete as a run line
        local r = M.complete(S, pre:sub(a), cur - a + 1, true) if r then r.first, r.last = r.first + a - 1, r.last + a - 1 end return r end
      local h = blockrt(b.n) if not (h and h.complete) then return nil end
      local ok, items, prefix = pcall(h.complete, pre:sub(a)) if not ok or not items then return nil end
      return finish(items, prefix, cur) end
    return dshcomplete(S, fe.dshtext(pre, kind), cur) end
  local tbuf, ownword = standin(buf)
  local ctx = T.context(tfe, tbuf, cur, session) if not ctx then return nil end
  if ctx.kind == "variable" then local all = names()
    -- $HOME as in sh: here the environment is ${env.HOME}, offered so (not a name that merely holds the letters)
    for n, x in pairs(S.vars) do
      if x.x and n:find("^[%a_][%w_]*$") then
        all[#all + 1] = {text = "{env." .. n .. "}", show = "env." .. n, match = n, desc = "environment"}
      end
    end
    local l, more = C.filter(all, ctx.prefix, 5000)
    local o = {}
    local q = ctx.open and cur > #buf and '"' or "" -- a name at the end of an open double quote closes it (as in sh)
    for i, it in ipairs(l) do o[i] = {text = it.text .. q, show = it.show or it.text, desc = it.desc, space = q ~= "" or nil} end
    return {items = o, first = ctx.first, last = ctx.last, more = more} end
  if ctx.kind ~= "word" then return nil end
  local prefix, items, want, more = ctx.prefix, nil, ctx.prefix, nil
  local function files(kind) local p = F:need("paths", where(S, prefix), prefix, kind, home(S)) items = p.list want = p.base more = p.more end
  if ctx.pos == "command" then if prefix:find("/", 1, true) or prefix:find("^~") then files("exec") else items = commandnames(S) end
  elseif ctx.pos == "redirect" then files("file")
  elseif ownword == "cd" then files("dir")
else
  items, want, more = A.arguments({facts = F, where = function(p)
    return where(S, p)
  end, home = function()
    return home(S)
  end, commands = function()
    return commandnames(S)
  end, variables = function()
    return names()
  end}, ctx.words, prefix)
end
  if not items then return nil end
  local l, m2 = C.filter(items, want, 5000)
  local out = {}
  for i, it in ipairs(l) do local text = it.text if text:find("^%-") and it.match and not it.valueof then text = "./" .. text end
    local qt = text:find("^~/") and "~/" .. (text == "~/" and "" or T.quote(text:sub(3))) or T.quote(text)
    if it.nospace and qt:find("['\"]$") then qt = bslash(text) or qt:sub(1, -2) end
    out[i] = {text = qt, show = it.show or it.text, desc = it.desc, described = it.described, space = not it.nospace and not it.text:find("=$"), kind = it.kind} end
  return {items = out, first = ctx.first, last = ctx.last, more = more or m2} end

-- Prompt cd reads one literal path with command quoting and home expansion.
local RUN = R.need("../dsh/run")
local function noexpand(_, _, _, eof) error({eof = eof}, 0) end
local function ownline(line)
  local w, rest = line:match("^%s*(%a+)%f[%s%z]%s*(.*)$") if not w or not OWN[w] then return nil end
  if w == "cd" then
    if rest == "" then return w end
    local ok, word, e = pcall(RUN.new{src = rest, lineof = function() return 1 end, fail = noexpand, name = noexpand, expr = noexpand}.word, 1, true)
    if not ok then return nil, nil, nil, word end
    if not word or not rest:sub(e):find("^%s*$") then return nil end
    local parts, tilde = {}, false
    for _, x in ipairs(word) do
      if x.t == "lit" then parts[#parts + 1] = x.s
      elseif x.home then parts[#parts + 1] = "~" tilde = true
      else return nil end end
    return w, table.concat(parts), tilde end
  rest = rest:gsub("%s+$", "")
  if rest:find("^'[^']*'$") then rest = rest:sub(2, -2) elseif rest:find("[%s'\"$\\|;&<>()`]") then return nil end
  if w == "exit" and rest ~= "" and not rest:find("^%d+$") then return nil end
  return w, rest end
local STANDIN = {cd = "ls", exit = "true", history = "true"}
function standin(buf) local a, w = buf:match("^(%s*)(%a+)%f[%s%z]") local s = w and STANDIN[w]
  if not s then return buf end
  local ok, _, _, err = ownline(buf) if not ok and not (type(err) == "table" and err.eof) then return buf end
  return a .. s .. buf:sub(#a + #w + 1), w end
local function own(S, line)
  local w, rest, tilde = ownline(line) if not w then return false end
  if w == "history" then
    if not S.editorhist then return false end
    S.st = S.editorhist:command(rest)
    return true
  end
  if w == "exit" then R.throw("exit", rest == "" and S.st or tonumber(rest)) end
  local back = rest == "-" if back then rest = R.get(S, "OLDPWD") if not rest then vp.write(2, "cd: no previous directory\n") S.st = 1 return true end end
  if rest == nil then rest = home(S) or "/" elseif tilde then rest = (home(S) or "") .. rest:sub(2) end
  local ok, e = pcall(session.E.__sh.cd, rest) if ok and back then vp.write(1, (vp.getcwd() or rest) .. "\n") end
  if ok then S.st = 0 return true end
  local m = tostring(e) vp.write(2, (m:find("^cd: ") and m or "cd: " .. m) .. "\n") S.st = 1
  return true end

-- Indentation belongs to the display, so strings and submitted source retain their bytes.
function M.indent(buf)
  -- Parse a paste once per redraw. Each newline gets the depth at its byte offset.
  local padding, stack = {}, {}
  local tokens = tfe.tool(buf)
  local i = 1
  for p in buf:gmatch("()\n") do
    while tokens[i] and tokens[i][2] < p do
      local t = tokens[i]
      local op = t[1] == "op" and t[4]
      if op == "{" or op == "(" then
        stack[#stack + 1] = op
      elseif (op == "}" or t[1] == "blockend") and stack[#stack] == "{" or op == ")" and stack[#stack] == "(" then
        stack[#stack] = nil
      end
      i = i + 1
    end
    padding[p] = ("  "):rep(#stack)
  end
  return padding
end

function M.state(S, buf) local w, _, _, err = ownline(buf) if w then return "ok" end
  if type(err) == "table" and err.eof then return "more" end
  local ok, e = pcall(fe.promptline, buf, session.names, session.params) if ok then return "ok" end
  if type(e) ~= "table" then return "error" end return e.eof and "more" or "error", e end
-- file, first: a statement of the startup file at that line; its messages name file:line
local function execute(S, line, file, first)
  if own(S, line) then return end
  local ok, code, kind, decl, dparams = pcall(fe.promptline, line, session.names, session.params)
  if not ok then local e, at = code, nil
    if type(e) == "table" and e.line then
      if fe.linekind(line, session.names) == "run" then
        at = e.line > 2 and e.line - 1 or nil
      else
        at = line:find("\n") and e.line
      end
    end
    local where = file and file .. ":" .. (first + (at or 1) - 1) .. ": " or at and "line " .. at .. ": " or ""
    vp.write(2, (type(e) == "table" and where .. tostring(e.m) or tostring(e)) .. "\n") S.st = 2 return end
  SES.guard(S, function()
    local okr, st = LIB.unit(S, file and ("\n"):rep(first - 1) .. code or code, file or "line", session.E)
    for n, k in pairs(decl) do
      if okr or live(n) ~= nil then
        session.names[n] = k session.params[n] = dparams[n]
      end
    end        -- a line that failed keeps the names that got a value
    S.st = okr and 0 or st end)
  -- a command that was not found, named like a dsh name of the session: say so once (sh words are E19)
  if kind == "run" and S.st == 127 and not file and line:find("^%s*%-?%d") then
    vp.write(2, "hint: for a value write = " .. line:gsub("^%s*", "") .. "\n")
  end   -- 2 + 3
  if kind == "run" and S.st == 127 and not file then local w = line:match("^%s*([%a_][%w_]*)")
    if w and session.names[w] then
      vp.write(2, "hint: '" .. w .. "' is a dialectsh script name here; a line that starts with it runs a command. For its value write = "
          .. line:gsub("^%s*", "") .. ", for a statement : " .. line:gsub("^%s*", "") .. "\n")
    end end end
-- an entry of several lines that is not one line of dsh (a paste of commands): its pieces run in turn, as the
-- startup file's do (each joined with the lines it needs to be whole); a failure ends the rest, as in a script
local function entry(S, line)
  if not line:find("\n") or M.state(S, line) ~= "error" then return execute(S, line) end
  local chunk
  for l in (line .. "\n"):gmatch("([^\n]*)\n") do
    if chunk then chunk = chunk .. "\n" .. l elseif not (l:find("^%s*$") or l:find("^%s*//") or l:find("^%s*#")) then chunk = l end
    if chunk and M.state(S, chunk) ~= "more" then execute(S, chunk) chunk = nil if S.st ~= 0 then return end end end
  if chunk then execute(S, chunk) end end

-- abbreviations of the prompt: the first word of a run line, at a space or Enter, becomes its text
local function abbr(name, text)
  local a = session.abbr
  local function q(t) return '"' .. t:gsub('[\\"$]', "\\%0"):gsub("\n", "\\n") .. '"' end
  if name == nil then
    local l = {}
    for n in pairs(a) do
      l[#l + 1] = n
    end table.sort(l)
    for _, n in ipairs(l) do
      vp.write(1, "abbr(" .. q(n) .. ", " .. q(a[n]) .. ")\n")
    end
    return nil
  end
  if type(name) ~= "string" or not name:find("^[^%s]+$") then error("abbr: the name is one word", 0) end
  if text == nil then a[name] = nil return nil end
  if type(text) ~= "string" then error("abbr: the text is a string", 0) end
  a[name] = text return nil end
local function expand(S, buf, cur)
  local sp, w = buf:sub(1, cur - 1):match("^(%s*)([^%s]+)$") local t = w and session.abbr[w]
  if not t or fe.linekind(buf, session.names) ~= "run" then return nil end
  return sp .. t .. buf:sub(cur), #sp + #t + 1 end
-- the startup file: statements and run lines, as typed at the prompt; an error ends only its statement. Its place is
-- $XDG_CONFIG_HOME/dialectsh/init.dsh; an empty or relative XDG_CONFIG_HOME counts as unset (XDG base directories)
local function initfile(S) local p = os.getenv("DSH_INIT") if p then return p ~= "" and p or nil end
  local base = os.getenv("XDG_CONFIG_HOME") if not base or base:sub(1, 1) ~= "/" then base = home(S) and home(S) .. "/.config" end
  return base and base .. "/dialectsh/init.dsh" end
M.initfile = initfile
function M.init(S, path)
  local src = path and C.readall(path) if not src then return end
  local chunk, first, n = nil, nil, 0
  if not src:find("\n$") then src = src .. "\n" end
  for l in src:gmatch("([^\n]*)\n") do n = n + 1
    if chunk then chunk = chunk .. "\n" .. l elseif not (l:find("^%s*$") or l:find("^%s*//") or l:find("^%s*#")) then chunk, first = l, n end
    if chunk and M.state(S, chunk) ~= "more" then local ok, e = pcall(execute, S, chunk, path, first) chunk = nil
      if not ok then
        if type(e) == "table" and e.k == "exit" then
          error(e, 0)
        end vp.write(2, path .. ":" .. first .. ": " .. tostring(type(e) == "table" and (e.m or e.msg) or e) .. "\n")
      end
    end
  end
  if chunk then vp.write(2, path .. ":" .. first .. ": unfinished statement\n") end
  S.st = 0 end

function M.run(S)
  if vp.untrusted() then vp.write(2, "dialectsh: the dialectsh prompt is trusted; not in an untrusted session\n") R.throw("exit", 2) end
  S.dialect = "dsh" M.start(S) M.init(S, initfile(S))
  return SES.run(S, {name = "dsh", sign = " ▷ ", expand = expand, indent = M.indent,
      spans = M.spans, complete = M.complete, state = M.state, execute = entry,
      facts = function(f)
    F = f
  end, live = function()
    return LIB.jobcount()
  end, finish = function()
    LIB.endjobs()
  end})
end
-- a new session (also for tests, without the terminal)
function M.start(S)
  session = {names = {abbr = "fun"}, params = {}, abbr = {}, E = RT.environment(S, {[0] = S.arg0}, LIB)} session.E.__s = {abbr = abbr}
  return session
end
M.T, M.execute, M.expand, M.session = T, execute, expand, function() return session end
return M
