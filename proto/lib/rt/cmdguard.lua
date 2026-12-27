-- SPDX-License-Identifier: MIT
-- rt/cmdguard.lua: what a utility written in Lua gets in place of the "dfs" module, os.remove, os.rename and R.need
-- while a policy is set (lib/rt/resolve.lua's cmdload). A utility needs no code of its own for the policy, and a new
-- one cannot forget it: each name it opens, makes, replaces, renames, chmods or removes is asked about as an open
-- event, "<" for a read and ">" for any change, as the C applets ask (core/vp_open.c). A path is resolved once into a
-- held directory (dfs.hold); the hook sees where that leads, and the change is made in that directory, whatever the
-- path leads to by then. Facts (stat, readdir, readlink) are not asked about, nor is the private directory .dsh.XXXXXXXX
-- in which h:temp makes the file it then renames over a name that was asked about. MIT
local vp, R = vp, R
local dfs = require "dfs"
local EPERM, EACCES = 1, 13
local M = {}

local function denied() return nil, "Permission denied", EACCES end

-- whether the policy refuses this open event
local function refused(path, real, mode, excl)
  local em = R.eventmode("open")
  if em ~= "ask" then return em == "deny" end
  return R.hook(R.cur or R.newstate(), {
    kind = "open", path = path, real = real, mode = mode, excl = excl or nil
  }) ~= nil
end

-- a held path: h the hold, path as written, real where it leads. granted: a change of this name was allowed. own: a
-- temporary file or directory beside a name already asked about, not asked about itself
local Held = {}
Held.__index = Held
local function wrap(h, path, real, own)
  return setmetatable({h = h, path = path, real = real or h:info(), own = own}, Held)
end
function Held:close() self.h:close() end
Held.__close = Held.close

-- may this name be changed: asked once for each hold
function Held:claim()
  if self.own or self.granted then return true end
  if refused(self.path, self.real, ">") then return denied() end
  self.granted = true
  return true
end

-- the calls that change the name, each asked first
for _, name in ipairs({"unlink", "mkdir", "chmod", "chown", "utime", "symlink"}) do
  Held[name] = function(self, ...)
    local ok, e, no = self:claim()
    if not ok then return nil, e, no end
    return self.h[name](self.h, ...)
  end
end
-- the extended attributes of from, another hold: their values are read, so from is asked about as a file read is. One
-- that is refused is told to the hold, which then copies none
function Held:copyxattr(from, mode)
  local ok, e, no = self:claim()
  if not ok then return nil, e, no end
  return self.h:copyxattr(from.h, mode, refused(from.path, from.real, "<"))
end
-- the entry removed to be made again by h:open("wx"): the new file is asked about before the old one goes
function Held:renew()
  local ok, e, no = self:claim()
  if not ok then return nil, e, no end
  if not self.own then
    if refused(self.path, self.real, ">", true) then return denied() end
    self.renewed = true
  end
  return self.h:unlink()
end
-- facts, which no utility's event covers
for _, name in ipairs({"info", "stat", "access", "same", "readlink", "statat", "readlinkat", "list", "fsyncdir"}) do
  Held[name] = function(self, ...) return self.h[name](self.h, ...) end
end

function Held:open(flags, mode)
  local write = flags:find("[wacxt]")
  -- (">>" promises that what is there stays, so never with t)
  local append = flags:find("a", 1, true) and not flags:find("t", 1, true)
  local op = not write and "<" or flags:find("r", 1, true) and "<>" or append and ">>" or ">"
  local excl = flags:find("x", 1, true) ~= nil
  if excl and self.renewed then
    self.renewed = nil
  elseif not self.own and (write or not flags:find("d", 1, true)) then
    if refused(self.path, self.real, op, excl) then return denied() end
    if write then self.granted = true end
  end
  return self.h:open(flags, mode)
end

-- a new file to be renamed over the name, so the name is what is asked about
function Held:temp(mode)
  local ok, e, no = self:claim()
  if not ok then return nil, e, no end
  local fd, file, dir = self.h:temp(mode)
  if not fd then return nil, file, dir end
  return fd, wrap(file, self.path, self.real, true), wrap(dir, self.path, self.real, true)
end

-- name below dir ("." as written is left out: the working directory's own names are shown bare)
local function below(dir, name)
  if name == "." then return dir end
  if dir == "." then return name end
  return (dir == "/" and "" or dir) .. "/" .. name
end
function Held:dir(...)
  local h, e, no = self.h:dir(...)
  if not h then return nil, e, no end
  return wrap(h, self.path)
end
function Held:sub(name, ...)
  local h, e, no = self.h:sub(name, ...)
  if not h then return nil, e, no end
  return wrap(h, below(self.path, name))
end
function Held:sibling(name)
  local h, e, no = self.h:sibling(name)
  if not h then return nil, e, no end
  local _, base = self.h:info()
  local path, real = self.path, self.real
  if base ~= "." then
    path = path:match("^(.*[^/])/+[^/]+/*$") or path:match("^/") or "."
    real = real:match("^(.+)/[^/]*$") or "/"
  end
  return wrap(h, below(path, name), below(real, name))
end
-- a tree goes only when every name in it may: all are asked about before the first is removed. -> count, or nil,
-- message, errno, where (from the tree's own name on, as h:rmtree gives it), true when the policy refused it. A name
-- another process makes in the tree meanwhile goes with it unasked
local function askbelow(h, path, real, where)
  local dir <close>, e, no = h:dir(true)
  if not dir then return nil, e, no, where end
  local names
  names, e, no = dir:list()
  if not names then return nil, e, no, where end
  for _, entry in ipairs(names) do
    local name = entry[1]
    local p, r, w = below(path, name), below(real, name), where .. "/" .. name
    if refused(p, r, ">") then return nil, "Permission denied", EACCES, w, true end
    if entry[2] == "d" then
      local child <close>, ce, cno = dfs.hold(name, false, false, dir)
      if not child then return nil, ce, cno, w end
      local ok, e2, no2, w2, denial = askbelow(child, p, r, w)
      if not ok then return nil, e2, no2, w2, denial end
    end
  end
  return true
end
function Held:rmtree()
  local _, top = self.h:info()
  local ok, e, no, where, denial = self:claim()
  if not ok then return nil, e, no, top, true end
  local st = self.h:stat(true)
  if st and st.type == "d" then
    ok, e, no, where, denial = askbelow(self.h, self.path, self.real, top)
    if not ok then return nil, e, no, where, denial end
  end
  return self.h:rmtree()
end
function Held:readat(name, max)
  if refused(below(self.path, name), below(self.real, name), "<") then return denied() end
  return self.h:readat(name, max)
end

local D = setmetatable({}, {__index = dfs})
M.dfs = D
-- (plain, a hold that is not resolved, would give the hook nothing to see: every hold is resolved)
function D.hold(path, follow, _, parent)
  local h, e, no = dfs.hold(path, follow, false, parent and parent.h)
  if h then return wrap(h, parent and below(parent.path, path) or path) end
  -- a path that does not resolve in a denied tree reads as denied (R.open does the same)
  if not parent and path ~= "" then
    local real = vp.lexreal(path)
    if real == false or real and refused(path, real, "<") then return denied() end
  end
  return nil, e, no
end
function D.renameh(from, to, noreplace)
  local ok, e, no = from:claim()
  if ok then ok, e, no = to:claim() end
  if not ok then return nil, e, no end
  return dfs.renameh(from.h, to.h, noreplace)
end
-- (a hard link is a second path to a file the policy may deny, as in vp_linkat; the utility's own new file is not)
function D.linkh(from, to)
  if not from.own then return nil, "Operation not permitted", EPERM end
  local ok, e, no = to:claim()
  if not ok then return nil, e, no end
  return dfs.linkh(from.h, to.h)
end

-- the calls by path: held, asked, done on the hold
local function held(path, follow, fn)
  local h <close>, e, no = D.hold(path, follow)
  if not h then return nil, e, no end
  return fn(h)
end
function D.mkdir(path, mode) return held(path, false, function(h) return h:mkdir(mode) end) end
function D.chmod(path, mode) return held(path, true, function(h) return h:chmod(mode) end) end
function D.symlink(target, path) return held(path, false, function(h) return h:symlink(target) end) end
function D.utime(path, t, nofollow)
  return held(path, not nofollow, function(h)
    local s = math.floor(t)
    return h:utime(s, 0)
  end)
end
function D.chown(path, uid, gid, nofollow)
  return held(path, not nofollow, function(h) return h:chown(uid, gid) end)
end
-- python's os.link, os.mkfifo and os.mknod: the new name is asked about, then the call is refused as the utilities' own
-- hard links and nodes are (core/vp_open.c)
function D.link(from, to)
  return held(from, false, function(a)
    return held(to, false, function(b)
      local ok, e, no = b:claim()
      if not ok then return nil, e, no end
      return D.linkh(a, b)
    end)
  end)
end
function D.mknod(path)
  return held(path, false, function(h)
    local ok, e, no = h:claim()
    if not ok then return nil, e, no end
    return nil, "Operation not permitted", EPERM
  end)
end
function D.rename(from, to)
  return held(from, false, function(a)
    return held(to, false, function(b) return D.renameh(a, b) end)
  end)
end

-- os.remove and os.rename with their results: true, or nil, "path: why", errno
local function named(path, ok, e, no)
  if ok then return true end
  return nil, path .. ": " .. tostring(e), no
end
M.os = setmetatable({
  remove = function(path)
    return named(path, held(path, false, function(h)
      local st = h:stat(true)
      return h:unlink(st and st.type == "d")
    end))
  end,
  rename = function(from, to) return named(from, D.rename(from, to)) end,
  tmpname = function() error("os.tmpname makes a name no policy was asked about; use R.opentmp", 2) end
}, {__index = os})

function M.require(name)
  if name == "dfs" then return D end
  return require(name)
end

-- the R of a utility: the runtime's, but R.need and R.pure load a module in the utility's environment (env), so what
-- a utility shares (rt/diff.lua, pure/grep_options.lua) asks as the utility does. The shells' own modules (ps uses
-- rt/bash_ps.lua) change R as they load, so there is one of each
local mods = {}
function M.runtime(env)
  local U = {}
  function U.need(n)
    if n:match("^z?sh") or n:match("^bash") then return R.need(n) end
    local m = mods[n]
    if m == nil then
      m = R.loadmain(assert(vp.libload(DSH_LIB .. "/rt/" .. n .. ".lua", env)))
      mods[n] = m or true
    end
    return mods[n]
  end
  function U.pure(n) return U.need("../pure/" .. n) end
  return setmetatable(U, {__index = R, __newindex = R})
end
return M
