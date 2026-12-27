-- SPDX-License-Identifier: MIT
-- line editor: keys, drawing, suggestion, menu. Knows no language: the input mode gives it callbacks. MIT
-- new{ prompt()->{ {text,style} | {text,raw=true} (zero width, written as it is) | {nl=true}... }, cont, spans(buf)->{ {class,a,b} }, complete(buf,cur)->{items,first,last},
--      enter(buf)->"run"|"more", history, facts, fd? (output, 1), ctrl? {[byte]=key|false} (overrides), signal(n)?, searchrun?, cancelmark? (shown after a line Ctrl-C dropped), hint(buf)->rest|nil,"pending"?, expand(buf,cur)->buf,cur?, dirs(step)? }   complete may answer nil,"pending": it is asked again when a fact arrives            item = {text=inserted, show=, desc=, space=bool}
--      edit? (true: Alt-e, Alt-v and Ctrl-X Ctrl-E end read with "edit", buf; the caller edits it and reads again)
local tty, WT = require("dtty"), R.pure("width")
local sub, byte, rep, concat = string.sub, string.byte, string.rep, table.concat
local M = {}
local COLOR = not os.getenv("NO_COLOR")
M.theme = {keyword = "35", command = "32", builtin = "32", unknown = "31", option = "36", string = "33", escape = "1;33", variable = "36",
    interp = "36", operator = "35", redirect = "35", comment = "90", path = "4", pattern = "1;35", error = "31;4", assign = "36",
  ghost = "90", menu = "", menusel = "7", desc = "90", note = "90", prompt = "34", bad = "31", good = "32", dim = "90", branch = "35", match = "7"}
local function style(c, t)
  local s = COLOR and c and M.theme[c]
  if s and s ~= "" then
    return "\27[" .. s .. "m" .. t .. "\27[0m"
  end
  if c == "menusel" then
    return "\27[7m" .. t .. "\27[0m"
  end
  return t
end
M.style = style

local function cpw(c)
  if c < 0x300 then
    return 1
  end
  local lo, hi = 1, #WT
  while lo <= hi do
    local m = (lo + hi) // 2
    local r = WT[m]
    if c < r[1] then
      hi = m - 1
    elseif c > r[2] then
      lo = m + 1
    else
      return r[3]
    end
  end
  return 1
end
local function bidi(c) return (c >= 0x202a and c <= 0x202e) or (c >= 0x2066 and c <= 0x2069) or c == 0x200e or c == 0x200f or c == 0x61c end
-- one grapheme at p (simplified): next position, columns, text that is safe to show
local function cluster(s, p)
  local b = byte(s, p)
  if b < 128 then
    if b < 32 or b == 127 then return p + 1, 2, "^" .. string.char(b ~ 64) end
    local n = byte(s, p + 1) if not n or n < 128 then return p + 1, 1, sub(s, p, p) end end
  local l = b < 128 and 1 or b >= 240 and 4 or b >= 224 and 3 or b >= 192 and 2 or 0
  local c = l > 0 and utf8.len(s, p, p) and utf8.codepoint(s, p)
  if not c then return p + 1, 4, ("\\x%02x"):format(b) end
  if (c >= 0x80 and c < 0xa0) or bidi(c) then return p + l, 6, ("<%04x>"):format(c) end
  local e, w = p + l, cpw(c) local ri = c >= 0x1f1e6 and c <= 0x1f1ff
  while e <= #s and byte(s, e) >= 128 do
    if not utf8.len(s, e, e) then break end
    local d = utf8.codepoint(s, e) local nx = utf8.offset(s, 2, e)
    if bidi(d) then break
    elseif ri and d >= 0x1f1e6 and d <= 0x1f1ff then w = 2 ri = false e = nx
    elseif d == 0x200d and nx <= #s and utf8.len(s, nx, nx) then e = utf8.offset(s, 2, nx)
    elseif d >= 0x300 and cpw(d) == 0 then if d == 0xfe0f then w = 2 end e = nx
    else break end end
  return e, w, sub(s, p, e - 1) end
M.cluster = cluster
local function width(s) local p, w = 1, 0 while p <= #s do local n, k = cluster(s, p) w = w + k p = n end return w end
local function clip(s, max) -- safe text of at most max columns
  local o, p, w = {}, 1, 0
  while p <= #s do
    local n, k, t = cluster(s, p)
    if w + k > max - (n <= #s and 1 or 0) then
      if n <= #s then
        o[#o + 1] = "…" w = w + 1
      end
      break
    end o[#o + 1] = t w = w + k p = n
  end
  return concat(o), w
end
M.clip, M.width = clip, width

local E = {} E.__index = E
function M.new(o) return setmetatable({o = o, kill = "", pend = "", fd = o.fd or 1}, E) end

function E:left(p) local q, l = 1, 1 while q < p do l = q q = byte(self.buf, q) == 10 and q + 1 or (cluster(self.buf, q)) end return l end
function E:snap(p)
  local q = 1
  while q < p do
    local n = byte(self.buf, q) == 10 and q + 1 or (cluster(self.buf, q))
    if n > p then
      return q
    end q = n
  end
  return q
end   -- the start of the cluster around p
function E:right(p) if p > #self.buf then return p end return byte(self.buf, p) == 10 and p + 1 or (cluster(self.buf, p)) end
function E:wordleft(at)
  local b, p = self.buf, at or self.cur
  while p > 1 and not sub(b, p - 1, p - 1):find("[%w_\128-\255]") do
    p = p - 1
  end
  while p > 1 and sub(b, p - 1, p - 1):find("[%w_\128-\255]") do
    p = p - 1
  end
  return p
end
function E:wordright(at)
  local b, p = self.buf, at or self.cur
  while p <= #b and not sub(b, p, p):find("[%w_\128-\255]") do
    p = p + 1
  end
  while p <= #b and sub(b, p, p):find("[%w_\128-\255]") do
    p = p + 1
  end
  return p
end
function E:bigleft()
  local b, p = self.buf, self.cur
  while p > 1 and sub(b, p - 1, p - 1):find("%s") do
    p = p - 1
  end
  while p > 1 and not sub(b, p - 1, p - 1):find("%s") do
    p = p - 1
  end
  return p
end
function E:bol(p) while p > 1 and byte(self.buf, p - 1) ~= 10 do p = p - 1 end return p end
function E:eol(p) while p <= #self.buf and byte(self.buf, p) ~= 10 do p = p + 1 end return p end
function E:mark()
  local u = self.undo
  local l = u[#u]
  if not l or l[1] ~= self.buf then
    u[#u + 1] = {self.buf, self.cur}
    if #u > 500 then
      table.remove(u, 1)
    end
  end
end
function E:set(b, c) self.buf = b self.cur = c or #b + 1 end
function E:insert(s) self:mark() self.buf = sub(self.buf, 1, self.cur - 1) .. s .. sub(self.buf, self.cur) self.cur = self.cur + #s end
-- kills one after another make one text to yank (readline): before the earlier one when backwards, after it when forwards
function E:delete(a, b, keep) if a >= b then return end self:mark()
  if keep then
    local t = sub(self.buf, a, b - 1)
    if self.kchain then
      self.kill = (b == self.cur and a < b) and t .. self.kill or self.kill .. t
    else
      self.kill = t
    end self.lastkill = true
  end self.buf = sub(self.buf, 1, a - 1) .. sub(self.buf, b) self.cur = a
end
function E:ghost() if self.cur <= #self.buf or self.buf == "" or self.menu or self.search then return "" end
  if self.gkey ~= self.buf then self.gkey = self.buf local g = self.o.history:suggest(self.buf)
    if not g and self.o.hint then
      local why g, why = self.o.hint(self.buf)
      if why == "pending" then
        self.gkey = nil
      end
    end -- the one completion that continues the text
    self.gval = g or "" end return self.gval end
-- an abbreviation of the input mode before the cursor becomes its text; undo brings it back
function E:abbr() local x = self.o.expand if not x then return end local b, c = x(self.buf, self.cur) if b then self:mark() self.buf, self.cur = b, c end end

-- menu -----------------------------------------------------------------------------
function E:common(items)
  -- A shared numeric prefix could signal an unrelated process if accepted as a command.
  if items[1].kind == "pid" then return "" end
  local c = items[1].text
  for i = 2, #items do
    local t = items[i].text
    local n = 0
    while n < #c and byte(c, n + 1) == byte(t, n + 1) do
      n = n + 1
    end c = sub(c, 1, n)
  end
  while #c > 0 and not utf8.len(c) do
    c = sub(c, 1, -2)
  end
  return c
end
function E:put(a, b, text) self:mark() self.buf = sub(self.buf, 1, a - 1) .. text .. sub(self.buf, b + 1) self.cur = a + #text end
function E:accept(it) local m = self.menu self.menu = nil
  local tail = it.space and not (sub(self.buf, m.last + 1, m.last + 1):find("%s")) and " " or ""
  self:put(m.first, m.last, it.text .. tail) end
function E:refilter()
  self.want = nil
  local r, why = self.o.complete(self.buf, self.cur)
  if why == "pending" then
    self.menu = nil self.want = "menu" self.wkey = self.buf .. "\0" .. self.cur
    return
  end
  if not r or #r.items == 0 then
    self.menu = nil
  else
    r.sel = 0 r.top = 1 self.menu = r
  end
end
-- keys typed behind a Tab that failed are dropped; a paste that has not ended stays a paste
function E:drop() local s = self.pend:gsub("\27%[200~.-\27%[201~", "") local a = s:find("\27[200~", 1, true) self.pend = a and sub(s, a) or "" end
function E:tab(back, again)
  local m = self.menu
  if m then
    if #m.items == 0 then return end
    if back then m.sel = (m.sel <= 1 and #m.items or m.sel - 1) else m.sel = m.sel % #m.items + 1 end return end
  if not again then self.o.facts:fresh(1) end self.want = nil
  local r, why = self.o.complete(self.buf, self.cur)
  if why == "pending" then self.want = "tab" return end -- keys typed behind the Tab wait for it: Enter must not run half a word
  if why then self:drop() self.guard = vp.now() + 0.5 end -- an Enter meant for the completed line may still be on its way
  if not r or #r.items == 0 then self.note = why or "no completion" return end
  r.sel, r.top = 0, 1
  if #r.items == 1 then self.menu = r self:accept(r.items[1]) return end
  local c, word = self:common(r.items), sub(self.buf, r.first, r.last)
  if #c > #word and sub(c, 1, #word) == word then local n = #c - #word self:put(r.first, r.last, c) r.last = r.last + n end
  self.menu = r end

-- drawing ----------------------------------------------------------------------------
-- the prompt's segments as one string: equal strings draw equal rows at the same width
local function promptkey(prompt, cols)
  local k = {cols}
  for _, seg in ipairs(prompt) do k[#k + 1] = seg.nl and "\n" or (seg.raw and "\1" or "\2") .. seg[1] .. "\0" .. (seg[2] or "") end
  return concat(k, "\0") end
-- A prompt already on the screen, as the last draw left it, is not written again: o[from..to] (its rows) become a move
-- past it to row pr, column pc. Its colours are set again, as the text after it may be in them. Typed-ahead keys, a
-- slow PROMPT_COMMAND and every key would otherwise repaint the whole prompt (and tests that count it see two).
local function keepprompt(o, from, to, prompt, pr, pc)
  local sgr = {}
  for _, seg in ipairs(prompt) do
    if seg.raw then for m in seg[1]:gmatch("\27%[[%d;:]*m") do sgr[#sgr + 1] = m end end
  end
  for i = from, to do o[i] = "" end
  o[from] = (pr > 0 and "\27[" .. pr .. "B" or "") .. (pc > 0 and "\27[" .. pc .. "C" or "") .. concat(sgr)
end
function E:draw(final)
  local cols, rows = tty.size(0)
  self.cols, self.rows = cols, rows
  local buf, cur = self.buf, self.cur
  if not self.echo then buf, cur, final = "", 1, true end
  local class = {}
  for _, x in ipairs(self.o.spans(buf, final and 0 or cur)) do for i = x[2], x[3] do class[i] = x[1] end end
  if self.hl and not final then for i = self.hl[1], self.hl[2] do class[i] = "match" end end
  -- the old text is overwritten and the rest of each row erased, then all below the end; never an erase from the
  -- screen's top-left corner, which tmux and others move into the scrollback (a copy of the line per key)
  local o = {"\27[?25l"} if (self.crow or 0) > 0 then o[#o + 1] = "\27[" .. self.crow .. "A" end o[#o + 1] = "\r"
  local r, c, cr, cc = 0, 0
  local start = {[0] = #o + 1}
  local function nl()
    if c < cols then o[#o + 1] = "\27[K" end
    o[#o + 1] = "\r\n"
    r, c = r + 1, 0
    start[r] = #o + 1
  end
  local function put(txt, w, st) if c + w > cols then nl() end o[#o + 1] = style(st, txt) c = c + w end
  local function puts(s, st)
    local p, run = 1, {}
    while p <= #s do
      local n, w, t = cluster(s, p)
      if c + w > cols then
        if #run > 0 then
          o[#o + 1] = style(st, concat(run)) run = {}
        end nl()
      end run[#run + 1] = t c = c + w p = n
    end
    if #run > 0 then
      o[#o + 1] = style(st, concat(run))
    end
  end
  local prompt = self.o.prompt()
  for _, seg in ipairs(prompt) do if seg.nl then nl() elseif seg.raw then o[#o + 1] = seg[1] else puts(seg[1], seg[2]) end end
  local promptend, pr, pc, pkey = #o, r, c, promptkey(prompt, cols)
  local indent
  if self.o.indent and buf:find("\n", 1, true) then
    local ok, padding = pcall(self.o.indent, buf)
    if ok then indent = padding end
  end
  local p = 1
  while p <= #buf do
    if byte(buf, p) == 10 then if p == cur then cr, cc = r, c end nl() puts(self.o.cont or "> ", "dim")
      if indent then puts(indent[p], "dim") end
      p = p + 1
    else local n, w, s = cluster(buf, p) if c + w > cols then nl() end
      -- While a cluster is arriving, draw at its start and keep the insertion byte for the next read.
      if p <= cur and cur < n then cr, cc = r, c end
      put(s, w, class[p]) p = n end end
  if cur > #buf then if c >= cols then nl() end cr, cc = r, c end
  if not final then
    local g = self:ghost() p = 1
    while p <= #g do if byte(g, p) == 10 then put("…", 1, "ghost") break end local n, w, s = cluster(g, p) put(s, w, "ghost") p = n end
    if self.search then nl() puts("search: " .. self.search, "note") end
    local m = self.menu
    if m then
      local n = #m.items
      local lines = math.max(1, rows - r - 2)
      if not m.w then
        m.w = 0
        for _, it in ipairs(m.items) do
          local t = it.show or it.text
          local w = t:find("[^ -~]") and width(t) or #t
          m.w = math.max(m.w, w)
          if it.desc then m.hasdesc = true end
        end
      end
      -- Keep descriptions alongside short lists. For long lists show the selected one below.
      local inline = m.hasdesc and (n <= lines or m.items[1].described)
      local limit = inline and cols // 2 or n > lines and math.max(16, cols // 3) or cols
      local w = math.max(0, math.min(m.w, limit, cols - 2))
      local per = inline and 1 or math.max(1, cols // (w + 2))
      m.page = lines * per
      local nrows = (n + per - 1) // per
      local selrow = m.sel > 0 and (m.sel - 1) // per + 1 or 1
      m.top = (selrow - 1) // lines * lines + 1
      for row = m.top, math.min(nrows, m.top + lines - 1) do
        nl()
        for k = 1, per do
          local i = (row - 1) * per + k
          local it = m.items[i]
          if it then
            local t, tw = clip(it.show or it.text, w)
            put((i == m.sel and "▸" or " ") .. t
                .. rep(" ", w - tw + 1), w + 2, i == m.sel and "menusel" or it.kind or "menu")
            if inline and it.desc then
              local d, dw = clip(it.desc, cols - w - 4)
              if dw > 0 then put(" " .. d, dw + 1, "desc") end
            end
          end
        end
      end
      local note = ""
      if nrows > lines or m.more then
        note = (m.sel > 0 and m.sel .. " of " or "") .. n .. (m.more and "+" or "") .. " choices"
      end
      local selected = m.items[m.sel]
      if not inline and selected and selected.desc then note = note .. "  " .. selected.desc end
      if note ~= "" then
        nl()
        puts(clip(note, cols), "note")
      end
    elseif self.note then nl() puts(clip(self.note, cols - 1), "note") end
  end
  -- Only emit the visible rows. Cursor motion on the next draw is relative
  -- to this window, even after jumping between the ends of a long paste.
  if r >= rows then
    self.shown = nil -- (the prompt may be out of the window)
    local top = math.max(0, math.min(cr - rows // 2, r - rows + 1))
    local bottom = top + rows - 1
    local visible = {concat(o, "", 1, start[0] - 1)}
    for row = top, bottom do
      if row > top then visible[#visible + 1] = "\r\n" end
      if row ~= cr and ((row == top and top > 0) or (row == bottom and bottom < r)) then
        visible[#visible + 1] = style("dim", "…") .. "\27[K"
      else
        local last = row == r and #o or start[row + 1] - 2
        visible[#visible + 1] = concat(o, "", start[row], last)
      end
    end
    if bottom < r then c = cols end
    o, r, cr = visible, rows - 1, cr - top
  else
    if self.shown == pkey and promptend >= start[0] then keepprompt(o, start[0], promptend, prompt, pr, pc) end
    self.shown = pkey
  end
  -- (a full row is not erased from its last column, which would take its last character; rows drawn the last time
  -- below this end are erased from the next row down)
  if c < cols and (c > 0 or r > 0) then o[#o + 1] = "\27[J"
  else if c < cols then o[#o + 1] = "\27[K" end if (self.lastrow or 0) > r then o[#o + 1] = "\27[B\r\27[J" r = r + 1 end end
  if r > cr then o[#o + 1] = "\27[" .. (r - cr) .. "A" end o[#o + 1] = "\r" if cc > 0 then o[#o + 1] = "\27[" .. cc .. "C" end o[#o + 1] = "\27[?25h"
  self.crow = cr self.lastrow = r vp.write(self.fd, concat(o)) end

-- keys ---------------------------------------------------------------------------------
local K = {}
-- Keep the display column within the editable text, independent of prompt widths.
local function vertical(e, start, target)
  local col = width(sub(e.buf, start, e.cur - 1))
  while target <= #e.buf and byte(e.buf, target) ~= 10 do
    local nextpos, w = cluster(e.buf, target)
    if w > col then break end
    target, col = nextpos, col - w
  end
  e.cur = target
end
local function up(e)
  local a = e:bol(e.cur)
  if a > 1 then return vertical(e, a, e:bol(a - 1)) end
  local t, at = e.o.history:older(e.buf)
  if t then e:set(t) e.hl = at and {at, at + #e.o.history.pre - 1} end
end
local function down(e)
  local z = e:eol(e.cur)
  if z <= #e.buf then return vertical(e, e:bol(e.cur), z + 1) end
  local t, at = e.o.history:newer()
  if t then e:set(t) e.hl = at and {at, at + #e.o.history.pre - 1} end
end
local function menunav(d) return function(e) local m = e.menu if #m.items == 0 then return end
  m.sel = m.sel + d if m.sel < 1 then m.sel = #m.items elseif m.sel > #m.items then m.sel = 1 end end end
K.left = function(e) e.cur = e:left(e.cur) end
K.right = function(e) if e.cur > #e.buf then local g = e:ghost() if g ~= "" then e:insert(g) end else e.cur = e:right(e.cur) end end
K.home = function(e) e.cur = e:bol(e.cur) end
K.eol = function(e) e.cur = e:eol(e.cur) end
K["end"] = function(e) if e.cur > #e.buf then local g = e:ghost() if g ~= "" then e:insert(g) end else e.cur = e:eol(e.cur) end end
K.wleft = function(e) e.cur = e:wordleft() end
-- Alt-Left/Right: on an empty line, the directories of this session (back, forward); else words
K.aleft = function(e) if e.buf == "" and e.o.dirs then e.o.dirs(-1) else e.cur = e:wordleft() end end
K.wright = function(e)
  if e.cur > #e.buf then
    local g = e:ghost()
    if g ~= "" then
      e:insert(g:match("^%s*[^%s/]*/?") ~= "" and g:match("^%s*[^%s/]*/?") or g)
    end
  else
    e.cur = e:wordright()
  end
end
K.aright = function(e) if e.buf == "" and e.o.dirs then e.o.dirs(1) else K.wright(e) end end
K.up, K.down = up, down
K.bs = function(e) e:delete(e:left(e.cur), e.cur) end
K.del = function(e) e:delete(e.cur, e:right(e.cur)) end
K.wbs = function(e) e:delete(e:bigleft(), e.cur, true) end
K.abs = function(e) e:delete(e:wordleft(), e.cur, true) end
K.adel = function(e) e:delete(e.cur, e:wordright(), true) end
K.killeol = function(e) local z = e:eol(e.cur) if z == e.cur and z <= #e.buf then z = z + 1 end e:delete(e.cur, z, true) end
K.killbol = function(e) local a = e:bol(e.cur) if a == e.cur then a = 1 end e:delete(a, e.cur, true) end   -- at a line's start: all before it (bash's ^U)
K.yank = function(e) e:insert(e.kill) end
K.undo = function(e) local u = e.undo local t = table.remove(u) while t and t[1] == e.buf do t = table.remove(u) end if t then e.buf, e.cur = t[1], t[2] end end
K.clear = function(e) vp.write(e.fd, "\27[H\27[2J") e.crow, e.lastrow, e.shown = 0, 0, nil end
K.newline = function(e) e:insert("\n") end
K.search = function(e) e.search = "" e.saved = {e.buf, e.cur} e:find() end
-- text of another language becomes this one: shown, with what differs; undo brings the old text back
K.convert = function(e)
  if not e.o.convert then
    return
  end
  local t, why = e.o.convert(e.buf)
  if not t then
    e.note = "not converted: " .. tostring(why)
    return
  end e:mark() e:set(t) e.note = why ~= "" and "converted; differs: " .. why or "converted"
end
K.tab = function(e) e:tab() end
-- readline's: Ctrl-T swaps the characters before the cursor; Alt-U/L/C a word's case; Alt-. the last word of an older
-- entry each time; Alt-< and Alt-> the first and the newest entry
K.transpose = function(e) local b, c = e.buf, e.cur if c == 1 or #b < 2 then return end if c > #b then c = e:left(c) end
  local a = e:left(c) local z = e:right(c) e:mark() e.buf = sub(b, 1, a - 1) .. sub(b, c, z - 1) .. sub(b, a, c - 1) .. sub(b, z) e.cur = z end
K.transposewords = function(e)
  local z = e:wordright()
  local b = e:wordleft(z)
  local a = e:wordleft(b)
  local m, s = e:wordright(a), e.buf
  if m >= b then return end
  e:put(a, z - 1, sub(s, b, z - 1) .. sub(s, m, b - 1) .. sub(s, a, m - 1))
end
K.setmark = function(e) e.pointmark = e.cur end
K.exchange = function(e) e.cur, e.pointmark = e:snap(math.min(e.pointmark, #e.buf + 1)), e.cur end
K.comment = function(e) e:set("#" .. e.buf:gsub("\n", "\n#")) end
local function wcase(f) return function(e) local a = e.cur local z = e:wordright() if z == a then return end e:mark()
  e.buf = sub(e.buf, 1, a - 1) .. f(sub(e.buf, a, z - 1)) .. sub(e.buf, z) e.cur = z end end
K.upword = wcase(string.upper) K.downword = wcase(string.lower)
K.capword = wcase(function(w) return (w:lower():gsub("^([^%w]*)(%w)", function(p, c) return p .. c:upper() end)) end)
local function lastword(s) return s:match("(%S+)%s*$") end
K.lastarg = function(e) local l = e.o.history.list local y = e.ylast
  local i = (e.ychain and y) and y.i - 1 or #l
  local last = e.o.lastarg or lastword
  while i >= 1 do local w = last(l[i].cmd) if w then
      if e.ychain and y then e.buf = sub(e.buf, 1, y.a - 1) .. sub(e.buf, y.a + y.n) e.cur = y.a end
      local a = e.cur e:insert(w) e.ylast = {i = i, a = a, n = #w} e.ylnext = true return end i = i - 1 end end
K.first = function(e)
  local h = e.o.history
  local l = h.list
  if #l > 0 then
    local pre = h.pos and h.pre or e.buf h:reset() h.pos, h.pre, h.cur = 1, pre, l[1].cmd e:set(l[1].cmd)
  end
end
K.last = function(e) local h = e.o.history if h.pos then local p = h.pre h:reset() e:set(p or "") end end
K.abort = function(e) e:escape() end
K.btab = function(e) e:tab(true) end
function E:recall(it)
  if self.o.history.select then self.o.history:select(it.history) end
  self:set(it.text) end
function E:find()
  local r = self.o.history:search(self.search)
  local items = {}
  for i, h in ipairs(r) do
    items[i] = {text = h.cmd, show = (h.cmd:gsub("\n", "⏎ ")), desc = h.where, history = h}
  end
  self.menu = {items = items, sel = #items > 0 and 1 or 0, top = 1, first = 1, last = #self.buf} end
local CTRL = {[7] = "abort", [20] = "transpose", [1] = "home", [2] = "left", [5] = "end", [6] = "right", [8] = "bs", [9] = "tab", [11] = "killeol",
    [12] = "clear", [14] = "down", [16] = "up", [18] = "search", [21] = "killbol", [23] = "wbs", [25] = "yank", [26] = "undo", [31] = "undo", [127] = "bs"}
local SEQ = {["[5~"] = "pageup", ["[6~"] = "pagedown",
  ["[A"] = "up", ["[B"] = "down", ["[C"] = "right", ["[D"] = "left", ["[H"] = "home", ["[F"] = "end", OA = "up", OB = "down", OC = "right",
    OD = "left", OH = "home", OF = "end", ["[1~"] = "home", ["[7~"] = "home", ["[4~"] = "end", ["[8~"] = "end", ["[3~"] = "del", ["[Z"] = "btab",
  ["[1;5C"] = "wright", ["[1;3C"] = "aright", ["[1;5D"] = "wleft", ["[1;3D"] = "aleft", ["[3;5~"] = "adel"}
local ALT = {u = "upword", l = "downword", c = "capword", ["."] = "lastarg", _ = "lastarg", ["<"] = "first", [">"] = "last", s = "convert", b = "wleft",
    f = "wright", d = "adel", ["\127"] = "abs", ["\8"] = "abs", ["\r"] = "newline", ["\n"] = "newline"}
local KEEPMENU = {tab = true, btab = true}
local MOTION = {setmark=true, exchange=true, left=true, right=true, home=true, eol=true, ["end"]=true, wleft=true, wright=true, aleft=true, aright=true}

function E:key(k)
  self.kchain, self.lastkill = self.lastkill, nil self.ychain, self.ylnext = self.ylnext, nil
  self.note = nil if k ~= "up" and k ~= "down" then self.hl = nil end
  if self.menu then
    local m = self.menu
    if k == "abort" then self:escape() return end
    if k == "tab" or k == "btab" then self:tab(k == "btab") return
    elseif (k == "pagedown" or k == "pageup") and #m.items > 0 then
      local step = m.page or 1
      m.sel = math.max(1, math.min(#m.items, math.max(1, m.sel) + (k == "pagedown" and step or -step)))
      return
    elseif (k == "down" or k == "up") and not (not self.search and m.sel == 0 and k == "up") then menunav(k == "down" and 1 or -1)(self) return
    elseif k == "right" and m.sel > 0 and not self.search then self:accept(m.items[m.sel]) return
    elseif k == "search" and self.search then menunav(1)(self) return
  elseif k == "bs" and self.search then
    self.search = sub(self.search, 1, utf8.len(self.search) and #self.search > 0 and utf8.offset(self.search, -1) - 1 or -2) self:find()
    return
    elseif k == "bs" then K.bs(self) self:refilter() return end
    if self.search then
      local it = m.items[m.sel] self.search = nil self.menu = nil
      if it then
        self:recall(it)
      end
      if k == "right" or k == "left" or k == "end" then
        return
      end
    end
    self.menu = nil
  end
  if self.o.keepmotion and MOTION[k] then
    local before = self.buf K[k](self)
    if self.buf ~= before then self.o.history:reset(true) end
  elseif K[k] then if k ~= "up" and k ~= "down" and k ~= "first" and k ~= "last" then self.o.history:reset(true) end K[k](self) end end
function E:escape()
  self.hl = nil
  if self.search then
    self.search = nil self.buf, self.cur = self.saved[1], self.saved[2]
  end self.menu = nil self.note = nil self.want = nil
end
function E:text(s)
  self.note = nil self.hl = nil self.lastkill = nil self.ylnext = nil
  if self.search then self.search = self.search .. s self:find() return end
  local m = self.menu
  if m and m.sel > 0 and s == " " then self:accept(m.items[m.sel]) if sub(self.buf, self.cur - 1, self.cur - 1) ~= " " then self:insert(" ") end return end
  self.o.history:reset(true)
  if self.o.expand then
    local a = s:find(" ", 1, true)
    while a do
      self:insert(sub(s, 1, a - 1)) self:abbr() self:insert(" ") s = sub(s, a + 1) a = s:find(" ", 1, true)
    end
  end
  self:insert(s)
  if m then if s:find("%s") then self.menu = nil else self:refilter() end end end
-- result of Enter: true when the line is done
function E:enter()
  if self.guard and vp.now() < self.guard then return false end self.guard = nil
  local m = self.menu
  if self.search and not (m and m.items[m.sel]) then
    self:escape()
    return false
  end
  if m and m.items[m.sel] then
    if self.search then
      self.search = nil self.menu = nil self:recall(m.items[m.sel])
      if not self.o.searchrun then
        return false
      end
    else
      self:accept(m.items[m.sel])
      return false
    end
  end
  self.search = nil self.menu = nil self.hl = nil
  if self.o.expand then self.cur = #self.buf + 1 self:abbr() end
  if self.o.enter(self.buf) == "more" then self.cur = #self.buf + 1 self:insert("\n") return false end
  return true end

-- a Tab waits: Esc gives up and drops the keys typed behind it, Ctrl-C drops the line too; a paste among them is never cut
function E:held()
  local s = self.pend:gsub("\27%[200~.-\27%[201~", "")
  if s:find("\27[200~", 1, true) then self.late = nil return end
  if s:find("\3", 1, true) then self.want = nil self:drop() self.late = nil self:escape() return "cancel" end
  if self.late and s:sub(-1) == "\27" then self.want = nil self:drop() self.note = "completion given up" end self.late = nil end
function E:feed()
  if self.want == "tab" then local r = self:held() if r then return r end end
  while self.pend ~= "" and self.want ~= "tab" do
    local s = self.pend
    if self.paste then
      local a, b = s:find("\27[201~", 1, true)
      if a then
        local text = (self.paste .. sub(s, 1, a - 1)):gsub("\r\n?", "\n")
        if self.search then
          self:text((text:gsub("\n+$", "")))
        else
          self.o.history:reset(true)
          if self.buf == "" then text = text:gsub("\n+$", "") end
          self:insert(text)
        end
        self.paste = nil
        self.pend = sub(s, b + 1)
      else
        local keep = 0
        for k = math.min(5, #s), 1, -1 do
          if sub(s, -k) == sub("\27[201~", 1, k) then
            keep = k
            break
          end
        end self.paste = self.paste .. sub(s, 1, #s - keep) self.pend = sub(s, #s - keep + 1)
        return
      end
    else
      local b = byte(s)
      local prefix = self.ctrlx
      self.ctrlx = nil
      if b == 27 then
        local seq = s:match("^\27(%[[%d;:<=>?]*[ -/]*[@-~])") or s:match("^\27(O[@-~])")
        if seq then
          self.pend = sub(s, 2 + #seq)
          if seq == "[200~" then
            self.paste = ""
            if not self.search then self.menu = nil end
          elseif SEQ[seq] then self:key(SEQ[seq]) end
        elseif self.o.vi and not self.search and (self.late or #s > 1 and sub(s, 2, 2) ~= "[") then
          self.pend = sub(s, 2)
          self.late = nil
          self:escape()
          self.o.vi.normal(self)
      elseif s == "\27" or s == "\27O" or s:find("^\27%[[%d;:<=>?]*[ -/]*$") then
        if not self.late or (#s >= 4 and sub("\27[200~", 1, #s) == s) then
          self.late = nil
          return
        end self.late = nil self.pend = "" self:escape()
        else local n = sub(s, 2, 2) self.pend = sub(s, 3)
          if self.o.emacs and n == "#" then self:key("comment") return "line"
          elseif self.o.emacs and n == "t" then self:key("transposewords")
          -- Alt-e, Alt-v: the line in $VISUAL or $EDITOR (fish); the caller runs it and reads the line again
          elseif (n == "e" or n == "v") and self.o.edit and not self.search then return "edit"
          elseif ALT[n] then self:key(ALT[n])
          -- an Alt key without a function types nothing (zsh, fish): Alt-e no longer leaves an e in the line
          elseif byte(n) > 32 and byte(n) ~= 127 then
            self:escape()
            local u = s:match("^\27[\192-\247][\128-\191]*") if u then self.pend = sub(s, #u + 1) end
          else self:escape() self.pend = n .. self.pend end end
      elseif self.normal and b >= 32 and b < 127 then
        self.pend = sub(s, 2)
        self.o.vi.key(self, sub(s, 1, 1))
      elseif prefix and b == 5 and self.o.edit and not self.search then self.pend = sub(s, 2) return "edit" -- Ctrl-X Ctrl-E
      elseif (self.o.emacs or self.o.edit) and b == 24 then
        self.pend = sub(s, 2)
        if prefix then self:key("exchange") else self.ctrlx = true end
      elseif self.o.operate and b == 15 then
        self.pend = sub(s, 2)
        if self:enter() then self.o.operate() return "line" end
      elseif b == 13 or b == 10 then self.pend = sub(s, 2) if self:enter() then return "line" end
      -- Ctrl-C drops the line, with a menu or a search open too (as readline): a line kept would run at the next Enter
      elseif b == 3 then self.pend = sub(s, 2) self:escape() return "cancel"
      -- Ctrl-D: end of input only on an empty line; during Ctrl-R it takes the match, as readline's other keys do
    elseif b == 4 then
      self.pend = sub(s, 2)
      if self.search then
        self:key("end") self.search = nil self.menu = nil
      elseif self.buf == "" then
        return "eof"
      else
        self:key("del")
      end
      -- Ctrl-V: the next key as it is (readline's quoted-insert)
    elseif b == 22 then
      if #s < 2 then
        return
      end
      local n = s:match("^.[\192-\247][\128-\191]*", 1) or sub(s, 1, 2) self.pend = sub(s, #n + 1) self:text(sub(n, 2))
      elseif b < 32 or b == 127 then self.pend = sub(s, 2) local k = self.o.ctrl and self.o.ctrl[b] if k == nil then k = CTRL[b] end if k then self:key(k) end
      else
        local t = s:match("^[^%c]+")
        if #t == #s then
          local tail = t:match("[\192-\247][\128-\191]*$")
          if tail then
            local need = byte(tail) >= 240 and 4 or byte(tail) >= 224 and 3 or 2
            if #tail < need then
              t = sub(t, 1, #t - #tail)
              if t == "" then
                return
              end
            end
          end
        end
        self.pend = sub(s, #t + 1) self:text(t) end
    end end end

-- an answer arrived
function E:resume()
  if self.want == "tab" then
    self.note = nil self:tab(nil, true)
  elseif self.want == "menu" then
    if self.wkey == self.buf .. "\0" .. self.cur then
      self:refilter()
    else
      self.want = nil
    end
  end
end
-- draw; answers that are nearly there are waited for, so colours do not flicker
function E:show() local f = self.o.facts
  self.o.spans(self.buf, self.cur) self.o.prompt() self:ghost()
  local t = vp.now() + 0.015 while f:busy() do local left = t - vp.now() if left <= 0 then break end
    local l = f:fds{} local p = vp.poll(l, math.ceil(left * 1000)) if not p then break end
    local got
    for i, x in ipairs(l) do
      if p[i] then
        f:done(x.job) got = true
      end
    end
    if got then
      self:resume() self.o.spans(self.buf, self.cur)
    else
      break
    end
  end
  self:draw() end

-- take the keys that may be taken and draw; when a waiting Tab is answered meanwhile, the keys behind it are due
function E:step(feed) while true do
    local r = feed and self:feed() if r then return r end
    local w = self.want self:show()
    if w == "tab" and self.want ~= "tab" and self.pend ~= "" then feed = true else return nil end end end

-- the terminal hung up (EIO): its SIGHUP may still be on the way (the kernel may send it after the read failed: waited
-- for 0.3 s); once it is in, it is the shell's: its trap runs (which may exit), else the shell ends of it. Then (or
-- without one) the input has ended
local function hungup()
  R.hungup = true
  local n
  for _ = 1, 60 do
    vp.settle() n = vp.pending()
    if n ~= 0 then
      break
    end vp.sleep(0.005)
  end
  if n ~= 0 then
    __onsignal(n)
  end R.checksig(R.cur)
  return "eof"
end
-- is a bracketed paste open at the end of the unfed bytes u?
local function inpaste(self, u) local open, i = self.paste ~= nil, 1
  while true do local a = u:find(open and "\27[201~" or "\27[200~", i, true) if not a then return open end open, i = not open, a + 6 end end
-- what the terminal has, a byte at a time and only up to the end of a line (an accept key, Ctrl-C or Ctrl-D outside a
-- bracketed paste), as bash's readline: the bytes after it stay in the terminal for the command the line runs (its
-- read, cat) or for the next prompt, and are never taken as typed here
function E:take()
  local acc, n = {}, 0
  while n < 4096 do
    local c = vp.read(0, 1)
    if not c or c == "" then if n == 0 then return c end break end
    n = n + 1 acc[n] = c
    local accept = self.o.emacs and (c == "\15" or c == "#" and (acc[n - 1] or self.pend:sub(-1)) == "\27")
    if (accept or c == "\r" or c == "\n" or c == "\3" or c == "\4") and not inpaste(self, self.pend .. concat(acc)) then break end
    local p = vp.poll({{fd = 0}}, 0) if not p or not p[1] then break end
  end
  return concat(acc) end
-- how long to wait for the rest of what is held: a key sequence split between two reads (a slow link, a terminal that
-- writes in pieces) is waited for as readline's keyseq-timeout does (500 ms; a lone Esc 250 ms, as it is a key too) before
-- it counts as typed; a bracketed-paste opener cut short is never taken as keys
-- (behind a Tab that waits, nothing is taken as keys yet: Esc gives it up after the short wait, E:held)
function E:wait() local s = self.pend if s == "" then return 250 elseif self.want == "tab" then return 40 end
  if s == "\27" then return 250 elseif s == "\27O" or s:find("^\27%[[%d;:<=>?]*[ -/]*$") then return 500 end return 40 end
-- reads one line: "line", text | "cancel" | "eof"
function E:read(initial)
  self.normal, self.viop = nil, nil
  self.ylast, self.ychain, self.ylnext = nil, nil, nil
  self.lastrow, self.shown = 0, nil self.buf, self.cur, self.menu, self.search, self.note, self.undo, self.crow, self.paste, self.gkey, self.want, self.late,
      self.hl = "", 1, nil, nil, nil, {}, 0, nil, nil, nil, nil, nil
  self.pointmark, self.ctrlx = 1, nil
  if initial then self:set(initial) end
  local raw, echo = tty.raw(0)
  if not raw then return hungup(), "" end
  self.echo = echo
  vp.write(self.fd, "\27[?2004h")
  local ok, res = pcall(function()
    local r = self:step(true) if r then self.cur = #self.buf + 1 self:draw(true) return r end
    while true do
      local l = self.o.facts:fds{{fd = 0}}
      local p, pe, no = vp.poll(l, self:wait())
      if not p and no ~= 4 then error("poll: " .. tostring(pe), 0) end
      if not p then local n = vp.pending() if self.o.signal then if n ~= 0 then self.shown = nil self.o.signal(n) end elseif n == 1 or n == 15 then R.throw("sig", n) end
      else
        local news, again for i = 2, #l do if p[i] then self.o.facts:done(l[i].job) news = true end end
        if news then local w = self.want self:resume() again = w == "tab" and self.want ~= "tab" end
        if p[1] then
          local d = self:take() if not d then return hungup() end if d == "" then return "eof" end
          -- Keep a split arrow or Emacs Alt-# and Alt-t together. Esc then Enter still aborts a search.
          if self.pend == "\27" and not self.o.vi and not self.paste and self.want ~= "tab" and not d:find("^[%[O]") and not (self.o.emacs and d:find("^[#t]")) then
            self.pend = "" self:escape()
          end
          self.pend = self.pend .. d again = true
        elseif not news and self.pend ~= "" then self.late = true again = true end
        local r if again or news then r = self:step(again) end
        if r then self.menu, self.search, self.note, self.want = nil, nil, nil, nil self.cur = #self.buf + 1 self:draw(true) return r end
        if not p[1] and not news then
          if self.want == "tab" and not self.note then self.note = "waiting for completion, Esc gives up" self:draw() end
          local cols, rows = tty.size(0)
          if cols ~= self.cols or rows ~= self.rows then
            -- resized: start at the top
            vp.write(self.fd, "\27[H\27[J")
            self.crow, self.lastrow, self.shown = 0, 0, nil
            self:draw()
          end
        end
      end end end)
  vp.write(self.fd, (ok and res == "cancel" and self.o.cancelmark or "") .. "\27[?2004l\r\n") tty.cooked()
  if not ok then error(res, 0) end
  return res, self.buf end
return M
