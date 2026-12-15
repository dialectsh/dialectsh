-- SPDX-License-Identifier: MIT
-- facts about the file system for an input mode: asked on worker strands, so a directory that does not answer never stops the keys. MIT
-- A worker gets the question as plain data: no shell state, no terminal, no open files. Readers are functions of facts and are
-- run again when one arrives: get() gives nil while unknown, need() raises PENDING (or REFUSED when asking makes no sense now).
local C = R.need("../edit/complete")
local M = {PENDING = setmetatable({}, {__name = "pending"}), REFUSED = setmetatable({}, {__name = "refused"})}
local F = {} F.__index = F
local CODE = R.worker([[local S,a=... vp.dropstd() return {v=R.need("../edit/complete").answer(a)}]], {"../edit/complete"})
local RUN, STUCK = 4, 8 -- at once; kept although they do not answer
local KEEP = {programs = true, branch = true} -- the last answer is shown until the new one is there
function M.new(sync) return setmetatable({sync = sync, val = {}, old = {}, run = {}, queue = {}, dead = {}}, F) end
local function now() return vp.now() end
local function under(w, d) return w == d or (#d > 0 and w:sub(1, #d) == d and (d:sub(-1) == "/" or w:sub(#d + 1, #d + 1) == "/")) end

function F:reap() for i = #self.dead, 1, -1 do local st, e = vp.wait(self.dead[i].id, true) if st or e ~= -2 then table.remove(self.dead, i) end end end
function F:blocked(w) for _, j in ipairs(self.dead) do if under(w, j.where) then return true end end
  for _, j in ipairs(self.run) do if now() - j.t > 1 and under(w, j.where) then return true end end return #self.run + #self.dead >= STUCK end
function F:launch(q)
  local r, w = vp.pipe() if not r then return false end
  vp.adopt(w) -- the worker keeps it; its end is the answer's signal
  local ok, id = pcall(R.strand, R.newstate(), CODE, nil, "thread", q.req) vp.close(w)
  if not ok then vp.close(r) return false end vp.daemon(id)
  self.run[#self.run + 1] = {id = id, fd = r, key = q.key, kind = q.kind, where = q.where, t = now()} return true end
function F:pump()
  local active = 0 for _, j in ipairs(self.run) do if now() - j.t < 1 then active = active + 1 end end
  while active < RUN and self.queue[1] do local q = table.remove(self.queue, 1)
    if self:blocked(q.where) or not self:launch(q) then self.val[q.key] = {refused = true, t = now()} else active = active + 1 end end end
function F:ask(key, kind, where, req)
  if self.sync then self:put(key, kind, req, C.answer(req)) return end
  for _, j in ipairs(self.run) do if j.key == key then return end end
  self:reap() if self:blocked(where) then self.val[key] = {refused = true, t = now()} return end
  for i, q in ipairs(self.queue) do if q.key == key then return elseif kind == "stat" and q.kind == "stat" and q.where == where then table.remove(self.queue, i) break end end
  self.queue[#self.queue + 1] = {key = key, kind = kind, where = where, req = req} self:pump() end
function F:put(key, kind, req, v) if kind == "programs" and v and v.same then v = self.old[key] end
  self.val[key] = {v = v, t = now()} if KEEP[kind] then self.old[key] = v end end
-- value, or nil; where = the absolute directory the question is about
function F:get(kind, where, ...)
  local req = {kind, ...} local n = select("#", ...) for i = 1, n do req[i + 1] = req[i + 1] or false end
  local t = {} for i = 1, n + 1 do t[i] = tostring(req[i]) end local key = table.concat(t, "\0")
  local x = self.val[key]
  if not x then if kind == "programs" and self.old[key] then req[3] = self.old[key].key end self:ask(key, kind, where, req) x = self.val[key] end
  if x and not x.refused then return x.v end
  if KEEP[kind] and self.old[key] ~= nil then return self.old[key] end
  return nil, x and "refused" or "pending" end
function F:need(...) local v, why = self:get(...) if v == nil then error(why == "refused" and M.REFUSED or M.PENDING, 0) end return v end

function F:busy() return #self.run > 0 end
function F:fds(list) for _, j in ipairs(self.run) do if #list < 60 then list[#list + 1] = {fd = j.fd, job = j} end end return list end
function F:done(j) for i, x in ipairs(self.run) do if x == j then table.remove(self.run, i)
    vp.close(j.fd) local _, r = vp.wait(j.id)
    if type(r) == "table" and r.v ~= nil then self:put(j.key, j.kind, nil, r.v) else self.val[j.key] = {refused = true, t = now()} end end end
  self:pump() end
function F:fresh(age) for k, x in pairs(self.val) do if now() - x.t > age then self.val[k] = nil end end end
-- a new line: files may have changed. Unanswered questions are cancelled and not waited for
function F:begin() self.val, self.queue = {}, {}
  for _, j in ipairs(self.run) do vp.close(j.fd) vp.kill(j.id, 15) self.dead[#self.dead + 1] = j end self.run = {} self:reap() end
return M
