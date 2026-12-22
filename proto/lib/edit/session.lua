-- SPDX-License-Identifier: MIT
-- the loop of an input mode: terminal, history, prompt, jobs, errors. One mode = one language; this knows none. MIT
-- mode = {name, spans(S,buf,cur), complete(S,buf,cur), state(S,buf), execute(S,line), facts(F), convert(S,buf)?, sign?, expand(S,buf,cur)?, cd(S,dir)?}
local ED, H, C, FA = R.need("../edit/editor"), R.need("../edit/history"), R.need("../edit/complete"), R.need("../edit/facts")
local tty = require("dtty")
local M = {}
local function home(S) return R.get(S, "HOME") end
local function short(S) local d = R.get(S, "PWD") or vp.getcwd() or "?" local h = home(S)
  if h and h ~= "/" and (d == h or d:sub(1, #h + 1) == h .. "/") then d = "~" .. d:sub(#h + 1) end
  local parts = {} for p in d:gmatch("[^/]+") do parts[#parts + 1] = p end
  for i = 1, #parts - 2 do if not (i == 1 and parts[1] == "~") then parts[i] = parts[i]:match("^%.?" .. utf8.charpattern) or parts[i] end end
  return (d:sub(1, 1) == "/" and "/" or "") .. table.concat(parts, "/") end
function M.prompt(S, F, mode) local o = {{short(S), "prompt"}} local cwd = vp.getcwd() or "/" local b = F:get("branch", cwd, cwd)
  if b then o[#o + 1] = {" (" .. b .. ")", "branch"} end
  if S.st ~= 0 then o[#o + 1] = {" [" .. S.st .. "]", "bad"} end
  o[#o + 1] = {mode.sign or " ❯ ", S.st == 0 and "good" or "bad"} return o end

-- run one line; whatever it raises ends only the line
function M.guard(S, fn)
        -- (a trap run after the line may exit the shell)
        -- (S.idle: between lines, where a late terminal INT is dropped; not while a line runs)
        -- S.idle comes back before the protection ends (the last step, or the handler at the error): a late INT
        -- taken by the signal hook just after the line, before the line after this call, would end the shell
        local idle = S.idle S.idle = nil
        local function back(e) S.idle = idle return e end
        local ok, err = xpcall(function() fn() R.checksig(S) S.idle = idle end, back)
        S.idle = idle
        if not ok then
          if type(err) == "table" and err.k == "exit" and not err.err then error(err, 0)
          elseif type(err) == "table" and (err.k == "exit" or err.k == "err") then S.st = err.n or 1 if err.k == "err" then R.report(S, err) end
          elseif type(err) == "table" and err.k == "sig" then
            if err.n == 1 or err.n == 15 then error(err, 0) end
            S.st = 128 + err.n vp.cancelkids(err.n) vp.write(2, "\n")
          elseif type(err) == "table" then S.st = S.st == 0 and 1 or S.st
          else S.st = 125 vp.write(2, "internal error: " .. tostring(err) .. "\n") end end
end
-- Alt-e: the line in the user's editor ($VISUAL, $EDITOR, else vi), run as a command of the mode; what it saved comes
-- back to be read again, not run (fish, zsh's edit-command-line). A failed editor or an empty file keeps the line
function M.external(S, mode, line)
  local path = os.tmpname()
  local f = path and io.open(path, "w")
  if not f then return line end
  f:write(line, "\n") f:close()
  local st, ed = S.st, R.get(S, "VISUAL") or R.get(S, "EDITOR")
  if not ed or ed:find("^%s*$") then ed = "vi" end
  mode.execute(S, ed .. " '" .. path:gsub("'", "'\\''") .. "'")
  tty.sane(0)
  local ok, back = S.st == 0, nil
  f = io.open(path) if f then back = f:read("a") f:close() end
  os.remove(path)
  S.st = st
  back = back and back:gsub("\n+$", "")
  if not ok or not back or back == "" then return line end
  return back
end
function M.run(S, mode)
  for _, n in ipairs{2, 3, 20} do
    if S.traps[n] == nil then
      vp.realtrap(n, n == 2 and "h" or "i")
    end
  end -- ours, not the commands': Ctrl-Z stops a foreground command, never the shell
  if mode.name == "sh" and vp.jobctl() then
    S.opts.monitor = true
  end -- (jobs in groups of their own: Ctrl-C and Ctrl-Z at the terminal are not theirs; fg gives one the terminal)
  for _, n in ipairs{1, 15} do vp.realtrap(n, "h") end
  local F = FA.new() mode.facts(F)
  local hist = H.session(mode.name, os.getenv("DSH_HISTORY"))
  S.editorhist = hist
  local function complete(b, c)
    local ok, r = pcall(mode.complete, S, b, c)
    if ok then
      return r
    end
    if r == FA.PENDING then
      return nil, "pending"
    elseif r == FA.REFUSED then
      return nil, "no answer from that directory"
    end
      if type(r) == "table" and r.k == "sig" then error(r, 0) end return nil end
  -- no history for the text: the one completion that continues its last word (a file, a command), from facts already asked
  local function hint(b)
    if b:find("%s$") or b:find("\n") then
      return nil
    end
    local r, why = complete(b, #b + 1)
    if why == "pending" then
      return nil, "pending"
    end
    if not r or #r.items ~= 1 or r.last ~= #b or r.last < r.first then return nil end
    local t, w = r.items[1].text, b:sub(r.first, r.last) if #t > #w and t:sub(1, #w) == w then return t:sub(#w + 1) end end
  -- directories of this session: a line that changed it pushes the old one; Alt-Left/Right on an empty line walk them (prevd, nextd)
  local dirs = {back = {}, fwd = {}}
  local function cd(d) if mode.cd then return mode.cd(S, d) end R.need("sh").P.cd(d) end
  local function walk(step) local from, to = step < 0 and dirs.back or dirs.fwd, step < 0 and dirs.fwd or dirs.back
    local d = from[#from] if not d then return end local here = vp.getcwd()
    if pcall(cd, d) then from[#from] = nil to[#to + 1] = here dirs.last = vp.getcwd() hist.dir = dirs.last hist:reset() else from[#from] = nil end end
  local ps -- (this line's prompt of the mode's own, sh's PS1: expanded once a line)
  local ed = ED.new{hint = hint, dirs = walk, edit = true, expand = mode.expand and function(b, c)
    return mode.expand(S, b, c)
  end,prompt = function()
    return ps or M.prompt(S, F, mode)
  end, indent = mode.indent, cont = "… ", history = hist, convert = mode.convert and function(b)
    return mode.convert(S, b)
  end,
    spans = function(b, c) local ok, r = pcall(mode.spans, S, b, c) return ok and r or {} end,
    complete = complete, facts = F,
    enter = function(b) return mode.state(S, b) == "more" and "more" or "run" end}
  -- readSecret at the prompt (lib/rt/dsh.lua): keys read ahead of the line that asks are dropped, never run
  R.droptypeahead = function() ed.pend, ed.paste, ed.late = "", nil, nil end
  local warned
  S.idle = true
  while true do
    -- signals left from the line are dropped (Ctrl-C at the prompt), but not a hangup or TERM: its trap runs now (or
    -- the shell ends of it), as one that comes while the editor waits
    while true do local n = vp.pending() if n == 0 then break end if n == 1 or n == 15 then __onsignal(n) end end
    if S.trapq then M.guard(S, function() R.runtraps(S) end) end S.trapq = nil S.waitext, S.waitkid, S.gotint = nil, nil, nil
    for i = #S.jobs, 1, -1 do
      local j = S.jobs[i]
      local st = R.jpoll(S, j)
      if st then
        local status = st ~= 0 and " (status " .. st .. ")" or ""
        vp.write(2, "[" .. (j.n or i) .. "] done  " .. (j.text or "") .. status .. "\r\n")
        R.dropjob(S, j)
      end
    end
    hist.dir = vp.getcwd() or "?" hist:reset() F:begin()
    if dirs.last and dirs.last ~= hist.dir then
      dirs.back[#dirs.back + 1] = dirs.last dirs.fwd = {}
      if #dirs.back > 25 then
        table.remove(dirs.back, 1)
      end
    end dirs.last = hist.dir
    local cols = tty.size(0)
    if vp.isatty(1) then vp.write(1, ED.style("dim", "⏎") .. (" "):rep(cols - 1) .. "\r\27[K") end -- output without a last line end stays visible
    if mode.ps then ps = mode.ps(S, 1) ed.o.cont = mode.ps(S, 2) or "… " end
    local what, line = ed:read()
    while what == "edit" do what, line = ed:read(M.external(S, mode, line)) end
    -- sh: a stopped job is said of once, in dash's words, as its exit does (R.stoppedjobs); running ones as below
    if what == "line" and mode.name == "sh" then R.jobwarnstep(S) end
    if what == "eof" and mode.name == "sh" and R.stoppedjobs(S) then
    elseif what == "eof" then
      local live = mode.live and mode.live() or 0
      for _, j in ipairs(S.jobs) do
        if not j.st and not (mode.name == "sh" and vp.stopped(j.id)) then
          live = live + 1
        end
      end
      if live > 0 and not warned then
        warned = true vp.write(2, live .. (live == 1 and " running job" or " running jobs") .. "; Ctrl-D again ends the shell\r\n")
      else
        if mode.finish then
          mode.finish()
        end R.throw("exit", S.st)
      end
    elseif what == "line" and not line:find("^%s*$") then
      warned = nil
      hist:add(line, hist.dir)
      mode.execute(S, line)
        S.loops = 0 S.noerr = 0 S.depth = 0 S.tail = nil
        tty.sane(0) vp.write(1, "\27[?25h\27[0m")
    -- Ctrl-C at the prompt is the terminal's INT: a trap for it runs ($? stays as it was, dash), else $? is 130
  elseif what == "cancel" then
    if S.traps[2] and S.traps[2] ~= "" then
      M.guard(S, function()
        local q = S.trapq or {} q[#q + 1] = 2 S.trapq = q R.runtraps(S)
      end)
    else
      S.st = 130
    end
  end
  end end
return M
