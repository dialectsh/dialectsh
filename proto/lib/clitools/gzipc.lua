-- SPDX-License-Identifier: MIT
-- gzipc: API of the gzip front end's C half, over the stateless C module "dgz" (proto/core/mod_gz.c, MIT).
-- Adds what is naturally per-run: the guarded output file (unlinked by discard) and the z-script shell. MIT
local C = package.preload["dgz"]("dgz")
local M = setmetatable({}, { __index = C })
local guard, output_dir
local directories = {}
-- the front end runs inside the caller's strand (no process of its own): it must never close the caller's stdio
-- a write that hits a closed pipe ends the command silently with 141, as SIGPIPE kills the real tool
local function epipe(...) local a, b, c, e = ...; if a == nil and e == 32 then error({ gzip_exit = 141 }, 0) end return ... end
function M.write(fd, s) return epipe(C.write(fd, s)) end
function M.deflate(...) return epipe(C.deflate(...)) end
function M.reader(fd)
  local r = C.reader(fd); local P = {}
  for _, k in ipairs { "byte", "bytes", "peek", "eof", "count", "total" } do P[k] = function(_, ...) return r[k](r, ...) end end
  for _, k in ipairs { "inflate", "stored", "lzw", "copy" } do P[k] = function(_, ...) local x = table.pack(r[k](r, ...)) if x[1] == nil and x[4] == 32 then error({ gzip_exit = 141 }, 0) end return table.unpack(x, 1, x.n) end end
  return P
end
-- DSH: the policy needs held directories and identity-checked cleanup; native codecs stay in dgz.
function M.opendir(path)
  local fd, msg, code = C.opendirfd(path)
  if fd then directories[fd] = path end
  return fd, msg, code
end
function M.setdir(fd) output_dir = fd; return true end
function M.close(fd)
  if fd <= 2 then return true end
  if guard and guard.fd == fd then guard.fd = nil end
  directories[fd] = nil
  return C.close(fd)
end
local function full(dir, name)
  return assert(directories[dir]) .. "/" .. name:match("[^/]*$")
end
function M.lstat_out(path) return C.lstatat(assert(output_dir), path) end
local function remember(fd, path, temporary)
  if fd then
    local st = assert(C.fstat(fd))
    guard = { fd = fd, dir = output_dir, path = path, full = full(output_dir, path), dev = st.dev, ino = st.ino }
  end
  return fd, temporary
end
function M.create(path)
  local fd, msg, code = C.createat(assert(output_dir), path)
  if not fd then return nil, msg, code end
  return remember(fd, path)
end
function M.create_temp(path)
  local fd, name, code = C.tempat(assert(output_dir), path)
  if not fd then return nil, name, code end
  return remember(fd, name, name)
end
function M.rename(a, b)
  local ok, msg, code = C.renameat(assert(output_dir), a, b)
  if ok then guard = nil end
  return ok, msg, code
end
function M.unguard()
  if guard then
    local st, msg, code = C.lstatat(guard.dir, guard.path)
    if not st then return nil, msg, code end
    if st.dev ~= guard.dev or st.ino ~= guard.ino then return nil, "changed", 5 end
  end
  guard = nil; return true
end
function M.fsyncdirfd(fd) return C.fsyncdirfd(fd) end
function M.unlinkat_same(dir, name, dev, ino)
  return C.unlinkat_same(dir, name, dev, ino, false, full(dir, name))
end
function M.unlink_out(name, dev, ino)
  return C.unlinkat_same(assert(output_dir), name, dev, ino, true, full(output_dir, name))
end
function M.unlink(p) return C.unlink(p) end
function M.discard(fd)
  local g = guard; guard = nil
  if g then
    if g.fd then C.close(g.fd) end
    C.unlinkat_same(g.dir, g.path, g.dev, g.ino, true, g.full)
  elseif fd and fd > 2 then C.close(fd) end
  return true
end
function M.execsh(text, zero, ...) -- the z* scripts: /bin/sh semantics through the dsh sh, $0 = zero
  local st = R.luacmd.sh(R.cur, { "sh", "-c", text, zero, ... })
  os.exit(st)
end
return M
