-- SPDX-License-Identifier: MIT
-- input mode of interactive bash at a terminal: the shared line editor (lib/edit/editor.lua) behind a reader for
-- X.interact (lib/rt/bash_b.lua). Only the reading of a line is here: the parser that asks for more (PS2), the prompt's
-- expansion, PROMPT_COMMAND, history expansion and the history list are bash's. Completion and colours are the sh
-- input mode's (lib/sh/prompt.lua): files and memory only, nothing is run. MIT
local ED, FA = R.need("../edit/editor"), R.need("../edit/facts")
local SHP = R.need("../sh/prompt")
local tty = require("dtty")
local M = {}

-- a prompt as X.prompt expands it, its \[ \] spans marked \1 \2 (as readline's), as the editor's segments: a span,
-- an escape sequence (a colour, a window title) and any other control character take no columns; a newline starts a
-- new row
function M.segments(p)
  local o, i, n = {}, 1, #p
  local function text(t) if t ~= "" then o[#o + 1] = {t} end end
  while i <= n do
    local a = p:find("[%c\127]", i)
    if not a then text(p:sub(i)) break end
    text(p:sub(i, a - 1))
    local c = p:sub(a, a)
    if c == "\1" then local e = p:find("\2", a + 1, true) o[#o + 1] = {p:sub(a + 1, (e or n + 1) - 1), raw = true} i = (e or n) + 1
    elseif c == "\2" then i = a + 1
    elseif c == "\n" then o[#o + 1] = {nl = true} i = a + 1
    elseif c == "\27" then
      local e = select(2, p:find("^\27%[[0-?]*[ -/]*[@-~]", a)) or select(2, p:find("^\27%].-\7", a)) or select(2, p:find("^\27%].-\27\\", a)) or math.min(a + 1, n)
      o[#o + 1] = {p:sub(a, e), raw = true} i = e + 1
    else o[#o + 1] = {c, raw = true} i = a + 1 end
  end
  return o end

-- bash's history list (S.hist) as the editor's history: Up and Down step through it as readline's do (the typed text
-- comes back past the newest entry), Ctrl-R searches it, the suggestion is the newest entry the text starts
local V = {} V.__index = V
function M.view(S)
  local list = setmetatable({}, {__index = function(_, i) local e = S.hist and S.hist[i] return e and {cmd = e, dir = ""} end,
    __len = function() return S.hist and #S.hist or 0 end})
  return setmetatable({list = list, dir = ""}, V) end
-- Edits reset navigation but keep the recalled entry for operate-and-get-next.
function V:reset(edited) self.operpos = edited and (self.pos or self.operpos) or nil self.pos = nil end
function V:select(item) self.operpos = item.pos end
function V:older(buf) if not self.pos then self.pos = #self.list + 1 self.pre = buf end
  if self.pos > 1 then self.pos = self.pos - 1 return self.list[self.pos].cmd end end
function V:newer() if not self.pos then return end
  if self.pos < #self.list then self.pos = self.pos + 1 return self.list[self.pos].cmd end
  local p = self.pre self.pos, self.operpos = nil, nil return p end
function V:suggest(buf) local l = self.list
  for i = #l, math.max(1, #l - 20000), -1 do local c = l[i].cmd if #c > #buf and c:sub(1, #buf) == buf then return c:sub(#buf + 1) end end end
function V:search(q) local o, seen, lq, l = {}, {}, q:lower(), self.list
  for i = #l, 1, -1 do local c = l[i].cmd if not seen[c] then seen[c] = true
    if c:lower():find(lq, 1, true) then o[#o + 1] = {cmd = c, pos = i} if #o >= 200 then break end end end end
  return o end

-- the reader: names = {builtins = {name = desc}, keywords = {...}} of bash. Returns read(prompt) -> the line with its
-- newline | nil at the end of the input (Ctrl-D on an empty line, a hangup); Ctrl-C raises the cancel of the line
-- ({k = "sig", n = 2, typed = true}: X.script1 drops what was read of the command, and a fresh prompt follows)
local function inputmode(S)
  local path = R.get(S, "INPUTRC")
  if not path or path == "" then path = (R.get(S, "HOME") or "~") .. "/.inputrc" end
  local st = vp.stat(path)
  if not st or st.type ~= "f" then return end
  local text = R.source(S, path)
  local mode, active, stack = nil, true, {}
  for line in (text or ""):lower():gmatch("[^\n]+") do
    local app = line:match("^%s*%$if%s+(%S+)")
    if app then
      stack[#stack + 1] = active
      active = active and app == "bash"
    elseif line:match("^%s*%$else%s*$") and #stack > 0 then
      active = stack[#stack] and not active
    elseif line:match("^%s*%$endif%s*$") and #stack > 0 then
      active = table.remove(stack)
    elseif active then
      mode = line:match("^%s*set%s+editing%-mode%s+(%w+)%s*$") or mode
    end
  end
  return mode == "vi"
end

function M.reader(S, names, histwords)
  local F = FA.new() SHP.facts(F)
  local hist, nextnum = M.view(S)
  local segs = {}
  local function complete(b, c) local ok, r = pcall(SHP.complete, S, b, c, names) if ok then return r end
    if r == FA.PENDING then return nil, "pending" elseif r == FA.REFUSED then return nil, "no answer from that directory" end
    if type(r) == "table" and r.k == "sig" then error(r, 0) end return nil end
  -- no history for the text: the one completion that continues its last word (a file, a command)
  local function hint(b) if b:find("%s$") or b:find("\n") then return nil end local r, why = complete(b, #b + 1) if why == "pending" then return nil, "pending" end
    if not r or #r.items ~= 1 or r.last ~= #b or r.last < r.first then return nil end
    local t, w = r.items[1].text, b:sub(r.first, r.last) if #t > #w and t:sub(1, #w) == w then return t:sub(#w + 1) end end
  local vi = inputmode(S)
  local ed = ED.new{fd = 2, prompt = function() return segs end, cont = "> ", history = hist, facts = F, hint = hint, complete = complete,
    spans = function(b, c) local ok, r = pcall(SHP.spans, S, b, c, names) return ok and r or {} end,
    enter = function() return "run" end, -- (bash's parser asks for the rest of a command with PS2)
    searchrun = true, cancelmark = "^C", -- (Enter on a match of Ctrl-R runs it, as readline's)
    -- Ctrl-E moves without taking a suggestion. Ctrl-Z at the prompt does nothing.
    ctrl = {[0] = "setmark", [5] = "eol", [26] = false}, keepmotion = true, emacs = true,
    -- Ctrl-O keeps the event number across a HISTSIZE trim when this line is added.
    operate = function() local pos = hist.pos or hist.operpos if pos then nextnum = (S.histbase or 0) + pos + 1 end end,
    lastarg = function(cmd) local words = histwords(cmd) return words[#words] end,
    -- a signal while the line is typed: its trap runs (bash runs traps while readline waits); INT, TERM and QUIT
    -- are the shell's to drop
    signal = function(n) __onsignal(n) R.checksig(S) end}
  -- (readSecret of a dsh script at the prompt: keys read ahead are dropped)
  R.droptypeahead = function() ed.pend, ed.paste, ed.late = "", nil, nil end
  -- COLUMNS and LINES: the terminal's size where a line is read, again once it is read (a resize while it was typed),
  -- as bash's readline sets them (not exported; a read-only one is left)
  local function winsize() local c, l = tty.size(0) if not c or not l or c <= 0 then return end
    for n, v in pairs{COLUMNS = c, LINES = l} do local t = tostring(v) if R.get(S, n) ~= t then pcall(R.set, S, n, t) end end end
  return function(ps)
    winsize()
    local usevi = S.opts.vi or (vi and not S.opts.emacs)
    ed.o.vi = usevi and R.need("../edit/vi")
    segs = M.segments(ps or "")
    hist:reset() F:begin()
    -- output that did not end its last line stays: past it, the spaces wrap to a new row (the cursor at the start of
    -- a row stays on that row)
    local cols = tty.size(0) vp.write(2, (" "):rep(cols - 1) .. "\r\27[K")
    local initial
    if nextnum then
      -- Cap after insertion so an edited newest entry repeats its saved text.
      local pos = math.max(1, math.min(nextnum - (S.histbase or 0), #hist.list))
      nextnum = nil
      if hist.list[pos] then hist.pos, hist.pre, initial = pos, "", hist.list[pos].cmd end
    end
    local what, line = ed:read(initial)
    winsize()
    if what == "cancel" then error({k = "sig", n = 2, typed = true}, 0) end
    if what ~= "line" then return nil end
    return line .. "\n"
  end
end
return M
