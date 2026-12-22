-- SPDX-License-Identifier: MIT
-- history of one input mode: append-only JSON lines, one file per language. MIT
local M = {} M.__index = M
local ESC = {['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t"}
local function enc(s) return '"' .. s:gsub('[%c"\\\127]', function(c) return ESC[c] or ("\\u%04x"):format(c:byte()) end) .. '"' end
local UN = {n = "\n", r = "\r", t = "\t", b = "\b", f = "\f"}
local function dec(s)
  return (s:gsub("\\(u?)(%x?%x?%x?%x?)(.?)", function(u, h, c)
    if u == "u" and #h == 4 then
      return utf8.char(tonumber(h, 16)) .. c
    end return nil
  end):gsub("\\(.)", function(c)
    return UN[c] or c
  end))
end
local function field(l, k) local s = l:match('"' .. k .. '":"(.-[^\\])"') if not s and l:find('"' .. k .. '":""', 1, true) then return "" end return s end
-- exact reader of the records written below: keys in a fixed order
local function parse(l) local t, dir, cmd = l:match('^{"v":1,"t":(%d+),"dir":"(.-)","cmd":"(.*)"}$') if not cmd then return nil end
  return {t = tonumber(t), dir = dec(dir), cmd = dec(cmd)} end
local SECRET = {"[Pp][Aa][Ss][Ss][Ww]?[Oo]?[Rr]?[Dd]?%w*[=:]", "[Tt][Oo][Kk][Ee][Nn]%w*[=:]", "[Ss][Ee][Cc][Rr][Ee][Tt]%w*[=:]", "[Aa]pi_?[Kk]ey[=:]",
    "API_?KEY[=:]", "Authorization:", "AKIA%w%w%w%w", "gh[pousr]_%w%w%w%w", "%-%-%-%-%-BEGIN", "://[^/%s:]+:[^/%s@]+@", "%-%-password[ =]"}
function M.secret(cmd) if cmd:find("^%s") then return true end for _, p in ipairs(SECRET) do if cmd:find(p) then return true end end return false end
local function readall(path)
  local fd = path and vp.open(path, "r") if not fd then return nil end
  local t = {} while true do local d = vp.read(fd, 1 << 20) if not d or d == "" then break end t[#t + 1] = d end vp.close(fd)
  return table.concat(t) end
local function parseall(self, text) for l in text:gmatch("[^\n]+") do local ok, h = pcall(parse, l) if ok and h then self.list[#self.list + 1] = h end end end
local function record(h) return ('{"v":1,"t":%d,"dir":%s,"cmd":%s}\n'):format(h.t, enc(h.dir), enc(h.cmd)) end
function M.open(path)
  local self = setmetatable({path = path, list = {}, size = 0}, M)
  local text = readall(path)
  if text then self.size = #text parseall(self, text) end
  return self end
-- The file keeps the newest DSH_HISTSIZE entries (default 20,000, the ones Up and the suggestion look at; 0 keeps all):
-- read with a quarter more, it is written again with the newest entry of each command in each directory, the newest
-- DSH_HISTSIZE of them, to a private file renamed over it. Lines another shell appended meanwhile go along; a link, a
-- file that is not regular or any failure leaves it as it was. Loading 200,000 entries took 0.5 s and 100 MB.
function M:compact(cap)
  local fs = require("dfs")
  local st = vp.stat(self.path, true)
  if not st or st.type ~= "f" or #self.list <= cap + cap // 4 then return false end
  local keep, seen = {}, {}
  for i = #self.list, 1, -1 do local h = self.list[i] local k = h.dir .. "\0" .. h.cmd
    if not seen[k] then seen[k] = true keep[#keep + 1] = h if #keep >= cap then break end end end
  local list, out = {}, {}
  for i = #keep, 1, -1 do list[#list + 1] = keep[i] out[#out + 1] = record(keep[i]) end
  local tmp = self.path .. ".tmp-" .. math.random(1 << 30)
  local fd = vp.open(tmp, "p") if not fd then return false end
  local ok = vp.write(fd, table.concat(out)) ~= nil
  local now = ok and readall(self.path)
  local tail = now and #now >= self.size and now:sub(self.size + 1) -- (shorter: another shell compacted it)
  ok = tail and (tail == "" or vp.write(fd, tail) ~= nil) and fs.fsync(fd)
  vp.close(fd)
  if not ok or not fs.rename(tmp, self.path) then os.remove(tmp) return false end
  self.list, self.size = list, 0 parseall(self, tail)
  return true end
-- the history file: DSH_HISTORY, else $XDG_STATE_HOME/dialectsh; an empty or relative XDG_STATE_HOME counts as unset
local function statefile(name)
  local fs = require("dfs")
  local base = os.getenv("XDG_STATE_HOME")
  if not base or base:sub(1, 1) ~= "/" then
    local home = os.getenv("HOME") base = home and home:sub(1, 1) == "/" and home .. "/.local/state" or nil
  end
  if not base then return nil end
  local p = ""
  for d in base:gmatch("[^/]+") do
    p = p .. "/" .. d fs.mkdir(p, 448)
  end fs.mkdir(base .. "/dialectsh", 448)
  return base .. "/dialectsh/history-" .. name .. ".jsonl"
end

function M.session(name, override)
  local path = override or statefile(name)
  if path == "" then return M.open(nil) end
  local um = path and vp.umask(63)
  local hist = M.open(path)
  local cap = tonumber(os.getenv("DSH_HISTSIZE") or "") or 20000
  if path and cap >= 1 then hist:compact(math.floor(cap)) end
  if path then
    local fd = vp.open(path, "a")
    if fd then
      vp.close(fd)
    end vp.umask(um)
  end
  return hist
end

function M:add(cmd, dir)
  if cmd:find("^%s*$") then return end
  local last = self.list[#self.list] if last and last.cmd == cmd and last.dir == dir then return end
  local h = {t = os.time(), dir = dir, cmd = cmd} self.list[#self.list + 1] = h
  if M.secret(cmd) or not self.path or not utf8.len(cmd) then return end -- kept for this session only
  local fd = vp.open(self.path, "a") if not fd then return end
  vp.write(fd, record(h)) vp.close(fd) end
function M:command(arg, fc)
  if arg == "-c" and not fc then
    self.list = {}
    self:reset()
    return 0
  end
  local last = #self.list
  local count = arg == "" and last or arg:match("^%d+$") and tonumber(arg)
  if fc then
    local words, nonum, list = {}, false, false
    for w in arg:gmatch("%S+") do words[#words + 1] = w end
    local k = 1
    while words[k] and words[k]:match("^%-[ln]+$") do
      if words[k]:find("l") then list = true end
      if words[k]:find("n") then nonum = true end
      k = k + 1
    end
    if words[k] == "--" then k = k + 1 end
    local newest = math.max(1, last - 1)
    local function offset(w, default, outside)
      if not w then return default end
      if not w:match("^%-?%d+$") then return nil end
      local n = tonumber(w)
      if n < 0 then return math.max(1, last + n) end
      if n == 0 then return newest end
      -- Bash expands a positive endpoint at or beyond the newest command to that end of the list.
      if n >= last - 1 then return outside end
      return n
    end
    local first = offset(words[k], math.max(1, last - 16), 1)
    local finish = offset(words[k + 1], newest, newest)
    if not list or not first or not finish or words[k + 2] then
      vp.write(2, "usage: fc -l [-n] [first [last]]\n")
      return 2
    end
    local step = first <= finish and 1 or -1
    for i = first, finish, step do
      if self.list[i] then vp.write(1, (nonum and "\t" or i .. "\t") .. " " .. self.list[i].cmd .. "\n") end
    end
    return 0
  elseif not count then
    vp.write(2, "usage: history [N | -c]\n")
    return 2
  end
  local fmt = "%5d  %s\n"
  for i = math.max(1, last - count + 1), last do
    vp.write(1, fmt:format(i, self.list[i].cmd))
  end
  return 0
end

function M:suggest(buf) -- rest of the newest entry that starts with buf; this directory first
  local any
  for i = #self.list, math.max(1, #self.list - 20000), -1 do local h = self.list[i]
    if #h.cmd > #buf and h.cmd:sub(1, #buf) == buf then if h.dir == self.dir then return h.cmd:sub(#buf + 1) end any = any or h.cmd end end
  return any and any:sub(#buf + 1) end
function M:reset() self.pos = nil self.hits = nil end
-- Up with text typed: entries holding it, those starting with it first, this directory first, newest first; one of each text
function M:matches(pre) local t, o, seen = {{}, {}, {}, {}}, {}, {}
  for i = #self.list, math.max(1, #self.list - 20000), -1 do local h = self.list[i] local a = h.cmd ~= pre and h.cmd:find(pre, 1, true)
    if a then local k = (a == 1 and 1 or 3) + (h.dir == self.dir and 0 or 1) t[k][#t[k] + 1] = {h.cmd, a} end end
  for _, l in ipairs(t) do for _, x in ipairs(l) do if not seen[x[1]] then seen[x[1]] = true o[#o + 1] = x end end end
  return o end
-- older/newer -> text, start of the typed text in it (nil for an empty line)
function M:older(buf)
  if not self.pos then
    self.pos = #self.list + 1 self.pre = buf self.cur = buf
    if buf ~= "" then
      self.hits = self:matches(buf) self.pos = 0
    end
  end
  if self.hits then local x = self.hits[self.pos + 1] if x then self.pos = self.pos + 1 return x[1], x[2] end return end
  for i = self.pos - 1, 1, -1 do local c = self.list[i].cmd if c ~= self.cur then self.pos = i self.cur = c return c end end end
function M:newer() if not self.pos then return end
  if self.hits then
    if self.pos > 1 then
      self.pos = self.pos - 1
      local x = self.hits[self.pos]
      return x[1], x[2]
    end
    local p = self.pre self:reset()
    return p
  end
  for i = self.pos + 1, #self.list do local c = self.list[i].cmd if c ~= self.cur then self.pos = i self.cur = c return c end end
  local p = self.pre self.pos = nil return p end
function M:search(q) local o, seen = {}, {} local lq = q:lower()
  for i = #self.list, 1, -1 do local h = self.list[i] if not seen[h.cmd] then seen[h.cmd] = true
    if h.cmd:lower():find(lq, 1, true) then
      o[#o + 1] = {cmd = h.cmd, where = h.dir:match("[^/]*$") ~= "" and h.dir:match("[^/]*$") or h.dir}
      if #o >= 200 then
        break
      end
    end
  end
end
  return o end
return M
