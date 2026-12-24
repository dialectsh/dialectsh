-- SPDX-License-Identifier: MIT
local find, match, sub, gsub, concat = string.find, string.match, string.sub, string.gsub, table.concat
local M = {}
local jobserver = R.need("make_jobs")

-- Both != and $(shell) run immediately. A target's shell status shadows
-- the global one for subsequent expansions in the same scope.
function M.capture(shellcmd, cannotrun, who, errw, vars)
  return function(text, ctx, trim)
    local result = shellcmd(text, ctx):result()
    local why = result.status == 127 and cannotrun(text, ctx)
    if why then errw(who .. ": " .. why .. "\n")
    elseif result.stderr and result.stderr ~= "" then errw(result.stderr) end

    local status = result.signal and 128 + result.signal or result.status or 0
    local record = {f = "s", v = tostring(status), o = "override"}
    local key = ".SHELLSTATUS"
    if ctx and (ctx.target or ctx.definitions) then
      if ctx.definitions then ctx.definitions[key] = record end
      ctx.tv = ctx.tv or {}
      ctx.tv[key] = {record}
      ctx.cache[key] = record
    else
      vars[key] = record
    end

    -- CR LF is LF, a NUL ends the value, every newline becomes a space.
    -- $(shell) drops all trailing newlines, != only the last.
    local value = gsub(match(result.stdout or "", "^[^%z]*"), "\r\n", "\n")
    value = gsub(value, trim and "\n+$" or "\n$", "")
    return (gsub(value, "\n", " "))
  end
end

-- A pattern-specific != takes effect when the matching target's
-- variables are initialized. Record its result once per concrete target,
-- even when several prerequisites inherit the same target's variables.
function M.patternCapture(entry, target, name, scope, expand, capture)
  local saved = entry.values[target]
  if saved then return saved end
  local context = {tv = {}, cache = {}, definitions = {}}
  for key, records in pairs(scope) do context.tv[key] = records end
  local text = expand(entry.shell, context)
  local value = capture(text, context)
  saved = context.definitions
  saved[name] = {f = "r", v = value, x = entry.x, o = entry.o,
    at = entry.at, private = entry.private}
  entry.values[target] = saved
  return saved
end

-- inside a $(…) or ${…} of a recipe line a backslash-newline and the blanks after it are one space, as in other lines
local function refnl(t)
  if not find(t, "\\\n") then return t end
  local o, i, depth = {}, 1, 0
  while i <= #t do local c = sub(t, i, i)
    if c == "$" and (sub(t, i + 1, i + 1) == "(" or sub(t, i + 1, i + 1) == "{") then depth = depth + 1 o[#o + 1] = sub(t, i, i + 1) i = i + 2
    elseif depth > 0 and (c == "(" or c == "{") then depth = depth + 1 o[#o + 1] = c i = i + 1
    elseif depth > 0 and (c == ")" or c == "}") then depth = depth - 1 o[#o + 1] = c i = i + 1
    elseif depth > 0 and c == "\\" and sub(t, i + 1, i + 1) == "\n" then
      local j = i + 2 while sub(t, j, j) == " " or sub(t, j, j) == "\t" do j = j + 1 end
      while o[#o] == " " or o[#o] == "\t" do o[#o] = nil end
      o[#o + 1] = " " i = j
    else o[#o + 1] = c i = i + 1 end end
  return concat(o) end
-- the recipe's lines, expanded: {text, silent, ignore, plus, written, line, file}; written: its + or $(MAKE) is in the
-- makefile's line itself, not in what it expands to
function M.steps(rc, ctx, loc, expand, silentAll, ignoreAll, shell)
  local o, raw = {}, {}
  for _, x in ipairs(rc.lines) do loc.file, loc.line = x.file, x.line
    raw[#raw + 1] = {x = x, text = expand(refnl(x.text), ctx)} end
  for _, y in ipairs(raw) do
    local x, text = y.x, y.text
    local mk = find(x.text, "$(MAKE)", 1, true) or find(x.text, "${MAKE}", 1, true)
    local parts, a = {}, 1
    for i = 1, #text do if sub(text, i, i) == "\n" and sub(text, i - 1, i - 1) ~= "\\" then parts[#parts + 1] = sub(text, a, i - 1) a = i + 1 end end
    parts[#parts + 1] = sub(text, a)
    -- @ - + written before the text (not from a variable) hold for every line it expands to
    local lit = match(x.text, "^[%s@%-+]*")
    local written = (mk or find(lit, "+", 1, true)) and true or false
    -- (a + holds for the rest of what the line expands to, GNU)
    local plus = written
    for _, line in ipairs(parts) do
      local silent, ignore = find(lit, "@", 1, true) ~= nil, find(lit, "-", 1, true) ~= nil
      while true do local c = match(line, "^%s*([@%-+])") if not c then break end
        if c == "@" then silent = true elseif c == "-" then ignore = true else plus = true end line = gsub(line, "^%s*[@%-+]", "", 1) end
      line = gsub(line, "^%s+", "")
      if find(gsub(line, "\\\n", ""), "%S") then
        o[#o + 1] = {text = line, line = x.line, file = x.file, silent = silent or silentAll,
          ignore = ignore or ignoreAll, plus = plus, written = written} end end end
  if shell and o[1] then local t = {} for _, s in ipairs(o) do t[#t + 1] = s.text end
    -- (a SHELL that is no POSIX shell gets the lines after the first as written: @ - + and blanks are its text, GNU)
    local shw = shell() or "" shw = match(shw, "[^/]*$")
    if not (shw == "sh" or shw == "bash" or shw == "dash" or shw == "ksh" or shw == "rksh" or shw == "zsh" or shw == "ash") then
      local first = true t = {}
      for _, y in ipairs(raw) do if first then if o[1] and find(y.text, "%S") then first = false t[1] = o[1].text end else t[#t + 1] = y.text end end end
    o = {{text = concat(t, "\n"), line = o[1].line, file = o[1].file, silent = o[1].silent, ignore = o[1].ignore,
      plus = o[1].plus, written = o[1].written}} end
  return o end
-- Each parallel line still runs in its own shell, with a wrapper to report failures.
local function sq(x) return "'" .. gsub(x, "'", "'\\''") .. "'" end
function M.scripts(name, list, mark, ctx, shellargv, dry, failmsg, cannotrun, who)
  local function run(step)
    local t = {}
    for k, a in ipairs(shellargv(step.text, ctx, step.ignore)) do t[k] = sq(a) end
    return concat(t, " ")
  end
  for _, s in ipairs(list) do
    if (not dry or s.plus) and not (s.silent and find(s.text, "^%s*:%s*$")) then
      local msg = failmsg(s, name, 0, true)
      local why = cannotrun(s.text, ctx)
      -- (dsh_make_sig: set by the line's sh, the signal that killed it, as text)
      s.script = "dsh_make_sig=\n"
        .. (why and "{ printf '%s\\n' " .. sq(who .. ": " .. why) .. " >&2; (exit 127); }" or run(s))
        .. " || { s=$?; "
        .. (s.ignore and "printf '%s%s%s\\n' " .. sq(match(msg, "^(.-)Error ")) .. ' "${dsh_make_sig:-Error $s}" ' .. sq(match(msg, "Error %d+(.-)\n$")) .. " >&2; }"
          or ("printf '%s\\n' " .. s.line .. " \"${dsh_make_sig:-$s}\" " .. sq(s.file) .. " > " .. sq(mark) .. "; exit $s; }"))
    end
  end
end

-- Keep the recipe's job slot and stdin across lines. Both start and ended run in
-- the dispatch loop, so each echo precedes its command even when jobs race. at(step, t, current) is told of each line;
-- current() is its job.
function M.parallel(t, list, env, stdin, dry, opt, out, flushdir, E, sync, at)
  local i, job, failure = 0
  local inherit = not stdin.owner
  local function current() return job end
  -- (a signal waits until the new job is known here: whoever ends this make ends its jobs)
  local function start(cmd)
    local mask = vp.mask(1)
    local ok, j = pcall(cmd.start, cmd)
    if ok then job = j end
    vp.mask(mask)
    if not ok then error(j, 0) end
  end
  local function advance()
    if sync then sync.select(t) end
    if job then job:wait() end
    while i < #list do
      i = i + 1
      local s = list[i]
      if sync then sync.step(t, s.plus) end
      at(s, t, current)
      if not s.silent or dry or opt.trace or opt.db.p then out(s.text .. "\n") end
      if s.script then
        flushdir()
        local cmd = E.sh.cmd("sh", "-c", s.script):env(env)
        if inherit then cmd:add(E.sh.redir(0, "<&", "0")) else cmd:input("") end
        local cur = R.cur
        cur.mkjob = true
        if opt.db.j then out("Putting child (" .. t.name .. ") on the chain.\n") end
        local ok, e
        if sync then ok, e = pcall(sync.call, t, s.plus, start, cmd)
        else ok, e = pcall(jobserver.call, opt, s.plus, start, cmd) end
        cur.mkjob = nil
        if not ok then error(e, 0) end
        if inherit then stdin.owner = t end
        if sync then sync.select() end
        return false
      end
    end
    return true
  end
  advance()
  return {
    ended = function()
      if not job then return true end
      if not job:ended() then return false end
      local ok, done = pcall(advance)
      if not ok then failure = done return true end
      return done
    end,
    wait = function() if failure then error(failure, 0) end end
  }
end

function M.trace(opt, rc, ctx, remaking, always, out)
  if opt.db.b and (not remaking or opt.db.m) then out("Must remake target '" .. ctx.auto["@"] .. "'.\n") end
  if (opt.trace or opt.db.w) and rc.lines[1] then
    local first = rc.lines[1]
    local reason = ctx.auto["?"]
    if reason == "" then reason = always and "forced" or "target does not exist" end
    out(first.file .. ":" .. first.line .. ": update target '" .. ctx.auto["@"] .. "' due to: " .. reason .. "\n")
  end
end
return M
