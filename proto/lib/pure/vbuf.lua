-- SPDX-License-Identifier: MIT
-- vbuf.lua: a shell variable's value built by appends (bash and zsh x+=text). MIT
-- A Lua string cannot grow in place, so x+=text in a loop copies the whole value each time (quadratic). Here a
-- plain scalar record whose value is long keeps its appends as pieces instead: r.vq, a stack of strings merged as
-- Ierusalimschy's buffer merges them (a piece at least as long as the one below it joins it), so the pieces stay
-- few and each byte is copied O(log n) times. While pieces are pending the record has no raw field v and carries
-- the metatable VBUF: reading r.v joins them (and drops the metatable), writing r.v drops them. So every reader and
-- writer of r.v sees an ordinary string; only raw access (rawget, pairs) sees the pieces, and a strand's copy of the
-- record (vp.xtype) is joined as it is rebuilt.
local concat, rawget, rawset, setmetatable, getmetatable, type = table.concat, rawget, rawset, setmetatable, getmetatable, type
local M = {}
local VBUF = {__name = "vbuf.Var"}
M.MIN = 1024 -- a value shorter than this is appended as a plain string
local function join(r)
  local q = rawget(r, "vq")
  setmetatable(r, nil)
  rawset(r, "vq", nil)
  local s = q and concat(q) or nil
  rawset(r, "v", s)
  return s
end
M.join = join
-- r with its pending pieces joined into r.v: for code that copies a record field by field (pairs)
function M.flat(r) if getmetatable(r) == VBUF then join(r) end return r end
VBUF.__index = function(r, k) if k == "v" then return join(r) end return nil end
VBUF.__newindex = function(r, k, x) if k == "v" or k == "vq" then setmetatable(r, nil) rawset(r, "vq", nil) end rawset(r, k, x) end
VBUF.__xrebuild = join
local vp = rawget(_G, "vp")
if vp and vp.xtype then vp.xtype(VBUF, "vbuf.Var") end
-- r.v = r.v .. s, for a record whose value is a string (true), or false: not a record this can hold
function M.append(r, s)
  local mt = getmetatable(r)
  if mt ~= VBUF then
    local v = r.v
    if mt ~= nil or type(v) ~= "string" then return false end
    if #v + #s < M.MIN then r.v = v .. s return true end
    rawset(r, "v", nil)
    rawset(r, "vq", {v})
    setmetatable(r, VBUF)
  end
  local q = rawget(r, "vq")
  local n = #q + 1
  q[n] = s
  while n > 1 and #q[n] >= #q[n - 1] do q[n - 1] = q[n - 1] .. q[n] q[n] = nil n = n - 1 end
  return true
end
return M
