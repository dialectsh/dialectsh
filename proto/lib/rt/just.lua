-- SPDX-License-Identifier: MIT
-- runtime of the just frontend (lib/fe_just.lua): just 1.59 semantics (spec/12-just.md). Originally
-- written by Jan Kotek for Appubox (a just 1.59 subset). The command line, the justfile search, evaluation, the subcommands and the runner.
-- Recipe lines and backticks run through dialectsh's own sh (`sh -cu LINE`, in-process); `set shell` names another
-- program, and a shebang recipe runs its interpreter on a script file. A recipe with its arguments is one task of the
-- dsh task engine (lib/rt/dsh_task.lua), named by its run-once key.
-- Output, errors and exit codes follow just 1.59 for the supported subset; everything else fails with "unsupported:".
local R, vp = R, vp
local M = {}
M.untrusted = false

local FE = nil
local function fe() FE = FE or R.frontend("just") return FE end
local VERSION = "1.59.0"

-- the sh environment and the shell state of this run
local E, SS
-- before the justfile runs (the command line, the search) there is no environment yet: straight to the descriptors
local function out(s)
  local ok, msg = vp.write(1, s)
  if not ok then error({ k = "just", msg = "failed to write to stdout: " .. tostring(msg), code = 1 }, 0) end
end
local function eout(s) if E then E.io.stderr:write(s) else vp.write(2, s) end end
local function jerr(t) t.k = "just" error(t, 0) end
local function unsupported(what, tok) jerr { msg = "unsupported: " .. what .. " (dialectsh-just implements a subset of just " .. VERSION .. ")", tok = tok, code = 1 } end
-- DOTENV: what `set dotenv-load` read from .env; the process environment wins over it
local DOTENV = {}
local function realenv(k) if E then return E.os.getenv(k) end return os.getenv(k) end
local function getenv(k) local v = realenv(k) if v == nil then v = DOTENV[k] end return v end

local function blt(a, b) return fe().blt(a, b) end
local function count(n, noun) return n .. " " .. noun .. (n == 1 and "" or "s") end
local function list_or(t, conj)
  if #t <= 1 then return t[1] or "" end
  if #t == 2 then return t[1] .. " " .. conj .. " " .. t[2] end
  return table.concat(t, ", ", 1, #t - 1) .. ", " .. conj .. " " .. t[#t]
end

-- display width as unicode-width's str width (what just uses to align --list), from the shared table of lib/pure/width.lua:
-- a control character 1, "\r\n" 1, a zero-width code point 0; an emoji sequence is one glyph: what a ZWJ joins and a
-- skin tone adds nothing, VS16 makes it 2 cells
local WT
local function cpw(c)
  if c < 0x300 then return (c == 0xad) and 0 or 1 end
  WT = WT or R.pure("width")
  local lo, hi = 1, #WT
  while lo <= hi do
    local m = (lo + hi) // 2
    local r = WT[m]
    if c < r[1] then hi = m - 1 elseif c > r[2] then lo = m + 1 else return r[3] end
  end
  return 1
end
local function width(s)
  if not utf8.len(s) then return #s end
  local n, prev, joined = 0, nil, false
  for _, c in utf8.codes(s) do
    if c == 10 and prev == 13 then
    elseif joined then joined = false
    elseif c == 0x200d then joined = true
    elseif c == 0xfe0f then if prev and cpw(prev) == 1 then n = n + 1 end
    elseif c >= 0x1f3fb and c <= 0x1f3ff and prev then
    else n = n + math.max(cpw(c), 0) end
    prev = c
  end
  return n
end

-- the n-th (0-based) line of src as Rust's str::lines (strips "\n" and a "\r" before it)
local function src_line(src, n)
  local i = 1
  for _ = 1, n do
    local j = src:find("\n", i, true)
    if not j then return "" end
    i = j + 1
  end
  local j = src:find("\n", i, true)
  local l = src:sub(i, j and j - 1 or #src)
  if j and l:sub(-1) == "\r" then l = l:sub(1, -2) end
  return l
end

-- the main justfile: its text and the name messages show (a token of an imported file carries its own)
local MAIN = { src = nil, path = "justfile" }

-- just's token context block (token.rs ColorDisplay, colour off)
local function context(tok)
  local len = tok.len == 0 and 1 or tok.len
  local line = src_line(tok.src or MAIN.src, tok.line)
  local ln = tostring(tok.line + 1)
  local col, wid, i, sl = 0, 0, 0, {}
  local p = 1
  while p <= #line do
    local c = line:byte(p)
    local n = c >= 0xf0 and 4 or c >= 0xe0 and 3 or c >= 0xc0 and 2 or 1
    local ch = line:sub(p, p + n - 1)
    local w
    if ch == "\t" then sl[#sl + 1] = "    "; w = 4 else sl[#sl + 1] = ch; w = width(ch) end
    if i < tok.col then col = col + w end
    if i >= tok.col and i < tok.col + len then wid = wid + w end
    i = i + n; p = p + n
  end
  local pad = (" "):rep(#ln)
  return pad .. "——▶ " .. (tok.path or MAIN.path) .. ":" .. ln .. ":" .. (tok.col + 1) .. "\n" ..
    pad .. " │\n" .. ln .. " │ " .. table.concat(sl) .. "\n" ..
    pad .. " │ " .. (" "):rep(col) .. ("^"):rep(math.max(wid, 1))
end

local function render(e)
  local s = "error: " .. e.msg
  if e.tok and (e.tok.src or MAIN.src) and e.tok.line then s = s .. "\n" .. context(e.tok) end
  return s
end

-- ---------------------------------------------------------------------------------------------- functions
local function pjoin(a, b)
  if b:sub(1, 1) == "/" then return b end
  if a == "" or a:sub(-1) == "/" then return a .. b end
  return a .. "/" .. b
end

-- paths as Rust's Path takes them apart: a root, then the components, "." dropped but for a leading one
local function components(p)
  local root, t = p:sub(1, 1) == "/", {}
  for c in p:gmatch("[^/]+") do if c ~= "." or (#t == 0 and not root and p:sub(1, 1) == ".") then t[#t + 1] = c end end
  return root, t
end
local function render_path(root, t, n)
  local s = table.concat(t, "/", 1, n or #t)
  if root then return "/" .. s end
  return s
end
local function file_name(p)
  local _, t = components(p)
  local c = t[#t]
  if c == nil or c == "." or c == ".." then return nil end
  return c
end
-- the parent as Path::parent gives it ("" for a single relative component), or nil for a root or an empty path
local function parent_of(p)
  local root, t = components(p)
  if #t == 0 then return nil end
  return render_path(root, t, #t - 1)
end
-- stem and extension (Path::file_stem, Path::extension)
local function stem_ext(p)
  local f = file_name(p)
  if not f then return nil, nil end
  local before, after = f:match("^(.*)%.([^.]*)$")
  if not before or before == "" then return f, nil end
  return before, after
end
-- clean(): lexical, as just's own cleaning: "." go, ".." eats the component before it, or a root's
local function clean(p)
  local root, t = components(p)
  local o = {}
  for _, c in ipairs(t) do
    if c == "." then
    elseif c == ".." then
      if #o > 0 and o[#o] ~= ".." then o[#o] = nil elseif not root then o[#o + 1] = ".." end
    else o[#o + 1] = c end
  end
  local s = render_path(root, o)
  if s == "" then return "." end
  return s
end
-- Unicode White_Space, as Rust's trim() and split_whitespace() know it
local WS = {}
for _, c in ipairs { 9, 10, 11, 12, 13, 32, 0x85, 0xA0, 0x1680, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2007,
  0x2008, 0x2009, 0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000 } do WS[c] = true end
local function trim_side(s, left, right)
  local cps = {}
  for _, c in utf8.codes(s) do cps[#cps + 1] = c end
  local i, j = 1, #cps
  if left then while i <= j and WS[cps[i]] do i = i + 1 end end
  if right then while j >= i and WS[cps[j]] do j = j - 1 end end
  return utf8.char(table.unpack(cps, i, j))
end
local function words(s)
  local t, cur = {}, {}
  for _, c in utf8.codes(s) do
    if WS[c] then if #cur > 0 then t[#t + 1] = utf8.char(table.unpack(cur)) cur = {} end else cur[#cur + 1] = c end
  end
  if #cur > 0 then t[#t + 1] = utf8.char(table.unpack(cur)) end
  return t
end
-- Unicode full case mapping, as dsh's String.uppercase() (lib/rt/dshcore.lua)
local function recase(s, up)
  if not s:find("[\128-\255]") then if up then return s:upper() end return s:lower() end
  local SM = R.need("dsh").SM
  if up then return SM.uppercase(s) end
  return SM.lowercase(s)
end
local function capture(ctx, ...)
  local P = R.need("sh").P
  local c = P.cmd(...):cwd(ctx.wd)
  local st, _, so = c:outcome(true)
  if st ~= 0 then return nil end
  return (so:gsub("\n$", ""))
end
local IMPL = {
  justfile_directory = function(ctx) return ctx.justfile_dir end,
  justfile = function(ctx) return ctx.justfile end,
  invocation_directory = function(ctx) return ctx.invocation_dir end,
  invocation_directory_native = function(ctx) return ctx.invocation_dir end,
  env_var = function(ctx, k)
    local v = getenv(k)
    if v == nil then return nil, "environment variable `" .. k .. "` not present" end
    return v
  end,
  env_var_or_default = function(ctx, k, d) local v = getenv(k); if v == nil then return d end return v end,
  env = function(ctx, k, d)
    local v = getenv(k)
    if v ~= nil then return v end
    if d ~= nil then return d end
    return nil, "environment variable `" .. k .. "` not present"
  end,
  quote = function(ctx, s) return "'" .. s:gsub("'", "'\\''") .. "'" end,
  join = function(ctx, a, ...)
    local r = a
    for _, x in ipairs { ... } do r = pjoin(r, x) end
    return r
  end,
  uppercase = function(ctx, s) return recase(s, true) end,
  lowercase = function(ctx, s) return recase(s, false) end,
  capitalize = function(ctx, s)
    local f = s:match("^[%z\1-\127\194-\244][\128-\191]*")
    if not f then return s end
    -- (just lowercases the rest one character at a time: no final-sigma rule, AAΣ -> Aaσ)
    local rest = s:sub(#f + 1)
    rest = rest:gsub("[%z\1-\127\194-\244][\128-\191]*", function(c) return recase(c, false) end)
    return recase(f, true) .. rest
  end,
  trim = function(ctx, s) return trim_side(s, true, true) end,
  trim_start = function(ctx, s) return trim_side(s, true, false) end,
  trim_end = function(ctx, s) return trim_side(s, false, true) end,
  trim_start_match = function(ctx, s, p) if p ~= "" and s:sub(1, #p) == p then return s:sub(#p + 1) end return s end,
  trim_start_matches = function(ctx, s, p)
    if p == "" then return s end
    while s:sub(1, #p) == p do s = s:sub(#p + 1) end
    return s
  end,
  trim_end_match = function(ctx, s, p) if p ~= "" and #s >= #p and s:sub(-#p) == p then return s:sub(1, -#p - 1) end return s end,
  trim_end_matches = function(ctx, s, p)
    if p == "" then return s end
    while #s >= #p and s:sub(-#p) == p do s = s:sub(1, -#p - 1) end
    return s
  end,
  append = function(ctx, suffix, s)
    local t = words(s)
    for i, w in ipairs(t) do t[i] = w .. suffix end
    return table.concat(t, " ")
  end,
  prepend = function(ctx, prefix, s)
    local t = words(s)
    for i, w in ipairs(t) do t[i] = prefix .. w end
    return table.concat(t, " ")
  end,
  encode_uri_component = function(ctx, s)
    return (s:gsub("[^%w%-_%.!~%*'%(%)]", function(c) return string.format("%%%02X", c:byte()) end))
  end,
  os = function() return "linux" end,
  os_family = function() return "unix" end,
  arch = function(ctx) return capture(ctx, "uname", "-m") or "unknown" end,
  num_cpus = function(ctx) return capture(ctx, "nproc") or "1" end,
  sha256 = function(ctx, s) return vp.sha256(s) end,
  error = function(ctx, m) return nil, m end,
  file_name = function(ctx, p)
    local f = file_name(p)
    if not f then return nil, "could not extract file name from `" .. p .. "`" end
    return f
  end,
  parent_directory = function(ctx, p)
    local d = parent_of(p)
    if not d then return nil, "could not extract parent directory from `" .. p .. "`" end
    if d == "" then return "." end
    return d
  end,
  file_stem = function(ctx, p)
    local s = stem_ext(p)
    if not s then return nil, "could not extract file stem from `" .. p .. "`" end
    return s
  end,
  extension = function(ctx, p)
    local _, e = stem_ext(p)
    if not e then return nil, "could not extract extension from `" .. p .. "`" end
    return e
  end,
  without_extension = function(ctx, p)
    local d = parent_of(p)
    if not d then return nil, "could not extract parent from `" .. p .. "`" end
    local s = stem_ext(p)
    if not s then return nil, "could not extract file stem from `" .. p .. "`" end
    return pjoin(d, s)
  end,
  clean = function(ctx, p) return clean(p) end,
  absolute_path = function(ctx, p) return clean(pjoin(ctx.wd, p)) end,
  path_exists = function(ctx, p) return vp.stat(pjoin(ctx.wd, p)) and "true" or "false" end,
  replace = function(ctx, s, from, to)
    if from == "" then
      -- Rust str::replace with an empty pattern inserts `to` between every char and at both ends
      local o = { to }
      for _, c in utf8.codes(s) do o[#o + 1] = utf8.char(c); o[#o + 1] = to end
      return table.concat(o)
    end
    local o, p = {}, 1
    while true do
      local a, b = s:find(from, p, true)
      if not a then break end
      o[#o + 1] = s:sub(p, a - 1); o[#o + 1] = to; p = b + 1
    end
    o[#o + 1] = s:sub(p)
    return table.concat(o)
  end,
}

-- ---------------------------------------------------------------------------------------------- commands
local SIGNAMES = { [1] = "SIGHUP", [2] = "SIGINT", [3] = "SIGQUIT", [15] = "SIGTERM" }
local ERRNO = { [2] = "No such file or directory", [13] = "Permission denied" }

-- run argv in the working directory with the exported values added; -> {code, signal, stdout, exec_errno, interrupted}
-- out: capture stdout (a backtick); quiet: stdout and stderr go to /dev/null (just --quiet), errquiet: stderr only
local function run(ctx, argv, env, o)
  local P = R.need("sh").P
  for k, v in pairs(DOTENV) do if env[k] == nil and realenv(k) == nil then env[k] = v end end
  for k in pairs(env) do
    if not k:find("^[%a_][%w_]*$") then unsupported("exporting `" .. k .. "`, which is no name a shell variable can have") end
  end
  local c = P.cmd(table.unpack(argv)):env(env):cwd(o.cwd or ctx.wd)
  if o.quiet then c:add(P.redir(1, ">", "/dev/null")) end
  if o.quiet or o.errquiet then c:add(P.redir(2, ">", "/dev/null")) end
  local ok, st, sig, so = pcall(c.outcome, c, o.out)
  if ok then return { code = st, signal = sig, stdout = so } end
  local e = st
  if type(e) == "table" and e.k == "cmd" and e.why == "launch" then
    return { exec_errno = e.status == 126 and 13 or 2, exec_error = e.status == 126 and ERRNO[13] or ERRNO[2] }
  end
  -- Ctrl-C and the like while the command ran: just reports it and stops
  if type(e) == "table" and e.k == "sig" then return { code = 128 + e.n, signal = e.n, interrupted = e.n } end
  error(e, 0)
end

-- Rust's Command refuses arguments and environment values containing NUL (io::ErrorKind::InvalidInput)
local NUL_ERROR = "nul byte found in provided data"
local function has_nul(argv, env)
  for _, a in ipairs(argv) do if a:find("\0", 1, true) then return true end end
  for _, v in pairs(env) do if v:find("\0", 1, true) then return true end end
  return false
end
local function errno_text(r) return (r.exec_error or "error") .. " (os error " .. (r.exec_errno or 0) .. ")" end

-- ---------------------------------------------------------------------------------------------- evaluation
-- ctx: {jf, cfg, justfile, justfile_dir, invocation_dir, wd, values (assignments), overrides}
local evaluate

local function shell_of(ctx)
  local s = ctx.jf.settings.shell
  if s then return s[1], { table.unpack(s, 2) } end
  return "sh", { "-cu" }
end

-- environment for child processes (environment.rs): the exported bindings of the *parent* scopes of the evaluating
-- scope. So a backtick in an assignment sees no exported assignment (scope == nil), a parameter default's backtick
-- sees the assignments but not the parameters, and recipe lines / body backticks see assignments and parameters.
-- Without `set lists` a value is never an empty list, so an empty string is exported too.
local function exports(ctx, scope)
  local env = {}
  if not scope then return env end
  local all = ctx.jf.settings.export
  for _, name in ipairs(ctx.jf.aorder) do
    local a = ctx.jf.assignments[name]
    local v = ctx.values[name]
    if (a.export or all) and v ~= nil then env[name] = v end
  end
  for _, p in ipairs(scope.params) do
    if p.def.export or all then env[p.def.name] = p.value end
  end
  return env
end

local function run_backtick(ctx, e, scope)
  local sh, args = shell_of(ctx)
  local argv = { sh }
  for _, a in ipairs(args) do argv[#argv + 1] = a end
  argv[#argv + 1] = e.contents
  local env = exports(ctx, scope)
  if has_nul(argv, env) then
    jerr { msg = "backtick could not be run because of an IO error while launching the shell:\n" .. NUL_ERROR, tok = e.tok, code = 1 }
  end
  local r = run(ctx, argv, env, { out = true, errquiet = ctx.cfg.quiet })
  if r.exec_errno then
    local m = r.exec_errno == 2 and "backtick could not be run because just could not find the shell:\n"
      or r.exec_errno == 13 and "backtick could not be run because just could not run the shell:\n"
      or "backtick could not be run because of an IO error while launching the shell:\n"
    jerr { msg = m .. errno_text(r), tok = e.tok, code = 1 }
  end
  if r.interrupted then
    jerr { msg = "backtick succeeded but `just` was interrupted by signal " .. (SIGNAMES[r.interrupted] or r.interrupted), tok = e.tok, code = 1 }
  end
  if r.signal then jerr { msg = "backtick was terminated by signal " .. r.signal, tok = e.tok, code = 128 + r.signal } end
  if r.code ~= 0 then jerr { msg = "backtick failed with exit code " .. r.code, tok = e.tok, code = r.code } end
  local o = r.stdout or ""
  if not utf8.len(o) then jerr { msg = "backtick succeeded but stdout was not utf8: invalid utf-8 sequence", tok = e.tok, code = 1 } end
  if o:sub(-2) == "\r\n" then o = o:sub(1, -3) elseif o:sub(-1) == "\n" then o = o:sub(1, -2) end
  return o
end

-- scope: nil (assignments) or {vars = {name = value}, params = {...}}
function evaluate(ctx, e, scope)
  local t = e.t
  if t == "str" then return e.cooked
  elseif t == "var" then
    if scope and scope.vars[e.name] ~= nil then return scope.vars[e.name] end
    local v = ctx.values[e.name]
    if v ~= nil then return v end
    if ctx.jf.assignments[e.name] then return ctx.eval_assignment(e.name) end
    return fe().CONSTANTS[e.name]
  elseif t == "cat" then return evaluate(ctx, e.l, scope) .. evaluate(ctx, e.r, scope)
  elseif t == "join" then return (e.l and evaluate(ctx, e.l, scope) or "") .. "/" .. evaluate(ctx, e.r, scope)
  elseif t == "group" then return evaluate(ctx, e.e, scope)
  elseif t == "if" then
    local a, b = evaluate(ctx, e.lhs, scope), evaluate(ctx, e.rhs, scope)
    if (a == b) == (e.op == "==") then return evaluate(ctx, e.th, scope) end
    return evaluate(ctx, e.el, scope)
  elseif t == "bt" then
    if ctx.cfg.dry_run then return "`" .. e.contents .. "`" end
    return run_backtick(ctx, e, scope)
  elseif t == "call" then
    local f = IMPL[fe().fname(e.name)]
    local a = {}
    for n, x in ipairs(e.args) do a[n] = evaluate(ctx, x, scope) end
    local v, m = f(ctx, table.unpack(a, 1, #e.args))
    if v == nil then jerr { msg = m, tok = e.tok, code = 1 } end
    return v
  end
  error("internal: unknown expression " .. tostring(t))
end

-- Rust {:?}-like escaping used by --evaluate (element.rs)
local function quoted(s)
  return '"' .. s:gsub('[\\"\n\r\t]', { ["\\"] = "\\\\", ['"'] = '\\"', ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }) .. '"'
end

-- ---------------------------------------------------------------------------------------------- .env
-- the dotenv format as just reads it: KEY=VALUE lines, `export` before the key, # comments; values unquoted (\ escapes,
-- ends before " #"), 'literal' or "escaped" (both may span lines), parts glued together; $NAME and ${NAME} expand in
-- unquoted and double-quoted parts, from the environment, then from the lines above
local function parse_dotenv(text, path)
  local vars, i, n = {}, 1, #text
  local function fail(line, at)
    jerr { msg = "failed to load environment file from `" .. path .. "`: Error parsing line: '" .. line .. "', error at line index: " .. at, code = 1 }
  end
  local function lookup(k) local v = realenv(k) if v == nil then v = vars[k] end return v or "" end
  while i <= n do
    local e = text:find("\n", i, true) or n + 1
    local start = text:match("^[ \t]*()", i)
    local line = text:sub(start, e - 1):gsub("\r$", "")
    if line == "" or line:sub(1, 1) == "#" then i = e + 1
    else
      local p = start
      local ex = text:match("^export[ \t]+", p)
      if ex then p = p + #ex end
      local key = text:match("^[%a_][%w_.]*", p)
      if not key then fail(line, p - start) end
      p = p + #key
      p = p + #text:match("^[ \t]*", p)
      if text:sub(p, p) ~= "=" then fail(line, p - start) end
      p = p + 1
      p = p + #text:match("^[ \t]*", p)
      local vstart, o = p, {}
      local function subst(q)
        local name, z = text:match("^{([%w_]*)}()", q)
        if not name then name, z = text:match("^([%w_]*)()", q) end
        o[#o + 1] = lookup(name)
        return z
      end
      while p <= n do
        local c = text:sub(p, p)
        if c == "\n" then break
        elseif c == "\r" and text:sub(p, p + 1) == "\r\n" then p = p + 1 break
        elseif c == "\\" then o[#o + 1] = text:sub(p + 1, p + 1) p = p + 2
        elseif c == "'" then
          local z = text:find("'", p + 1, true)
          if not z then fail(text:sub(start), n - start + 1) end
          o[#o + 1] = text:sub(p + 1, z - 1) p = z + 1
        elseif c == '"' then
          p = p + 1
          while true do
            if p > n then fail(text:sub(start), n - start + 1) end
            local d = text:sub(p, p)
            if d == '"' then p = p + 1 break
            elseif d == "\\" then
              local x = text:sub(p + 1, p + 1)
              o[#o + 1] = ({ n = "\n", t = "\t", r = "\r" })[x] or x
              p = p + 2
            elseif d == "$" then p = subst(p + 1)
            else o[#o + 1] = d p = p + 1 end
          end
        elseif c == "$" then p = subst(p + 1)
        elseif c == " " or c == "\t" then
          local q = p + #text:match("^[ \t]*", p)
          local d = text:sub(q, q)
          if d ~= "" and d ~= "\n" and d ~= "#" and text:sub(q, q + 1) ~= "\r\n" then
            local le = text:find("\n", vstart, true) or n + 1
            fail(text:sub(vstart, le - 1), q - vstart)
          end
          p = q
          while p <= n and text:sub(p, p) ~= "\n" do p = p + 1 end
        else o[#o + 1] = c p = p + 1 end
      end
      vars[key] = table.concat(o)
      i = p + 1
    end
  end
  return vars
end
-- the first .env from the working directory up
local function load_dotenv(ctx)
  local d = ctx.wd
  while true do
    local p = pjoin(d, ".env")
    local st = vp.stat(p)
    if st and st.type == "f" then
      -- (read through the session's policy)
      local t, err, midread, no = R.source(R.cur, p)
      if not t and not midread then
        local reason = err == "denied by policy" and "Permission denied" or tostring(err):gsub("^.-: ", "")
        jerr { msg = "I/O error at `" .. p .. "`: " .. reason .. (no and (" (os error " .. no .. ")") or ""), code = 1 }
      end
      if not t then jerr { msg = "failed to load environment file from `" .. p .. "`: " .. tostring(err), code = 1 } end
      DOTENV = parse_dotenv(t, p)
      return
    end
    if d == "/" or d == "" then return end
    d = d:match("^(.*)/[^/]*$")
    if d == "" then d = "/" end
  end
end

local function new_ctx(jf, cfg, search, overrides)
  local ctx = { jf = jf, cfg = cfg, justfile = search.justfile, justfile_dir = search.justfile:match("^(.*)/[^/]*$"),
    invocation_dir = cfg.invocation_dir, wd = search.wd, values = {}, overrides = overrides }
  if ctx.justfile_dir == "" then ctx.justfile_dir = "/" end
  function ctx.eval_assignment(name)
    if ctx.values[name] == nil then
      local ov = overrides[name]
      if ov ~= nil then ctx.values[name] = ov
      else ctx.values[name] = evaluate(ctx, jf.assignments[name].value, nil) end
    end
    return ctx.values[name]
  end
  return ctx
end

-- ---------------------------------------------------------------------------------------------- display
local function expr_str(e) return fe().expr_str(e) end
local function param_str(p)
  return (p.kind ~= "" and p.kind or "") .. (p.export and "$" or "") .. p.name .. (p.default and ("=" .. expr_str(p.default)) or "")
end
local function signature(r)
  local s = r.name
  for _, p in ipairs(r.params) do s = s .. " " .. param_str(p) end
  return s
end
local function attr_lines(r)
  local t = {}
  for _, a in ipairs(r.attrs or {}) do t[#t + 1] = a end
  table.sort(t, function(a, b) if a.name ~= b.name then return blt(a.name, b.name) end return blt(a.args[1] or "", b.args[1] or "") end)
  local o = {}
  for _, a in ipairs(t) do o[#o + 1] = "[" .. a.text .. "]\n" end
  return table.concat(o)
end
local function recipe_str(r)
  local o = { attr_lines(r) .. (r.quiet and "@" or "") .. signature(r) .. ":" }
  for n, d in ipairs(r.deps) do
    if n == r.priors + 1 then o[#o + 1] = " &&" end
    if #d.args == 0 then o[#o + 1] = " " .. d.name
    else
      local a = {}
      for k, x in ipairs(d.args) do a[k] = expr_str(x) end
      o[#o + 1] = " (" .. d.name .. " " .. table.concat(a, " ") .. ")"
    end
  end
  for n, l in ipairs(r.body) do
    if n == 1 then o[#o + 1] = "\n" end
    for k, f in ipairs(l.frags) do
      if k == 1 then o[#o + 1] = "    " end
      o[#o + 1] = f.text or ("{{ " .. expr_str(f.expr) .. " }}")
    end
    if n < #r.body then o[#o + 1] = "\n" end
  end
  return table.concat(o)
end

local function list_doc(r)
  if r.adoc ~= nil then return r.adoc ~= false and r.adoc ~= "" and r.adoc or nil end
  return r.doc
end
local function public_recipes(jf, unsorted)
  local t = {}
  for _, r in ipairs(jf.rorder) do if not r.private then t[#t + 1] = r end end
  if not unsorted then table.sort(t, function(a, b) return blt(a.name, b.name) end) end
  return t
end

local function levenshtein(a, b)
  local A, B = {}, {}
  for _, c in utf8.codes(a) do A[#A + 1] = c end
  for _, c in utf8.codes(b) do B[#B + 1] = c end
  local prev = {}
  for j = 0, #B do prev[j] = j end
  for x = 1, #A do
    local cur = { [0] = x }
    for y = 1, #B do
      cur[y] = math.min(prev[y] + 1, cur[y - 1] + 1, prev[y - 1] + (A[x] == B[y] and 0 or 1))
    end
    prev = cur
  end
  return prev[#B]
end
-- names: {name, target} pairs; the first nearest within 2 edits
local function suggest(input, names)
  local best, bd
  for _, n in ipairs(names) do
    local d = levenshtein(input, n[1])
    if d < 3 and (not bd or d < bd) then best, bd = n, d end
  end
  if not best then return "" end
  return "\nDid you mean `" .. best[1] .. "`" .. (best[2] and ", an alias for `" .. best[2] .. "`" or "") .. "?"
end
-- what a misspelt recipe may have meant: the public recipes, then the aliases, each by name
local function recipe_names(jf)
  local t = {}
  for _, r in ipairs(public_recipes(jf, false)) do t[#t + 1] = { r.name } end
  local al = {}
  for _, a in ipairs(jf.alorder or {}) do al[#al + 1] = a end
  table.sort(al, function(a, b) return blt(a.name, b.name) end)
  for _, a in ipairs(al) do t[#t + 1] = { a.name, a.target } end
  return t
end

-- ---------------------------------------------------------------------------------------------- running recipes
local function shebang_parse(line)
  local s = line:match("^#!(.*)$")
  if not s then return nil end
  s = (s:match("^[^\n]*")):gsub("^%s+", ""):gsub("%s+$", "")
  local interp, arg = s:match("^([^ \t]+)[ \t](.*)$")
  if not interp then interp = s end
  if interp == "" then return nil end
  return interp, arg
end

-- where shebang scripts go: $XDG_RUNTIME_DIR/just (made if missing), else $TMPDIR, else /tmp
local function tempdir_base(ctx)
  local rt = getenv("XDG_RUNTIME_DIR")
  if rt and rt:sub(1, 1) == "/" then
    local p = rt .. "/just"
    local st = vp.stat(p)
    if not st then
      local r = run(ctx, { "mkdir", "-p", p }, {}, { errquiet = true })
      if r.code ~= 0 or not vp.stat(p) then jerr { msg = "I/O error in runtime dir `" .. p .. "`: could not create it", code = 1 } end
    end
    return p
  end
  local t = getenv("TMPDIR")
  if t and t ~= "" then return t end
  return "/tmp"
end

local function run_script(ctx, r, lines, positional, scope)
  local interp, arg = shebang_parse(lines[1])
  if not interp then jerr { msg = "recipe `" .. r.name .. "` has invalid shebang `" .. lines[1] .. "`", code = 1 } end
  -- script text as executor.rs: shebang line(s), blank lines so that line numbers match the justfile
  local o, n, shebangs = {}, 0, 0
  for _, l in ipairs(r.body) do
    local f = l.frags[1]
    if f and f.text and f.text:sub(1, 2) == "#!" then shebangs = shebangs + 1 else break end
  end
  for k = 1, shebangs do o[#o + 1] = lines[k] .. "\n"; n = n + 1 end
  for k = shebangs + 1, #r.body do
    while n < r.body[k].number do o[#o + 1] = "\n"; n = n + 1 end
    o[#o + 1] = lines[k] .. "\n"; n = n + 1
  end
  local script = table.concat(o)
  local env = exports(ctx, scope)
  local tioerr = "recipe `" .. r.name .. "` could not be run because of an IO error while trying to create a temporary directory or write a file to that directory: "
  local base = tempdir_base(ctx)
  -- a fresh private directory with an unpredictable name; the script inside it is created, never opened if it exists
  local dir
  for _ = 1, 16 do
    local d = ("%s/just-%06x%06x"):format(base, math.random(0, 0xffffff), math.random(0, 0xffffff))
    if not vp.stat(d) then
      local rr = run(ctx, { "mkdir", "-m", "700", d }, {}, { errquiet = true })
      if rr.code == 0 then dir = d break end
    end
  end
  if not dir then jerr { msg = tioerr .. "could not create a directory in `" .. base .. "`", code = 1 } end
  local path = dir .. "/" .. r.name
  local function cleanup() R.remove(path) os.remove(dir) end
  local fd, m = R.open(R.cur, path, "p")
  if not fd then os.remove(dir) jerr { msg = tioerr .. (m == true and "Permission denied" or tostring(m)), code = 1 } end
  local okw, we = vp.write(fd, script)
  vp.close(fd)
  if not okw then cleanup() jerr { msg = tioerr .. tostring(we), code = 1 } end
  -- the kernel would run INTERP [ARG] PATH ARGS: the same, without making the file executable
  local argv = { interp }
  if arg then argv[#argv + 1] = arg end
  argv[#argv + 1] = path
  if ctx.jf.settings["positional-arguments"] or fe().has(r.attrs, "positional-arguments") then for _, a in ipairs(positional) do argv[#argv + 1] = a end end
  local shebang_text = "#!" .. interp .. (arg and (" " .. arg) or "")
  if has_nul(argv, env) then
    cleanup()
    jerr { msg = "recipe `" .. r.name .. "` with shebang `" .. shebang_text .. "` execution error: " .. NUL_ERROR, code = 1 }
  end
  local ok, res = pcall(run, ctx, argv, env, { cwd = ctx.rwd })
  cleanup()
  if not ok then error(res, 0) end
  if res.exec_errno then
    jerr { msg = "recipe `" .. r.name .. "` with shebang `" .. shebang_text .. "` execution error: " .. errno_text(res), code = 1 }
  end
  if res.signal then jerr { msg = "recipe `" .. r.name .. "` was terminated by signal " .. res.signal, code = 128 + res.signal, line_failure = true } end
  if res.code ~= 0 then jerr { msg = "recipe `" .. r.name .. "` failed with exit code " .. res.code, code = res.code, line_failure = true } end
end

local function sigils(text)
  local seen, n = {}, 0
  for k = 1, #text do
    local c = text:sub(k, k)
    if (c ~= "-" and c ~= "@") or seen[c] then break end
    seen[c] = true; n = n + 1
  end
  return n, seen["-"] == true, seen["@"] == true
end

local function run_body(ctx, r, scope, positional)
  local cfg, S = ctx.cfg, ctx.jf.settings
  local has = fe().has
  local posargs = S["positional-arguments"] or has(r.attrs, "positional-arguments")
  local setquiet = S.quiet and not has(r.attrs, "no-quiet")
  local function eval_line(l, continued)
    local o = {}
    for k, f in ipairs(l.frags) do
      if f.text then
        local s = f.text:gsub("{{{{", "{{")
        if k == 1 and continued then s = s:gsub("^%s+", "") end
        o[#o + 1] = s
      else
        o[#o + 1] = evaluate(ctx, f.expr, scope)
      end
    end
    return table.concat(o)
  end
  if r.shebang then
    local lines = {}
    for k, l in ipairs(r.body) do lines[k] = eval_line(l, false) end
    if not cfg.quiet and (cfg.dry_run or r.quiet) then for _, l in ipairs(lines) do eout(l .. "\n") end end
    if cfg.dry_run then return end
    return run_script(ctx, r, lines, positional, scope)
  end
  local sh, sargs = shell_of(ctx)
  local k = 1
  while k <= #r.body do
    local first = r.body[k]
    local ftext = first.frags[1] and first.frags[1].text
    local comment = S["ignore-comments"] and ftext and ftext:sub(1, 1) == "#"
    local ns, infallible, quiet = sigils(ftext or "")
    local parts, continued, line_number = {}, false, 0
    while k <= #r.body do
      local l = r.body[k]; k = k + 1
      line_number = l.number + 1
      if not comment then parts[#parts + 1] = eval_line(l, continued) end
      local last = l.frags[#l.frags]
      if not comment and last and last.text and last.text:sub(-1) == "\\" then
        continued = true
        parts[#parts] = parts[#parts]:sub(1, -2)
      else break end
    end
    if not comment then
      local command = table.concat(parts):sub(ns + 1)
      if command ~= "" then
        if cfg.dry_run or (cfg.verbose > 0 and not cfg.quiet) or not ((quiet ~= (r.quiet == true)) or setquiet or cfg.quiet) then eout(command .. "\n") end
        if not cfg.dry_run then
          local argv = { sh }
          for _, a in ipairs(sargs) do argv[#argv + 1] = a end
          argv[#argv + 1] = command
          if posargs then
            argv[#argv + 1] = r.name
            for _, a in ipairs(positional) do argv[#argv + 1] = a end
          end
          local env = exports(ctx, scope)
          if has_nul(argv, env) then
            jerr { msg = "recipe `" .. r.name .. "` could not be run because of an IO error while launching the shell `" .. sh .. "`: " .. NUL_ERROR, code = 1 }
          end
          -- --quiet: the line's stdout and stderr go to /dev/null, as in just
          local res = run(ctx, argv, env, { quiet = cfg.quiet, cwd = ctx.rwd })
          if res.exec_errno then
            local m = res.exec_errno == 2 and "could not be run because just could not find the shell `"
              or res.exec_errno == 13 and "could not be run because just could not run the shell `"
              or "could not be run because of an IO error while launching the shell `"
            jerr { msg = "recipe `" .. r.name .. "` " .. m .. sh .. "`: " .. errno_text(res), code = 1 }
          end
          if res.signal then
            if not infallible then
              jerr { msg = "recipe `" .. r.name .. "` was terminated on line " .. line_number .. " by signal " .. res.signal, code = 128 + res.signal, line_failure = true }
            end
          elseif res.code ~= 0 and not infallible then
            jerr { msg = "recipe `" .. r.name .. "` failed on line " .. line_number .. " with exit code " .. res.code, code = res.code, line_failure = true }
          end
        end
      end
    end
  end
end

-- recipes on the task engine: a recipe with its argument groups is the task named by its run-once key; it runs once
-- per run, after the tasks of its prior dependencies. Subsequent dependencies (after &&) run after the body, each in a
-- fresh engine, as just runs them with a fresh record of what ran
local TASKDM = { fail = function(m) error("just: " .. tostring(m), 0) end, str = tostring,
  islist = function() return false end, ismap = function() return false end, kind = type }
local function engine(ctx)
  local T = R.need("dsh_task").new({}, E, TASKDM, SS)
  local pending = {}
  local define
  -- the key: recipe and argument groups, length-prefixed so no value can collide with another
  local function key_of(r, groups)
    local key = { r.name }
    for _, g in ipairs(groups) do
      key[#key + 1] = "#" .. #g
      for _, x in ipairs(g) do key[#key + 1] = #x .. ":" .. x end
    end
    return table.concat(key, "|")
  end
  -- the dependencies' keys; every dependency's arguments are evaluated before the first one runs (run_dependencies)
  local function depkeys(deps, scope)
    local keys = {}
    if ctx.cfg.no_deps then return keys end
    for _, d in ipairs(deps) do
      local dr = ctx.jf.recipes[d.name]
      -- group the arguments per parameter: the variadic one takes the rest (recipe.rs group_arguments)
      local groups, rest = {}, 1
      for pi, p in ipairs(dr.params) do
        local g = {}
        if p.kind ~= "" then
          for a = rest, #d.args do g[#g + 1] = evaluate(ctx, d.args[a], scope) end
          rest = #d.args + 1
        elseif rest <= #d.args then
          g[1] = evaluate(ctx, d.args[rest], scope); rest = rest + 1
        end
        groups[pi] = g
      end
      local k = key_of(dr, groups)
      pending[k] = pending[k] or { dr, groups }
      keys[#keys + 1] = k
    end
    return keys
  end
  -- a task for a key: its parameters are evaluated when it is first needed, as just does after its run-once check
  function define(key)
    local r, groups = pending[key][1], pending[key][2]
    local has = fe().has
    local cf = has(r.attrs, "confirm")
    if cf and not ctx.cfg.yes then
      eout((cf.args[1] or "Run recipe `" .. r.name .. "`?") .. " ")
      local ans = vp.readline(0) or ""
      ans = ans:gsub("^%s+", ""):gsub("%s+$", ""):lower()
      if ans ~= "y" and ans ~= "yes" then jerr { msg = "recipe `" .. r.name .. "` was not confirmed", code = 1 } end
    end
    -- defaults are evaluated with the earlier parameters visible but not exported (evaluate_parameters binds them in
    -- the evaluator's own scope); the recipe then runs in a child scope that exports them
    local pscope = { vars = {}, params = {} }
    local plist = {}
    local positional = {}
    for pi, p in ipairs(r.params) do
      local g = groups[pi] or {}
      local value
      if #g == 0 then
        if p.default then value = evaluate(ctx, p.default, pscope)
        elseif p.kind == "*" then value = ""
        else jerr { msg = "recipe `" .. r.name .. "` parameter `" .. p.name .. "` requires at least one element but received empty list", code = 1 } end
        if p.kind ~= "" then
          if p.default then positional[#positional + 1] = value end
        else positional[#positional + 1] = value end
      else
        value = table.concat(g, " ")
        if p.kind ~= "" then for _, x in ipairs(g) do positional[#positional + 1] = x end
        else positional[#positional + 1] = value end
      end
      pscope.vars[p.name] = value
      plist[#plist + 1] = { def = p, value = value }
    end
    local scope = { vars = pscope.vars, params = plist }
    local prior = depkeys({ table.unpack(r.deps, 1, r.priors) }, scope)
    T.add { name = key, deps = prior, quiet = true, native = true, stale = function() return true end,
      body = function()
        if ctx.cfg.verbose > 0 and not ctx.cfg.quiet then eout("===> running recipe `" .. r.name .. "`...\n") end
        local rctx = ctx
        -- (no-cd: the recipe's lines run where just was invoked; its expressions, backticks too, still from the
        -- justfile's directory, as just does)
        if has(r.attrs, "no-cd") then rctx = setmetatable({ rwd = ctx.invocation_dir }, { __index = ctx }) end
        local okb, eb = pcall(run_body, rctx, r, scope, positional)
        if not okb then
          if type(eb) == "table" and eb.k == "just" and eb.line_failure and has(r.attrs, "no-exit-message") then eb.silent = true end
          error(eb, 0)
        end
        if r.priors < #r.deps then
          local T2 = engine(ctx)
          T2.depend({ table.unpack(r.deps, r.priors + 1) }, scope)
        end
      end }
  end
  T.resolver = function(key) define(key) end
  local o = {}
  -- run a recipe invoked with argument groups (from the command line)
  function o.invoke(r, groups)
    local k = key_of(r, groups)
    pending[k] = pending[k] or { r, groups }
    T.run({ k })
  end
  -- run dependencies, their arguments evaluated in scope first
  function o.depend(deps, scope) T.run(depkeys(deps, scope)) end
  return o
end

-- ---------------------------------------------------------------------------------------------- CLI
local USAGE = [[
just 1.59.0 subset (dialectsh-just): a command runner. See docs/frontends/just.md in the dialectsh source.

Usage: just [OPTIONS] [ARGUMENTS]...

Arguments:
  [ARGUMENTS]...  Overrides (NAME=VALUE) and recipe(s) to run, defaulting to the first recipe in the justfile

Options:
  -n, --dry-run                     Print what just would do without doing it
  -f, --justfile <JUSTFILE>         Use <JUSTFILE> as justfile
  -d, --working-directory <DIR>     Use <DIR> as working directory (requires --justfile)
      --set <VARIABLE> <VALUE>      Override <VARIABLE> with <VALUE>
  -u, --unsorted                    Return list and summary entries in source order
  -l, --list                        List available recipes
      --summary                     List names of available recipes
      --groups                      List recipe groups
      --no-deps                     Run recipes without their dependencies
  -q, --quiet                       Suppress recipe commands
  -v, --verbose                     Use verbose output
      --yes                         Automatically confirm recipes
  -s, --show <RECIPE>               Show recipe at <RECIPE>
      --evaluate [VARIABLE]         Evaluate and print all variables, or one variable
  -h, --help                        Print help
  -V, --version                     Print version
]]

-- just 1.59 options this subset does not implement (arguments.rs): they fail as unsupported, not as unknown
local JUST_LONG = {}
for w in ([[alias-style allow-missing ceiling check chooser clear-shell-arg color command-color complete-aliases cygpath
  default-list dotenv-command dotenv-filename dotenv-path dump-format evaluate-format explain global-justfile group
  highlight indentation jobs justfile-name list-heading list-prefix list-submodules no-aliases no-cache no-deps
  no-dotenv no-highlight one shell shell-arg shell-command tempdir time timestamp timestamp-format
  changelog choose clean command completions dump edit fmt init json man request usage
  variables format initialize]]):gmatch("%S+") do JUST_LONG[w] = true end
local JUST_SHORT = { c = "--command", e = "--edit", g = "--global-justfile", E = "--dotenv-path", F = "--dotenv-filename", j = "--jobs" }

local function clap_error(msg, usage, with_args)
  jerr { msg = msg .. (usage == false and "" or ("\n\nUsage: just " .. (usage or "[OPTIONS]") .. (with_args and " <ARGUMENTS>..." or " [ARGUMENTS]..."))) ..
    "\n\nFor more information, try '--help'.", code = 2 }
end
local function clap_unexpected(a)
  clap_error("unexpected argument '" .. a .. "' found\n\n  tip: to pass '" .. a .. "' as a value, use '-- " .. a .. "'")
end

-- subcommand flags as clap names them in its conflict messages
local SUBNAME = { list = "--list [<MODULE>...]", summary = "--summary", show = "--show <RECIPE_PATH>...", evaluate = "--evaluate", groups = "--groups" }
local BOOL_LONG = { ["dry-run"] = "dry_run", unsorted = "unsorted", ["no-deps"] = "no_deps", unstable = "unstable", quiet = "quiet", yes = "yes" }

-- environment defaults of the options (arguments.rs `env = "JUST_..."`); the command line wins
local FALSEY = { [""] = true, ["0"] = true, ["false"] = true, ["no"] = true, ["off"] = true, ["n"] = true }
local function env_bool(name)
  local v = os.getenv(name)
  if v == nil or FALSEY[v:lower()] then return false end
  local value = v:lower()
  if value == "1" or value == "true" or value == "yes" or value == "on" or value == "y" or value == "f" then return true end
  jerr { msg = "invalid value '" .. v .. "' for environment variable " .. name .. ": expected a boolean", code = 2 }
end
-- JUST_* variables of options this subset does not implement and that would change what just does
local ENV_UNSUPPORTED_BOOL = { "JUST_ALLOW_MISSING", "JUST_DEFAULT_LIST", "JUST_EXPLAIN", "JUST_ONE", "JUST_TIME", "JUST_TIMESTAMP" }
local ENV_UNSUPPORTED_VALUE = { "JUST_CEILING", "JUST_DOTENV_COMMAND", "JUST_DOTENV_FILENAME", "JUST_DOTENV_PATH", "JUST_GROUP",
  "JUST_INDENTATION", "JUST_JUSTFILE_NAME", "JUST_LIST_HEADING", "JUST_LIST_PREFIX", "JUST_TEMPDIR" }
local function env_defaults(cfg)
  for _, n in ipairs(ENV_UNSUPPORTED_BOOL) do
    if env_bool(n) then jerr { msg = "unsupported: environment variable `" .. n .. "` (dialectsh-just implements a subset of just " .. VERSION .. ")", code = 2 } end
  end
  for _, n in ipairs(ENV_UNSUPPORTED_VALUE) do
    if os.getenv(n) then jerr { msg = "unsupported: environment variable `" .. n .. "` (dialectsh-just implements a subset of just " .. VERSION .. ")", code = 2 } end
  end
  local c = os.getenv("JUST_COLOR")
  if c and c ~= "auto" and c ~= "never" then jerr { msg = "unsupported: `JUST_COLOR=" .. c .. "` (dialectsh-just never colours its output)", code = 2 } end
  local f = os.getenv("JUST_EVALUATE_FORMAT")
  if f and f ~= "just" then jerr { msg = "unsupported: `JUST_EVALUATE_FORMAT=" .. f .. "` (dialectsh-just implements a subset of just " .. VERSION .. ")", code = 2 } end
  cfg.dry_run = env_bool("JUST_DRY_RUN") or nil
  cfg.quiet = env_bool("JUST_QUIET") or nil
  cfg.unsorted = env_bool("JUST_UNSORTED") or nil
  cfg.no_deps = env_bool("JUST_NO_DEPS") or nil
  cfg.yes = env_bool("JUST_YES") or nil
  cfg.justfile = os.getenv("JUST_JUSTFILE")
  cfg.wd = os.getenv("JUST_WORKING_DIRECTORY")
  local v = os.getenv("JUST_VERBOSE")
  if v then cfg.verbose = math.tointeger(tonumber(v)) or 0 end
end

local function parse_cli(argv)
  local cfg = { set = {}, positional = {}, verbose = 0 }
  env_defaults(cfg)
  local k = 1
  local sub
  local function setsub(s)
    if sub and sub ~= s and SUBNAME[sub] and SUBNAME[s] then
      clap_error("the argument '" .. SUBNAME[sub] .. "' cannot be used with '" .. SUBNAME[s] .. "'", SUBNAME[sub])
    end
    if sub == "help" or sub == "version" then return end
    sub = s
  end
  -- the value of an option: clap does not take a following argument that starts with '-' (except "-" itself)
  local function take(desc)
    local v = argv[k + 1]
    if v == nil or (v:sub(1, 1) == "-" and v ~= "-") then
      clap_error("a value is required for '" .. desc .. "' but none was supplied", false)
    end
    k = k + 1
    return v
  end
  while k <= #argv do
    local a = argv[k]
    if a == "--" then
      for x = k + 1, #argv do cfg.positional[#cfg.positional + 1] = argv[x] end
      break
    elseif a:sub(1, 2) == "--" then
      local name, val = a:match("^%-%-([^=]+)=(.*)$")
      name = name or a:sub(3)
      local function value(desc) if val then return val end return take(desc) end
      if name == "eval" then name = "evaluate" elseif name == "no-dependencies" then name = "no-deps" end
      if BOOL_LONG[name] or name == "summary" or name == "evaluate" or name == "verbose" or name == "groups" then
        if val then clap_error("unexpected value '" .. val .. "' for '--" .. name .. "' found; no more were expected", "--" .. name) end
        if BOOL_LONG[name] then cfg[BOOL_LONG[name]] = true
        elseif name == "verbose" then cfg.verbose = cfg.verbose + 1
        else setsub(name) end
      elseif name == "justfile" then cfg.justfile = value("--justfile <JUSTFILE>")
      elseif name == "working-directory" then cfg.wd = value("--working-directory <WORKING_DIRECTORY>")
      elseif name == "list" then
        setsub("list")
        if val then cfg.list_values = { val } end
      elseif name == "show" then setsub("show"); cfg.show = value("--show <RECIPE_PATH>...")
      elseif name == "set" then
        local var = val or argv[k + 1]
        if var == nil or (not val and var:sub(1, 1) == "-") then clap_error("a value is required for '--set <VARIABLE> <VALUE>' but none was supplied", false) end
        if not val then k = k + 1 end
        local v = argv[k + 1]
        if v == nil or (v:sub(1, 1) == "-" and v ~= "-") then clap_error("2 values required for '--set <VARIABLE> <VALUE>' but 1 was provided") end
        k = k + 1
        cfg.set[#cfg.set + 1] = { var, v }
      elseif name == "help" then sub = "help"
      elseif name == "version" then sub = sub == "help" and sub or "version"
      elseif JUST_LONG[name] then jerr { msg = "unsupported: option `--" .. name .. "` (dialectsh-just implements a subset of just " .. VERSION .. ")", code = 2 }
      else clap_unexpected(a) end
    elseif a:sub(1, 1) == "-" and #a > 1 then
      local p = 2
      while p <= #a do
        local c = a:sub(p, p)
        local rest = a:sub(p + 1)
        local function value(desc)
          if rest ~= "" then p = #a; return (rest:gsub("^=", "")) end
          return take(desc)
        end
        if c == "n" then cfg.dry_run = true
        elseif c == "q" then cfg.quiet = true
        elseif c == "f" then cfg.justfile = value("--justfile <JUSTFILE>")
        elseif c == "d" then cfg.wd = value("--working-directory <WORKING_DIRECTORY>")
        elseif c == "u" then cfg.unsorted = true
        elseif c == "v" then cfg.verbose = cfg.verbose + 1
        elseif c == "l" then
          setsub("list")
          if rest ~= "" then cfg.list_values = { (rest:gsub("^=", "")) }; p = #a end
        elseif c == "s" then setsub("show"); cfg.show = value("--show <RECIPE_PATH>...")
        elseif c == "h" then sub = "help"
        elseif c == "V" then sub = sub == "help" and sub or "version"
        elseif JUST_SHORT[c] then jerr { msg = "unsupported: option `-" .. c .. "` (" .. JUST_SHORT[c] .. ") (dialectsh-just implements a subset of just " .. VERSION .. ")", code = 2 }
        else clap_unexpected("-" .. c) end
        p = p + 1
      end
    else
      -- trailing_var_arg: everything from the first positional on is positional
      for x = k, #argv do cfg.positional[#cfg.positional + 1] = argv[x] end
      break
    end
    k = k + 1
  end
  if cfg.quiet and cfg.dry_run then
    clap_error("the argument '--quiet' cannot be used with '--dry-run'", "--quiet", #cfg.positional > 0)
  end
  if cfg.verbose > 1 then jerr { msg = "unsupported: option `-v` given more than once (dialectsh-just implements a subset of just " .. VERSION .. ")", code = 2 } end
  cfg.sub = sub or "run"
  return cfg
end

-- Positional (positional.rs): overrides, then an optional search directory, then arguments
local function split_positional(values)
  local o = { overrides = {}, arguments = {} }
  for _, v in ipairs(values) do
    if not o.search_dir and #o.arguments == 0 then
      local name, val = v:match("^([^=]*)=(.*)$")
      if name then o.overrides[#o.overrides + 1] = { name, val }
      elseif v == "." or v == ".." then o.search_dir = v
      elseif v:find("/", 1, true) then
        local dir, tail = v:match("^(.*/)(.*)$")
        o.search_dir = dir
        if tail ~= "" then o.arguments[#o.arguments + 1] = tail end
      else o.arguments[#o.arguments + 1] = v end
    else o.arguments[#o.arguments + 1] = v end
  end
  return o
end

-- lexical path cleaning as just's clean.rs, after joining onto the invocation directory
local function clean(base, p)
  if p:sub(1, 1) ~= "/" then p = base .. "/" .. p end
  local out = {}
  for c in p:gmatch("[^/]+") do
    if c == "." then
    elseif c == ".." then if #out > 0 and out[#out] ~= ".." then out[#out] = nil end
    else out[#out + 1] = c end
  end
  return "/" .. table.concat(out, "/")
end

local OSERR = { ["Permission denied"] = 13, ["No such file or directory"] = 2, ["Not a directory"] = 20 }
local function find_justfile(start)
  local dir = start
  while true do
    local found = {}
    local names, m = vp.readdir(dir)
    if not names then
      local no = OSERR[m]
      jerr { msg = "I/O error at `" .. dir .. "`: " .. tostring(m) .. (no and (" (os error " .. no .. ")") or ""), code = 1 }
    end
    for _, name in ipairs(names) do
      local l = name:lower()
      if l == "justfile" or l == ".justfile" then found[#found + 1] = name end
    end
    table.sort(found, blt)
    if #found == 1 then return (dir == "/" and "" or dir) .. "/" .. found[1] end
    if #found > 1 then
      for n, f in ipairs(found) do found[n] = "`" .. f .. "`" end
      jerr { msg = "multiple candidate justfiles found in `" .. dir .. "`: " .. list_or(found, "and"), code = 1 }
    end
    if dir == "/" then break end
    dir = dir:match("^(.*)/[^/]*$")
    if dir == "" then dir = "/" end
  end
  jerr { msg = "no justfile found", code = 1 }
end

-- an error of this run: printed as just does; -> its exit status
local quiet_errors = false
local function report(e)
  if type(e) ~= "table" or e.k ~= "just" then
    if type(e) == "table" and (e.k == "exit" or e.k == "sig") then error(e, 0) end
    eout("error: internal error in dialectsh-just (please report): " .. tostring(type(e) == "table" and (e.msg or e.m) or e) .. "\n")
    return 1
  end
  -- --quiet hides just's own error messages, but never an "unsupported:" one (the subset's contract)
  if (not quiet_errors and not e.silent) or e.msg:find("^unsupported:") then eout(render(e) .. "\n") end
  return e.code or 1
end

-- `dsh-just ARGS` (or dsh called as just): the options, the justfile search and its reading; the justfile then runs as
-- the just dialect (lib/fe_just.lua), with this run's state in S.just. -> an exit status or the new argv
function M.cli(S, argv)
  local args = table.move(argv, 1, #argv, 1, {})
  local function fails(e) local okr, st = pcall(report, e) if okr then return st end error(st, 0) end
  local ok, r = pcall(function()
    local cfg = parse_cli(args)
    quiet_errors = cfg.quiet
    if cfg.sub == "help" then out(USAGE) return 0 end
    if cfg.sub == "version" then out(R.version("just") .. "\n") return 0 end
    cfg.invocation_dir = vp.getcwd()
    local pos = split_positional(cfg.positional)
    -- config.rs: --set values first, positional NAME=VALUE after them (a later one wins)
    local all_ov = {}
    for _, o in ipairs(cfg.set) do all_ov[#all_ov + 1] = o end
    for _, o in ipairs(pos.overrides) do all_ov[#all_ov + 1] = o end
    pos.overrides = all_ov
    -- search (search.rs)
    local search = {}
    if pos.search_dir then
      if cfg.justfile or cfg.wd then jerr { msg = "path-prefixed recipes may not be used with `--global-justfile`, `--working-directory`, or `--justfile`", code = 1 } end
      search.justfile = find_justfile(clean(cfg.invocation_dir, pos.search_dir))
    elseif cfg.justfile then
      search.justfile = clean(cfg.invocation_dir, cfg.justfile)
      if cfg.justfile == "-" then search.stdin = true end
      if search.justfile:lower():match("%.md$") then unsupported("Markdown justfiles") end
    elseif cfg.wd then
      clap_error("--working-directory requires --justfile")
    else
      search.justfile = find_justfile(cfg.invocation_dir)
    end
    search.wd = cfg.wd and clean(cfg.invocation_dir, cfg.wd) or search.justfile:match("^(.*)/[^/]*$")
    if search.wd == "" then search.wd = "/" end
    local ferr, fno, rmid
    local src
    -- (--justfile -: the text is standard input's, run as -c text; the directory is --working-directory's or this one)
    if search.stdin then local o = {} while true do local d, e = vp.read(0, 65536) if not d then ferr = e break end if d == "" then src = table.concat(o) break end o[#o + 1] = d end
      if not cfg.wd then search.wd = cfg.invocation_dir end
    else src, ferr, rmid, fno = R.source(R.cur, search.justfile) if ferr == "denied by policy" then ferr = "Permission denied" end
      -- (a directory opens and fails on the read, with no error number: EISDIR)
      if not src and not fno then local st = vp.stat(search.justfile) if st and st.type == "d" then fno = 21 end end end
    if not src then
      local m = tostring(ferr):gsub("^.-: ", "")
      jerr { msg = "failed to read justfile at `" .. search.justfile .. "`: " .. m .. " (os error " .. tostring(fno or 0) .. ")", code = 1 }
    end
    if not utf8.len(src) then
      jerr { msg = "failed to read justfile at `" .. search.justfile .. "`: stream did not contain valid UTF-8", code = 1 }
    end
    if src:find("\0", 1, true) then unsupported("a NUL byte in the justfile") end
    S.just = { cfg = cfg, pos = pos, search = search, src = src, display = search.justfile:match("[^/]*$") }
    if search.stdin then return { [0] = argv[0], "--dialect", "just", "-c", src } end
    return { [0] = argv[0], "--dialect", "just", search.justfile }
  end)
  if ok then return r end
  return fails(r)
end

function M.environment(S, args, sh)
  E, SS = sh.environment(S, args), S
  local J = S.just
  if not J then
    -- `dsh --dialect just FILE ARGS`: the file is the justfile, the arguments are just's
    local a = { "-f", S.file or "justfile" }
    for i = 1, #args do a[#a + 1] = args[i] end
    local r = M.cli(S, a)
    if type(r) == "number" then error({ k = "exit", n = r, err = r ~= 0 }, 0) end
    J = S.just
  end
  MAIN.src, MAIN.path = J.src, J.display
  local j = {}
  function j.fail(e) local st = report(e) error({ k = "exit", n = st, err = true }, 0) end
  function j.main(items)
    local ok, st = pcall(M.run, J, items)
    if not ok then st = report(st) end
    if st ~= 0 then error({ k = "exit", n = st, err = true }, 0) end
  end
  return { __j = j }
end

-- the run after the justfile is read and parsed: analysis, overrides, then the subcommand or the recipes
function M.run(J, items)
  local cfg, pos, search = J.cfg, J.pos, J.search
  local jf = fe().analyze(items)
  -- overrides
  local overrides = {}
  local unknown = {}
  for _, o in ipairs(pos.overrides) do
    if o[1]:find("::", 1, true) then unsupported("module overrides") end
    if jf.assignments[o[1]] then overrides[o[1]] = o[2]
    elseif not unknown[o[1]] then unknown[o[1]] = true; unknown[#unknown + 1] = "`" .. o[1] .. "`" end
  end
  if #unknown > 0 then
    table.sort(unknown, blt)
    jerr { msg = (#unknown == 1 and "variable " or "variables ") .. list_or(unknown, "and") .. " overridden on the command line but not present in justfile", code = 1 }
  end
  local ctx = new_ctx(jf, cfg, search, overrides)
  local args = pos.arguments

  local function sub_args(name, args_only)
    local ov = {}
    for _, o in ipairs(args_only and {} or pos.overrides) do ov[#ov + 1] = "`" .. o[1] .. "=" .. o[2] .. "`" end
    local ar = {}
    for _, x in ipairs(args) do ar[#ar + 1] = "`" .. x .. "`" end
    if #ov > 0 and #ar > 0 then
      jerr { msg = "`--" .. name .. "` used with unexpected overrides: " .. list_or(ov, "and") .. "; and arguments: " .. list_or(ar, "and"), code = 1 }
    elseif #ov > 0 then jerr { msg = "`--" .. name .. "` used with unexpected overrides: " .. list_or(ov, "and"), code = 1 }
    elseif #ar > 0 then jerr { msg = "`--" .. name .. "` used with unexpected " .. (#ar == 1 and "argument" or "arguments") .. ": " .. list_or(ar, "and"), code = 1 } end
  end
  if cfg.sub == "list" then
    local lv = cfg.list_values or args
    if #lv > 0 then jerr { msg = "justfile does not contain submodule `" .. lv[1] .. "`", code = 1 } end
    local rs = public_recipes(jf, cfg.unsorted)
    local widths, maxw = {}, 0
    for _, r in ipairs(rs) do
      widths[r] = width(signature(r))
      if widths[r] <= 50 and widths[r] > maxw then maxw = widths[r] end
    end
    -- the public aliases of each recipe, by name
    local als = {}
    for _, a in ipairs(jf.alorder) do
      if not a.private then als[a.recipe] = als[a.recipe] or {} table.insert(als[a.recipe], a.name) end
    end
    for _, l in pairs(als) do
      table.sort(l, blt)
      -- an alias name counts for the doc column too (just lays aliases out as their own lines in another style)
      for _, n in ipairs(l) do local w = width(n) if w <= 50 and w > maxw then maxw = w end end
    end
    local o = { "Available recipes:\n" }
    local function entry(r)
      local inline = widths[r] <= 50
      local doc = list_doc(r)
      local al = als[r] and ((#als[r] == 1 and "[alias: " or "[aliases: ") .. table.concat(als[r], ", ") .. "]")
      if doc and not inline then o[#o + 1] = "    # " .. doc .. "\n" end
      o[#o + 1] = "    " .. signature(r)
      local c = inline and doc or nil
      if al then c = c and c .. " " .. al or al end
      if c then o[#o + 1] = (" "):rep(inline and maxw - widths[r] + 1 or 1) .. "# " .. c end
      o[#o + 1] = "\n"
    end
    -- recipes without a group first, then each group under its name (sorted, or in order of appearance with -u)
    local groups, gorder, any = {}, {}, false
    for _, r in ipairs(rs) do
      local g = false
      for _, a in ipairs(r.attrs or {}) do
        if a.name == "group" then
          g = true
          local n = a.args[1]
          if not groups[n] then groups[n] = {} gorder[#gorder + 1] = n end
          table.insert(groups[n], r)
        end
      end
      if not g then entry(r) any = true end
    end
    if not cfg.unsorted then table.sort(gorder, blt) end
    for k, n in ipairs(gorder) do
      if any or k > 1 then o[#o + 1] = "\n" end
      o[#o + 1] = "    [" .. n .. "]\n"
      for _, r in ipairs(groups[n]) do entry(r) end
    end
    out(table.concat(o))
    return 0
  elseif cfg.sub == "groups" then
    sub_args("groups")
    local seen, gl = {}, {}
    for _, r in ipairs(public_recipes(jf, true)) do
      for _, a in ipairs(r.attrs or {}) do
        if a.name == "group" and not seen[a.args[1]] then seen[a.args[1]] = true gl[#gl + 1] = a.args[1] end
      end
    end
    if not cfg.unsorted then table.sort(gl, blt) end
    local o = { "Recipe groups:\n" }
    for _, n in ipairs(gl) do o[#o + 1] = "    " .. n .. "\n" end
    out(table.concat(o))
    return 0
  elseif cfg.sub == "summary" then
    sub_args("summary")
    local n = {}
    for _, r in ipairs(public_recipes(jf, cfg.unsorted)) do n[#n + 1] = r.name end
    out(table.concat(n, " ") .. "\n")
    if #n == 0 and not cfg.quiet then eout("justfile contains no recipes\n") end
    return 0
  elseif cfg.sub == "show" then
    local r = jf.recipes[cfg.show]
    local al = not r and jf.aliases[cfg.show]
    if al then out("alias " .. al.name .. " := " .. al.target .. "\n") r = al.recipe end
    if not r then
      if cfg.show:find("::", 1, true) then unsupported("modules (`a::b` paths)") end
      jerr { msg = "justfile does not contain recipe `" .. cfg.show .. "`" .. suggest(cfg.show, recipe_names(jf)), code = 1 }
    end
    if r.doc then out("# " .. r.doc .. "\n") end
    out(recipe_str(r) .. "\n")
    return 0
  elseif cfg.sub == "evaluate" then
    if jf.settings["dotenv-load"] then load_dotenv(ctx) end
    if #args > 1 then args = { table.unpack(args, 2) }; sub_args("evaluate", true) end
    -- lazy evaluation (justfile.rs evaluate_scopes): the requested variable (or every public one) and what it
    -- references, plus every exported assignment (all of them with `set export`) and its references, in
    -- evaluation order, so their backticks and env_var() errors happen as in just
    local need = {}
    local function mark(name)
      if need[name] then return end
      need[name] = true
      -- an overridden value is not evaluated, nor what it references
      if overrides[name] ~= nil then return end
      fe().refs(jf.assignments[name].value, function(v) if jf.assignments[v.name] then mark(v.name) end end)
    end
    if #args == 1 then
      local name = args[1]
      if not jf.assignments[name] then
        local vs = {}
        for k in pairs(jf.assignments) do vs[#vs + 1] = k end
        table.sort(vs, blt)
        for i, v in ipairs(vs) do vs[i] = { v } end
        jerr { msg = "justfile does not contain variable or submodule `" .. name .. "`" .. suggest(name, vs), code = 1 }
      end
      mark(name)
    else
      for _, name in ipairs(jf.aorder) do if not jf.assignments[name].private then mark(name) end end
    end
    for _, name in ipairs(jf.aorder) do
      if jf.assignments[name].export or jf.settings.export then mark(name) end
    end
    for _, name in ipairs(jf.eval_order) do if need[name] then ctx.eval_assignment(name) end end
    if #args == 1 then
      out(ctx.values[args[1]])
      return 0
    end
    local names, w = {}, 0
    for _, name in ipairs(jf.aorder) do
      if not jf.assignments[name].private then names[#names + 1] = name; w = math.max(w, #name) end
    end
    table.sort(names, blt)
    local o = {}
    for _, name in ipairs(names) do o[#o + 1] = name .. (" "):rep(w - #name) .. " := " .. quoted(ctx.values[name]) .. "\n" end
    out(table.concat(o))
    return 0
  end

  -- run: invocations (invocation_parser.rs, positional parameters only)
  if jf.settings["dotenv-load"] then load_dotenv(ctx) end
  local invocations = {}
  local at = 1
  repeat
    local r
    local a = args[at]
    if a then
      if a:find(":", 1, true) then
        if a:match("^[%a_][%w_-]*::") then unsupported("modules (`a::b` paths)") end
        jerr { msg = "justfile does not contain recipe `" .. a .. "`", code = 1 }
      end
      r = jf.recipes[a] or (jf.aliases[a] and jf.aliases[a].recipe)
      if not r then jerr { msg = "justfile does not contain recipe `" .. a .. "`" .. suggest(a, recipe_names(jf)), code = 1 } end
      at = at + 1
    else
      r = jf.default
      if not r then jerr { msg = "justfile contains no recipes", code = 1 } end
      local min = 0
      for _, p in ipairs(r.params) do if not p.default and p.kind ~= "*" then min = min + 1 end end
      if min > 0 then
        jerr { msg = "recipe `" .. r.name .. "` cannot be used as default recipe since it requires at least " .. count(min, "argument"), code = 1 }
      end
    end
    local groups = {}
    for pi = 1, #r.params do groups[pi] = {} end
    local pi, accepted = 1, 0
    while args[at] and r.params[pi] do
      local g = groups[pi]
      g[#g + 1] = args[at]
      if r.params[pi].kind == "" then pi = pi + 1 end
      accepted = accepted + 1; at = at + 1
    end
    local missing, min, max, variadic = 0, 0, #r.params, false
    for n, p in ipairs(r.params) do
      local req = not p.default and p.kind ~= "*"
      if req then min = min + 1 end
      if p.kind ~= "" then variadic = true end
      if #groups[n] == 0 and req then missing = missing + 1 end
    end
    if missing > 0 then
      local m = "recipe `" .. r.name .. "` got " .. count(accepted, "positional argument") .. " but "
      if min == max and not variadic then m = m .. (min < accepted and "only " or "") .. "takes " .. min
      else m = m .. "takes at least " .. min end
      local u = { "just", r.name }
      for _, p in ipairs(r.params) do
        local req = not p.default and p.kind ~= "*"
        u[#u + 1] = (req and "" or "[") .. p.name .. (p.kind ~= "" and "..." or "") .. (req and "" or "]")
      end
      jerr { msg = m .. "\nusage:\n    " .. table.concat(u, " "), code = 1 }
    end
    invocations[#invocations + 1] = { r, groups }
  until at > #args

  for _, name in ipairs(jf.eval_order) do ctx.eval_assignment(name) end
  local T = engine(ctx)
  for _, inv in ipairs(invocations) do T.invoke(inv[1], inv[2]) end
  return 0
end
return M
