-- SPDX-License-Identifier: MIT
-- gzipc: API of the gzip front end's C half, over the stateless C module "dgz" (proto/core/mod_gz.c, MIT).
-- Adds what is naturally per-run: the guarded output file (unlinked by discard) and the z-script shell. MIT
local C = package.preload["dgz"]("dgz")
local M = setmetatable({}, { __index = C })
local fs = package.preload["dfs"]("dfs")
local function epipe(...)
  local ok, kind, msg, code = ...
  if not ok and (code == 32 or msg == 32) then
    for _, n in ipairs(vp.ignored()) do
      if n == 13 then return ... end
    end
    error({gzip_exit=141}, 0)
  end
  return ...
end
function M.write(fd, s) return epipe(C.write(fd, s)) end
function M.blocking(fd) return fs.blocking(fd) end
function M.deflate(input, output, level, header, rsync)
  if rsync then return require("gziprsync")(M, input, output, level, header) end
  return epipe(C.deflate(input, output, level, header, false))
end
function M.reader(fd)
  local r = C.reader(fd); local P = {}
  for _, k in ipairs { "byte", "bytes", "peek", "eof", "count", "total" } do P[k] = function(_, ...) return r[k](r, ...) end end
  for _, k in ipairs { "inflate", "stored" } do
    P[k] = function(_, ...) return epipe(r[k](r, ...)) end
  end
  function P:copy(out)
    if out >= 0 then return epipe(r:copy(out)) end
    local n = 0
    while true do
      local data, msg, code = r:bytes(65536)
      if not data then return nil, "read", msg, code end
      if data == "" then return n end
      n = n + #data
    end
  end
  function P:lzw(out, flags)
    return require("gziplzw")(r, out, flags, M.write)
  end
  return P
end
-- Only standalone utilities own the process signal dispositions.
function M.catch()
  if not R.utilproc then return end
  for _, n in ipairs {1, 2, 15} do
    if not vp.startign(n) then vp.realtrap(n, "h") end
  end
  vp.realtrap(25, "i")
end

local function allowed(h, path, exclusive)
  return not R.fileask(R.cur, {kind="open", path=path, real=h:info(),
    mode=">", excl=exclusive or nil, utility=true})
end

function M.destination(x)
  local h, msg, code = fs.hold(x.output, false)
  if not h then return nil, msg, code end
  x.target = h
  return h:stat(true)
end

function M.stage(x, existing)
  if not allowed(x.target, x.output, not existing) then return nil, "Permission denied", 13 end
  x.replacement = existing
  local mask = vp.mask(1)
  local fd, temp, dir = x.target:temp()
  if fd then x.outfd, x.temp, x.dir = fd, temp, dir end
  vp.mask(mask)
  return fd, temp, dir
end

function M.publish(x)
  if x.replacement then
    local ok, msg, code = x.target:same()
    if not ok then return nil, msg, code end
  end
  local staged = x.temp:stat()
  local ok, msg, code = fs.renameh(x.temp, x.target, not x.replacement)
  if not ok and not x.replacement and (code == 22 or code == 38) then
    ok, msg, code = fs.linkh(x.temp, x.target)
  end
  if not ok then return nil, msg, code end
  local published <close> = fs.hold(x.output, false)
  local synced, why, eno = x.target:fsyncdir()
  -- A searchable, writable directory may not allow opening it for reading.
  if not synced and eno ~= 13 then
    local st = published and published:stat()
    if not x.replacement and st and staged and st.dev == staged.dev and st.ino == staged.ino then
      published:unlink()
    end
    return nil, why, eno
  end
  return true
end

function M.remove_input(x)
  local h <close>, msg, code = fs.hold(x.name, false)
  if not h then return nil, msg, code end
  local st = h:stat()
  if not st or st.dev ~= x.stat.dev or st.ino ~= x.stat.ino then return nil, "changed" end
  local path = x.name:find("/", 1, true) and x.name or "./" .. x.name
  if not allowed(h, path) then return nil, "Permission denied", 13 end
  return h:unlink()
end

function M.discard(x)
  if x.outfd and x.disk then C.close(x.outfd) end
  if x.temp then
    x.temp:unlink()
    x.temp:close()
    x.dir:unlink(true)
    x.dir:close()
  end
  if x.target then x.target:close() end
  if x.infd and not x.stdin then C.close(x.infd) end
end
function M.execsh(text, zero, ...) -- the z* scripts: /bin/sh semantics through the dsh sh, $0 = zero
  local st = R.luacmd.sh(R.cur, { "sh", "-c", text, zero, ... })
  os.exit(st)
end
return M
